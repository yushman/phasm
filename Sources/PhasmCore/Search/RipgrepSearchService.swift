import Foundation

public enum SearchCaseSensitivity: Sendable, Equatable {
    case smart
    case sensitive
    case insensitive

    func isCaseInsensitive(for query: String) -> Bool {
        switch self {
        case .smart:
            return !query.contains(where: \.isUppercase)
        case .sensitive:
            return false
        case .insensitive:
            return true
        }
    }
}

public struct ProjectSearchMatch: Sendable, Equatable {
    public let url: URL
    public let relativePath: String
    public let line: Int
    public let column: Int
    public let lineText: String
    public let matchLength: Int?

    public init(
        url: URL,
        relativePath: String,
        line: Int,
        column: Int,
        lineText: String,
        matchLength: Int? = nil
    ) {
        self.url = url.standardizedFileURL
        self.relativePath = relativePath
        self.line = line
        self.column = column
        self.lineText = lineText
        self.matchLength = matchLength
    }
}

public enum RipgrepSearchError: Error, LocalizedError, Sendable, Equatable {
    case ripgrepNotFound
    case executionFailed(exitCode: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .ripgrepNotFound:
            return "ripgrep (rg) was not found in PATH or standard installation directories."
        case .executionFailed(let exitCode, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "ripgrep failed with exit code \(exitCode)"
            }
            return trimmed
        }
    }
}

public enum RipgrepJSONParser {
    private struct Event: Decodable {
        let type: String
        let data: MatchData?
    }

    private struct MatchData: Decodable {
        let path: TextField?
        let lines: TextField?
        let line_number: Int?
        let submatches: [Submatch]?
    }

    private struct TextField: Decodable {
        let text: String?
    }

    private struct Submatch: Decodable {
        let start: Int?
        let end: Int?
    }

    public static func parse(output: String, rootURL: URL) -> [ProjectSearchMatch] {
        guard !output.isEmpty else { return [] }

        let standardizedRoot = rootURL.standardizedFileURL
        let resolvedRootPath = standardizedRoot.resolvingSymlinksInPath().path
        let rootPrefix = resolvedRootPath.hasSuffix("/") ? resolvedRootPath : resolvedRootPath + "/"
        let decoder = JSONDecoder()

        var matches: [ProjectSearchMatch] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            guard !rawLine.isEmpty,
                  let data = rawLine.data(using: .utf8),
                  let event = try? decoder.decode(Event.self, from: data),
                  event.type == "match",
                  let matchData = event.data,
                  let rawPath = matchData.path?.text,
                  !rawPath.isEmpty,
                  let lineNumber = matchData.line_number,
                  lineNumber > 0,
                  let rawLineText = matchData.lines?.text
            else {
                continue
            }

            let (url, relativePath) = resolvePath(
                rawPath,
                standardizedRoot: standardizedRoot,
                rootPrefix: rootPrefix
            )
            let lineText = trimTrailingNewlines(rawLineText)
            let firstSubmatch = matchData.submatches?.first
            let byteOffset = firstSubmatch?.start ?? 0
            let column = utf16Column(forUTF8ByteOffset: byteOffset, in: lineText)
            let matchLength: Int?
            if let endByteOffset = firstSubmatch?.end, endByteOffset > byteOffset {
                let endColumn = utf16Column(forUTF8ByteOffset: endByteOffset, in: lineText)
                matchLength = endColumn > column ? endColumn - column : nil
            } else {
                matchLength = nil
            }

            matches.append(
                ProjectSearchMatch(
                    url: url,
                    relativePath: relativePath,
                    line: lineNumber,
                    column: column,
                    lineText: lineText,
                    matchLength: matchLength
                )
            )
        }
        return matches
    }

    static func utf16Column(forUTF8ByteOffset byteOffset: Int, in lineText: String) -> Int {
        guard byteOffset > 0 else { return 1 }
        let utf8 = lineText.utf8
        let clampedOffset = min(byteOffset, utf8.count)
        let utf8Index = utf8.index(utf8.startIndex, offsetBy: clampedOffset)
        if let utf16Index = String.UTF16View.Index(utf8Index, within: lineText.utf16) {
            return lineText.utf16.distance(from: lineText.utf16.startIndex, to: utf16Index) + 1
        }
        var cursor = utf8Index
        while cursor > utf8.startIndex {
            cursor = utf8.index(before: cursor)
            if let utf16Index = String.UTF16View.Index(cursor, within: lineText.utf16) {
                return lineText.utf16.distance(from: lineText.utf16.startIndex, to: utf16Index) + 1
            }
        }
        return 1
    }

    static func resolvePath(
        _ rawPath: String,
        standardizedRoot: URL,
        rootPrefix: String
    ) -> (URL, String) {
        if rawPath.hasPrefix("/") {
            let fileURL = URL(fileURLWithPath: rawPath).standardizedFileURL
            let resolvedPath = fileURL.resolvingSymlinksInPath().path
            if resolvedPath.hasPrefix(rootPrefix) {
                return (fileURL, String(resolvedPath.dropFirst(rootPrefix.count)))
            }
            return (fileURL, rawPath)
        }

        let cleanRelative = rawPath.hasPrefix("./") ? String(rawPath.dropFirst(2)) : rawPath
        let fileURL = standardizedRoot.appendingPathComponent(cleanRelative).standardizedFileURL
        return (fileURL, cleanRelative)
    }

    static func trimTrailingNewlines(_ text: String) -> String {
        var result = text
        while result.last?.isNewline == true {
            result.removeLast()
        }
        return result
    }
}

public actor RipgrepSearchService {
    public static let candidateExecutablePaths = [
        "/opt/homebrew/bin/rg",
        "/usr/local/bin/rg",
        "/usr/bin/rg",
        (NSHomeDirectory() as NSString).appendingPathComponent(".cargo/bin/rg"),
        "/nix/var/nix/profiles/default/bin/rg",
    ]

    private static let maxNativeFileSizeBytes = 1_048_576
    private static let binaryProbeByteCount = 8_192
    private static let maxMatchesPerFile = 200

    private let customExecutableURL: URL?
    private let ripgrepExecutableProvider: (@Sendable () -> URL?)?
    private let gitExecutableURL: URL?
    private var cachedExecutableURL: URL?
    private var hasResolvedExecutable = false
    private var activeProcess: Process?
    private var activeTask: Task<[ProjectSearchMatch], Error>?
    private var activeSearchID: UUID?

    public init(
        executableURL: URL? = nil,
        ripgrepExecutableProvider: (@Sendable () -> URL?)? = nil,
        gitExecutableURL: URL? = URL(fileURLWithPath: "/usr/bin/git")
    ) {
        self.customExecutableURL = executableURL
        self.ripgrepExecutableProvider = ripgrepExecutableProvider
        self.gitExecutableURL = gitExecutableURL
    }

    public static func findRipgrepExecutable(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        isExecutableFile: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        loginShellPathProvider: (() -> String?)? = nil
    ) -> URL? {
        var checkedPaths = Set<String>()

        func firstExecutable(inDirectories directories: [String]) -> URL? {
            for rawDirectory in directories where !rawDirectory.isEmpty {
                let expandedDirectory = (rawDirectory as NSString).expandingTildeInPath
                let candidatePath = URL(fileURLWithPath: expandedDirectory, isDirectory: true)
                    .standardizedFileURL
                    .appendingPathComponent("rg", isDirectory: false)
                    .path
                guard checkedPaths.insert(candidatePath).inserted else { continue }
                if isExecutableFile(candidatePath) {
                    return URL(fileURLWithPath: candidatePath)
                }
            }
            return nil
        }

        func firstExecutable(inPathList pathList: String?) -> URL? {
            guard let pathList, !pathList.isEmpty else { return nil }
            let directories = pathList
                .split(separator: ":", omittingEmptySubsequences: true)
                .map(String.init)
            return firstExecutable(inDirectories: directories)
        }

        if let match = firstExecutable(inPathList: environment["PATH"]) {
            return match
        }

        if let match = firstExecutable(inDirectories: fallbackDirectories(for: environment)) {
            return match
        }

        let shellPath = loginShellPathProvider.map { $0() }
            ?? CLIFormatterService.defaultLoginShellPath(environment: environment)
        return firstExecutable(inPathList: shellPath)
    }

    private static func fallbackDirectories(for environment: [String: String]) -> [String] {
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        return [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            (home as NSString).appendingPathComponent(".cargo/bin"),
            "/nix/var/nix/profiles/default/bin",
        ]
    }

    private func resolveExecutableURL() -> URL? {
        if let customExecutableURL {
            return customExecutableURL
        }
        if !hasResolvedExecutable {
            if let ripgrepExecutableProvider {
                cachedExecutableURL = ripgrepExecutableProvider()
            } else {
                cachedExecutableURL = Self.findRipgrepExecutable()
            }
            hasResolvedExecutable = true
        }
        return cachedExecutableURL
    }

    public static func parseFileMask(_ mask: String) -> [String] {
        mask.split { $0 == "," || $0.isWhitespace }.compactMap { raw in
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { return nil }

            let isNegated = token.hasPrefix("!")
            let body = isNegated ? String(token.dropFirst()) : token
            guard !body.isEmpty else { return nil }

            let normalized: String
            if body.contains(where: { $0 == "*" || $0 == "?" || $0 == "/" || $0 == "[" || $0 == "]" || $0 == "{" || $0 == "}" }) {
                normalized = body
            } else if body.hasPrefix("."), body.count > 1 {
                normalized = "*\(body)"
            } else if !body.contains(".") {
                normalized = "*.\(body)"
            } else {
                normalized = body
            }

            return isNegated ? "!\(normalized)" : normalized
        }
    }

    public func search(
        query: String,
        in rootURL: URL,
        ignoredDirectories: [String] = [".DS_Store", ".build", ".git", ".swiftpm", "node_modules"],
        caseSensitivity: SearchCaseSensitivity = .smart,
        fileMask: String = "",
        maxResults: Int = 500,
        excludeBinaries: Bool = true
    ) async throws -> [ProjectSearchMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, maxResults > 0 else {
            cancelActiveSearch()
            return []
        }

        let fileGlobs = Self.parseFileMask(fileMask)

        cancelActiveSearch()
        let searchID = UUID()
        activeSearchID = searchID

        if let executableURL = resolveExecutableURL() {
            return try await searchWithRipgrep(
                executableURL: executableURL,
                query: trimmed,
                rootURL: rootURL,
                ignoredDirectories: ignoredDirectories,
                caseSensitivity: caseSensitivity,
                fileGlobs: fileGlobs,
                maxResults: maxResults,
                excludeBinaries: excludeBinaries,
                searchID: searchID
            )
        }

        if let gitMatches = try await searchWithGitGrep(
            query: trimmed,
            rootURL: rootURL,
            ignoredDirectories: ignoredDirectories,
            caseSensitivity: caseSensitivity,
            fileGlobs: fileGlobs,
            maxResults: maxResults,
            excludeBinaries: excludeBinaries,
            searchID: searchID
        ) {
            return gitMatches
        }

        return try await searchNatively(
            query: trimmed,
            rootURL: rootURL,
            ignoredDirectories: ignoredDirectories,
            caseSensitivity: caseSensitivity,
            fileGlobs: fileGlobs,
            maxResults: maxResults,
            excludeBinaries: excludeBinaries,
            searchID: searchID
        )
    }

    public func cancelActiveSearch() {
        activeSearchID = nil
        if let process = activeProcess, process.isRunning {
            process.terminate()
        }
        activeProcess = nil
        activeTask?.cancel()
        activeTask = nil
    }

    private func searchWithRipgrep(
        executableURL: URL,
        query: String,
        rootURL: URL,
        ignoredDirectories: [String],
        caseSensitivity: SearchCaseSensitivity,
        fileGlobs: [String],
        maxResults: Int,
        excludeBinaries: Bool,
        searchID: UUID
    ) async throws -> [ProjectSearchMatch] {
        let caseFlag: String
        switch caseSensitivity {
        case .smart:
            caseFlag = "--smart-case"
        case .sensitive:
            caseFlag = "--case-sensitive"
        case .insensitive:
            caseFlag = "--ignore-case"
        }

        var arguments = [
            "--json",
            "--line-number",
            "--column",
            caseFlag,
            "--max-count", "\(Self.maxMatchesPerFile)",
            "--max-filesize", "1M",
        ]
        if excludeBinaries {
            for ext in BinaryFileExtensions.sortedExcluded {
                arguments.append("--glob")
                arguments.append("!*.\(ext)")
            }
        }
        for glob in fileGlobs where !glob.isEmpty {
            arguments.append("--glob")
            arguments.append(glob)
        }
        for dir in ignoredDirectories where !dir.isEmpty {
            arguments.append("--glob")
            arguments.append("!\(dir)/**")
        }
        arguments.append("--")
        arguments.append(query)
        arguments.append(".")

        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        process.currentDirectoryURL = rootURL.standardizedFileURL
        activeProcess = process

        let box = ProcessBox(process: process)

        let output = try await withTaskCancellationHandler {
            try await runProcess(process)
        } onCancel: {
            box.terminate()
        }

        if activeSearchID == searchID {
            activeProcess = nil
        }

        try Task.checkCancellation()
        guard activeSearchID == searchID else {
            throw CancellationError()
        }

        if output.exitCode == 1 {
            return []
        }
        guard output.exitCode == 0 else {
            throw RipgrepSearchError.executionFailed(
                exitCode: output.exitCode,
                stderr: output.stderr
            )
        }

        let parsed = RipgrepJSONParser.parse(output: output.stdout, rootURL: rootURL)
        if parsed.count > maxResults {
            return Array(parsed.prefix(maxResults))
        }
        return parsed
    }

    private enum GitGrepOutcome {
        case matches([ProjectSearchMatch])
        case invalidRegex
        case fallback
    }

    private func searchWithGitGrep(
        query: String,
        rootURL: URL,
        ignoredDirectories: [String],
        caseSensitivity: SearchCaseSensitivity,
        fileGlobs: [String],
        maxResults: Int,
        excludeBinaries: Bool,
        searchID: UUID
    ) async throws -> [ProjectSearchMatch]? {
        guard let gitURL = gitExecutableURL,
              FileManager.default.isExecutableFile(atPath: gitURL.path)
        else {
            return nil
        }

        let outcome = try await runGitGrep(
            gitURL: gitURL,
            query: query,
            fixedStrings: false,
            rootURL: rootURL,
            ignoredDirectories: ignoredDirectories,
            caseSensitivity: caseSensitivity,
            fileGlobs: fileGlobs,
            maxResults: maxResults,
            excludeBinaries: excludeBinaries,
            searchID: searchID
        )

        switch outcome {
        case .matches(let matches):
            return matches
        case .fallback:
            return nil
        case .invalidRegex:
            let fixedOutcome = try await runGitGrep(
                gitURL: gitURL,
                query: query,
                fixedStrings: true,
                rootURL: rootURL,
                ignoredDirectories: ignoredDirectories,
                caseSensitivity: caseSensitivity,
                fileGlobs: fileGlobs,
                maxResults: maxResults,
                excludeBinaries: excludeBinaries,
                searchID: searchID
            )
            if case .matches(let matches) = fixedOutcome {
                return matches
            }
            return nil
        }
    }

    private func runGitGrep(
        gitURL: URL,
        query: String,
        fixedStrings: Bool,
        rootURL: URL,
        ignoredDirectories: [String],
        caseSensitivity: SearchCaseSensitivity,
        fileGlobs: [String],
        maxResults: Int,
        excludeBinaries: Bool,
        searchID: UUID
    ) async throws -> GitGrepOutcome {
        var arguments = [
            "-c", "core.quotePath=false",
            "grep",
            "-n",
            "--column",
            "-I",
            "--no-color",
            "-z",
            "--untracked",
            fixedStrings ? "-F" : "-E",
        ]
        if caseSensitivity.isCaseInsensitive(for: query) {
            arguments.append("-i")
        }
        arguments.append(contentsOf: ["--max-count", "\(Self.maxMatchesPerFile)", "-e", query, "--"])

        var includePathspecs: [String] = []
        var excludePathspecs: [String] = []
        for glob in fileGlobs where !glob.isEmpty {
            if glob.hasPrefix("!") {
                let body = String(glob.dropFirst())
                guard !body.isEmpty else { continue }
                let normalized = body.contains("/") ? body : "**/\(body)"
                excludePathspecs.append(":(exclude,glob)\(normalized)")
            } else {
                let normalized = glob.contains("/") ? glob : "**/\(glob)"
                includePathspecs.append(":(glob)\(normalized)")
            }
        }

        if includePathspecs.isEmpty {
            arguments.append(".")
        } else {
            arguments.append(contentsOf: includePathspecs)
        }
        arguments.append(contentsOf: excludePathspecs)
        if excludeBinaries {
            for ext in BinaryFileExtensions.sortedExcluded {
                arguments.append(":(exclude,glob)**/*.\(ext)")
            }
        }
        for dir in ignoredDirectories where !dir.isEmpty {
            arguments.append(":(exclude)\(dir)")
        }

        let process = Process()
        process.executableURL = gitURL
        process.arguments = arguments
        process.currentDirectoryURL = rootURL.standardizedFileURL
        activeProcess = process

        let box = ProcessBox(process: process)

        let output: CommandOutput
        do {
            output = try await withTaskCancellationHandler {
                try await runProcess(process)
            } onCancel: {
                box.terminate()
            }
        } catch {
            if activeSearchID == searchID {
                activeProcess = nil
            }
            try Task.checkCancellation()
            guard activeSearchID == searchID else {
                throw CancellationError()
            }
            return .fallback
        }

        if activeSearchID == searchID {
            activeProcess = nil
        }

        try Task.checkCancellation()
        guard activeSearchID == searchID else {
            throw CancellationError()
        }

        switch output.exitCode {
        case 0:
            let parsed = Self.parseGitGrepOutput(output.stdout, rootURL: rootURL, maxResults: maxResults)
            return .matches(parsed)
        case 1:
            return .matches([])
        case 2:
            return .invalidRegex
        default:
            return .fallback
        }
    }

    private static func parseGitGrepOutput(
        _ output: String,
        rootURL: URL,
        maxResults: Int
    ) -> [ProjectSearchMatch] {
        guard !output.isEmpty, maxResults > 0 else { return [] }

        let standardizedRoot = rootURL.standardizedFileURL
        let resolvedRootPath = standardizedRoot.resolvingSymlinksInPath().path
        let rootPrefix = resolvedRootPath.hasSuffix("/") ? resolvedRootPath : resolvedRootPath + "/"

        var matches: [ProjectSearchMatch] = []
        for rawLine in output.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            let parts = rawLine.split(separator: "\0", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4,
                  !parts[0].isEmpty,
                  let lineNumber = Int(parts[1]),
                  lineNumber > 0,
                  let byteColumn = Int(parts[2]),
                  byteColumn > 0
            else {
                continue
            }

            let rawPath = String(parts[0])
            let (url, relativePath) = RipgrepJSONParser.resolvePath(
                rawPath,
                standardizedRoot: standardizedRoot,
                rootPrefix: rootPrefix
            )
            let lineText = RipgrepJSONParser.trimTrailingNewlines(String(parts[3]))
            let column = RipgrepJSONParser.utf16Column(
                forUTF8ByteOffset: max(0, byteColumn - 1),
                in: lineText
            )

            matches.append(
                ProjectSearchMatch(
                    url: url,
                    relativePath: relativePath,
                    line: lineNumber,
                    column: column,
                    lineText: lineText
                )
            )
            if matches.count >= maxResults {
                break
            }
        }
        return matches
    }

    private func searchNatively(
        query: String,
        rootURL: URL,
        ignoredDirectories: [String],
        caseSensitivity: SearchCaseSensitivity,
        fileGlobs: [String],
        maxResults: Int,
        excludeBinaries: Bool,
        searchID: UUID
    ) async throws -> [ProjectSearchMatch] {
        let task = Task.detached(priority: .userInitiated) {
            try Self.performNativeSearch(
                query: query,
                rootURL: rootURL,
                ignoredDirectories: ignoredDirectories,
                caseSensitivity: caseSensitivity,
                fileGlobs: fileGlobs,
                maxResults: maxResults,
                excludeBinaries: excludeBinaries
            )
        }
        activeTask = task

        let matches = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }

        if activeSearchID == searchID {
            activeTask = nil
        }

        try Task.checkCancellation()
        guard activeSearchID == searchID else {
            throw CancellationError()
        }

        return matches
    }

    private struct CompiledGlob {
        let regex: NSRegularExpression
        let matchRelativePath: Bool

        func matches(relativePath: String, fileName: String) -> Bool {
            let target = matchRelativePath ? relativePath : fileName
            let range = NSRange(location: 0, length: (target as NSString).length)
            return regex.firstMatch(in: target, options: [], range: range) != nil
        }
    }

    private struct FileGlobFilter {
        let includes: [CompiledGlob]
        let excludes: [CompiledGlob]

        init(globs: [String]) {
            var includes: [CompiledGlob] = []
            var excludes: [CompiledGlob] = []
            for raw in globs where !raw.isEmpty {
                let isNegated = raw.hasPrefix("!")
                let pattern = isNegated ? String(raw.dropFirst()) : raw
                guard !pattern.isEmpty, let compiled = Self.compile(pattern) else { continue }
                if isNegated {
                    excludes.append(compiled)
                } else {
                    includes.append(compiled)
                }
            }
            self.includes = includes
            self.excludes = excludes
        }

        var isEmpty: Bool {
            includes.isEmpty && excludes.isEmpty
        }

        func matches(relativePath: String, fileName: String) -> Bool {
            if !includes.isEmpty && !includes.contains(where: { $0.matches(relativePath: relativePath, fileName: fileName) }) {
                return false
            }
            if excludes.contains(where: { $0.matches(relativePath: relativePath, fileName: fileName) }) {
                return false
            }
            return true
        }

        private static func compile(_ rawPattern: String) -> CompiledGlob? {
            let pattern = rawPattern.hasPrefix("./") ? String(rawPattern.dropFirst(2)) : rawPattern
            let matchRelativePath = pattern.contains("/")
            var regex = "^"
            let chars = Array(pattern)
            var index = 0
            while index < chars.count {
                let ch = chars[index]
                if ch == "*" {
                    if index + 1 < chars.count, chars[index + 1] == "*" {
                        if index + 2 < chars.count, chars[index + 2] == "/" {
                            regex += "(?:.*/)?"
                            index += 3
                        } else {
                            regex += ".*"
                            index += 2
                        }
                    } else {
                        regex += "[^/]*"
                        index += 1
                    }
                } else if ch == "?" {
                    regex += "[^/]"
                    index += 1
                } else {
                    regex += NSRegularExpression.escapedPattern(for: String(ch))
                    index += 1
                }
            }
            regex += "$"
            guard let compiled = try? NSRegularExpression(pattern: regex, options: []) else {
                return nil
            }
            return CompiledGlob(regex: compiled, matchRelativePath: matchRelativePath)
        }
    }

    private static func performNativeSearch(
        query: String,
        rootURL: URL,
        ignoredDirectories: [String],
        caseSensitivity: SearchCaseSensitivity,
        fileGlobs: [String],
        maxResults: Int,
        excludeBinaries: Bool
    ) throws -> [ProjectSearchMatch] {
        let standardizedRoot = rootURL.standardizedFileURL
        let resolvedRootPath = standardizedRoot.resolvingSymlinksInPath().path
        let rootPrefix = resolvedRootPath.hasSuffix("/") ? resolvedRootPath : resolvedRootPath + "/"
        let ignoredSet = Set(ignoredDirectories.filter { !$0.isEmpty })
        let globFilter = FileGlobFilter(globs: fileGlobs)

        let caseInsensitive = caseSensitivity.isCaseInsensitive(for: query)
        let regex = try? NSRegularExpression(
            pattern: query,
            options: caseInsensitive ? [.caseInsensitive] : []
        )
        let literalOptions: NSString.CompareOptions = caseInsensitive ? [.caseInsensitive] : []

        guard let enumerator = FileManager.default.enumerator(
            at: standardizedRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else {
            return []
        }

        var matches: [ProjectSearchMatch] = []

        while let item = enumerator.nextObject() as? URL {
            if Task.isCancelled {
                throw CancellationError()
            }

            guard let values = try? item.resourceValues(
                forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
            ) else {
                continue
            }

            if values.isSymbolicLink == true {
                if values.isDirectory == true {
                    enumerator.skipDescendants()
                }
                continue
            }

            if values.isDirectory == true {
                if ignoredSet.contains(item.lastPathComponent) {
                    enumerator.skipDescendants()
                }
                continue
            }

            guard values.isRegularFile == true else {
                continue
            }

            if excludeBinaries && BinaryFileExtensions.isBinaryExtension(for: item) {
                continue
            }

            let resolvedPath = item.resolvingSymlinksInPath().path
            let relativePath = resolvedPath.hasPrefix(rootPrefix)
                ? String(resolvedPath.dropFirst(rootPrefix.count))
                : item.lastPathComponent
            if !globFilter.isEmpty && !globFilter.matches(relativePath: relativePath, fileName: item.lastPathComponent) {
                continue
            }

            if let fileSize = values.fileSize, fileSize > maxNativeFileSizeBytes {
                continue
            }

            guard let data = try? Data(contentsOf: item, options: .mappedIfSafe),
                  data.count <= maxNativeFileSizeBytes,
                  !data.prefix(binaryProbeByteCount).contains(0),
                  let content = String(data: data, encoding: .utf8)
            else {
                continue
            }

            let fileURL = standardizedRoot.appendingPathComponent(relativePath).standardizedFileURL

            var lineNumber = 0
            var fileMatchCount = 0
            var wasCancelled = false

            content.enumerateLines { line, stop in
                lineNumber += 1
                if lineNumber & 63 == 0, Task.isCancelled {
                    wasCancelled = true
                    stop = true
                    return
                }

                let nsLine = line as NSString
                let fullRange = NSRange(location: 0, length: nsLine.length)
                let matchRange: NSRange
                if let regex {
                    guard let match = regex.firstMatch(in: line, options: [], range: fullRange) else {
                        return
                    }
                    matchRange = match.range
                } else {
                    let range = nsLine.range(of: query, options: literalOptions, range: fullRange)
                    guard range.location != NSNotFound else {
                        return
                    }
                    matchRange = range
                }

                matches.append(
                    ProjectSearchMatch(
                        url: fileURL,
                        relativePath: relativePath,
                        line: lineNumber,
                        column: matchRange.location + 1,
                        lineText: line,
                        matchLength: matchRange.length > 0 ? matchRange.length : nil
                    )
                )
                fileMatchCount += 1
                if fileMatchCount >= maxMatchesPerFile || matches.count >= maxResults {
                    stop = true
                }
            }

            if wasCancelled {
                throw CancellationError()
            }
            if matches.count >= maxResults {
                break
            }
        }

        return matches
    }

    private final class ProcessBox: @unchecked Sendable {
        let process: Process
        init(process: Process) {
            self.process = process
        }
        func terminate() {
            if process.isRunning {
                process.terminate()
            }
        }
    }

    private struct CommandOutput: Sendable {
        let stdout: String
        let stderr: String
        let exitCode: Int32
    }

    private func runProcess(_ process: Process) async throws -> CommandOutput {
        try await withCheckedThrowingContinuation { continuation in
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe
            process.standardInput = FileHandle.nullDevice

            final class DataBox: @unchecked Sendable {
                var stdout = Data()
                var stderr = Data()
            }

            let dataBox = DataBox()
            let ioGroup = DispatchGroup()

            process.terminationHandler = { finished in
                ioGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                    let stdout = String(data: dataBox.stdout, encoding: .utf8) ?? ""
                    let stderr = String(data: dataBox.stderr, encoding: .utf8) ?? ""
                    continuation.resume(
                        returning: CommandOutput(
                            stdout: stdout,
                            stderr: stderr,
                            exitCode: finished.terminationStatus
                        )
                    )
                }
            }

            ioGroup.enter()
            ioGroup.enter()

            do {
                try process.run()
            } catch {
                ioGroup.leave()
                ioGroup.leave()
                try? stdoutPipe.fileHandleForReading.close()
                try? stdoutPipe.fileHandleForWriting.close()
                try? stderrPipe.fileHandleForReading.close()
                try? stderrPipe.fileHandleForWriting.close()
                continuation.resume(throwing: error)
                return
            }

            DispatchQueue.global(qos: .userInitiated).async {
                dataBox.stdout = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                ioGroup.leave()
            }

            DispatchQueue.global(qos: .userInitiated).async {
                dataBox.stderr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                ioGroup.leave()
            }
        }
    }
}

import Foundation

public struct TerminalFileLink: Sendable, Equatable {
    public let path: String
    public let line: Int?
    public let column: Int?
    public let range: Range<String.Index>

    public init(
        path: String,
        line: Int? = nil,
        column: Int? = nil,
        range: Range<String.Index>
    ) {
        self.path = path
        self.line = line
        self.column = column
        self.range = range
    }

    public func resolvedCandidates(
        workingDirectory: URL,
        repositoryRoot: URL? = nil
    ) -> [URL] {
        if path.hasPrefix("/") {
            return [URL(fileURLWithPath: path).standardizedFileURL]
        }

        var candidates: [URL] = []
        let cwdCandidate = workingDirectory.appendingPathComponent(path).standardizedFileURL
        candidates.append(cwdCandidate)

        if let repositoryRoot {
            let repoCandidate = repositoryRoot.appendingPathComponent(path).standardizedFileURL
            if repoCandidate != cwdCandidate {
                candidates.append(repoCandidate)
            }
        }
        return candidates
    }

    public func resolve(
        workingDirectory: URL,
        repositoryRoot: URL? = nil,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL? {
        let candidates = resolvedCandidates(
            workingDirectory: workingDirectory,
            repositoryRoot: repositoryRoot
        )
        return candidates.first(where: fileExists) ?? candidates.first
    }
}

public enum TerminalOpenURLTarget: Sendable, Equatable {
    case file(url: URL, line: Int?, column: Int?)
    case external(URL)
}

public enum TerminalLinkDetector {
    public static func parseWorkingDirectoryPath(_ path: String) -> URL {
        if path.hasPrefix("file://"), let parsed = URL(string: path), parsed.isFileURL {
            return parsed.standardizedFileURL
        }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    public static func resolveExistingFile(
        for link: TerminalFileLink,
        workingDirectory: URL,
        repositoryRoot: URL? = nil,
        isRegularFile: (URL) -> Bool = { url in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
        }
    ) -> URL? {
        let candidates = link.resolvedCandidates(
            workingDirectory: workingDirectory,
            repositoryRoot: repositoryRoot
        )
        return candidates.first(where: isRegularFile)
    }

    public static func resolveOpenURLTarget(
        _ rawURL: String,
        workingDirectory: URL,
        repositoryRoot: URL? = nil,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
        isRegularFile: (URL) -> Bool = { url in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
        }
    ) -> TerminalOpenURLTarget? {
        if let parsed = parseFileURL(rawURL) {
            let fileURL = URL(fileURLWithPath: parsed.path).standardizedFileURL
            if fileExists(fileURL) {
                return .file(url: fileURL, line: parsed.line, column: parsed.column)
            }
        }

        if let externalURL = parseExternalURL(rawURL) {
            return .external(externalURL)
        }

        if let link = detectLinks(in: rawURL).first,
           let resolved = resolveExistingFile(
               for: link,
               workingDirectory: workingDirectory,
               repositoryRoot: repositoryRoot,
               isRegularFile: isRegularFile
           ) {
            return .file(url: resolved, line: link.line, column: link.column)
        }

        let bareLink = TerminalFileLink(path: rawURL, range: rawURL.startIndex..<rawURL.endIndex)
        if let resolved = resolveExistingFile(
            for: bareLink,
            workingDirectory: workingDirectory,
            repositoryRoot: repositoryRoot,
            isRegularFile: isRegularFile
        ) {
            return .file(url: resolved, line: nil, column: nil)
        }

        return nil
    }
    private static let rejectedExternalSchemes: Set<String> = [
        "file", "javascript", "data", "blob", "about",
    ]

    public static func parseExternalURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let schemeSeparator = trimmed.range(of: "://") {
            let scheme = trimmed[..<schemeSeparator.lowerBound].lowercased()
            guard scheme.wholeMatch(of: /[a-z][a-z0-9+.-]*/) != nil else { return nil }
            guard !rejectedExternalSchemes.contains(scheme) else { return nil }

            let remainder = trimmed[schemeSeparator.upperBound...]
            guard !remainder.isEmpty else { return nil }

            guard let url = URL(string: trimmed) ?? URL(string: trimmed, encodingInvalidCharacters: true) else {
                return nil
            }
            guard url.scheme?.lowercased() == scheme else { return nil }

            let hasHost = !(url.host(percentEncoded: false) ?? "").isEmpty
            let hasPath = !url.path.isEmpty && url.path != "/"
            guard hasHost || hasPath else { return nil }
            return url
        }

        if let colonIndex = trimmed.firstIndex(of: ":") {
            let scheme = trimmed[..<colonIndex].lowercased()
            guard scheme == "mailto" || scheme == "tel" else { return nil }
            let remainder = trimmed[trimmed.index(after: colonIndex)...]
            guard !remainder.isEmpty else { return nil }

            guard let url = URL(string: trimmed) ?? URL(string: trimmed, encodingInvalidCharacters: true) else {
                return nil
            }
            guard url.scheme?.lowercased() == scheme else { return nil }
            return url
        }

        return nil
    }

    public static func detectExternalURL(in line: String, atColumn column: Int) -> URL? {
        guard !line.isEmpty, column >= 0, column < line.count else { return nil }

        let clickIndex = line.index(line.startIndex, offsetBy: column)
        guard !line[clickIndex].isWhitespace else { return nil }

        var tokenStart = clickIndex
        while tokenStart > line.startIndex {
            let prev = line.index(before: tokenStart)
            if line[prev].isWhitespace {
                break
            }
            tokenStart = prev
        }

        var tokenEnd = line.index(after: clickIndex)
        while tokenEnd < line.endIndex && !line[tokenEnd].isWhitespace {
            tokenEnd = line.index(after: tokenEnd)
        }

        if let mdSeparator = line[tokenStart..<tokenEnd].range(of: "]("),
           clickIndex >= mdSeparator.upperBound {
            tokenStart = mdSeparator.upperBound
        }

        let leadingTrimChars: Set<Character> = [
            "\"", "'", "`", "<", ">", "[", "]", "{", "}", "(", ")", "│", "┃", "|",
        ]
        let trailingTrimChars: Set<Character> = [
            "\"", "'", "`", "<", ">", "[", "{", "(", "│", "┃", "|", ".", ",", ";", ":", "!", "?",
        ]

        var start = tokenStart
        var end = tokenEnd
        while start < end && leadingTrimChars.contains(line[start]) {
            start = line.index(after: start)
        }

        while end > start {
            let lastChar = line[line.index(before: end)]
            if trailingTrimChars.contains(lastChar) {
                end = line.index(before: end)
                continue
            }
            if lastChar == ")" && hasUnbalancedClosing(in: line[start..<end], open: "(", close: ")") {
                end = line.index(before: end)
                continue
            }
            if lastChar == "]" && hasUnbalancedClosing(in: line[start..<end], open: "[", close: "]") {
                end = line.index(before: end)
                continue
            }
            if lastChar == "}" && hasUnbalancedClosing(in: line[start..<end], open: "{", close: "}") {
                end = line.index(before: end)
                continue
            }
            break
        }

        guard start < end else { return nil }
        return parseExternalURL(String(line[start..<end]))
    }

    private static func hasUnbalancedClosing(
        in slice: Substring,
        open: Character,
        close: Character
    ) -> Bool {
        var openCount = 0
        var closeCount = 0
        for ch in slice {
            if ch == open {
                openCount += 1
            } else if ch == close {
                closeCount += 1
            }
        }
        return closeCount > openCount
    }

    public static func detectLinks(in line: String) -> [TerminalFileLink] {
        let linkRegex = /((?:\/|\.\.?\/)?[A-Za-z0-9._-]+(?:\/[A-Za-z0-9._-]+)*\.[A-Za-z0-9]{1,16}):(\d+)(?::(\d+))?/
        var results: [TerminalFileLink] = []

        for match in line.matches(of: linkRegex) {
            let fullRange = match.range
            if !hasValidLeadingBoundary(in: line, at: fullRange.lowerBound) {
                continue
            }
            if isPartOfURL(in: line, matchStart: fullRange.lowerBound) {
                continue
            }

            let rawPath = String(match.output.1)
            guard let lineNumber = Int(match.output.2), lineNumber > 0 else {
                continue
            }
            let columnNumber = match.output.3.flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }

            results.append(
                TerminalFileLink(
                    path: rawPath,
                    line: lineNumber,
                    column: columnNumber,
                    range: fullRange
                )
            )
        }

        return results
    }

    public static func detectLink(in line: String, aroundColumn column: Int) -> TerminalFileLink? {
        let links = detectLinks(in: line)
        guard !links.isEmpty else { return nil }
        guard column >= 0 else { return links.first }

        var bestLink = links[0]
        var bestDistance = Int.max

        for link in links {
            let start = line.distance(from: line.startIndex, to: link.range.lowerBound)
            let end = line.distance(from: line.startIndex, to: link.range.upperBound)
            if column >= start && column < end {
                return link
            }
            let lastIndex = max(start, end - 1)
            let distance = column < start ? (start - column) : (column - lastIndex)
            if distance < bestDistance {
                bestDistance = distance
                bestLink = link
            }
        }

        return bestLink
    }

    public static func detectBarePath(in line: String, atColumn column: Int) -> TerminalFileLink? {
        guard !line.isEmpty, column >= 0, column < line.count else { return nil }

        let clickIndex = line.index(line.startIndex, offsetBy: column)
        guard !line[clickIndex].isWhitespace else { return nil }

        var tokenStart = clickIndex
        while tokenStart > line.startIndex {
            let prev = line.index(before: tokenStart)
            if line[prev].isWhitespace {
                break
            }
            tokenStart = prev
        }

        var tokenEnd = line.index(after: clickIndex)
        while tokenEnd < line.endIndex && !line[tokenEnd].isWhitespace {
            tokenEnd = line.index(after: tokenEnd)
        }

        let leadingTrimChars: Set<Character> = ["`", "'", "\"", "(", "[", "{", "<", "│", "┃", "|"]
        let trailingTrimChars: Set<Character> = ["`", "'", "\"", ")", "]", "}", ">", ",", ";", ":", ".", "!", "?", "│", "┃", "|"]

        var start = tokenStart
        var end = tokenEnd
        while start < end && leadingTrimChars.contains(line[start]) {
            start = line.index(after: start)
        }
        while end > start && trailingTrimChars.contains(line[line.index(before: end)]) {
            end = line.index(before: end)
        }
        guard start < end else { return nil }

        let trimmedRange = start..<end
        let trimmed = line[trimmedRange]
        guard !trimmed.isEmpty, !trimmed.contains("://") else { return nil }

        var pathString = String(trimmed)
        var parsedLine: Int?
        var parsedColumn: Int?

        if let hashIndex = pathString.firstIndex(of: "#") {
            let fragment = pathString[hashIndex...]
            if let match = fragment.wholeMatch(of: /#L(\d+)(?:[C:](\d+))?(?:-L?\d+)?/) {
                if let lineNumber = Int(match.output.1), lineNumber > 0 {
                    parsedLine = lineNumber
                    if let colSub = match.output.2, let colNumber = Int(colSub), colNumber > 0 {
                        parsedColumn = colNumber
                    }
                }
                pathString = String(pathString[..<hashIndex])
            }
        }

        let hasExtensionPath = pathString.wholeMatch(
            of: /(?:\/|\.\.?\/)?[A-Za-z0-9._-]+(?:\/[A-Za-z0-9._-]+)*\.[A-Za-z0-9]{1,16}/
        ) != nil
        let hasSlashPath = pathString.contains("/") && pathString.wholeMatch(
            of: /(?:\/|\.\.?\/)?[A-Za-z0-9._-]+(?:\/[A-Za-z0-9._-]+)*/
        ) != nil
        guard hasExtensionPath || hasSlashPath else { return nil }

        return TerminalFileLink(
            path: pathString,
            line: parsedLine,
            column: parsedColumn,
            range: trimmedRange
        )
    }

    public static func parseFileURL(_ rawURL: String) -> (path: String, line: Int?, column: Int?)? {
        guard let url = URL(string: rawURL), url.isFileURL else {
            return nil
        }

        var path = url.path
        guard !path.isEmpty else {
            return nil
        }

        var line: Int?
        var column: Int?

        if let fragment = url.fragment, !fragment.isEmpty {
            if let match = fragment.wholeMatch(of: /L?(\d+)(?:[:Cc](\d+))?/) {
                if let parsedLine = Int(match.output.1), parsedLine > 0 {
                    line = parsedLine
                    if let colSub = match.output.2, let parsedCol = Int(colSub), parsedCol > 0 {
                        column = parsedCol
                    }
                }
            }
        }

        if line == nil, let pathMatch = path.wholeMatch(of: /(.+?):(\d+)(?::(\d+))?/) {
            if let parsedLine = Int(pathMatch.output.2), parsedLine > 0 {
                path = String(pathMatch.output.1)
                line = parsedLine
                if let colSub = pathMatch.output.3, let parsedCol = Int(colSub), parsedCol > 0 {
                    column = parsedCol
                }
            }
        }

        return (path: path, line: line, column: column)
    }

    private static func hasValidLeadingBoundary(in line: String, at index: String.Index) -> Bool {
        guard index > line.startIndex else { return true }
        let prev = line[line.index(before: index)]
        return !(prev.isLetter || prev.isNumber || prev == "_" || prev == ":" || prev == "/" || prev == "." || prev == "-")
    }

    private static func isPartOfURL(in line: String, matchStart: String.Index) -> Bool {
        let prefix = line[..<matchStart]
        if let lastSpace = prefix.lastIndex(where: \.isWhitespace) {
            let tokenPrefix = prefix[prefix.index(after: lastSpace)...]
            return tokenPrefix.contains("://")
        }
        return prefix.contains("://")
    }
}

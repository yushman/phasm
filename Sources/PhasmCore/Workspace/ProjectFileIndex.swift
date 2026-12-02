import Foundation

public struct ProjectFileEntry: Sendable, Equatable {
    public let url: URL
    public let relativePath: String
    public let fileName: String
    public let resolvedPath: String

    public init(
        url: URL,
        relativePath: String,
        fileName: String? = nil,
        resolvedPath: String? = nil
    ) {
        let standardized = url.standardizedFileURL
        self.url = standardized
        self.relativePath = relativePath
        self.fileName = fileName ?? standardized.lastPathComponent
        self.resolvedPath = resolvedPath ?? standardized.resolvingSymlinksInPath().path
    }
}

public enum ProjectFileIndex {
    private static let gitExecutablePath = "/usr/bin/git"

    public static func collectFiles(
        in rootURL: URL,
        ignoredNames: Set<String> = FileTreeScanner.defaultIgnoredNames,
        limit: Int = 10_000,
        excludeBinaries: Bool = true,
        respectGitIgnore: Bool = true
    ) -> [ProjectFileEntry] {
        guard limit > 0 else { return [] }
        let standardizedRoot = rootURL.standardizedFileURL

        if respectGitIgnore,
           let gitEntries = collectFilesWithGit(
               in: standardizedRoot,
               ignoredNames: ignoredNames,
               limit: limit,
               excludeBinaries: excludeBinaries
           )
        {
            return sortEntries(gitEntries)
        }

        let entries = collectFilesWithEnumerator(
            in: standardizedRoot,
            ignoredNames: ignoredNames,
            limit: limit,
            excludeBinaries: excludeBinaries
        )
        return sortEntries(entries)
    }

    private static func collectFilesWithGit(
        in standardizedRoot: URL,
        ignoredNames: Set<String>,
        limit: Int,
        excludeBinaries: Bool
    ) -> [ProjectFileEntry]? {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: gitExecutablePath) else {
            return nil
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: gitExecutablePath)
        process.arguments = ["ls-files", "--cached", "--others", "--exclude-standard", "-z"]
        process.currentDirectoryURL = standardizedRoot
        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            return nil
        }

        var entries: [ProjectFileEntry] = []
        var seen = Set<String>()
        for chunk in data.split(separator: 0, omittingEmptySubsequences: true) {
            guard let relativePath = String(data: Data(chunk), encoding: .utf8),
                  !relativePath.isEmpty,
                  seen.insert(relativePath).inserted
            else {
                continue
            }

            if !ignoredNames.isEmpty,
               relativePath.split(separator: "/").contains(where: { ignoredNames.contains(String($0)) })
            {
                continue
            }

            if excludeBinaries && BinaryFileExtensions.isBinaryExtension(forPath: relativePath) {
                continue
            }

            let itemURL = standardizedRoot.appendingPathComponent(relativePath).standardizedFileURL
            var isDirectory: ObjCBool = false
            let exists = fm.fileExists(atPath: itemURL.path, isDirectory: &isDirectory)
            if !exists || isDirectory.boolValue {
                continue
            }

            let name = itemURL.lastPathComponent
            let resolvedPath = itemURL.resolvingSymlinksInPath().path
            entries.append(
                ProjectFileEntry(
                    url: itemURL,
                    relativePath: relativePath,
                    fileName: name,
                    resolvedPath: resolvedPath
                )
            )
            if entries.count >= limit {
                break
            }
        }
        return entries
    }

    private static func collectFilesWithEnumerator(
        in standardizedRoot: URL,
        ignoredNames: Set<String>,
        limit: Int,
        excludeBinaries: Bool
    ) -> [ProjectFileEntry] {
        let standardizedPath = standardizedRoot.path
        let standardizedPrefix = standardizedPath.hasSuffix("/") ? standardizedPath : standardizedPath + "/"
        let resolvedRootPath = standardizedRoot.resolvingSymlinksInPath().path
        let resolvedPrefix = resolvedRootPath.hasSuffix("/") ? resolvedRootPath : resolvedRootPath + "/"

        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .nameKey]
        let keySet = Set(keys)
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: standardizedRoot,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return []
        }

        var entries: [ProjectFileEntry] = []
        for case let itemURL as URL in enumerator {
            let values = try? itemURL.resourceValues(forKeys: keySet)
            let name = values?.name ?? itemURL.lastPathComponent
            let isDirectory = values?.isDirectory ?? false
            let isSymbolicLink = values?.isSymbolicLink ?? false

            if ignoredNames.contains(name) {
                if isDirectory {
                    enumerator.skipDescendants()
                }
                continue
            }

            if isDirectory {
                continue
            }

            if isSymbolicLink {
                var targetIsDirectory: ObjCBool = false
                let targetExists = fm.fileExists(atPath: itemURL.path, isDirectory: &targetIsDirectory)
                if !targetExists || targetIsDirectory.boolValue {
                    continue
                }
            }

            if excludeBinaries && BinaryFileExtensions.isBinaryExtension(for: itemURL) {
                continue
            }

            let standardizedItem = itemURL.standardizedFileURL
            let itemPath = standardizedItem.path
            let relativePath: String
            if itemPath.hasPrefix(standardizedPrefix) {
                relativePath = String(itemPath.dropFirst(standardizedPrefix.count))
            } else if itemPath.hasPrefix(resolvedPrefix) {
                relativePath = String(itemPath.dropFirst(resolvedPrefix.count))
            } else {
                relativePath = name
            }

            let resolvedPath = standardizedItem.resolvingSymlinksInPath().path
            entries.append(
                ProjectFileEntry(
                    url: standardizedItem,
                    relativePath: relativePath,
                    fileName: name,
                    resolvedPath: resolvedPath
                )
            )
            if entries.count >= limit {
                break
            }
        }
        return entries
    }

    private static func sortEntries(_ entries: [ProjectFileEntry]) -> [ProjectFileEntry] {
        entries.sorted { lhs, rhs in
            let cmp = lhs.relativePath.localizedCaseInsensitiveCompare(rhs.relativePath)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return lhs.relativePath < rhs.relativePath
        }
    }
}

public enum FuzzyMatcher {
    private struct PreparedQuery {
        let raw: String
        let isASCII: Bool
        let asciiBytes: [UInt8]
        let asciiLowerBytes: [UInt8]
        let chars: [Character]
        let lowerChars: [Character]

        init?(_ query: String) {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            self.raw = trimmed
            let utf8 = Array(trimmed.utf8)
            let ascii = utf8.allSatisfy { $0 < 128 }
            self.isASCII = ascii
            if ascii {
                self.asciiBytes = utf8
                self.asciiLowerBytes = utf8.map(FuzzyMatcher.asciiLower)
                self.chars = []
                self.lowerChars = []
            } else {
                self.asciiBytes = []
                self.asciiLowerBytes = []
                let chars = Array(trimmed)
                self.chars = chars
                self.lowerChars = chars.map { Character($0.lowercased()) }
            }
        }
    }

    public static func score(query: String, candidate: String) -> Int? {
        guard let prepared = PreparedQuery(query) else { return 0 }
        return score(prepared: prepared, candidate: candidate)
    }

    public static func score(query: String, entry: ProjectFileEntry) -> Int? {
        guard let prepared = PreparedQuery(query) else { return 30 }
        return score(prepared: prepared, entry: entry)
    }

    public static func filterAndRank(
        query: String,
        entries: [ProjectFileEntry],
        limit: Int = 100
    ) -> [ProjectFileEntry] {
        guard limit > 0 else { return [] }
        guard let prepared = PreparedQuery(query) else {
            return Array(entries.prefix(limit))
        }

        var scored: [(entry: ProjectFileEntry, score: Int)] = []
        scored.reserveCapacity(min(entries.count, limit * 2))
        for entry in entries {
            if let s = score(prepared: prepared, entry: entry) {
                scored.append((entry, s))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            if lhs.entry.fileName.count != rhs.entry.fileName.count {
                return lhs.entry.fileName.count < rhs.entry.fileName.count
            }
            return lhs.entry.relativePath.localizedCaseInsensitiveCompare(rhs.entry.relativePath) == .orderedAscending
        }

        return scored.prefix(limit).map(\.entry)
    }

    private static func score(prepared: PreparedQuery, entry: ProjectFileEntry) -> Int? {
        let fileNameScore = score(prepared: prepared, candidate: entry.fileName).map { $0 + 30 }
        let pathScore = score(prepared: prepared, candidate: entry.relativePath)

        switch (fileNameScore, pathScore) {
        case (.some(let f), .some(let p)):
            return max(f, p)
        case (.some(let f), .none):
            return f
        case (.none, .some(let p)):
            return p
        case (.none, .none):
            return nil
        }
    }

    private static func score(prepared: PreparedQuery, candidate: String) -> Int? {
        if prepared.isASCII && candidate.utf8.allSatisfy({ $0 < 128 }) {
            return scoreASCII(prepared: prepared, candidate: candidate)
        }
        return scoreUnicode(prepared: prepared, candidate: candidate)
    }

    private static func scoreASCII(prepared: PreparedQuery, candidate: String) -> Int? {
        let qBytes = prepared.asciiBytes
        let qLower = prepared.asciiLowerBytes
        let qCount = qLower.count
        let cCount = candidate.utf8.count
        guard qCount <= cCount else { return nil }

        // Fast subsequence pre-check with zero heap allocations.
        var qIdx = 0
        for byte in candidate.utf8 {
            if asciiLower(byte) == qLower[qIdx] {
                qIdx += 1
                if qIdx == qCount { break }
            }
        }
        guard qIdx == qCount else { return nil }

        if qCount == cCount {
            var exactCase = true
            var allLowerEqual = true
            var i = 0
            for byte in candidate.utf8 {
                if byte != qBytes[i] { exactCase = false }
                if asciiLower(byte) != qLower[i] {
                    allLowerEqual = false
                    break
                }
                i += 1
            }
            if allLowerEqual {
                return 10_000 + (exactCase ? 100 : 0)
            }
        }

        let cBytes = Array(candidate.utf8)
        let boundaryBonuses = computeASCIIBoundaryBonuses(for: cBytes)
        let negInf = Int.min / 4

        var prevMatch = [Int](repeating: negInf, count: cCount)
        var prevBest = [Int](repeating: negInf, count: cCount)
        var currMatch = [Int](repeating: negInf, count: cCount)
        var currBest = [Int](repeating: negInf, count: cCount)

        for c in 0..<cCount {
            if asciiLower(cBytes[c]) == qLower[0] {
                var val = 10 + boundaryBonuses[c]
                if cBytes[c] == qBytes[0] { val += 4 }
                if c == 0 { val += 20 }
                val -= c
                prevMatch[c] = val
            }
            prevBest[c] = c == 0 ? prevMatch[0] : max(prevBest[c - 1], prevMatch[c])
        }

        for q in 1..<qCount {
            for c in 0..<q {
                currMatch[c] = negInf
                currBest[c] = negInf
            }
            let qChar = qBytes[q]
            let qLow = qLower[q]
            for c in q..<cCount {
                if asciiLower(cBytes[c]) == qLow {
                    let exactCase = cBytes[c] == qChar ? 4 : 0
                    let fromConsecutive = prevMatch[c - 1] > negInf
                        ? prevMatch[c - 1] + 22 + boundaryBonuses[c] + exactCase
                        : negInf
                    let fromGap = prevBest[c - 1] > negInf
                        ? prevBest[c - 1] + 5 + boundaryBonuses[c] + exactCase
                        : negInf
                    currMatch[c] = max(fromConsecutive, fromGap)
                } else {
                    currMatch[c] = negInf
                }
                currBest[c] = max(currBest[c - 1], currMatch[c])
            }
            swap(&prevMatch, &currMatch)
            swap(&prevBest, &currBest)
        }

        guard let bestEndScore = prevBest.last, bestEndScore > negInf else {
            return nil
        }

        var finalScore = bestEndScore - (cCount / 4)
        var startsWithQuery = true
        for i in 0..<qCount where asciiLower(cBytes[i]) != qLower[i] {
            startsWithQuery = false
            break
        }
        if startsWithQuery {
            finalScore += 45
        }
        return finalScore
    }

    private static func scoreUnicode(prepared: PreparedQuery, candidate: String) -> Int? {
        let queryChars = prepared.isASCII ? Array(prepared.raw) : prepared.chars
        let queryLower = prepared.isASCII ? queryChars.map { Character($0.lowercased()) } : prepared.lowerChars
        let candidateChars = Array(candidate)
        let qCount = queryChars.count
        let cCount = candidateChars.count
        guard qCount <= cCount else { return nil }

        let candidateLower = candidateChars.map { Character($0.lowercased()) }
        guard isSubsequence(queryLower, in: candidateLower) else { return nil }

        if candidate.caseInsensitiveCompare(prepared.raw) == .orderedSame {
            return 10_000 + (candidate == prepared.raw ? 100 : 0)
        }

        let boundaryBonuses = computeBoundaryBonuses(for: candidateChars)
        let negInf = Int.min / 4

        var prevMatch = [Int](repeating: negInf, count: cCount)
        var prevBest = [Int](repeating: negInf, count: cCount)
        var currMatch = [Int](repeating: negInf, count: cCount)
        var currBest = [Int](repeating: negInf, count: cCount)

        for c in 0..<cCount {
            if candidateLower[c] == queryLower[0] {
                var val = 10 + boundaryBonuses[c]
                if candidateChars[c] == queryChars[0] { val += 4 }
                if c == 0 { val += 20 }
                val -= c
                prevMatch[c] = val
            }
            prevBest[c] = c == 0 ? prevMatch[0] : max(prevBest[c - 1], prevMatch[c])
        }

        for q in 1..<qCount {
            for c in 0..<q {
                currMatch[c] = negInf
                currBest[c] = negInf
            }
            for c in q..<cCount {
                if candidateLower[c] == queryLower[q] {
                    let exactCase = candidateChars[c] == queryChars[q] ? 4 : 0
                    let fromConsecutive = prevMatch[c - 1] > negInf
                        ? prevMatch[c - 1] + 22 + boundaryBonuses[c] + exactCase
                        : negInf
                    let fromGap = prevBest[c - 1] > negInf
                        ? prevBest[c - 1] + 5 + boundaryBonuses[c] + exactCase
                        : negInf
                    currMatch[c] = max(fromConsecutive, fromGap)
                } else {
                    currMatch[c] = negInf
                }
                currBest[c] = max(currBest[c - 1], currMatch[c])
            }
            swap(&prevMatch, &currMatch)
            swap(&prevBest, &currBest)
        }

        guard let bestEndScore = prevBest.last, bestEndScore > negInf else {
            return nil
        }

        var finalScore = bestEndScore - (cCount / 4)
        if candidateLower.starts(with: queryLower) {
            finalScore += 45
        }
        return finalScore
    }

    @inline(__always)
    private static func asciiLower(_ byte: UInt8) -> UInt8 {
        (byte >= 65 && byte <= 90) ? (byte + 32) : byte
    }

    private static func computeASCIIBoundaryBonuses(for bytes: [UInt8]) -> [Int] {
        var bonuses = [Int](repeating: 0, count: bytes.count)
        for i in bytes.indices {
            if i == 0 {
                bonuses[i] = 28
                continue
            }
            let prev = bytes[i - 1]
            let curr = bytes[i]
            if prev == 47 { // '/'
                bonuses[i] = 28
            } else if prev == 95 || prev == 45 || prev == 46 || prev == 32 { // '_', '-', '.', ' '
                bonuses[i] = 22
            } else if (prev >= 97 && prev <= 122) && (curr >= 65 && curr <= 90) { // lower -> upper
                bonuses[i] = 20
            } else if !(prev >= 48 && prev <= 57) && (curr >= 48 && curr <= 57) { // non-digit -> digit
                bonuses[i] = 14
            }
        }
        return bonuses
    }

    private static func isSubsequence(_ needle: [Character], in haystack: [Character]) -> Bool {
        var nIndex = 0
        for ch in haystack {
            if ch == needle[nIndex] {
                nIndex += 1
                if nIndex == needle.count {
                    return true
                }
            }
        }
        return false
    }

    private static func computeBoundaryBonuses(for chars: [Character]) -> [Int] {
        var bonuses = [Int](repeating: 0, count: chars.count)
        for i in chars.indices {
            if i == 0 {
                bonuses[i] = 28
                continue
            }
            let prev = chars[i - 1]
            let curr = chars[i]
            if prev == "/" {
                bonuses[i] = 28
            } else if prev == "_" || prev == "-" || prev == "." || prev == " " {
                bonuses[i] = 22
            } else if prev.isLowercase && curr.isUppercase {
                bonuses[i] = 20
            } else if !prev.isNumber && curr.isNumber {
                bonuses[i] = 14
            }
        }
        return bonuses
    }
}

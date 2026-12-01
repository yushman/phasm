import Foundation

public enum GitFileChangeKind: String, Sendable, Equatable {
    case modified
    case added
    case deleted
    case renamed
    case copied
    case typeChanged
    case unmerged
    case untracked

    init?(porcelainCode: Character) {
        switch porcelainCode {
        case "M": self = .modified
        case "A": self = .added
        case "D": self = .deleted
        case "R": self = .renamed
        case "C": self = .copied
        case "T": self = .typeChanged
        case "U": self = .unmerged
        case "?": self = .untracked
        default: return nil
        }
    }
}

public struct GitStatusEntry: Sendable, Equatable {
    public let path: String
    public let originalPath: String?
    public let stagedStatus: GitFileChangeKind?
    public let unstagedStatus: GitFileChangeKind?

    public init(
        path: String,
        originalPath: String? = nil,
        stagedStatus: GitFileChangeKind? = nil,
        unstagedStatus: GitFileChangeKind? = nil
    ) {
        self.path = path
        self.originalPath = originalPath
        self.stagedStatus = stagedStatus
        self.unstagedStatus = unstagedStatus
    }

    public var isStaged: Bool { stagedStatus != nil }
    public var isUnstaged: Bool { unstagedStatus != nil && unstagedStatus != .untracked }
    public var isUntracked: Bool { unstagedStatus == .untracked }
    public var isConflicted: Bool { stagedStatus == .unmerged || unstagedStatus == .unmerged }
}

public struct GitBranchStatus: Sendable, Equatable {
    public let head: String?
    public let oid: String?
    public let upstream: String?
    public let ahead: Int
    public let behind: Int

    public init(
        head: String? = nil,
        oid: String? = nil,
        upstream: String? = nil,
        ahead: Int = 0,
        behind: Int = 0
    ) {
        self.head = head
        self.oid = oid
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
    }

    public var isDetached: Bool {
        head == "(detached)"
    }
}

public struct GitRepositoryStatus: Sendable, Equatable {
    public let branch: GitBranchStatus
    public let entries: [GitStatusEntry]

    public init(branch: GitBranchStatus, entries: [GitStatusEntry]) {
        self.branch = branch
        self.entries = entries
    }

    public var stagedEntries: [GitStatusEntry] { entries.filter(\.isStaged) }
    public var unstagedEntries: [GitStatusEntry] { entries.filter(\.isUnstaged) }
    public var untrackedEntries: [GitStatusEntry] { entries.filter(\.isUntracked) }
    public var totalChangesCount: Int { entries.count }

    public func diffSectionEntries(staged: Bool) -> [GitStatusEntry] {
        staged ? stagedEntries : entries.filter { $0.isUnstaged || $0.isUntracked }
    }

    public func diffFileNeighbors(
        for fileURL: URL,
        rootURL: URL,
        staged: Bool
    ) -> (previous: GitStatusEntry?, next: GitStatusEntry?) {
        guard let relPath = Self.relativePath(for: fileURL, rootURL: rootURL) else {
            return (nil, nil)
        }
        return diffFileNeighbors(forRelativePath: relPath, staged: staged)
    }

    public func diffFileNeighbors(
        forRelativePath relativePath: String,
        staged: Bool
    ) -> (previous: GitStatusEntry?, next: GitStatusEntry?) {
        let section = diffSectionEntries(staged: staged)
        guard let currentIndex = section.firstIndex(where: { $0.path == relativePath }) else {
            return (nil, nil)
        }
        let previous = currentIndex > 0 ? section[currentIndex - 1] : nil
        let next = currentIndex + 1 < section.count ? section[currentIndex + 1] : nil
        return (previous, next)
    }

    public func adjacentDiffEntry(
        for fileURL: URL,
        rootURL: URL,
        staged: Bool,
        delta: Int
    ) -> GitStatusEntry? {
        guard let relPath = Self.relativePath(for: fileURL, rootURL: rootURL) else {
            return nil
        }
        return adjacentDiffEntry(forRelativePath: relPath, staged: staged, delta: delta)
    }

    public func adjacentDiffEntry(
        forRelativePath relativePath: String,
        staged: Bool,
        delta: Int
    ) -> GitStatusEntry? {
        guard delta != 0 else { return nil }
        let section = diffSectionEntries(staged: staged)
        guard let currentIndex = section.firstIndex(where: { $0.path == relativePath }) else {
            return nil
        }
        let targetIndex = currentIndex + delta
        guard section.indices.contains(targetIndex) else { return nil }
        return section[targetIndex]
    }

    public static func relativePath(for fileURL: URL, rootURL: URL) -> String? {
        let rootPath = rootURL.standardizedFileURL.resolvingSymlinksInPath().path
        let filePath = fileURL.standardizedFileURL.resolvingSymlinksInPath().path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard filePath.hasPrefix(prefix) else { return nil }
        return String(filePath.dropFirst(prefix.count))
    }
}

public enum GitStatusParser {
    public static func parse(_ output: String) -> GitRepositoryStatus {
        var head: String?
        var oid: String?
        var upstream: String?
        var ahead = 0
        var behind = 0
        var entries: [GitStatusEntry] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("# ") {
                parseHeader(
                    line,
                    head: &head,
                    oid: &oid,
                    upstream: &upstream,
                    ahead: &ahead,
                    behind: &behind
                )
                continue
            }

            if let entry = parseEntry(line) {
                entries.append(entry)
            }
        }

        return GitRepositoryStatus(
            branch: GitBranchStatus(
                head: head,
                oid: oid,
                upstream: upstream,
                ahead: ahead,
                behind: behind
            ),
            entries: entries
        )
    }

    private static func parseHeader(
        _ line: String,
        head: inout String?,
        oid: inout String?,
        upstream: inout String?,
        ahead: inout Int,
        behind: inout Int
    ) {
        let content = line.dropFirst(2)
        if content.hasPrefix("branch.oid ") {
            oid = String(content.dropFirst("branch.oid ".count))
        } else if content.hasPrefix("branch.head ") {
            head = String(content.dropFirst("branch.head ".count))
        } else if content.hasPrefix("branch.upstream ") {
            upstream = String(content.dropFirst("branch.upstream ".count))
        } else if content.hasPrefix("branch.ab ") {
            let counts = content.dropFirst("branch.ab ".count).split(separator: " ")
            for token in counts {
                if token.hasPrefix("+"), let value = Int(token.dropFirst()) {
                    ahead = value
                } else if token.hasPrefix("-"), let value = Int(token.dropFirst()) {
                    behind = value
                }
            }
        }
    }

    private static func parseEntry(_ line: String) -> GitStatusEntry? {
        if line.hasPrefix("? ") {
            let path = unquoteGitPath(String(line.dropFirst(2)))
            return GitStatusEntry(path: path, unstagedStatus: .untracked)
        }

        if line.hasPrefix("1 ") {
            let parts = line.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
            guard parts.count == 9 else { return nil }
            let (staged, unstaged) = parseXY(parts[1])
            return GitStatusEntry(
                path: unquoteGitPath(String(parts[8])),
                stagedStatus: staged,
                unstagedStatus: unstaged
            )
        }

        if line.hasPrefix("2 ") {
            let parts = line.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: false)
            guard parts.count == 10 else { return nil }
            let (staged, unstaged) = parseXY(parts[1])
            let paths = parts[9].split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            let path = unquoteGitPath(String(paths[0]))
            let origPath = paths.count > 1 ? unquoteGitPath(String(paths[1])) : nil
            return GitStatusEntry(
                path: path,
                originalPath: origPath,
                stagedStatus: staged,
                unstagedStatus: unstaged
            )
        }

        if line.hasPrefix("u ") {
            let parts = line.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
            guard parts.count == 11 else { return nil }
            return GitStatusEntry(
                path: unquoteGitPath(String(parts[10])),
                stagedStatus: .unmerged,
                unstagedStatus: .unmerged
            )
        }

        return nil
    }

    static func unquoteGitPath(_ raw: String) -> String {
        let utf8 = Array(raw.utf8)
        guard utf8.count >= 2,
              utf8.first == UInt8(ascii: "\""),
              utf8.last == UInt8(ascii: "\"")
        else {
            return raw
        }

        let end = utf8.count - 1
        var bytes: [UInt8] = []
        bytes.reserveCapacity(utf8.count - 2)
        var i = 1

        while i < end {
            if utf8[i] == UInt8(ascii: "\\"), i + 1 < end {
                let next = utf8[i + 1]
                switch next {
                case UInt8(ascii: "\\"):
                    bytes.append(UInt8(ascii: "\\"))
                    i += 2
                case UInt8(ascii: "\""):
                    bytes.append(UInt8(ascii: "\""))
                    i += 2
                case UInt8(ascii: "a"):
                    bytes.append(0x07)
                    i += 2
                case UInt8(ascii: "b"):
                    bytes.append(0x08)
                    i += 2
                case UInt8(ascii: "f"):
                    bytes.append(0x0C)
                    i += 2
                case UInt8(ascii: "n"):
                    bytes.append(0x0A)
                    i += 2
                case UInt8(ascii: "r"):
                    bytes.append(0x0D)
                    i += 2
                case UInt8(ascii: "t"):
                    bytes.append(0x09)
                    i += 2
                case UInt8(ascii: "v"):
                    bytes.append(0x0B)
                    i += 2
                case UInt8(ascii: "0")...UInt8(ascii: "3") where i + 3 < end:
                    let b1 = utf8[i + 2]
                    let b2 = utf8[i + 3]
                    if (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(b1),
                       (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(b2)
                    {
                        let d0 = next - UInt8(ascii: "0")
                        let d1 = b1 - UInt8(ascii: "0")
                        let d2 = b2 - UInt8(ascii: "0")
                        bytes.append((d0 << 6) | (d1 << 3) | d2)
                        i += 4
                    } else {
                        bytes.append(next)
                        i += 2
                    }
                default:
                    bytes.append(next)
                    i += 2
                }
            } else {
                bytes.append(utf8[i])
                i += 1
            }
        }

        return String(bytes: bytes, encoding: .utf8) ?? raw
    }

    private static func parseXY(_ xy: Substring) -> (GitFileChangeKind?, GitFileChangeKind?) {
        guard xy.count == 2 else { return (nil, nil) }
        let x = xy[xy.startIndex]
        let y = xy[xy.index(after: xy.startIndex)]
        return (
            GitFileChangeKind(porcelainCode: x),
            GitFileChangeKind(porcelainCode: y)
        )
    }
}

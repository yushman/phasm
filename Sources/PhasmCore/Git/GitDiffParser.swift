import Foundation

public enum GitDiffLineKind: String, Sendable, Equatable {
    case context
    case added
    case deleted
}

public struct GitDiffLine: Sendable, Equatable {
    public let kind: GitDiffLineKind
    public let content: String
    public let oldLineNumber: Int?
    public let newLineNumber: Int?
    public let hasNoNewlineMarker: Bool

    public init(
        kind: GitDiffLineKind,
        content: String,
        oldLineNumber: Int? = nil,
        newLineNumber: Int? = nil,
        hasNoNewlineMarker: Bool = false
    ) {
        self.kind = kind
        self.content = content
        self.oldLineNumber = oldLineNumber
        self.newLineNumber = newLineNumber
        self.hasNoNewlineMarker = hasNoNewlineMarker
    }

    var patchLine: String {
        let prefix: String
        switch kind {
        case .context: prefix = " "
        case .added: prefix = "+"
        case .deleted: prefix = "-"
        }
        if hasNoNewlineMarker {
            return "\(prefix)\(content)\n\\ No newline at end of file"
        }
        return "\(prefix)\(content)"
    }
}

public struct GitSideBySideRow: Sendable, Equatable {
    public let left: GitDiffLine?
    public let right: GitDiffLine?

    public init(left: GitDiffLine?, right: GitDiffLine?) {
        self.left = left
        self.right = right
    }
}

public struct GitDiffHunk: Sendable, Equatable {
    public let header: String
    public let oldStart: Int
    public let oldCount: Int
    public let newStart: Int
    public let newCount: Int
    public let lines: [GitDiffLine]

    public init(
        header: String,
        oldStart: Int,
        oldCount: Int,
        newStart: Int,
        newCount: Int,
        lines: [GitDiffLine]
    ) {
        self.header = header
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.lines = lines
    }

    public func sideBySideRows() -> [GitSideBySideRow] {
        var rows: [GitSideBySideRow] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            switch line.kind {
            case .context:
                rows.append(GitSideBySideRow(left: line, right: line))
                index += 1
            case .deleted:
                var deletedBlock: [GitDiffLine] = []
                while index < lines.count, lines[index].kind == .deleted {
                    deletedBlock.append(lines[index])
                    index += 1
                }
                var addedBlock: [GitDiffLine] = []
                while index < lines.count, lines[index].kind == .added {
                    addedBlock.append(lines[index])
                    index += 1
                }
                let pairCount = max(deletedBlock.count, addedBlock.count)
                for offset in 0..<pairCount {
                    let left = offset < deletedBlock.count ? deletedBlock[offset] : nil
                    let right = offset < addedBlock.count ? addedBlock[offset] : nil
                    rows.append(GitSideBySideRow(left: left, right: right))
                }
            case .added:
                rows.append(GitSideBySideRow(left: nil, right: line))
                index += 1
            }
        }

        return rows
    }

    public func syntaxStreams() -> GitDiffHunkStreams {
        var oldLines: [String] = []
        var newLines: [String] = []
        oldLines.reserveCapacity(lines.count)
        newLines.reserveCapacity(lines.count)

        for line in lines {
            switch line.kind {
            case .context:
                oldLines.append(line.content)
                newLines.append(line.content)
            case .deleted:
                oldLines.append(line.content)
            case .added:
                newLines.append(line.content)
            }
        }

        return GitDiffHunkStreams(oldLines: oldLines, newLines: newLines)
    }

    public func mapUnifiedStreamValues<T>(old: [T], new: [T], fallback: T) -> [T] {
        var result: [T] = []
        result.reserveCapacity(lines.count)
        var oldIndex = 0
        var newIndex = 0

        for line in lines {
            switch line.kind {
            case .context:
                let value = newIndex < new.count ? new[newIndex] : fallback
                oldIndex += 1
                newIndex += 1
                result.append(value)
            case .deleted:
                let value = oldIndex < old.count ? old[oldIndex] : fallback
                oldIndex += 1
                result.append(value)
            case .added:
                let value = newIndex < new.count ? new[newIndex] : fallback
                newIndex += 1
                result.append(value)
            }
        }

        return result
    }

    public static func mapSideColumnStreamValues<T>(
        rows: [GitSideBySideRow],
        isLeft: Bool,
        stream: [T],
        fallback: T
    ) -> [T?] {
        var result: [T?] = []
        result.reserveCapacity(rows.count)
        var index = 0

        for row in rows {
            let line = isLeft ? row.left : row.right
            if line != nil {
                result.append(index < stream.count ? stream[index] : fallback)
                index += 1
            } else {
                result.append(nil)
            }
        }

        return result
    }
}

public struct GitDiffHunkStreams: Sendable, Equatable {
    public let oldLines: [String]
    public let newLines: [String]

    public init(oldLines: [String], newLines: [String]) {
        self.oldLines = oldLines
        self.newLines = newLines
    }
}

public struct GitFileDiff: Sendable, Equatable {
    public let oldPath: String
    public let newPath: String
    public let headerLines: [String]
    public let hunks: [GitDiffHunk]

    public init(
        oldPath: String,
        newPath: String,
        headerLines: [String],
        hunks: [GitDiffHunk]
    ) {
        self.oldPath = oldPath
        self.newPath = newPath
        self.headerLines = headerLines
        self.hunks = hunks
    }

    public var isBinary: Bool {
        headerLines.contains { line in
            (line.hasPrefix("Binary files ") && line.hasSuffix(" differ"))
                || line == "GIT binary patch"
        }
    }

    public var firstLineContent: String? {
        for hunk in hunks {
            if let newFirst = hunk.lines.first(where: { $0.newLineNumber == 1 }) {
                return newFirst.content
            }
        }
        for hunk in hunks {
            if let oldFirst = hunk.lines.first(where: { $0.oldLineNumber == 1 }) {
                return oldFirst.content
            }
        }
        return nil
    }

    public func buildPatch(for hunkIndex: Int) -> String? {
        guard hunks.indices.contains(hunkIndex), !headerLines.isEmpty else {
            return nil
        }

        let hunk = hunks[hunkIndex]
        var output = headerLines
        output.append(hunk.header)
        output.append(contentsOf: hunk.lines.map(\.patchLine))
        return output.joined(separator: "\n") + "\n"
    }
}

public enum GitDiffParser {
    public static func parse(_ output: String) -> [GitFileDiff] {
        let rawLines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var diffs: [GitFileDiff] = []
        var index = 0

        while index < rawLines.count {
            let line = rawLines[index]
            if line.hasPrefix("diff --git ") {
                let (fileDiff, nextIndex) = parseFileDiff(lines: rawLines, startIndex: index)
                if let fileDiff {
                    diffs.append(fileDiff)
                }
                index = nextIndex
            } else {
                index += 1
            }
        }

        return diffs
    }

    public static func parseSingle(_ output: String) -> GitFileDiff? {
        parse(output).first
    }

    private static func parseFileDiff(lines: [String], startIndex: Int) -> (GitFileDiff?, Int) {
        var headerLines: [String] = [lines[startIndex]]
        var oldPath = ""
        var newPath = ""
        var index = startIndex + 1

        while index < lines.count {
            let line = lines[index]
            if line.hasPrefix("diff --git ") || line.hasPrefix("@@ ") {
                break
            }
            if line.hasPrefix("--- ") {
                oldPath = stripPrefixPath(String(line.dropFirst(4)), prefix: "a/")
            } else if line.hasPrefix("+++ ") {
                newPath = stripPrefixPath(String(line.dropFirst(4)), prefix: "b/")
            }
            if !line.isEmpty || index + 1 < lines.count {
                headerLines.append(line)
            }
            index += 1
        }

        var hunks: [GitDiffHunk] = []
        while index < lines.count {
            let line = lines[index]
            if line.hasPrefix("diff --git ") {
                break
            }
            if line.hasPrefix("@@ "), let (hunk, nextIndex) = parseHunk(lines: lines, startIndex: index) {
                hunks.append(hunk)
                index = nextIndex
            } else {
                index += 1
            }
        }

        let fileDiff = GitFileDiff(
            oldPath: oldPath,
            newPath: newPath,
            headerLines: headerLines,
            hunks: hunks
        )
        return (fileDiff, index)
    }

    private static func parseHunk(lines: [String], startIndex: Int) -> (GitDiffHunk, Int)? {
        let header = lines[startIndex]
        guard let range = parseHunkRange(header) else {
            return nil
        }

        var oldLine = range.oldStart
        var newLine = range.newStart
        var hunkLines: [GitDiffLine] = []
        var index = startIndex + 1

        while index < lines.count {
            let line = lines[index]
            if line.hasPrefix("diff --git ") || line.hasPrefix("@@ ") {
                break
            }
            if line == "\\ No newline at end of file" {
                if let last = hunkLines.popLast() {
                    hunkLines.append(
                        GitDiffLine(
                            kind: last.kind,
                            content: last.content,
                            oldLineNumber: last.oldLineNumber,
                            newLineNumber: last.newLineNumber,
                            hasNoNewlineMarker: true
                        )
                    )
                }
                index += 1
                continue
            }

            guard let first = line.first else {
                index += 1
                continue
            }

            let content = String(line.dropFirst())
            switch first {
            case " ":
                hunkLines.append(
                    GitDiffLine(
                        kind: .context,
                        content: content,
                        oldLineNumber: oldLine,
                        newLineNumber: newLine
                    )
                )
                oldLine += 1
                newLine += 1
            case "+":
                hunkLines.append(
                    GitDiffLine(
                        kind: .added,
                        content: content,
                        oldLineNumber: nil,
                        newLineNumber: newLine
                    )
                )
                newLine += 1
            case "-":
                hunkLines.append(
                    GitDiffLine(
                        kind: .deleted,
                        content: content,
                        oldLineNumber: oldLine,
                        newLineNumber: nil
                    )
                )
                oldLine += 1
            default:
                return (
                    GitDiffHunk(
                        header: header,
                        oldStart: range.oldStart,
                        oldCount: range.oldCount,
                        newStart: range.newStart,
                        newCount: range.newCount,
                        lines: hunkLines
                    ),
                    index
                )
            }
            index += 1
        }

        let hunk = GitDiffHunk(
            header: header,
            oldStart: range.oldStart,
            oldCount: range.oldCount,
            newStart: range.newStart,
            newCount: range.newCount,
            lines: hunkLines
        )
        return (hunk, index)
    }

    private static func parseHunkRange(
        _ header: String
    ) -> (oldStart: Int, oldCount: Int, newStart: Int, newCount: Int)? {
        let regex = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/
        guard let match = header.firstMatch(of: regex),
              let oldStart = Int(match.output.1),
              let newStart = Int(match.output.3)
        else {
            return nil
        }

        let oldCount = match.output.2.flatMap { Int($0) } ?? 1
        let newCount = match.output.4.flatMap { Int($0) } ?? 1
        return (oldStart, oldCount, newStart, newCount)
    }

    private static func stripPrefixPath(_ raw: String, prefix: String) -> String {
        let unquoted = GitStatusParser.unquoteGitPath(raw)
        if unquoted == "/dev/null" {
            return unquoted
        }
        if unquoted.hasPrefix(prefix) {
            return String(unquoted.dropFirst(prefix.count))
        }
        return unquoted
    }
}

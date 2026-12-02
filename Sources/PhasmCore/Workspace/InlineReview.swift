import Foundation

public enum InlineReviewSide: String, Sendable, Equatable {
    case new
    case old
}

public struct InlineReviewComment: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var fileURL: URL
    public var relativePath: String
    public var startLine: Int
    public var endLine: Int
    public var side: InlineReviewSide
    public var hunkHeader: String?
    public var codeSnippet: String?
    public var body: String
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        fileURL: URL,
        relativePath: String,
        startLine: Int,
        endLine: Int,
        side: InlineReviewSide = .new,
        hunkHeader: String? = nil,
        codeSnippet: String? = nil,
        body: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.fileURL = fileURL.standardizedFileURL
        self.relativePath = relativePath
        self.startLine = max(1, startLine)
        self.endLine = max(max(1, startLine), endLine)
        self.side = side
        self.hunkHeader = hunkHeader
        self.codeSnippet = codeSnippet
        self.body = body
        self.createdAt = createdAt
    }

    public var lineRangeLabel: String {
        let base = startLine == endLine ? "L\(startLine)" : "L\(startLine)-L\(endLine)"
        return side == .old ? "\(base) (old)" : base
    }
}

public enum InlineReviewFormatter {
    public static func lineRange(for utf16Range: NSRange, in text: String) -> ClosedRange<Int> {
        let utf16 = text.utf16
        let totalCount = utf16.count
        guard totalCount > 0, utf16Range.location != NSNotFound else { return 1...1 }

        let startOffset = min(max(0, utf16Range.location), totalCount)
        let safeLength = min(max(0, utf16Range.length), totalCount - startOffset)
        let rawEndOffset = startOffset + safeLength

        let newlineUnit: UInt16 = 0x000A // '\n'
        var startLine = 1
        var currentLine = 1
        var index = utf16.startIndex
        var offset = 0

        // Advance to startOffset
        while offset < startOffset {
            if utf16[index] == newlineUnit {
                currentLine += 1
            }
            index = utf16.index(after: index)
            offset += 1
        }
        startLine = currentLine

        guard rawEndOffset > startOffset else {
            return startLine...startLine
        }

        // Exclude a single trailing newline at the end of a non-empty selection
        var effectiveEndOffset = rawEndOffset
        let lastSelectedIndex = utf16.index(utf16.startIndex, offsetBy: rawEndOffset - 1)
        if utf16[lastSelectedIndex] == newlineUnit {
            effectiveEndOffset -= 1
        }

        while offset < effectiveEndOffset {
            if utf16[index] == newlineUnit {
                currentLine += 1
            }
            index = utf16.index(after: index)
            offset += 1
        }

        return startLine...max(startLine, currentLine)
    }

    public static func formatEditorReference(
        fileURL: URL,
        workspaceRoot: URL?,
        lineRange: ClosedRange<Int>
    ) -> String {
        let path = FileTreeOperations.formatCopyPath(fileURL, style: .relativePath, rootURL: workspaceRoot)
        let lower = max(1, lineRange.lowerBound)
        let upper = max(lower, lineRange.upperBound)
        if lower == upper {
            return "@\(path):L\(lower) "
        }
        return "@\(path):L\(lower)-L\(upper) "
    }

    public static func formatEditorReference(
        fileURL: URL,
        workspaceRoot: URL?,
        utf16Range: NSRange,
        in text: String
    ) -> String {
        let range = lineRange(for: utf16Range, in: text)
        return formatEditorReference(fileURL: fileURL, workspaceRoot: workspaceRoot, lineRange: range)
    }

    public static func formatFileReference(
        fileURL: URL,
        workspaceRoot: URL?
    ) -> String {
        let path = FileTreeOperations.formatCopyPath(fileURL, style: .relativePath, rootURL: workspaceRoot)
        return "@\(path) "
    }

    public static func formatFileReferences(
        fileURLs: [URL],
        workspaceRoot: URL?
    ) -> String? {
        guard !fileURLs.isEmpty else { return nil }
        let parts = fileURLs.map { url in
            let path = FileTreeOperations.formatCopyPath(url, style: .relativePath, rootURL: workspaceRoot)
            return "@\(path)"
        }
        return parts.joined(separator: " ") + " "
    }

    public static func formatReviewPrompt(comments: [InlineReviewComment]) -> String? {
        let validComments = comments.filter {
            !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !validComments.isEmpty else { return nil }

        var blocks: [String] = []
        blocks.reserveCapacity(validComments.count)

        for (index, comment) in validComments.enumerated() {
            var lines: [String] = ["\(index + 1). `\(comment.relativePath):\(comment.lineRangeLabel)`"]
            if let snippet = comment.codeSnippet?.trimmingCharacters(in: .newlines),
               !snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("```")
                lines.append(snippet)
                lines.append("```")
            }
            lines.append(comment.body.trimmingCharacters(in: .whitespacesAndNewlines))
            blocks.append(lines.joined(separator: "\n"))
        }

        return "Please address the following review comments:\n\n" + blocks.joined(separator: "\n\n")
    }

    public static func formatCommitReference(shortHash: String, subject: String) -> String {
        let cleanHash = shortHash.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSubject = sanitizeCommitSubject(subject)
        if cleanSubject.isEmpty {
            return "commit \(cleanHash) "
        }
        return "commit \(cleanHash) (\"\(cleanSubject)\") "
    }

    public static func formatCommitFileReference(
        fileURL: URL,
        workspaceRoot: URL?,
        lineRange: ClosedRange<Int>? = nil,
        shortHash: String,
        subject: String
    ) -> String {
        let path = FileTreeOperations.formatCopyPath(fileURL, style: .relativePath, rootURL: workspaceRoot)
        let cleanHash = shortHash.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSubject = sanitizeCommitSubject(subject)
        let location: String
        if let lineRange {
            let lower = max(1, lineRange.lowerBound)
            let upper = max(lower, lineRange.upperBound)
            location = lower == upper ? "@\(path):L\(lower)" : "@\(path):L\(lower)-L\(upper)"
        } else {
            location = "@\(path)"
        }
        if cleanSubject.isEmpty {
            return "\(location) (commit \(cleanHash)) "
        }
        return "\(location) (commit \(cleanHash) \"\(cleanSubject)\") "
    }

    private static func sanitizeCommitSubject(_ subject: String) -> String {
        subject
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

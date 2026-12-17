import Foundation

public struct DiffCommentTarget: Equatable, Sendable {
    public let startLine: Int
    public let endLine: Int
    public let side: InlineReviewSide
    public let snippet: String?

    public init(
        startLine: Int,
        endLine: Int,
        side: InlineReviewSide,
        snippet: String?
    ) {
        self.startLine = startLine
        self.endLine = endLine
        self.side = side
        self.snippet = snippet
    }

    public var rangeLabel: String {
        let base = startLine == endLine ? "L\(startLine)" : "L\(startLine)-L\(endLine)"
        return side == .old ? "\(base) (old)" : base
    }
}

public struct DiffActiveComposerDraft: Equatable, Sendable {
    public let hunkHeader: String
    public let target: DiffCommentTarget
    public let text: String
    public let selectedRange: NSRange
    public let wasFocused: Bool

    public init(
        hunkHeader: String,
        target: DiffCommentTarget,
        text: String,
        selectedRange: NSRange,
        wasFocused: Bool
    ) {
        self.hunkHeader = hunkHeader
        self.target = target
        self.text = text
        self.selectedRange = selectedRange
        self.wasFocused = wasFocused
    }
}

public struct DiffActiveEditDraft: Equatable, Sendable {
    public let commentID: UUID
    public let text: String
    public let selectedRange: NSRange
    public let wasFocused: Bool

    public init(
        commentID: UUID,
        text: String,
        selectedRange: NSRange,
        wasFocused: Bool
    ) {
        self.commentID = commentID
        self.text = text
        self.selectedRange = selectedRange
        self.wasFocused = wasFocused
    }
}

public enum DiffInlineReviewTargeting {
    public static func targetFromUnifiedSelection(
        selectedRange: NSRange,
        text: String,
        lines: [GitDiffLine]
    ) -> DiffCommentTarget? {
        guard selectedRange.location != NSNotFound, selectedRange.length > 0 else { return nil }
        let lineRange = InlineReviewFormatter.lineRange(for: selectedRange, in: text)
        let startIndex = max(0, lineRange.lowerBound - 1)
        let endIndex = min(lines.count - 1, lineRange.upperBound - 1)
        guard startIndex <= endIndex, !lines.isEmpty else { return nil }

        let selectedLines = Array(lines[startIndex...endIndex])
        let newNumbers = selectedLines.compactMap(\.newLineNumber)
        let oldNumbers = selectedLines.compactMap(\.oldLineNumber)
        let snippet = GitDiffHelpers.formatSnippet(from: selectedLines)

        if let minNew = newNumbers.min(), let maxNew = newNumbers.max() {
            return DiffCommentTarget(startLine: minNew, endLine: maxNew, side: .new, snippet: snippet)
        }
        if let minOld = oldNumbers.min(), let maxOld = oldNumbers.max() {
            return DiffCommentTarget(startLine: minOld, endLine: maxOld, side: .old, snippet: snippet)
        }
        return nil
    }

    public static func targetFromSideSelection(
        selectedRange: NSRange,
        text: String,
        sideBySideRows: [GitSideBySideRow],
        isLeft: Bool
    ) -> DiffCommentTarget? {
        guard selectedRange.location != NSNotFound, selectedRange.length > 0 else { return nil }
        let lineRange = InlineReviewFormatter.lineRange(for: selectedRange, in: text)
        let startIndex = max(0, lineRange.lowerBound - 1)
        let endIndex = min(sideBySideRows.count - 1, lineRange.upperBound - 1)
        guard startIndex <= endIndex, !sideBySideRows.isEmpty else { return nil }

        let selectedLines = sideBySideRows[startIndex...endIndex].compactMap { isLeft ? $0.left : $0.right }
        guard !selectedLines.isEmpty else { return nil }

        let snippet = GitDiffHelpers.formatSnippet(from: selectedLines)
        if isLeft {
            let oldNumbers = selectedLines.compactMap(\.oldLineNumber)
            if let minOld = oldNumbers.min(), let maxOld = oldNumbers.max() {
                return DiffCommentTarget(startLine: minOld, endLine: maxOld, side: .old, snippet: snippet)
            }
        } else {
            let newNumbers = selectedLines.compactMap(\.newLineNumber)
            if let minNew = newNumbers.min(), let maxNew = newNumbers.max() {
                return DiffCommentTarget(startLine: minNew, endLine: maxNew, side: .new, snippet: snippet)
            }
        }
        return nil
    }

    public static func fallbackHunkTarget(for hunk: GitDiffHunk) -> DiffCommentTarget {
        let changedLines = hunk.lines.filter { $0.kind != .context }
        let snippetLines = changedLines.isEmpty ? hunk.lines : changedLines
        let snippet = GitDiffHelpers.formatSnippet(from: Array(snippetLines.prefix(8)))

        if hunk.newCount > 0 {
            let start = max(1, hunk.newStart)
            let end = max(start, hunk.newStart + hunk.newCount - 1)
            return DiffCommentTarget(startLine: start, endLine: end, side: .new, snippet: snippet)
        }
        let start = max(1, hunk.oldStart)
        let end = max(start, hunk.oldStart + max(1, hunk.oldCount) - 1)
        return DiffCommentTarget(startLine: start, endLine: end, side: .old, snippet: snippet)
    }

    public static func formattedReference(
        target: DiffCommentTarget,
        fileURL: URL,
        workspaceRoot: URL?
    ) -> String {
        InlineReviewFormatter.formatEditorReference(
            fileURL: fileURL,
            workspaceRoot: workspaceRoot,
            lineRange: target.startLine...target.endLine
        )
    }
}

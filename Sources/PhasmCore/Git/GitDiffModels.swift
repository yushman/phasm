import Foundation

public enum DiffViewMode: Int, Equatable, Sendable {
    case unified = 0
    case sideBySide = 1
}

public struct DiffTerminalTarget: Equatable, Sendable {
    public let tabID: UUID
    public let title: String

    public init(tabID: UUID, title: String) {
        self.tabID = tabID
        self.title = title
    }
}

public struct DiffCommitContext: Equatable, Sendable {
    public let commitHash: String
    public let shortHash: String
    public let subject: String

    public init(commitHash: String, shortHash: String, subject: String) {
        self.commitHash = commitHash
        self.shortHash = shortHash
        self.subject = subject
    }
}

public struct CachedDiffEntry: Equatable, Sendable {
    public let diff: GitFileDiff?
    public let isUntracked: Bool
    public let errorMessage: String?

    public init(diff: GitFileDiff?, isUntracked: Bool = false, errorMessage: String? = nil) {
        self.diff = diff
        self.isUntracked = isUntracked
        self.errorMessage = errorMessage
    }
}

public enum GitDiffHelpers {
    public static func hunk(_ hunk: GitDiffHunk, contains comment: InlineReviewComment) -> Bool {
        switch comment.side {
        case .new:
            guard hunk.newCount > 0 else { return false }
            let lower = hunk.newStart
            let upper = hunk.newStart + hunk.newCount - 1
            return comment.startLine <= upper && comment.endLine >= lower
        case .old:
            guard hunk.oldCount > 0 else { return false }
            let lower = hunk.oldStart
            let upper = hunk.oldStart + hunk.oldCount - 1
            return comment.startLine <= upper && comment.endLine >= lower
        }
    }

    public static func formatSnippet(from lines: [GitDiffLine]) -> String? {
        guard !lines.isEmpty else { return nil }
        let limited = lines.prefix(16).map { line -> String in
            let prefix: String
            switch line.kind {
            case .context: prefix = " "
            case .added: prefix = "+"
            case .deleted: prefix = "-"
            }
            return "\(prefix)\(line.content)"
        }
        let joined = limited.joined(separator: "\n")
        return joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : joined
    }
}

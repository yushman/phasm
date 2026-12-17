import Foundation

public enum PushPreviewSelection: Equatable, Hashable, Sendable {
    case allCommits
    case commit(hash: String)

    public func diffCacheKey(for path: String) -> String {
        switch self {
        case .allCommits:
            return "all:\(path)"
        case .commit(let hash):
            return "\(hash):\(path)"
        }
    }
}

public struct PushPreviewViewState: Equatable, Sendable {
    public var isLoading: Bool
    public var isPushing: Bool
    public var errorMessage: String?
    public var preview: GitPushPreview?
    public var selection: PushPreviewSelection
    public var commitFilesByHash: [String: [GitCommitFileChange]]
    public var loadingCommitFilesHashes: Set<String>
    public var selectedFilePath: String?
    public var diffCache: [String: CachedDiffEntry]

    public init(
        isLoading: Bool = true,
        isPushing: Bool = false,
        errorMessage: String? = nil,
        preview: GitPushPreview? = nil,
        selection: PushPreviewSelection = .allCommits,
        commitFilesByHash: [String: [GitCommitFileChange]] = [:],
        loadingCommitFilesHashes: Set<String> = [],
        selectedFilePath: String? = nil,
        diffCache: [String: CachedDiffEntry] = [:]
    ) {
        self.isLoading = isLoading
        self.isPushing = isPushing
        self.errorMessage = errorMessage
        self.preview = preview
        self.selection = selection
        self.commitFilesByHash = commitFilesByHash
        self.loadingCommitFilesHashes = loadingCommitFilesHashes
        self.selectedFilePath = selectedFilePath
        self.diffCache = diffCache
    }

    public var activeFiles: [GitCommitFileChange] {
        guard let preview else { return [] }
        switch selection {
        case .allCommits:
            return preview.aggregateFiles
        case .commit(let hash):
            return commitFilesByHash[hash] ?? []
        }
    }

    public var isLoadingActiveFiles: Bool {
        if case .commit(let hash) = selection {
            return loadingCommitFilesHashes.contains(hash)
        }
        return false
    }

    public var canPush: Bool {
        guard !isLoading, !isPushing, let preview else { return false }
        return !preview.hasUpstream || !preview.commits.isEmpty
    }

    public var canForcePush: Bool {
        !isLoading && !isPushing && preview != nil
    }

    public var commitRowItems: [CommitRowItem] {
        guard let preview, !preview.commits.isEmpty else { return [] }
        var items: [CommitRowItem] = [
            .allCommits(commitCount: preview.commits.count, fileCount: preview.aggregateFiles.count)
        ]
        items.append(contentsOf: preview.commits.map { .commit($0) })
        return items
    }

    public func selectedCommitRowIndex(in items: [CommitRowItem]) -> Int? {
        switch selection {
        case .allCommits:
            return items.isEmpty ? nil : 0
        case .commit(let hash):
            return items.firstIndex { item in
                if case .commit(let summary) = item {
                    return summary.hash == hash
                }
                return false
            }
        }
    }

    public func adjacentFilePath(offset: Int, in files: [GitCommitFileChange]? = nil) -> String? {
        let items = files ?? activeFiles
        guard let selectedFilePath,
              let currentIndex = items.firstIndex(where: { $0.path == selectedFilePath })
        else { return nil }
        let nextIndex = currentIndex + offset
        guard items.indices.contains(nextIndex) else { return nil }
        return items[nextIndex].path
    }

    public static func == (lhs: PushPreviewViewState, rhs: PushPreviewViewState) -> Bool {
        lhs.isLoading == rhs.isLoading
            && lhs.isPushing == rhs.isPushing
            && lhs.errorMessage == rhs.errorMessage
            && lhs.preview == rhs.preview
            && lhs.selection == rhs.selection
            && lhs.commitFilesByHash == rhs.commitFilesByHash
            && lhs.loadingCommitFilesHashes == rhs.loadingCommitFilesHashes
            && lhs.selectedFilePath == rhs.selectedFilePath
            && lhs.diffCache.count == rhs.diffCache.count
    }
}

public enum CommitRowItem: Equatable, Sendable {
    case allCommits(commitCount: Int, fileCount: Int)
    case commit(GitCommitSummary)
}

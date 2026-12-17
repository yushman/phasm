import Foundation

@MainActor
public final class GitHistoryCoordinator {
    public typealias FetchCommitLog = @Sendable (URL, Int, Int, String?) async throws -> [GitCommitSummary]
    public typealias FetchCommitFiles = @Sendable (URL, String) async throws -> [GitCommitFileChange]
    public typealias FetchCommitSummary = @Sendable (URL, String) async throws -> GitCommitSummary?

    private let fetchCommitLog: FetchCommitLog
    private let fetchCommitFiles: FetchCommitFiles
    private let fetchCommitSummary: FetchCommitSummary
    private let pageSize: Int
    private let isWorkspaceValid: (UUID) -> Bool
    private let onStateDidChange: () -> Void

    public private(set) var states: [UUID: GitHistoryViewState] = [:]
    private var historyGenerations: [UUID: UInt64] = [:]
    private var commitFilesGenerations: [UUID: UInt64] = [:]

    public init(
        pageSize: Int = 50,
        fetchCommitLog: @escaping FetchCommitLog,
        fetchCommitFiles: @escaping FetchCommitFiles,
        fetchCommitSummary: @escaping FetchCommitSummary,
        isWorkspaceValid: @escaping (UUID) -> Bool,
        onStateDidChange: @escaping () -> Void
    ) {
        self.pageSize = pageSize
        self.fetchCommitLog = fetchCommitLog
        self.fetchCommitFiles = fetchCommitFiles
        self.fetchCommitSummary = fetchCommitSummary
        self.isWorkspaceValid = isWorkspaceValid
        self.onStateDidChange = onStateDidChange
    }

    public convenience init(
        gitService: GitService,
        pageSize: Int = 50,
        isWorkspaceValid: @escaping (UUID) -> Bool,
        onStateDidChange: @escaping () -> Void
    ) {
        self.init(
            pageSize: pageSize,
            fetchCommitLog: { rootURL, limit, skip, path in
                try await gitService.commitLog(in: rootURL, limit: limit, skip: skip, path: path)
            },
            fetchCommitFiles: { rootURL, hash in
                try await gitService.commitFiles(in: rootURL, hash: hash)
            },
            fetchCommitSummary: { rootURL, hash in
                try await gitService.commitSummary(in: rootURL, hash: hash)
            },
            isWorkspaceValid: isWorkspaceValid,
            onStateDidChange: onStateDidChange
        )
    }

    public func state(for workspaceID: UUID) -> GitHistoryViewState {
        states[workspaceID] ?? GitHistoryViewState()
    }

    public func loadHistory(for workspaceID: UUID, rootURL: URL, append: Bool) {
        var current = states[workspaceID] ?? GitHistoryViewState()
        let skip = append ? current.commits.count : 0
        let fileFilterPath = current.fileFilterPath
        let limit = pageSize
        let fetchLog = fetchCommitLog

        current.isLoading = true
        current.errorMessage = nil
        if !append {
            current.commits = []
            current.hasMore = false
        }
        states[workspaceID] = current
        onStateDidChange()

        let generation = (historyGenerations[workspaceID] ?? 0) &+ 1
        historyGenerations[workspaceID] = generation

        Task { [weak self] in
            let result: Result<[GitCommitSummary], Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let commits = try await fetchLog(rootURL, limit, skip, fileFilterPath)
                    return .success(commits)
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self,
                  self.historyGenerations[workspaceID] == generation,
                  self.isWorkspaceValid(workspaceID)
            else {
                return
            }

            var updated = self.states[workspaceID] ?? GitHistoryViewState()
            updated.isLoading = false
            switch result {
            case .success(let fetched):
                if append {
                    let existingHashes = Set(updated.commits.map(\.hash))
                    let unique = fetched.filter { !existingHashes.contains($0.hash) }
                    updated.commits.append(contentsOf: unique)
                } else {
                    updated.commits = fetched
                }
                updated.hasMore = fetched.count >= limit
                updated.errorMessage = nil
            case .failure(let error):
                updated.hasMore = false
                updated.errorMessage = "Unable to load history: \(error.localizedDescription)"
            }
            self.states[workspaceID] = updated
            self.onStateDidChange()
        }
    }

    public func toggleExpandCommit(
        _ commit: GitCommitSummary,
        in workspaceID: UUID,
        rootURL: URL
    ) {
        var current = states[workspaceID] ?? GitHistoryViewState()
        if current.expandedCommitHash == commit.hash {
            current.expandedCommitHash = nil
            states[workspaceID] = current
            onStateDidChange()
            return
        }

        current.expandedCommitHash = commit.hash
        if current.commitFilesByHash[commit.hash] != nil {
            states[workspaceID] = current
            onStateDidChange()
            return
        }

        current.loadingCommitFilesHash = commit.hash
        states[workspaceID] = current
        onStateDidChange()
        loadCommitFiles(for: commit.hash, in: workspaceID, rootURL: rootURL)
    }

    public func loadCommitFiles(for commitHash: String, in workspaceID: UUID, rootURL: URL) {
        let fetchFiles = fetchCommitFiles
        let generation = (commitFilesGenerations[workspaceID] ?? 0) &+ 1
        commitFilesGenerations[workspaceID] = generation

        Task { [weak self] in
            let files: [GitCommitFileChange] = await Task.detached(priority: .userInitiated) {
                (try? await fetchFiles(rootURL, commitHash)) ?? []
            }.value

            guard let self,
                  self.commitFilesGenerations[workspaceID] == generation,
                  self.isWorkspaceValid(workspaceID)
            else {
                return
            }

            var updated = self.states[workspaceID] ?? GitHistoryViewState()
            updated.commitFilesByHash[commitHash] = files
            if updated.loadingCommitFilesHash == commitHash {
                updated.loadingCommitFilesHash = nil
            }
            self.states[workspaceID] = updated
            self.onStateDidChange()
        }
    }

    public func setFileFilter(_ relativePath: String, for workspaceID: UUID, rootURL: URL) {
        var current = states[workspaceID] ?? GitHistoryViewState()
        current.fileFilterPath = relativePath
        current.expandedCommitHash = nil
        states[workspaceID] = current
        onStateDidChange()
        loadHistory(for: workspaceID, rootURL: rootURL, append: false)
    }

    public func clearFileFilter(for workspaceID: UUID, rootURL: URL) {
        var current = states[workspaceID] ?? GitHistoryViewState()
        guard current.fileFilterPath != nil else { return }
        current.fileFilterPath = nil
        current.expandedCommitHash = nil
        states[workspaceID] = current
        loadHistory(for: workspaceID, rootURL: rootURL, append: false)
    }

    public func showCommitFromBlame(
        commitHash: String,
        in workspaceID: UUID,
        rootURL: URL,
        onRevealCommit: @escaping (String) -> Void
    ) {
        var current = states[workspaceID] ?? GitHistoryViewState()
        let wasFileFiltered = current.fileFilterPath != nil
        current.fileFilterPath = nil
        if wasFileFiltered {
            current.commits = []
            current.hasMore = false
            current.isLoading = true
        }
        current.expandedCommitHash = commitHash
        let needsFiles = current.commitFilesByHash[commitHash] == nil
        if needsFiles {
            current.loadingCommitFilesHash = commitHash
        }
        let alreadyInCommits = current.commits.contains(where: { $0.hash == commitHash })
        states[workspaceID] = current
        onStateDidChange()

        if needsFiles {
            loadCommitFiles(for: commitHash, in: workspaceID, rootURL: rootURL)
        }

        if alreadyInCommits && !wasFileFiltered {
            onRevealCommit(commitHash)
            return
        }

        let fetchLog = fetchCommitLog
        let fetchSummary = fetchCommitSummary
        let limit = pageSize
        let generation = (historyGenerations[workspaceID] ?? 0) &+ 1
        historyGenerations[workspaceID] = generation

        Task { [weak self] in
            let fetched: (commits: [GitCommitSummary], target: GitCommitSummary?) =
                await Task.detached(priority: .userInitiated) {
                    let log = (try? await fetchLog(rootURL, limit, 0, nil)) ?? []
                    let target = log.contains(where: { $0.hash == commitHash })
                        ? nil
                        : (try? await fetchSummary(rootURL, commitHash))
                    return (log, target)
                }.value

            guard let self,
                  self.historyGenerations[workspaceID] == generation,
                  self.isWorkspaceValid(workspaceID)
            else {
                return
            }

            var updated = self.states[workspaceID] ?? GitHistoryViewState()
            var commits = fetched.commits
            if let target = fetched.target, !commits.contains(where: { $0.hash == target.hash }) {
                commits.insert(target, at: 0)
            }
            updated.commits = commits
            updated.hasMore = fetched.commits.count >= limit
            updated.isLoading = false
            updated.expandedCommitHash = commitHash
            self.states[workspaceID] = updated
            self.onStateDidChange()
            onRevealCommit(commitHash)
        }
    }

    public func invalidateForRefresh(workspaceID: UUID, rootURL: URL, isVisible: Bool) {
        if isVisible {
            if var current = states[workspaceID] {
                current.commitFilesByHash.removeAll()
                current.expandedCommitHash = nil
                current.loadingCommitFilesHash = nil
                states[workspaceID] = current
            }
            loadHistory(for: workspaceID, rootURL: rootURL, append: false)
        } else if var current = states[workspaceID] {
            current.commits = []
            current.hasMore = false
            current.isLoading = false
            current.expandedCommitHash = nil
            current.commitFilesByHash.removeAll()
            current.loadingCommitFilesHash = nil
            current.errorMessage = nil
            states[workspaceID] = current
            historyGenerations[workspaceID] = (historyGenerations[workspaceID] ?? 0) &+ 1
            commitFilesGenerations[workspaceID] = (commitFilesGenerations[workspaceID] ?? 0) &+ 1
            onStateDidChange()
        } else {
            onStateDidChange()
        }
    }

    public func clear(workspaceID: UUID) {
        states.removeValue(forKey: workspaceID)
        historyGenerations.removeValue(forKey: workspaceID)
        commitFilesGenerations.removeValue(forKey: workspaceID)
    }

    public func clearAll() {
        states.removeAll()
        historyGenerations.removeAll()
        commitFilesGenerations.removeAll()
    }
}

import Foundation

@MainActor
public final class GitCommandLogStore {
    public let maxEntries: Int
    public private(set) var entries: [GitCommandLogEntry] = []
    public var onEntriesDidChange: (([GitCommandLogEntry]) -> Void)?

    public init(maxEntries: Int = 200) {
        self.maxEntries = max(1, maxEntries)
    }

    public func record(_ entry: GitCommandLogEntry) {
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        onEntriesDidChange?(entries)
    }

    public func clear() {
        entries.removeAll()
        onEntriesDidChange?(entries)
    }
}

public struct GitWorkspaceRefreshSnapshot: Sendable {
    public let status: GitRepositoryStatus
    public let branches: [String]
    public let remoteBranches: [String]
    public let recentBranches: [String]
    public let stashes: [GitStashEntry]
    public let worktrees: [WorkspaceWorktreeSummary]?

    public init(
        status: GitRepositoryStatus,
        branches: [String],
        remoteBranches: [String],
        recentBranches: [String],
        stashes: [GitStashEntry],
        worktrees: [WorkspaceWorktreeSummary]?
    ) {
        self.status = status
        self.branches = branches
        self.remoteBranches = remoteBranches
        self.recentBranches = recentBranches
        self.stashes = stashes
        self.worktrees = worktrees
    }
}

@MainActor
public final class GitWorkspaceCoordinator {
    public typealias FetchRefreshSnapshot = @Sendable (URL, Bool) async throws -> GitWorkspaceRefreshSnapshot
    public typealias CommitOperation = @Sendable (URL, String, Bool) async throws -> Void
    public typealias PushOperation = @Sendable (URL, Bool) async throws -> Void
    public typealias ApplyPatchOperation = @Sendable (URL, String, Bool, Bool) async throws -> Void
    public typealias FetchHeadDiff = @Sendable (URL, String) async -> String?

    public struct Callbacks {
        public var onSyncUI: () -> Void
        public var onWorkspaceMutated: (UUID) -> Void
        public var onRefreshOpenDiffTabs: (UUID) -> Void
        public var onClearCommitMessage: () -> Void
        public var onRefreshSucceeded: (UUID) -> Void
        public var onRefreshCleared: (UUID) -> Void
        public var onNonRepositoryCleared: (UUID) -> Void
        public var onGutterMarkersUpdated: (UUID, [Int: GitGutterLineKind]) -> Void
        public var onSuccessToast: (String, String?) -> Void
        public var onErrorToast: (String, String) -> Void

        public init(
            onSyncUI: @escaping () -> Void = {},
            onWorkspaceMutated: @escaping (UUID) -> Void = { _ in },
            onRefreshOpenDiffTabs: @escaping (UUID) -> Void = { _ in },
            onClearCommitMessage: @escaping () -> Void = {},
            onRefreshSucceeded: @escaping (UUID) -> Void = { _ in },
            onRefreshCleared: @escaping (UUID) -> Void = { _ in },
            onNonRepositoryCleared: @escaping (UUID) -> Void = { _ in },
            onGutterMarkersUpdated: @escaping (UUID, [Int: GitGutterLineKind]) -> Void = { _, _ in },
            onSuccessToast: @escaping (String, String?) -> Void = { _, _ in },
            onErrorToast: @escaping (String, String) -> Void = { _, _ in }
        ) {
            self.onSyncUI = onSyncUI
            self.onWorkspaceMutated = onWorkspaceMutated
            self.onRefreshOpenDiffTabs = onRefreshOpenDiffTabs
            self.onClearCommitMessage = onClearCommitMessage
            self.onRefreshSucceeded = onRefreshSucceeded
            self.onRefreshCleared = onRefreshCleared
            self.onNonRepositoryCleared = onNonRepositoryCleared
            self.onGutterMarkersUpdated = onGutterMarkersUpdated
            self.onSuccessToast = onSuccessToast
            self.onErrorToast = onErrorToast
        }
    }

    private let gitService: GitService
    private let fetchRefreshSnapshot: FetchRefreshSnapshot
    private let commitOperation: CommitOperation
    private let pushOperation: PushOperation
    private let applyPatchOperation: ApplyPatchOperation
    private let fetchHeadDiff: FetchHeadDiff
    public var callbacks: Callbacks

    public private(set) var statuses: [UUID: GitRepositoryStatus] = [:]
    public private(set) var branches: [UUID: [String]] = [:]
    public private(set) var remoteBranches: [UUID: [String]] = [:]
    public private(set) var recentBranches: [UUID: [String]] = [:]
    public private(set) var stashes: [UUID: [GitStashEntry]] = [:]
    public private(set) var worktrees: [UUID: [WorkspaceWorktreeSummary]] = [:]
    public private(set) var busyRemoteWorkspaces: Set<UUID> = []

    private var refreshGenerations: [UUID: UInt64] = [:]
    private var refreshTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingRefreshWorkspaces: Set<UUID> = []
    private var pendingRefreshIncludeWorktrees: Set<UUID> = []
    private var gutterGenerations: [UUID: UInt64] = [:]

    public init(
        gitService: GitService = GitService(),
        fetchRefreshSnapshot: @escaping FetchRefreshSnapshot,
        commitOperation: @escaping CommitOperation,
        pushOperation: @escaping PushOperation,
        applyPatchOperation: @escaping ApplyPatchOperation,
        fetchHeadDiff: @escaping FetchHeadDiff,
        callbacks: Callbacks = Callbacks()
    ) {
        self.gitService = gitService
        self.fetchRefreshSnapshot = fetchRefreshSnapshot
        self.commitOperation = commitOperation
        self.pushOperation = pushOperation
        self.applyPatchOperation = applyPatchOperation
        self.fetchHeadDiff = fetchHeadDiff
        self.callbacks = callbacks
    }

    public convenience init(
        gitService: GitService,
        callbacks: Callbacks = Callbacks()
    ) {
        self.init(
            gitService: gitService,
            fetchRefreshSnapshot: { rootURL, shouldDiscoverWorktrees in
                async let statusTask = gitService.status(in: rootURL)
                async let branchesTask = gitService.branches(in: rootURL)
                async let remoteBranchesTask: [String] = (try? await gitService.remoteBranches(in: rootURL)) ?? []
                async let recentBranchesTask: [String] = (try? await gitService.recentBranches(in: rootURL)) ?? []
                async let stashesTask: [GitStashEntry] = (try? await gitService.stashList(in: rootURL)) ?? []
                async let worktreesTask: [WorkspaceWorktreeSummary]? = shouldDiscoverWorktrees
                    ? ((try? await gitService.discoverWorktreeSummaries(in: rootURL, maxConcurrency: 4)) ?? [])
                    : nil
                let (status, branches, remoteBranches, recentBranches, stashes, worktrees) = try await (
                    statusTask,
                    branchesTask,
                    remoteBranchesTask,
                    recentBranchesTask,
                    stashesTask,
                    worktreesTask
                )
                return GitWorkspaceRefreshSnapshot(
                    status: status,
                    branches: branches,
                    remoteBranches: remoteBranches,
                    recentBranches: recentBranches,
                    stashes: stashes,
                    worktrees: worktrees
                )
            },
            commitOperation: { rootURL, message, amend in
                try await gitService.commit(in: rootURL, message: message, amend: amend)
            },
            pushOperation: { rootURL, forceWithLease in
                try await gitService.push(in: rootURL, forceWithLease: forceWithLease)
            },
            applyPatchOperation: { rootURL, patch, cached, reverse in
                try await gitService.applyPatch(in: rootURL, patch: patch, cached: cached, reverse: reverse)
            },
            fetchHeadDiff: { rootURL, relPath in
                await gitService.diffAgainstHead(in: rootURL, path: relPath)
            },
            callbacks: callbacks
        )
    }

    public func hasRepository(for workspaceID: UUID?) -> Bool {
        guard let workspaceID else { return false }
        return statuses[workspaceID] != nil
    }

    public func canRunRemoteOperation(for workspaceID: UUID?) -> Bool {
        guard let workspaceID, statuses[workspaceID] != nil else { return false }
        return !busyRemoteWorkspaces.contains(workspaceID)
    }

    public func canStageAll(for workspaceID: UUID?) -> Bool {
        guard let workspaceID, let status = statuses[workspaceID] else { return false }
        return status.entries.contains { $0.isUnstaged || $0.isUntracked }
    }

    public func canUnstageAll(for workspaceID: UUID?) -> Bool {
        guard let workspaceID, let status = statuses[workspaceID] else { return false }
        return !status.stagedEntries.isEmpty
    }

    public func canStash(for workspaceID: UUID?) -> Bool {
        guard let workspaceID, let status = statuses[workspaceID] else { return false }
        return !status.entries.isEmpty
    }

    public func canPopStash(for workspaceID: UUID?) -> Bool {
        guard let workspaceID, statuses[workspaceID] != nil else { return false }
        return !(stashes[workspaceID]?.isEmpty ?? true)
    }

    public func removeWorktrees(for workspaceID: UUID) {
        worktrees.removeValue(forKey: workspaceID)
    }

    public func removeGutterGeneration(for tabID: UUID) {
        gutterGenerations.removeValue(forKey: tabID)
    }

    public func cancelAllRefreshTasks() {
        for task in refreshTasks.values {
            task.cancel()
        }
        refreshTasks.removeAll()
        pendingRefreshWorkspaces.removeAll()
        pendingRefreshIncludeWorktrees.removeAll()
    }

    public func cancelAndClear(workspaceID: UUID) {
        refreshTasks.removeValue(forKey: workspaceID)?.cancel()
        pendingRefreshWorkspaces.remove(workspaceID)
        pendingRefreshIncludeWorktrees.remove(workspaceID)
        statuses.removeValue(forKey: workspaceID)
        branches.removeValue(forKey: workspaceID)
        remoteBranches.removeValue(forKey: workspaceID)
        recentBranches.removeValue(forKey: workspaceID)
        stashes.removeValue(forKey: workspaceID)
        worktrees.removeValue(forKey: workspaceID)
        busyRemoteWorkspaces.remove(workspaceID)
        refreshGenerations.removeValue(forKey: workspaceID)
    }

    public func clearAll() {
        cancelAllRefreshTasks()
        statuses.removeAll()
        branches.removeAll()
        remoteBranches.removeAll()
        recentBranches.removeAll()
        stashes.removeAll()
        worktrees.removeAll()
        busyRemoteWorkspaces.removeAll()
        refreshGenerations.removeAll()
        gutterGenerations.removeAll()
    }

    public func applyHunk(
        workspaceID: UUID,
        rootURL: URL,
        parentWorkspaceID: UUID?,
        diff: GitFileDiff,
        hunkIndex: Int,
        cached: Bool,
        reverse: Bool
    ) {
        guard let patch = diff.buildPatch(for: hunkIndex) else { return }
        let applyPatch = applyPatchOperation
        runGitMutation(
            workspaceID: workspaceID,
            rootURL: rootURL,
            parentWorkspaceID: parentWorkspaceID
        ) { repoURL, _ in
            try await applyPatch(repoURL, patch, cached, reverse)
        }
    }

    public func performCommit(
        workspaceID: UUID,
        rootURL: URL,
        parentWorkspaceID: UUID?,
        message: String,
        amend: Bool = false
    ) {
        let commit = commitOperation
        Task { [weak self] in
            let commitError: Error? = await Task.detached(priority: .userInitiated) {
                do {
                    try await commit(rootURL, message, amend)
                    return nil
                } catch {
                    return error
                }
            }.value
            guard let self else { return }
            if let commitError {
                self.callbacks.onErrorToast(
                    amend ? "Amend Failed" : "Commit Failed",
                    commitError.localizedDescription
                )
            } else {
                self.callbacks.onClearCommitMessage()
                self.refreshGitState(
                    for: workspaceID,
                    rootURL: rootURL,
                    parentWorkspaceID: parentWorkspaceID
                )
                self.callbacks.onRefreshOpenDiffTabs(workspaceID)
            }
        }
    }

    public func performCommitAndPush(
        workspaceID: UUID,
        rootURL: URL,
        parentWorkspaceID: UUID?,
        message: String
    ) {
        guard !busyRemoteWorkspaces.contains(workspaceID) else { return }
        busyRemoteWorkspaces.insert(workspaceID)
        callbacks.onSyncUI()

        let commit = commitOperation
        let push = pushOperation
        Task { [weak self] in
            let commitError: Error? = await Task.detached(priority: .userInitiated) {
                do {
                    try await commit(rootURL, message, false)
                    return nil
                } catch {
                    return error
                }
            }.value

            guard let self else { return }
            if let commitError {
                self.busyRemoteWorkspaces.remove(workspaceID)
                self.callbacks.onSyncUI()
                self.callbacks.onErrorToast("Commit Failed", commitError.localizedDescription)
                return
            }

            self.callbacks.onClearCommitMessage()

            let pushError: Error? = await Task.detached(priority: .userInitiated) {
                do {
                    try await push(rootURL, false)
                    return nil
                } catch {
                    return error
                }
            }.value

            self.busyRemoteWorkspaces.remove(workspaceID)
            if let pushError {
                self.callbacks.onRefreshOpenDiffTabs(workspaceID)
                self.refreshGitState(
                    for: workspaceID,
                    rootURL: rootURL,
                    parentWorkspaceID: parentWorkspaceID
                )
                self.callbacks.onSyncUI()
                self.callbacks.onErrorToast("Push Failed", pushError.localizedDescription)
            } else {
                self.callbacks.onWorkspaceMutated(workspaceID)
                self.refreshGitState(
                    for: workspaceID,
                    rootURL: rootURL,
                    parentWorkspaceID: parentWorkspaceID
                )
                self.callbacks.onSyncUI()
                self.callbacks.onSuccessToast("Committed & Pushed", nil)
            }
        }
    }

    public func performGitPush(
        workspaceID: UUID,
        rootURL: URL,
        parentWorkspaceID: UUID?,
        branchName: String?,
        forceWithLease: Bool,
        onStart: () -> Void = {},
        onFailure: @escaping (Error) -> Void = { _ in },
        onSuccess: @escaping () -> Void = {}
    ) {
        guard !busyRemoteWorkspaces.contains(workspaceID) else { return }
        busyRemoteWorkspaces.insert(workspaceID)
        onStart()
        callbacks.onSyncUI()

        let push = pushOperation
        Task { [weak self] in
            let pushError: Error? = await Task.detached(priority: .userInitiated) {
                do {
                    try await push(rootURL, forceWithLease)
                    return nil
                } catch {
                    return error
                }
            }.value

            guard let self else { return }
            self.busyRemoteWorkspaces.remove(workspaceID)
            if let pushError {
                onFailure(pushError)
                self.callbacks.onSyncUI()
                self.callbacks.onErrorToast(
                    forceWithLease ? "Force Push Failed" : "Push Failed",
                    pushError.localizedDescription
                )
                return
            }

            onSuccess()
            self.callbacks.onWorkspaceMutated(workspaceID)
            self.refreshGitState(
                for: workspaceID,
                rootURL: rootURL,
                parentWorkspaceID: parentWorkspaceID
            )
            self.callbacks.onSyncUI()
            self.callbacks.onSuccessToast(
                forceWithLease ? "Force Pushed" : "Pushed",
                branchName
            )
        }
    }

    public func runGitMutation(
        workspaceID: UUID,
        rootURL: URL,
        parentWorkspaceID: UUID?,
        failureTitle: String = "Git Operation Failed",
        isRemote: Bool = false,
        successTitle: String? = nil,
        successSubtitle: String? = nil,
        _ operation: @escaping @Sendable (URL, GitService) async throws -> Void
    ) {
        if isRemote {
            guard !busyRemoteWorkspaces.contains(workspaceID) else { return }
            busyRemoteWorkspaces.insert(workspaceID)
            callbacks.onSyncUI()
        }
        let service = gitService
        Task { [weak self] in
            let mutationError: Error? = await Task.detached(priority: .userInitiated) {
                do {
                    try await operation(rootURL, service)
                    return nil
                } catch {
                    return error
                }
            }.value

            guard let self else { return }
            if isRemote {
                self.busyRemoteWorkspaces.remove(workspaceID)
            }
            self.callbacks.onWorkspaceMutated(workspaceID)
            self.refreshGitState(
                for: workspaceID,
                rootURL: rootURL,
                parentWorkspaceID: parentWorkspaceID
            )
            if let mutationError {
                self.callbacks.onSyncUI()
                self.callbacks.onErrorToast(failureTitle, mutationError.localizedDescription)
            } else {
                if isRemote {
                    self.callbacks.onSyncUI()
                }
                if let successTitle {
                    self.callbacks.onSuccessToast(successTitle, successSubtitle)
                }
            }
        }
    }

    public func refreshGitState(
        for workspaceID: UUID,
        rootURL: URL,
        parentWorkspaceID: UUID?,
        includeWorktrees: Bool = true
    ) {
        let shouldDiscoverWorktrees = includeWorktrees && (parentWorkspaceID == nil)
        if !FileWatcher.shouldWatchRoot(rootURL),
           !FileManager.default.fileExists(atPath: rootURL.appendingPathComponent(".git").path) {
            refreshTasks.removeValue(forKey: workspaceID)?.cancel()
            pendingRefreshWorkspaces.remove(workspaceID)
            pendingRefreshIncludeWorktrees.remove(workspaceID)
            statuses.removeValue(forKey: workspaceID)
            branches.removeValue(forKey: workspaceID)
            remoteBranches.removeValue(forKey: workspaceID)
            recentBranches.removeValue(forKey: workspaceID)
            stashes.removeValue(forKey: workspaceID)
            worktrees.removeValue(forKey: workspaceID)
            callbacks.onNonRepositoryCleared(workspaceID)
            return
        }

        if refreshTasks[workspaceID] != nil {
            pendingRefreshWorkspaces.insert(workspaceID)
            if includeWorktrees {
                pendingRefreshIncludeWorktrees.insert(workspaceID)
            }
            return
        }

        let generation = (refreshGenerations[workspaceID] ?? 0) &+ 1
        refreshGenerations[workspaceID] = generation
        let fetchSnapshot = fetchRefreshSnapshot

        refreshTasks[workspaceID] = Task { [weak self] in
            defer {
                if let self, self.refreshGenerations[workspaceID] == generation {
                    self.refreshTasks.removeValue(forKey: workspaceID)
                    if self.pendingRefreshWorkspaces.remove(workspaceID) != nil {
                        let rerunWorktrees = self.pendingRefreshIncludeWorktrees.remove(workspaceID) != nil
                        self.refreshGitState(
                            for: workspaceID,
                            rootURL: rootURL,
                            parentWorkspaceID: parentWorkspaceID,
                            includeWorktrees: rerunWorktrees
                        )
                    }
                }
            }

            let result: Result<GitWorkspaceRefreshSnapshot, Error> =
                await Task.detached(priority: .userInitiated) {
                    do {
                        return .success(try await fetchSnapshot(rootURL, shouldDiscoverWorktrees))
                    } catch {
                        return .failure(error)
                    }
                }.value

            guard !Task.isCancelled else { return }
            guard let self,
                  self.refreshGenerations[workspaceID] == generation
            else { return }

            switch result {
            case .success(let snapshot):
                self.statuses[workspaceID] = snapshot.status
                self.branches[workspaceID] = snapshot.branches
                self.remoteBranches[workspaceID] = snapshot.remoteBranches
                self.recentBranches[workspaceID] = snapshot.recentBranches
                self.stashes[workspaceID] = snapshot.stashes
                if parentWorkspaceID != nil {
                    self.worktrees.removeValue(forKey: workspaceID)
                } else if let discoveredWorktrees = snapshot.worktrees {
                    self.worktrees[workspaceID] = discoveredWorktrees
                }
                if let parentID = parentWorkspaceID,
                   var summaries = self.worktrees[parentID] {
                    let resolvedChild = rootURL.standardizedFileURL.resolvingSymlinksInPath().path
                    if let idx = summaries.firstIndex(where: {
                        $0.path.standardizedFileURL.resolvingSymlinksInPath().path == resolvedChild
                    }) {
                        let existing = summaries[idx]
                        summaries[idx] = WorkspaceWorktreeSummary(
                            path: existing.path,
                            branch: snapshot.status.branch.isDetached ? nil : snapshot.status.branch.head,
                            head: snapshot.status.branch.oid ?? existing.head,
                            isDetached: snapshot.status.branch.isDetached,
                            isLocked: existing.isLocked,
                            lockReason: existing.lockReason,
                            isPrunable: false,
                            prunableReason: nil,
                            dirtyCount: snapshot.status.totalChangesCount,
                            ahead: snapshot.status.branch.ahead,
                            behind: snapshot.status.branch.behind
                        )
                        self.worktrees[parentID] = summaries
                    }
                }
                self.callbacks.onRefreshSucceeded(workspaceID)

            case .failure(let error):
                guard !(error is CancellationError) else { return }
                self.statuses.removeValue(forKey: workspaceID)
                self.branches.removeValue(forKey: workspaceID)
                self.remoteBranches.removeValue(forKey: workspaceID)
                self.recentBranches.removeValue(forKey: workspaceID)
                self.stashes.removeValue(forKey: workspaceID)
                self.worktrees.removeValue(forKey: workspaceID)
                self.callbacks.onRefreshCleared(workspaceID)
            }
        }
    }

    public func refreshGitGutter(
        for tabID: UUID,
        fileURL: URL?,
        workspaceRootURL: URL,
        isTabValid: @escaping (UUID) -> Bool
    ) {
        guard let fileURL,
              let relPath = PathUtilities.relativePath(for: fileURL, rootURL: workspaceRootURL)
        else {
            callbacks.onGutterMarkersUpdated(tabID, [:])
            return
        }

        guard FileWatcher.shouldWatchRoot(workspaceRootURL)
            || FileManager.default.fileExists(atPath: workspaceRootURL.appendingPathComponent(".git").path)
        else {
            callbacks.onGutterMarkersUpdated(tabID, [:])
            return
        }

        let fetchDiff = fetchHeadDiff
        let generation = (gutterGenerations[tabID] ?? 0) &+ 1
        gutterGenerations[tabID] = generation
        Task { [weak self] in
            let markers: [Int: GitGutterLineKind] = await Task.detached(priority: .userInitiated) {
                let diffOutput = await fetchDiff(workspaceRootURL, relPath)
                if let diffOutput, let fileDiff = GitDiffParser.parseSingle(diffOutput) {
                    return GitGutterDiff.markers(from: fileDiff)
                } else {
                    return [:]
                }
            }.value
            guard let self,
                  self.gutterGenerations[tabID] == generation,
                  isTabValid(tabID)
            else { return }
            self.callbacks.onGutterMarkersUpdated(tabID, markers)
        }
    }
}

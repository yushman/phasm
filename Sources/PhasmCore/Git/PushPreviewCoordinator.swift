import Foundation

@MainActor
public final class PushPreviewCoordinator {
    public typealias FetchPushPreview = @Sendable (URL) async throws -> GitPushPreview
    public typealias FetchCommitFiles = @Sendable (URL, String) async throws -> [GitCommitFileChange]
    public typealias FetchRangeFileDiff = @Sendable (URL, String?, String) async throws -> String
    public typealias FetchCommitFileDiff = @Sendable (URL, String, String) async throws -> String

    private let fetchPushPreview: FetchPushPreview
    private let fetchCommitFiles: FetchCommitFiles
    private let fetchRangeFileDiff: FetchRangeFileDiff
    private let fetchCommitFileDiff: FetchCommitFileDiff
    private let isTabValid: (UUID, UUID) -> Bool
    private let isWorkspacePushing: (UUID) -> Bool
    private let onStateDidChange: () -> Void

    public private(set) var states: [UUID: PushPreviewViewState] = [:]
    private var loadGenerations: [UUID: UInt64] = [:]
    private var commitFilesGenerations: [String: UInt64] = [:]
    private var diffGenerations: [String: UInt64] = [:]

    public init(
        fetchPushPreview: @escaping FetchPushPreview,
        fetchCommitFiles: @escaping FetchCommitFiles,
        fetchRangeFileDiff: @escaping FetchRangeFileDiff,
        fetchCommitFileDiff: @escaping FetchCommitFileDiff,
        isTabValid: @escaping (UUID, UUID) -> Bool,
        isWorkspacePushing: @escaping (UUID) -> Bool,
        onStateDidChange: @escaping () -> Void
    ) {
        self.fetchPushPreview = fetchPushPreview
        self.fetchCommitFiles = fetchCommitFiles
        self.fetchRangeFileDiff = fetchRangeFileDiff
        self.fetchCommitFileDiff = fetchCommitFileDiff
        self.isTabValid = isTabValid
        self.isWorkspacePushing = isWorkspacePushing
        self.onStateDidChange = onStateDidChange
    }

    public convenience init(
        gitService: GitService,
        isTabValid: @escaping (UUID, UUID) -> Bool,
        isWorkspacePushing: @escaping (UUID) -> Bool,
        onStateDidChange: @escaping () -> Void
    ) {
        self.init(
            fetchPushPreview: { rootURL in
                try await gitService.pushPreview(in: rootURL)
            },
            fetchCommitFiles: { rootURL, hash in
                try await gitService.commitFiles(in: rootURL, hash: hash)
            },
            fetchRangeFileDiff: { rootURL, baseRef, path in
                try await gitService.rangeFileDiff(in: rootURL, baseRef: baseRef, path: path)
            },
            fetchCommitFileDiff: { rootURL, hash, path in
                try await gitService.commitFileDiff(in: rootURL, hash: hash, path: path)
            },
            isTabValid: isTabValid,
            isWorkspacePushing: isWorkspacePushing,
            onStateDidChange: onStateDidChange
        )
    }

    public func state(for tabID: UUID) -> PushPreviewViewState? {
        states[tabID]
    }

    public func setIsPushing(_ isPushing: Bool, for tabID: UUID) {
        states[tabID]?.isPushing = isPushing
    }

    public func cleanup(tabID: UUID) {
        states.removeValue(forKey: tabID)
        loadGenerations.removeValue(forKey: tabID)
        let prefix = "\(tabID.uuidString):"
        for key in commitFilesGenerations.keys where key.hasPrefix(prefix) {
            commitFilesGenerations.removeValue(forKey: key)
        }
        for key in diffGenerations.keys where key.hasPrefix(prefix) {
            diffGenerations.removeValue(forKey: key)
        }
    }

    public func clearAll() {
        states.removeAll()
        loadGenerations.removeAll()
        commitFilesGenerations.removeAll()
        diffGenerations.removeAll()
    }

    public func loadPushPreview(for tabID: UUID, in workspaceID: UUID, rootURL: URL) {
        let generation = (loadGenerations[tabID] ?? 0) &+ 1
        loadGenerations[tabID] = generation

        var nextState = PushPreviewViewState()
        nextState.isLoading = true
        nextState.isPushing = states[tabID]?.isPushing ?? false
        states[tabID] = nextState
        onStateDidChange()

        let fetchPreview = fetchPushPreview

        Task { [weak self] in
            let result: Result<GitPushPreview, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    return .success(try await fetchPreview(rootURL))
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self,
                  self.loadGenerations[tabID] == generation,
                  self.isTabValid(workspaceID, tabID)
            else { return }

            switch result {
            case .success(let preview):
                var state = PushPreviewViewState()
                state.isLoading = false
                state.isPushing = self.isWorkspacePushing(workspaceID)
                state.preview = preview

                if preview.commits.count == 1, let onlyCommit = preview.commits.first {
                    state.selection = .commit(hash: onlyCommit.hash)
                    state.selectedFilePath = nil
                    self.states[tabID] = state
                    self.onStateDidChange()
                    self.loadCommitFiles(
                        tabID: tabID,
                        rootURL: rootURL,
                        commitHash: onlyCommit.hash
                    )
                } else {
                    state.selection = .allCommits
                    state.selectedFilePath = preview.aggregateFiles.first?.path
                    self.states[tabID] = state
                    self.onStateDidChange()
                    if let firstPath = preview.aggregateFiles.first?.path {
                        self.loadFileDiff(
                            tabID: tabID,
                            rootURL: rootURL,
                            selection: .allCommits,
                            path: firstPath,
                            baseRef: preview.baseRef
                        )
                    }
                }
            case .failure(let error):
                var state = PushPreviewViewState()
                state.isLoading = false
                state.isPushing = self.isWorkspacePushing(workspaceID)
                state.errorMessage = error.localizedDescription
                self.states[tabID] = state
                self.onStateDidChange()
            }
        }
    }

    public func selectScope(
        tabID: UUID,
        rootURL: URL,
        selection: PushPreviewSelection
    ) {
        guard var state = states[tabID],
              let preview = state.preview
        else { return }

        guard state.selection != selection else { return }
        state.selection = selection

        switch selection {
        case .allCommits:
            let firstPath = preview.aggregateFiles.first?.path
            state.selectedFilePath = firstPath
            states[tabID] = state
            onStateDidChange()
            if let firstPath, state.diffCache[selection.diffCacheKey(for: firstPath)] == nil {
                loadFileDiff(
                    tabID: tabID,
                    rootURL: rootURL,
                    selection: selection,
                    path: firstPath,
                    baseRef: preview.baseRef
                )
            }
        case .commit(let hash):
            if let cachedFiles = state.commitFilesByHash[hash] {
                let firstPath = cachedFiles.first?.path
                state.selectedFilePath = firstPath
                states[tabID] = state
                onStateDidChange()
                if let firstPath, state.diffCache[selection.diffCacheKey(for: firstPath)] == nil {
                    loadFileDiff(
                        tabID: tabID,
                        rootURL: rootURL,
                        selection: selection,
                        path: firstPath,
                        baseRef: preview.baseRef
                    )
                }
            } else {
                state.selectedFilePath = nil
                states[tabID] = state
                onStateDidChange()
                loadCommitFiles(
                    tabID: tabID,
                    rootURL: rootURL,
                    commitHash: hash
                )
            }
        }
    }

    public func selectFile(tabID: UUID, rootURL: URL, path: String) {
        guard var state = states[tabID],
              let preview = state.preview
        else { return }

        state.selectedFilePath = path
        let selection = state.selection
        let cacheKey = selection.diffCacheKey(for: path)
        states[tabID] = state
        onStateDidChange()

        if state.diffCache[cacheKey] == nil {
            loadFileDiff(
                tabID: tabID,
                rootURL: rootURL,
                selection: selection,
                path: path,
                baseRef: preview.baseRef
            )
        }
    }

    public func loadCommitFiles(
        tabID: UUID,
        rootURL: URL,
        commitHash: String
    ) {
        guard var state = states[tabID] else { return }

        let key = "\(tabID.uuidString):\(commitHash)"
        let generation = (commitFilesGenerations[key] ?? 0) &+ 1
        commitFilesGenerations[key] = generation
        state.loadingCommitFilesHashes.insert(commitHash)
        states[tabID] = state
        onStateDidChange()

        let fetchFiles = fetchCommitFiles

        Task { [weak self] in
            let files: [GitCommitFileChange] = await Task.detached(priority: .userInitiated) {
                (try? await fetchFiles(rootURL, commitHash)) ?? []
            }.value

            guard let self,
                  self.commitFilesGenerations[key] == generation,
                  var current = self.states[tabID]
            else { return }

            current.loadingCommitFilesHashes.remove(commitHash)
            current.commitFilesByHash[commitHash] = files
            var pathToLoad: String?
            if current.selection == .commit(hash: commitHash), current.selectedFilePath == nil {
                pathToLoad = files.first?.path
                current.selectedFilePath = pathToLoad
            }
            let baseRef = current.preview?.baseRef
            self.states[tabID] = current
            self.onStateDidChange()

            if let pathToLoad {
                self.loadFileDiff(
                    tabID: tabID,
                    rootURL: rootURL,
                    selection: .commit(hash: commitHash),
                    path: pathToLoad,
                    baseRef: baseRef
                )
            }
        }
    }

    public func loadFileDiff(
        tabID: UUID,
        rootURL: URL,
        selection: PushPreviewSelection,
        path: String,
        baseRef: String?
    ) {
        let cacheKey = selection.diffCacheKey(for: path)
        let genKey = "\(tabID.uuidString):\(cacheKey)"
        let generation = (diffGenerations[genKey] ?? 0) &+ 1
        diffGenerations[genKey] = generation

        let fetchRange = fetchRangeFileDiff
        let fetchCommit = fetchCommitFileDiff

        Task { [weak self] in
            let entry: CachedDiffEntry = await Task.detached(priority: .userInitiated) {
                do {
                    let rawDiff: String
                    switch selection {
                    case .allCommits:
                        rawDiff = try await fetchRange(rootURL, baseRef, path)
                    case .commit(let hash):
                        rawDiff = try await fetchCommit(rootURL, hash, path)
                    }
                    let parsed = GitDiffParser.parseSingle(rawDiff)
                    return CachedDiffEntry(diff: parsed)
                } catch {
                    return CachedDiffEntry(
                        diff: nil,
                        errorMessage: "Unable to load diff: \(error.localizedDescription)"
                    )
                }
            }.value

            guard let self,
                  self.diffGenerations[genKey] == generation,
                  var current = self.states[tabID]
            else { return }

            current.diffCache[cacheKey] = entry
            self.states[tabID] = current
            self.onStateDidChange()
        }
    }
}

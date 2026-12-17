import Foundation

@MainActor
public final class GitDiffCoordinator {
    public typealias FetchWorkingDiff = @Sendable (URL, String, Bool) async throws -> String
    public typealias CheckIsUntracked = @Sendable (URL, String) async throws -> Bool
    public typealias FetchUntrackedDiff = @Sendable (URL, String) async throws -> String
    public typealias FetchCompareDiff = @Sendable (URL, URL, URL) async throws -> String
    public typealias FetchCommitFileDiff = @Sendable (URL, String, String) async throws -> String
    public typealias FetchTreeFileDiff = @Sendable (URL, String, String, String, String?) async throws -> String

    private let fetchWorkingDiff: FetchWorkingDiff
    private let checkIsUntracked: CheckIsUntracked
    private let fetchUntrackedDiff: FetchUntrackedDiff
    private let fetchCompareDiff: FetchCompareDiff
    private let fetchCommitFileDiff: FetchCommitFileDiff
    private let fetchTreeFileDiff: FetchTreeFileDiff
    private let isTabValid: (UUID, UUID) -> Bool
    private let onResolvedStaged: (UUID, UUID, Bool) -> Void
    private let onStateDidChange: () -> Void

    public private(set) var diffCache: [UUID: CachedDiffEntry] = [:]
    private var loadGenerations: [UUID: UInt64] = [:]

    public init(
        fetchWorkingDiff: @escaping FetchWorkingDiff,
        checkIsUntracked: @escaping CheckIsUntracked,
        fetchUntrackedDiff: @escaping FetchUntrackedDiff,
        fetchCompareDiff: @escaping FetchCompareDiff,
        fetchCommitFileDiff: @escaping FetchCommitFileDiff,
        fetchTreeFileDiff: @escaping FetchTreeFileDiff,
        isTabValid: @escaping (UUID, UUID) -> Bool,
        onResolvedStaged: @escaping (UUID, UUID, Bool) -> Void,
        onStateDidChange: @escaping () -> Void
    ) {
        self.fetchWorkingDiff = fetchWorkingDiff
        self.checkIsUntracked = checkIsUntracked
        self.fetchUntrackedDiff = fetchUntrackedDiff
        self.fetchCompareDiff = fetchCompareDiff
        self.fetchCommitFileDiff = fetchCommitFileDiff
        self.fetchTreeFileDiff = fetchTreeFileDiff
        self.isTabValid = isTabValid
        self.onResolvedStaged = onResolvedStaged
        self.onStateDidChange = onStateDidChange
    }

    public convenience init(
        gitService: GitService,
        isTabValid: @escaping (UUID, UUID) -> Bool,
        onResolvedStaged: @escaping (UUID, UUID, Bool) -> Void,
        onStateDidChange: @escaping () -> Void
    ) {
        self.init(
            fetchWorkingDiff: { rootURL, path, staged in
                try await gitService.diff(in: rootURL, path: path, staged: staged)
            },
            checkIsUntracked: { rootURL, path in
                try await gitService.isUntracked(in: rootURL, path: path)
            },
            fetchUntrackedDiff: { rootURL, path in
                try await gitService.untrackedDiff(in: rootURL, path: path)
            },
            fetchCompareDiff: { leftURL, rightURL, rootURL in
                try await gitService.diffFiles(left: leftURL, right: rightURL, in: rootURL)
            },
            fetchCommitFileDiff: { rootURL, hash, path in
                try await gitService.commitFileDiff(in: rootURL, hash: hash, path: path)
            },
            fetchTreeFileDiff: { rootURL, fromSHA, toSHA, path, previousPath in
                try await gitService.treeFileDiff(
                    in: rootURL,
                    from: fromSHA,
                    to: toSHA,
                    path: path,
                    previousPath: previousPath
                )
            },
            isTabValid: isTabValid,
            onResolvedStaged: onResolvedStaged,
            onStateDidChange: onStateDidChange
        )
    }

    public func cachedEntry(for tabID: UUID) -> CachedDiffEntry? {
        diffCache[tabID]
    }

    public func removeCache(for tabID: UUID, clearGeneration: Bool = false) {
        diffCache.removeValue(forKey: tabID)
        if clearGeneration {
            loadGenerations.removeValue(forKey: tabID)
        }
    }

    public func clearAll() {
        diffCache.removeAll()
        loadGenerations.removeAll()
    }

    public func refreshOpenDiffTabs(
        in workspace: WorkspaceContext,
        turnSnapshotProvider: (UUID) -> GitTurnSnapshot?
    ) {
        for group in workspace.mainPaneRoot.allTabGroups {
            for tab in group.tabs {
                switch tab.kind {
                case .diff, .compareFiles:
                    loadDiff(
                        for: tab,
                        in: workspace.id,
                        rootURL: workspace.rootURL,
                        turnSnapshot: turnSnapshotProvider(workspace.id)
                    )
                case .commitDiff, .turnDiff, .pushPreview, .file, .projectTree, .terminal, .pluginView:
                    break
                }
            }
        }
    }

    @discardableResult
    public func openTurnDiffFile(
        snapshot: GitTurnSnapshot,
        file: GitTurnDiffFile,
        in workspace: inout WorkspaceContext
    ) -> MainTabItem {
        let openedTab = workspace.openTurnDiff(
            baselineTreeSHA: snapshot.baselineTreeSHA,
            afterTreeSHA: snapshot.afterTreeSHA,
            path: file.path
        )
        onStateDidChange()
        loadDiff(
            for: openedTab,
            in: workspace.id,
            rootURL: workspace.rootURL,
            turnSnapshot: snapshot
        )
        return openedTab
    }

    @discardableResult
    public func openCompareFiles(
        left: URL,
        right: URL,
        in workspace: inout WorkspaceContext
    ) -> MainTabItem {
        let createdTab = workspace.openCompareFiles(left: left, right: right)
        onStateDidChange()
        loadDiff(
            for: createdTab,
            in: workspace.id,
            rootURL: workspace.rootURL,
            turnSnapshot: nil
        )
        return createdTab
    }

    public func swapCompareFiles(
        tabID: UUID,
        in workspaces: inout [WorkspaceContext]
    ) {
        guard let wsIndex = workspaces.firstIndex(where: { $0.mainPaneRoot.tab(withID: tabID) != nil }) else {
            return
        }
        let workspaceID = workspaces[wsIndex].id
        let rootURL = workspaces[wsIndex].rootURL
        guard let updatedTab = workspaces[wsIndex].swapCompareFiles(tabID: tabID) else {
            return
        }
        diffCache.removeValue(forKey: tabID)
        onStateDidChange()
        loadDiff(for: updatedTab, in: workspaceID, rootURL: rootURL, turnSnapshot: nil)
    }

    public func navigateDiffFile(
        tabID: UUID,
        delta: Int,
        in workspaces: inout [WorkspaceContext],
        statusProvider: (UUID) -> GitRepositoryStatus?,
        turnSnapshotProvider: (UUID) -> GitTurnSnapshot?
    ) {
        guard let wsIndex = workspaces.firstIndex(where: { $0.mainPaneRoot.tab(withID: tabID) != nil }) else {
            return
        }
        let workspace = workspaces[wsIndex]
        guard let tab = workspace.mainPaneRoot.tab(withID: tabID) else { return }

        switch tab.kind {
        case .diff(let staged):
            guard let fileURL = tab.fileURL,
                  let targetEntry = statusProvider(workspace.id)?.adjacentDiffEntry(
                      for: fileURL,
                      rootURL: workspace.rootURL,
                      staged: staged,
                      delta: delta
                  )
            else { return }

            let targetURL = workspace.rootURL.appendingPathComponent(targetEntry.path).standardizedFileURL
            let targetResolvedPath = targetURL.resolvingSymlinksInPath().path

            if let group = workspace.mainPaneRoot.allTabGroups.first(where: {
                $0.tabs.contains(where: { $0.id == tabID })
            }),
               let existing = group.tabs.first(where: {
                   $0.id != tabID
                       && $0.resolvedFilePath == targetResolvedPath
                       && $0.kind == .diff(staged: staged)
               }) {
                workspaces[wsIndex].activeGroupID = group.id
                workspaces[wsIndex].mainPaneRoot.selectTab(id: existing.id, in: group.id)
                onStateDidChange()
                if diffCache[existing.id] == nil {
                    loadDiff(
                        for: existing,
                        in: workspace.id,
                        rootURL: workspace.rootURL,
                        turnSnapshot: turnSnapshotProvider(workspace.id)
                    )
                }
                return
            }

            var updatedTab: MainTabItem?
            workspaces[wsIndex].mainPaneRoot.updateTab(id: tabID) { item in
                item.fileURL = targetURL
                item.title = MainTabItem.defaultTitle(for: item.kind, fileURL: targetURL)
                updatedTab = item
            }
            diffCache.removeValue(forKey: tabID)
            onStateDidChange()
            if let updatedTab {
                loadDiff(
                    for: updatedTab,
                    in: workspace.id,
                    rootURL: workspace.rootURL,
                    turnSnapshot: turnSnapshotProvider(workspace.id)
                )
            }

        case .turnDiff(let baselineTreeSHA, let afterTreeSHA, let path):
            guard let snapshot = turnSnapshotProvider(workspace.id),
                  snapshot.baselineTreeSHA == baselineTreeSHA,
                  snapshot.afterTreeSHA == afterTreeSHA,
                  let targetFile = snapshot.adjacentFile(for: path, delta: delta)
            else { return }

            let targetURL = workspace.rootURL.appendingPathComponent(targetFile.path).standardizedFileURL
            let targetKind: MainTabKind = .turnDiff(
                baselineTreeSHA: baselineTreeSHA,
                afterTreeSHA: afterTreeSHA,
                path: targetFile.path
            )

            if let group = workspace.mainPaneRoot.allTabGroups.first(where: {
                $0.tabs.contains(where: { $0.id == tabID })
            }),
               let existing = group.tabs.first(where: {
                   $0.id != tabID && $0.kind == targetKind
               }) {
                workspaces[wsIndex].activeGroupID = group.id
                workspaces[wsIndex].mainPaneRoot.selectTab(id: existing.id, in: group.id)
                onStateDidChange()
                if diffCache[existing.id] == nil {
                    loadDiff(
                        for: existing,
                        in: workspace.id,
                        rootURL: workspace.rootURL,
                        turnSnapshot: snapshot
                    )
                }
                return
            }

            var updatedTab: MainTabItem?
            workspaces[wsIndex].mainPaneRoot.updateTab(id: tabID) { item in
                item.kind = targetKind
                item.fileURL = targetURL
                item.title = MainTabItem.defaultTitle(for: targetKind, fileURL: targetURL)
                updatedTab = item
            }
            diffCache.removeValue(forKey: tabID)
            onStateDidChange()
            if let updatedTab {
                loadDiff(
                    for: updatedTab,
                    in: workspace.id,
                    rootURL: workspace.rootURL,
                    turnSnapshot: snapshot
                )
            }

        case .compareFiles, .commitDiff, .pushPreview, .file, .projectTree, .terminal, .pluginView:
            return
        }
    }

    public func loadDiff(
        for tab: MainTabItem,
        in workspaceID: UUID,
        rootURL: URL,
        turnSnapshot: GitTurnSnapshot? = nil
    ) {
        let tabID = tab.id

        switch tab.kind {
        case .diff(let staged):
            guard let fileURL = tab.fileURL,
                  let relPath = PathUtilities.relativePath(for: fileURL, rootURL: rootURL)
            else { return }

            let generation = (loadGenerations[tabID] ?? 0) &+ 1
            loadGenerations[tabID] = generation

            let fetchDiff = fetchWorkingDiff
            let isUntracked = checkIsUntracked
            let untrackedDiff = fetchUntrackedDiff

            Task { [weak self] in
                let result: (diff: GitFileDiff?, resolvedStaged: Bool, isUntracked: Bool) =
                    await Task.detached(priority: .userInitiated) {
                        do {
                            let primaryRaw = try await fetchDiff(rootURL, relPath, staged)
                            if let parsed = GitDiffParser.parseSingle(primaryRaw) {
                                return (parsed, staged, false)
                            }

                            let oppositeStaged = !staged
                            let oppositeRaw = try await fetchDiff(rootURL, relPath, oppositeStaged)
                            if let parsed = GitDiffParser.parseSingle(oppositeRaw) {
                                return (parsed, oppositeStaged, false)
                            }

                            if (try? await isUntracked(rootURL, relPath)) == true {
                                let untrackedRaw = try await untrackedDiff(rootURL, relPath)
                                if let parsed = GitDiffParser.parseSingle(untrackedRaw) {
                                    return (parsed, false, true)
                                }
                            }

                            return (nil, staged, false)
                        } catch {
                            return (nil, staged, false)
                        }
                    }.value
                guard let self,
                      self.loadGenerations[tabID] == generation,
                      self.isTabValid(workspaceID, tabID)
                else { return }
                if result.resolvedStaged != staged {
                    self.onResolvedStaged(workspaceID, tabID, result.resolvedStaged)
                }
                self.diffCache[tabID] = CachedDiffEntry(diff: result.diff, isUntracked: result.isUntracked)
                self.onStateDidChange()
            }

        case .compareFiles(let leftURL, let rightURL):
            let generation = (loadGenerations[tabID] ?? 0) &+ 1
            loadGenerations[tabID] = generation
            let fetchCompare = fetchCompareDiff

            Task { [weak self] in
                let entry: CachedDiffEntry = await Task.detached(priority: .userInitiated) {
                    do {
                        let rawDiff = try await fetchCompare(leftURL, rightURL, rootURL)
                        let parsed = GitDiffParser.parseSingle(rawDiff)
                        return CachedDiffEntry(diff: parsed)
                    } catch {
                        return CachedDiffEntry(
                            diff: nil,
                            errorMessage: "Unable to compare files: \(error.localizedDescription)"
                        )
                    }
                }.value
                guard let self,
                      self.loadGenerations[tabID] == generation,
                      self.isTabValid(workspaceID, tabID)
                else { return }
                self.diffCache[tabID] = entry
                self.onStateDidChange()
            }

        case .commitDiff(let commitHash, _, _, let path):
            let generation = (loadGenerations[tabID] ?? 0) &+ 1
            loadGenerations[tabID] = generation
            let fetchCommit = fetchCommitFileDiff

            Task { [weak self] in
                let entry: CachedDiffEntry = await Task.detached(priority: .userInitiated) {
                    do {
                        let rawDiff = try await fetchCommit(rootURL, commitHash, path)
                        let parsed = GitDiffParser.parseSingle(rawDiff)
                        return CachedDiffEntry(diff: parsed)
                    } catch {
                        return CachedDiffEntry(
                            diff: nil,
                            errorMessage: "Unable to load commit diff: \(error.localizedDescription)"
                        )
                    }
                }.value
                guard let self,
                      self.loadGenerations[tabID] == generation,
                      self.isTabValid(workspaceID, tabID)
                else { return }
                self.diffCache[tabID] = entry
                self.onStateDidChange()
            }

        case .turnDiff(let baselineTreeSHA, let afterTreeSHA, let path):
            let generation = (loadGenerations[tabID] ?? 0) &+ 1
            loadGenerations[tabID] = generation
            let previousPath = turnSnapshot?.files
                .first(where: { $0.path == path })?.previousPath
            let fetchTree = fetchTreeFileDiff

            Task { [weak self] in
                let entry: CachedDiffEntry = await Task.detached(priority: .userInitiated) {
                    do {
                        let rawDiff = try await fetchTree(
                            rootURL,
                            baselineTreeSHA,
                            afterTreeSHA,
                            path,
                            previousPath
                        )
                        let parsed = GitDiffParser.parseSingle(rawDiff)
                        return CachedDiffEntry(diff: parsed)
                    } catch {
                        return CachedDiffEntry(
                            diff: nil,
                            errorMessage: "Unable to load turn diff: \(error.localizedDescription)"
                        )
                    }
                }.value
                guard let self,
                      self.loadGenerations[tabID] == generation,
                      self.isTabValid(workspaceID, tabID)
                else { return }
                self.diffCache[tabID] = entry
                self.onStateDidChange()
            }

        case .pushPreview, .file, .projectTree, .terminal, .pluginView:
            return
        }
    }
}

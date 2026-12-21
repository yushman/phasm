import Foundation
import Testing
@testable import PhasmCore

@MainActor
private final class WorkspaceExclusivityHarness: WorkspaceLifecycleStateStore {
    var currentProject: PhasmProject
    var appState: AppWorkspaceState
    var configs: [UUID: PhasmConfig]
    var sectionHeightRatios: [SidebarSection: Double]
    var focusHistory = FocusHistory()
    var globalConfig: PhasmConfig

    init(
        appState: AppWorkspaceState = AppWorkspaceState(workspaces: [], activeWorkspaceID: nil),
        configs: [UUID: PhasmConfig] = [:],
        sectionHeightRatios: [SidebarSection: Double] = [:],
        globalConfig: PhasmConfig = PhasmConfig()
    ) {
        self.appState = appState
        self.configs = configs
        self.sectionHeightRatios = sectionHeightRatios
        self.globalConfig = globalConfig
        self.currentProject = PhasmProject.snapshot(
            name: "Test Project",
            appState: appState,
            sectionHeightRatios: sectionHeightRatios
        )
    }

    var activeConfig: PhasmConfig {
        guard let wsID = appState.activeWorkspaceID else { return globalConfig }
        return configs[wsID] ?? globalConfig
    }
}

@Suite("Wave 3 Workspace, File Tree & Main-Area Tests")
struct Wave3WorkspaceTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-wave3-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("FileTreeOperations subpath validation and containment")
    func fileTreeSubpathAndContainment() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(FileTreeOperations.validatedRelativeSubpath("src/main.swift") == "src/main.swift")
        #expect(FileTreeOperations.validatedRelativeSubpath("  /nested/ ") == nil)
        #expect(FileTreeOperations.validatedRelativeSubpath("a/../b") == nil)
        #expect(FileTreeOperations.validatedRelativeSubpath("a/./b") == nil)
        #expect(FileTreeOperations.validatedRelativeSubpath("a//b") == nil)
        #expect(FileTreeOperations.validatedRelativeSubpath("   ") == nil)
        #expect(FileTreeOperations.validatedRelativeSubpath("folder/") == "folder")

        let resolvedRoot = root.resolvingSymlinksInPath().path
        let inside = root.appendingPathComponent("nested/new-file.txt")
        let outside = root.deletingLastPathComponent().appendingPathComponent("escape.txt")
        #expect(FileTreeOperations.isStrictlyContained(inside, inResolvedRootPath: resolvedRoot))
        #expect(!FileTreeOperations.isStrictlyContained(root, inResolvedRootPath: resolvedRoot))
        #expect(!FileTreeOperations.isStrictlyContained(outside, inResolvedRootPath: resolvedRoot))
    }

    @Test("FileTreeOperations ancestors, deduplication, targetDirectory, and gitBadge")
    func fileTreeTreeHelpers() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let dirA = root.appendingPathComponent("a", isDirectory: true)
        let dirB = dirA.appendingPathComponent("b", isDirectory: true)
        let fileInB = dirB.appendingPathComponent("file.txt")
        let siblingFile = root.appendingPathComponent("other.txt")
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        try "hello".write(to: fileInB, atomically: true, encoding: .utf8)
        try "world".write(to: siblingFile, atomically: true, encoding: .utf8)

        let ancestors = FileTreeOperations.ancestorDirectories(of: dirB, rootURL: root)
        #expect(ancestors == Set([dirA.standardizedFileURL, dirB.standardizedFileURL]))

        let deduped = FileTreeOperations.deduplicatedTopLevelURLs([fileInB, dirA, dirB, siblingFile])
        #expect(Set(deduped) == Set([dirA, siblingFile]))

        let fileNode = FileTreeNode(url: fileInB, isDirectory: false)
        let dirNode = FileTreeNode(url: dirB, isDirectory: true)
        #expect(FileTreeOperations.targetDirectory(for: fileNode, rootURL: root) == dirB.standardizedFileURL)
        #expect(FileTreeOperations.targetDirectory(for: dirNode, rootURL: root) == dirB.standardizedFileURL)
        #expect(FileTreeOperations.targetDirectory(for: nil, rootURL: root) == root.standardizedFileURL)

        let resolvedRoot = root.resolvingSymlinksInPath().path
        let dirBadge = FileTreeOperations.gitBadge(
            forResolvedPath: dirB.resolvingSymlinksInPath().path,
            isDirectory: true,
            resolvedRootPath: resolvedRoot,
            directoryStatusByRelativePath: ["a/b": .modified],
            statusByRelativePath: [:]
        )
        #expect(dirBadge == FileTreeGitBadge(isDirectoryDot: true, statusKind: .modified))

        let fileEntry = GitStatusEntry(
            path: "a/b/file.txt",
            stagedStatus: .added,
            unstagedStatus: .modified
        )
        let fileBadge = FileTreeOperations.gitBadge(
            forResolvedPath: fileInB.resolvingSymlinksInPath().path,
            isDirectory: false,
            resolvedRootPath: resolvedRoot,
            directoryStatusByRelativePath: [:],
            statusByRelativePath: ["a/b/file.txt": fileEntry]
        )
        #expect(fileBadge == FileTreeGitBadge(isDirectoryDot: false, statusKind: .modified))
    }

    @Test("FileTreeOperations copy, move, duplicate, rename, and trash in temp dir")
    func fileTreeFilesystemMutations() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let dstDir = root.appendingPathComponent("dst", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstDir, withIntermediateDirectories: true)

        let fileA = srcDir.appendingPathComponent("alpha.txt")
        try "alpha".write(to: fileA, atomically: true, encoding: .utf8)

        let copyResult = FileTreeOperations.executePaste(sourceURLs: [fileA], into: dstDir, isMove: false)
        #expect(copyResult.didMutate)
        #expect(copyResult.firstError == nil)
        #expect(copyResult.movedPairs.isEmpty)
        let copiedFile = dstDir.appendingPathComponent("alpha.txt")
        #expect(FileManager.default.fileExists(atPath: copiedFile.path))
        #expect(FileManager.default.fileExists(atPath: fileA.path))

        let dupResult = FileTreeOperations.duplicateItems([copiedFile])
        #expect(dupResult.didMutate)
        #expect(dupResult.firstError == nil)
        let dupFile = dstDir.appendingPathComponent("alpha copy.txt")
        #expect(FileManager.default.fileExists(atPath: dupFile.path))

        let resolvedRoot = root.resolvingSymlinksInPath().path
        let renamedURL = try FileTreeOperations.renameItem(
            at: dupFile,
            to: "beta.txt",
            resolvedRootPath: resolvedRoot
        )
        #expect(renamedURL.lastPathComponent == "beta.txt")
        #expect(FileManager.default.fileExists(atPath: renamedURL.path))
        #expect(!FileManager.default.fileExists(atPath: dupFile.path))

        #expect(throws: Error.self) {
            _ = try FileTreeOperations.renameItem(at: renamedURL, to: "../escape.txt", resolvedRootPath: resolvedRoot)
        }

        let moveResult = FileTreeOperations.executePaste(sourceURLs: [fileA], into: dstDir, isMove: true)
        #expect(moveResult.didMutate)
        #expect(moveResult.movedPairs.count == 1)
        #expect(!FileManager.default.fileExists(atPath: fileA.path))

        let trashResult = FileTreeOperations.trashItems([renamedURL]) { url in
            try FileManager.default.removeItem(at: url)
        }
        #expect(trashResult.trashedURLs == [renamedURL])
        #expect(trashResult.firstError == nil)
        #expect(!FileManager.default.fileExists(atPath: renamedURL.path))

        let missingURL = dstDir.appendingPathComponent("does-not-exist.txt")
        let failedTrash = FileTreeOperations.trashItems([missingURL]) { url in
            try FileManager.default.removeItem(at: url)
        }
        #expect(failedTrash.trashedURLs.isEmpty)
        #expect(failedTrash.firstError != nil)
    }

    @Test("MainAreaState queries, topRightGroupID, drag payload, and insertion clamping")
    func mainAreaStateQueries() throws {
        let state = MainHeaderMoreActionsState(
            pinImportantNotifications: true,
            hasNotifications: true,
            hasAttentionTerminal: false,
            canNavigateBack: true,
            canNavigateForward: false
        )
        #expect(state.groupTabs == true)
        #expect(state.canNavigateBack == true)

        let payload = MainTabDragPayload(tabID: UUID(), sourceGroupID: UUID(), categoryRawValue: MainTabCategory.codeEditors.rawValue)
        let encoded = try JSONEncoder().encode(payload)
        let decoded = try JSONDecoder().decode(MainTabDragPayload.self, from: encoded)
        #expect(decoded == payload)

        let fileURL = URL(fileURLWithPath: "/tmp/example.swift")
        let fileTab = MainTabItem(title: "example.swift", fileURL: fileURL, kind: .file(line: nil))
        let diffTab = MainTabItem(title: "example.swift", fileURL: fileURL, kind: .diff(staged: false))
        let treeTab = MainTabItem(title: "Project", kind: .projectTree)
        let terminalTab = MainTabItem(
            title: "zsh",
            kind: .terminal(TerminalSession(title: "zsh", workingDirectory: URL(fileURLWithPath: "/tmp")))
        )

        #expect(!MainAreaState.isDiffKind(fileTab.kind))
        #expect(MainAreaState.isDiffKind(diffTab.kind))
        #expect(MainAreaState.isDiffKind(.pushPreview))
        #expect(MainAreaState.associatedFileURL(for: fileTab) == fileURL)
        #expect(MainAreaState.associatedFileURL(for: diffTab) == fileURL)
        #expect(MainAreaState.associatedFileURL(for: treeTab) == nil)
        #expect(MainAreaState.associatedFileURL(for: terminalTab) == nil)
        #expect(MainAreaState.canCloseOtherTabs(in: [fileTab, diffTab]))
        #expect(!MainAreaState.canCloseOtherTabs(in: [fileTab]))
        #expect(MainAreaState.canCloseUnmodifiedTabs(in: [fileTab]))

        let leftGroup = MainTabGroup(tabs: [fileTab])
        let topRightGroup = MainTabGroup(tabs: [diffTab])
        let bottomRightGroup = MainTabGroup(tabs: [terminalTab])
        let rightSplit = MainPaneNode.split(
            axis: .horizontal,
            ratio: 0.5,
            first: .tabs(topRightGroup),
            second: .tabs(bottomRightGroup)
        )
        let root = MainPaneNode.split(
            axis: .vertical,
            ratio: 0.5,
            first: .tabs(leftGroup),
            second: rightSplit
        )
        #expect(MainAreaState.topRightGroupID(in: root) == topRightGroup.id)

        let tabs = [treeTab, fileTab, diffTab, terminalTab]
        let dragFile = MainTabDragPayload(tabID: fileTab.id, sourceGroupID: leftGroup.id, categoryRawValue: nil)
        let clamped = MainAreaState.clampedInsertionIndex(
            rawIndex: 4,
            payload: dragFile,
            currentTabs: tabs,
            groupTabsEnabled: true,
            showAgentStatus: false
        )
        #expect(clamped.clampedCategoryBounds == 1...1)
        #expect(clamped.index == 2)
    }

    @Test("SidebarLayoutMath fractions, rebalancing, and height computation")
    func sidebarLayoutMath() {
        let fractions = SidebarLayoutMath.currentVisibleFractions(
            for: [.workspaces, .git],
            actualHeights: [.workspaces: 100, .git: 300],
            splitBoundsHeight: 400,
            didApplyInitialSplitPositions: true,
            visibleSectionWeights: [:],
            sectionHeightRatios: [:]
        )
        #expect(abs((fractions[.workspaces] ?? 0) - 0.25) < 0.001)
        #expect(abs((fractions[.git] ?? 0) - 0.75) < 0.001)

        var ratios: [SidebarSection: Double] = [.workspaces: 0.3, .git: 0.7]
        let afterHide = SidebarLayoutMath.rebalanceWeights(
            oldOrder: [.workspaces, .git],
            newOrder: [.workspaces],
            canonicalOrder: [.workspaces, .git],
            currentFractions: [.workspaces: 0.3, .git: 0.7],
            sectionHeightRatios: &ratios
        )
        #expect(abs((afterHide[.workspaces] ?? 0) - 1.0) < 0.001)
        #expect(abs((ratios[.git] ?? 0) - 0.7) < 0.001)

        let heights = SidebarLayoutMath.computeSectionHeights(
            for: [.workspaces, .git],
            availableHeight: 500,
            visibleSectionWeights: [.workspaces: 0.2, .git: 0.8],
            sectionHeightRatios: [:]
        )
        #expect((heights[.workspaces] ?? 0) >= SidebarLayoutMath.minHeight(for: .workspaces))
        #expect((heights[.git] ?? 0) >= SidebarLayoutMath.minHeight(for: .git))
        #expect(abs(((heights[.workspaces] ?? 0) + (heights[.git] ?? 0)) - 500) < 0.001)

        let tightHeights = SidebarLayoutMath.computeSectionHeights(
            for: [.workspaces, .git],
            availableHeight: 100,
            visibleSectionWeights: [.workspaces: 0.5, .git: 0.5],
            sectionHeightRatios: [:]
        )
        #expect(abs(((tightHeights[.workspaces] ?? 0) + (tightHeights[.git] ?? 0)) - 100) < 0.001)
    }

    @Test("WorkspaceLifecycleCoordinator parseCLIURLs and workspace transitions")
    @MainActor
    func workspaceLifecycleCoordinator() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let existingFile = root.appendingPathComponent("hello.swift")
        try "let x = 1".write(to: existingFile, atomically: true, encoding: .utf8)

        let parsed = WorkspaceLifecycleCoordinator.parseCLIURLs(
            arguments: ["phasm", "--flag", "hello.swift", "missing.swift", root.path],
            currentDirectoryPath: root.path
        )
        #expect(parsed == [existingFile.standardizedFileURL, root.standardizedFileURL])

        let coordinator = WorkspaceLifecycleCoordinator()
        let harness = WorkspaceExclusivityHarness()
        var startedWatchers: [UUID] = []
        var stoppedWatchers: [UUID] = []
        var cleanedTabIDs: [UUID] = []
        var syncCount = 0
        var observedThemes: [PhasmTheme] = []
        var observedProjectNames: [String] = []
        var didMutateInPrepareTerminals = false

        coordinator.callbacks.applyTheme = { theme in
            _ = harness.activeConfig
            observedThemes.append(theme)
        }
        coordinator.callbacks.startWatcherIfNeeded = { id, _ in
            _ = harness.appState.workspaces.count
            startedWatchers.append(id)
        }
        coordinator.callbacks.refreshGitState = { _, _ in
            _ = harness.appState.workspaces.count
        }
        coordinator.callbacks.onAgentControlConfigChanged = {
            _ = harness.configs.count
        }
        coordinator.callbacks.onProjectIdentityChanged = {
            observedProjectNames.append(harness.currentProject.name)
        }
        coordinator.callbacks.prepareRestoredTerminals = {
            if let firstID = harness.appState.workspaces.first?.id {
                harness.appState.updateWorkspace(id: firstID) { ws in
                    ws.tabLimit = 42
                }
                didMutateInPrepareTerminals = true
            }
        }
        coordinator.callbacks.applySectionHeightRatios = { _ in
            _ = harness.sectionHeightRatios
        }
        coordinator.callbacks.applyConfiguredSidebarWidth = {
            _ = harness.appState.sidebarWidth
        }
        coordinator.callbacks.startWatchersAndRefreshWorkspaces = {
            _ = harness.appState.workspaces.count
        }
        coordinator.callbacks.refreshProjectTrees = { _ in
            _ = harness.appState.activeWorkspaceID
        }
        coordinator.callbacks.refreshOpenDiffTabs = { _ in
            _ = harness.appState.activeWorkspaceID
        }
        coordinator.callbacks.stopWatcher = { id in
            _ = harness.appState.workspaces.count
            stoppedWatchers.append(id)
        }
        coordinator.callbacks.cleanupTabs = { ids in
            _ = harness.appState.workspaces.count
            cleanedTabIDs.append(contentsOf: ids)
        }
        coordinator.callbacks.syncUI = {
            _ = harness.activeConfig
            _ = harness.currentProject.name
            syncCount += 1
        }
        coordinator.callbacks.onPostProjectLoad = { _ in
            _ = harness.appState.activeWorkspaceID
        }

        var reloadedTargets: [UUID] = []

        let ws = coordinator.openOrSelectWorkspace(
            root,
            openDefaultTreeIfEmpty: true,
            state: harness,
            globalConfig: harness.globalConfig,
            reloadConfigs: { targets in
                _ = harness.activeConfig
                reloadedTargets.append(contentsOf: targets.map(\.id))
            }
        )

        #expect(harness.appState.activeWorkspaceID == ws.id)
        #expect(startedWatchers == [ws.id])
        #expect(reloadedTargets == [ws.id])
        #expect(observedThemes.count == 1)
        #expect(ws.mainPaneRoot.allTabGroups.flatMap { $0.tabs }.count == 1)

        var openedFileTabID: UUID?
        harness.appState.updateActiveWorkspace { ctx in
            let tab = ctx.openFile(existingFile)
            openedFileTabID = tab.id
        }

        coordinator.handleWatchedChanges([existingFile], in: ws.id, includeWorktrees: false, state: harness)

        let renamedFile = root.appendingPathComponent("renamed.swift")
        coordinator.handleFileTreeRenamedItem(from: existingFile, to: renamedFile, state: harness)
        if let tabID = openedFileTabID {
            #expect(harness.appState.activeWorkspace?.mainPaneRoot.tab(withID: tabID)?.fileURL == renamedFile.standardizedFileURL)
        }

        coordinator.handleFileTreeDeletedItems(at: [renamedFile], state: harness)
        if let tabID = openedFileTabID {
            #expect(cleanedTabIDs.contains(tabID))
            #expect(harness.appState.activeWorkspace?.mainPaneRoot.tab(withID: tabID) == nil)
        }

        coordinator.saveCurrentProjectNow(force: true, state: harness)

        let nextProject = PhasmProject.snapshot(
            name: "Reloaded Project",
            appState: harness.appState,
            sectionHeightRatios: [.workspaces: 0.4, .git: 0.6]
        )
        coordinator.applyLoadedProject(
            nextProject,
            globalConfig: harness.globalConfig,
            state: harness,
            reloadConfigs: { targets in
                _ = harness.activeConfig
                reloadedTargets.append(contentsOf: targets.map(\.id))
            }
        )
        #expect(didMutateInPrepareTerminals)
        #expect(observedProjectNames == ["Reloaded Project"])
        #expect(harness.appState.workspaces.first?.tabLimit == 42)

        coordinator.closeWorkspaceWithoutConfirmation(
            id: ws.id,
            state: harness,
            globalConfig: harness.globalConfig
        )
        #expect(harness.appState.workspaces.isEmpty)
        #expect(stoppedWatchers == [ws.id])
        #expect(harness.configs[ws.id] == nil)
        #expect(syncCount >= 4)
    }

    @Test("DocumentSaveCoordinator dirty tab planning and saving")
    @MainActor
    func documentSaveCoordinator() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let fileURL = root.appendingPathComponent("doc.txt")
        try "initial".write(to: fileURL, atomically: true, encoding: .utf8)

        var workspace = WorkspaceContext(rootURL: root)
        let fileTab = workspace.openFile(fileURL)
        workspace.markTabDirty(id: fileTab.id, isDirty: true)
        let terminalTab = workspace.openTerminal(TerminalSession(title: "zsh", workingDirectory: root))
        let harness = WorkspaceExclusivityHarness(
            appState: AppWorkspaceState(workspaces: [workspace], activeWorkspaceID: workspace.id)
        )

        let dirty = DocumentSaveCoordinator.dirtyFileTabs(in: harness.appState)
        #expect(dirty == [DirtyFileTab(workspaceID: workspace.id, tabID: fileTab.id, fileURL: fileURL.standardizedFileURL)])

        let allTabs = workspace.mainPaneRoot.allTabGroups.flatMap(\.tabs)
        let plan = DocumentSaveCoordinator.planCloseTabs(allTabs, in: workspace.id)
        #expect(plan.dirtyNonScratchTabs.count == 1)
        #expect(plan.dirtyNonScratchTabs.first?.tabID == fileTab.id)
        #expect(plan.terminalSessions.count == 1)
        #expect(terminalTab.id != fileTab.id)

        let coordinator = DocumentSaveCoordinator()
        try coordinator.saveDirtyTabs(
            dirty,
            appState: &harness.appState,
            textProvider: { id in id == fileTab.id ? "updated content" : nil }
        )
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == "updated content")
        #expect(harness.appState.activeWorkspace?.mainPaneRoot.tab(withID: fileTab.id)?.isDirty == false)

        let missingURL = root.appendingPathComponent("missing-dir/doc.txt")
        let failingDirty = [DirtyFileTab(workspaceID: workspace.id, tabID: fileTab.id, fileURL: missingURL)]
        #expect(throws: (any Error).self) {
            try coordinator.saveDirtyTabs(
                failingDirty,
                appState: &harness.appState,
                textProvider: { _ in "will fail" }
            )
        }
        _ = harness.activeConfig
    }

    @Test("FocusAndReferenceCoordinator focus history, reference routing, and notifications")
    @MainActor
    func focusAndReferenceCoordinator() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let fileURL = root.appendingPathComponent("main.swift")
        var workspace = WorkspaceContext(rootURL: root)
        let fileTab = workspace.openFile(fileURL)
        var session = TerminalSession(title: "zsh", workingDirectory: root)
        session.activity = .bell
        let termTab = workspace.openTerminal(session)
        let harness = WorkspaceExclusivityHarness(
            appState: AppWorkspaceState(workspaces: [workspace], activeWorkspaceID: workspace.id)
        )

        let coordinator = FocusAndReferenceCoordinator()

        coordinator.recordCurrentFocusIfNeeded(
            hasFinishedInit: true,
            appState: harness.appState,
            focusHistory: &harness.focusHistory,
            activeLeafIDProvider: { _ in session.id }
        )
        #expect(harness.focusHistory.current?.tabID == termTab.id)
        #expect(harness.focusHistory.current?.terminalLeafID == session.id)

        let fileEntry = FocusHistoryEntry(workspaceID: workspace.id, tabID: fileTab.id, terminalLeafID: nil)
        var replayFlagsDuringCallbacks: [Bool] = []
        let outcome = coordinator.applyFocusHistoryEntry(
            fileEntry,
            mutateAppState: { body in body(&harness.appState) },
            mutateFocusHistory: { body in body(&harness.focusHistory) },
            applyActiveTheme: {
                _ = harness.activeConfig
                replayFlagsDuringCallbacks.append(coordinator.isReplayingFocusHistory)
            },
            syncUI: {
                _ = harness.appState.activeWorkspace?.activeTab?.id
                replayFlagsDuringCallbacks.append(coordinator.isReplayingFocusHistory)
            },
            activeLeafIDProvider: { _ in nil }
        )
        #expect(outcome == .focusedEditor(tabID: fileTab.id))
        #expect(replayFlagsDuringCallbacks == [true, true])
        #expect(!coordinator.isReplayingFocusHistory)
        #expect(harness.appState.activeWorkspace?.activeTab?.id == fileTab.id)

        let termEntry = FocusHistoryEntry(workspaceID: workspace.id, tabID: termTab.id, terminalLeafID: nil)
        let termOutcome = coordinator.applyFocusHistoryEntry(
            termEntry,
            mutateAppState: { body in body(&harness.appState) },
            mutateFocusHistory: { body in body(&harness.focusHistory) },
            applyActiveTheme: { _ = harness.activeConfig },
            syncUI: { _ = harness.appState.activeWorkspace?.activeTab?.id },
            activeLeafIDProvider: { _ in session.id }
        )
        #expect(termOutcome == .focusedTerminal(tabID: termTab.id, leafID: session.id))
        if case .terminal(let updatedSession) = harness.appState.activeWorkspace?.mainPaneRoot.tab(withID: termTab.id)?.kind {
            #expect(updatedSession.activity == .idle)
        } else {
            Issue.record("Expected terminal tab after focus history replay")
        }

        var pasted: [(String, UUID, UUID)] = []
        let selResult = coordinator.sendSelectionToAgent(
            in: harness.appState.activeWorkspace,
            selectionReference: "@main.swift:1-3",
            pasteText: { text, tabID, wsID in
                pasted.append((text, tabID, wsID))
                return true
            }
        )
        #expect(selResult == .sent(text: "@main.swift:1-3", tabID: termTab.id, workspaceID: workspace.id))

        let commitResult = coordinator.sendCommitToAgent(
            in: harness.appState.activeWorkspace,
            shortHash: "abc1234",
            subject: "fix bug",
            fileURL: fileURL,
            line: 12,
            pasteText: { text, tabID, wsID in
                pasted.append((text, tabID, wsID))
                return true
            }
        )
        if case .sent(let text, let tabID, _) = commitResult {
            #expect(text.contains("abc1234"))
            #expect(text.contains("main.swift"))
            #expect(tabID == termTab.id)
        } else {
            Issue.record("Expected commit reference to be sent")
        }

        harness.appState.updateActiveWorkspace { ctx in
            ctx.addReviewComment(
                InlineReviewComment(
                    fileURL: fileURL,
                    relativePath: "main.swift",
                    startLine: 1,
                    endLine: 2,
                    codeSnippet: "let a = 1",
                    body: "rename this"
                )
            )
        }
        let reviewResult = coordinator.sendReviewCommentsToTerminal(
            in: harness.appState.activeWorkspace,
            targetTabID: nil,
            pasteText: { text, tabID, wsID in
                harness.appState.focusTerminal(tabID: tabID, in: wsID)
                pasted.append((text, tabID, wsID))
                return true
            },
            clearComments: { wsID in
                harness.appState.updateWorkspace(id: wsID) { ctx in
                    ctx.clearReviewComments()
                }
            }
        )
        if case .sent(let prompt, let tabID, _) = reviewResult {
            #expect(prompt.contains("rename this"))
            #expect(tabID == termTab.id)
        } else {
            Issue.record("Expected review comments to be sent")
        }
        #expect(harness.appState.activeWorkspace?.reviewComments.isEmpty == true)

        let bus = NotificationEventBus(pinImportantNotifications: false)
        let notif = AppNotification(
            title: "Done",
            sourceLabel: "Agent",
            action: .focusTerminal(workspaceID: workspace.id, tabID: termTab.id)
        )
        bus.publish(notif)
        let activation = coordinator.handleNotificationActivation(notif, notificationBus: bus)
        #expect(activation == .focusTerminal(workspaceID: workspace.id, tabID: termTab.id))
        #expect(bus.notifications.isEmpty)
    }
}

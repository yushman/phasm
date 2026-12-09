import Foundation
import Testing
@testable import PhasmCore

@Suite("Workspace Sidebar Rows")
struct WorkspaceSidebarRowsTests {
    @Test("nests running terminals directly under their owning workspace")
    func nestsTerminalsUnderOwningWorkspace() {
        let wsA = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/alpha"), name: "alpha")
        let wsB = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/beta"), name: "beta")
        let wsC = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/gamma"), name: "gamma")
        let orphanWorkspaceID = UUID()

        let termA1 = makeTerminalWork(workspace: wsA, title: "zsh", cwd: "/tmp/alpha")
        let termA2 = makeTerminalWork(workspace: wsA, title: "claude", cwd: "/tmp/alpha/Sources")
        let termC1 = makeTerminalWork(workspace: wsC, title: "codex", cwd: "/tmp/gamma")
        let orphanTerm = TerminalWorkItem(
            workspaceID: orphanWorkspaceID,
            workspaceName: "orphan",
            tabID: UUID(),
            groupID: UUID(),
            session: TerminalSession(title: "orphan", workingDirectory: URL(fileURLWithPath: "/tmp/orphan"))
        )

        let rows = WorkspaceSidebarBuilder.buildRows(
            workspaces: [wsA, wsB, wsC],
            activeWorkspaceID: wsB.id,
            terminalWorks: [termA1, termC1, termA2, orphanTerm],
            showAgentStatus: false,
            collapsedTerminalTabIDs: []
        )

        #expect(rows == [
            .workspace(WorkspaceRowSnapshot(id: wsA.id, name: "alpha", rootPath: wsA.rootURL.path, isActive: false, hasChildren: true)),
            .terminal(termA1, isExpanded: false),
            .terminal(termA2, isExpanded: false),
            .workspace(WorkspaceRowSnapshot(id: wsB.id, name: "beta", rootPath: wsB.rootURL.path, isActive: true, hasChildren: false)),
            .workspace(WorkspaceRowSnapshot(id: wsC.id, name: "gamma", rootPath: wsC.rootURL.path, isActive: false, hasChildren: true)),
            .terminal(termC1, isExpanded: false),
        ])
    }

    @Test("preserves collapsible subagents under each terminal when agent status is enabled")
    func preservesCollapsibleSubagents() {
        let ws = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/phasm"), name: "phasm")
        let sub1 = AgentSubagentState(id: "sub-1", name: "Planner", status: .working, startedAt: Date(timeIntervalSince1970: 100))
        let sub2 = AgentSubagentState(id: "sub-2", name: "Reviewer", status: .done, startedAt: Date(timeIntervalSince1970: 200))

        let expandedTerm = makeTerminalWork(
            workspace: ws,
            title: "claude",
            cwd: "/tmp/phasm",
            agentState: AgentSessionState(status: .working, subagents: [sub1, sub2])
        )
        let collapsedTerm = makeTerminalWork(
            workspace: ws,
            title: "codex",
            cwd: "/tmp/phasm",
            agentState: AgentSessionState(status: .working, subagents: [sub1])
        )
        let plainTerm = makeTerminalWork(workspace: ws, title: "zsh", cwd: "/tmp/phasm")

        let shownRows = WorkspaceSidebarBuilder.buildRows(
            workspaces: [ws],
            activeWorkspaceID: ws.id,
            terminalWorks: [expandedTerm, collapsedTerm, plainTerm],
            showAgentStatus: true,
            collapsedTerminalTabIDs: [collapsedTerm.tabID]
        )

        #expect(shownRows == [
            .workspace(WorkspaceRowSnapshot(id: ws.id, name: "phasm", rootPath: ws.rootURL.path, isActive: true, hasChildren: true)),
            .terminal(expandedTerm, isExpanded: true),
            .subagent(parentTabID: expandedTerm.tabID, workspaceID: ws.id, subagent: sub1),
            .subagent(parentTabID: expandedTerm.tabID, workspaceID: ws.id, subagent: sub2),
            .terminal(collapsedTerm, isExpanded: false),
            .terminal(plainTerm, isExpanded: false),
        ])

        let hiddenAgentRows = WorkspaceSidebarBuilder.buildRows(
            workspaces: [ws],
            activeWorkspaceID: ws.id,
            terminalWorks: [expandedTerm],
            showAgentStatus: false,
            collapsedTerminalTabIDs: []
        )

        #expect(hiddenAgentRows == [
            .workspace(WorkspaceRowSnapshot(id: ws.id, name: "phasm", rootPath: ws.rootURL.path, isActive: true, hasChildren: true)),
            .terminal(expandedTerm, isExpanded: false),
        ])
    }

    @Test("expands OSC 7501 subagents even when showAgentStatus is false")
    func expandsOSC7501SubagentsWhenAgentStatusDisabled() {
        let ws = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/phasm"), name: "phasm")
        let sub = AgentSubagentState(id: "worker-1", name: "Builder", status: .working, startedAt: Date(timeIntervalSince1970: 300))

        let oscTerm = makeTerminalWork(
            workspace: ws,
            title: "claude",
            cwd: "/tmp/phasm",
            agentState: AgentSessionState(status: .working, subagents: [sub], statusSource: .osc7501)
        )
        let hookTerm = makeTerminalWork(
            workspace: ws,
            title: "codex",
            cwd: "/tmp/phasm",
            agentState: AgentSessionState(status: .working, subagents: [sub], statusSource: .hook)
        )

        let rows = WorkspaceSidebarBuilder.buildRows(
            workspaces: [ws],
            activeWorkspaceID: ws.id,
            terminalWorks: [oscTerm, hookTerm],
            showAgentStatus: false,
            collapsedTerminalTabIDs: []
        )

        #expect(rows == [
            .workspace(WorkspaceRowSnapshot(id: ws.id, name: "phasm", rootPath: ws.rootURL.path, isActive: true, hasChildren: true)),
            .terminal(oscTerm, isExpanded: true),
            .subagent(parentTabID: oscTerm.tabID, workspaceID: ws.id, subagent: sub),
            .terminal(hookTerm, isExpanded: false),
        ])
    }

    @Test("omits workspace name from terminal location detail and shows only differing subdirectory")
    func formatsTerminalLocationDetail() {
        let ws = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/phasm"), name: "phasm")

        let atRoot = makeTerminalWork(workspace: ws, title: "zsh", cwd: "/tmp/phasm")
        let inSubdir = makeTerminalWork(workspace: ws, title: "zsh", cwd: "/tmp/phasm/Sources")
        let atFilesystemRoot = makeTerminalWork(workspace: ws, title: "zsh", cwd: "/")

        #expect(WorkspaceSidebarBuilder.terminalLocationDetail(for: atRoot) == nil)
        #expect(WorkspaceSidebarBuilder.terminalLocationDetail(for: inSubdir) == "Sources")
        #expect(WorkspaceSidebarBuilder.terminalLocationDetail(for: atFilesystemRoot) == nil)
    }

    @Test("resolves active row selection to active terminal or falls back to active workspace")
    func resolvesActiveRowSelection() {
        let wsA = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/alpha"), name: "alpha")
        let wsB = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/beta"), name: "beta")
        let termA = makeTerminalWork(workspace: wsA, title: "zsh", cwd: "/tmp/alpha")
        let termB = makeTerminalWork(workspace: wsB, title: "claude", cwd: "/tmp/beta")

        let rows = WorkspaceSidebarBuilder.buildRows(
            workspaces: [wsA, wsB],
            activeWorkspaceID: wsB.id,
            terminalWorks: [termA, termB]
        )

        // Active terminal in active workspace -> terminal row (index 3)
        #expect(WorkspaceSidebarBuilder.selectedRowIndex(
            in: rows,
            activeWorkspaceID: wsB.id,
            activeTabID: termB.tabID
        ) == 3)

        // Non-terminal active tab in active workspace -> workspace row (index 2)
        #expect(WorkspaceSidebarBuilder.selectedRowIndex(
            in: rows,
            activeWorkspaceID: wsB.id,
            activeTabID: UUID()
        ) == 2)

        // Terminal from another workspace does not steal selection -> falls back to active workspace (index 2)
        #expect(WorkspaceSidebarBuilder.selectedRowIndex(
            in: rows,
            activeWorkspaceID: wsB.id,
            activeTabID: termA.tabID
        ) == 2)

        // Nil activeTabID -> workspace row (index 0)
        #expect(WorkspaceSidebarBuilder.selectedRowIndex(
            in: rows,
            activeWorkspaceID: wsA.id,
            activeTabID: nil
        ) == 0)

        // Nil activeWorkspaceID -> nil
        #expect(WorkspaceSidebarBuilder.selectedRowIndex(
            in: rows,
            activeWorkspaceID: nil,
            activeTabID: termA.tabID
        ) == nil)
    }

    @Test("nests discovered and open linked worktrees with their terminals under the parent workspace")
    func nestsDiscoveredAndOpenLinkedWorktreesWithTerminals() {
        let parent = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/repo"), name: "repo")
        let openChild = WorkspaceContext(
            rootURL: URL(fileURLWithPath: "/tmp/repo-worktrees/feat-open"),
            name: "feat-open",
            parentWorkspaceID: parent.id
        )
        let pendingChild = WorkspaceContext(
            rootURL: URL(fileURLWithPath: "/tmp/repo-worktrees/feat-pending"),
            name: "feat-pending",
            parentWorkspaceID: parent.id
        )
        let other = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/other"), name: "other")

        let parentTerm = makeTerminalWork(workspace: parent, title: "zsh", cwd: "/tmp/repo")
        let childSub = AgentSubagentState(id: "sub-wt", name: "Worker", status: .working, startedAt: Date(timeIntervalSince1970: 500))
        let openChildTerm = makeTerminalWork(
            workspace: openChild,
            title: "claude",
            cwd: "/tmp/repo-worktrees/feat-open",
            agentState: AgentSessionState(status: .working, subagents: [childSub], statusSource: .osc7501)
        )
        let pendingChildTerm = makeTerminalWork(
            workspace: pendingChild,
            title: "zsh",
            cwd: "/tmp/repo-worktrees/feat-pending"
        )

        let discoveredOpen = WorkspaceWorktreeSummary(
            path: URL(fileURLWithPath: "/tmp/repo-worktrees/feat-open"),
            branch: "feat/open",
            dirtyCount: 3,
            ahead: 2,
            behind: 1
        )
        let discoveredClosed = WorkspaceWorktreeSummary(
            path: URL(fileURLWithPath: "/tmp/repo-worktrees/feat-closed"),
            branch: "feat/closed",
            dirtyCount: 0,
            ahead: 1,
            behind: 0
        )
        let discoveredPrunable = WorkspaceWorktreeSummary(
            path: URL(fileURLWithPath: "/tmp/repo-worktrees/stale"),
            branch: "stale",
            isPrunable: true
        )

        let rows = WorkspaceSidebarBuilder.buildRows(
            workspaces: [parent, openChild, pendingChild, other],
            activeWorkspaceID: openChild.id,
            terminalWorks: [parentTerm, openChildTerm, pendingChildTerm],
            showAgentStatus: false,
            collapsedTerminalTabIDs: [],
            worktreesByWorkspace: [
                parent.id: [discoveredOpen, discoveredClosed, discoveredPrunable],
            ]
        )

        #expect(rows == [
            .workspace(WorkspaceRowSnapshot(id: parent.id, name: "repo", rootPath: parent.rootURL.path, isActive: false, hasChildren: true)),
            .terminal(parentTerm, isExpanded: false),
            .worktree(WorktreeRowSnapshot(
                parentWorkspaceID: parent.id,
                workspaceID: openChild.id,
                rootPath: openChild.rootURL.path,
                displayName: "feat/open",
                branch: "feat/open",
                dirtyCount: 3,
                ahead: 2,
                behind: 1,
                isLocked: false,
                isPrunable: false,
                isActive: true
            )),
            .terminal(openChildTerm, isExpanded: true),
            .subagent(parentTabID: openChildTerm.tabID, workspaceID: openChild.id, subagent: childSub),
            .worktree(WorktreeRowSnapshot(
                parentWorkspaceID: parent.id,
                workspaceID: nil,
                rootPath: discoveredClosed.path.path,
                displayName: "feat/closed",
                branch: "feat/closed",
                dirtyCount: 0,
                ahead: 1,
                behind: 0,
                isLocked: false,
                isPrunable: false,
                isActive: false
            )),
            .worktree(WorktreeRowSnapshot(
                parentWorkspaceID: parent.id,
                workspaceID: nil,
                rootPath: discoveredPrunable.path.path,
                displayName: "stale",
                branch: "stale",
                dirtyCount: 0,
                ahead: 0,
                behind: 0,
                isLocked: false,
                isPrunable: true,
                isActive: false
            )),
            .worktree(WorktreeRowSnapshot(
                parentWorkspaceID: parent.id,
                workspaceID: pendingChild.id,
                rootPath: pendingChild.rootURL.path,
                displayName: "feat-pending",
                branch: nil,
                dirtyCount: 0,
                ahead: 0,
                behind: 0,
                isLocked: false,
                isPrunable: false,
                isActive: false
            )),
            .terminal(pendingChildTerm, isExpanded: false),
            .workspace(WorkspaceRowSnapshot(id: other.id, name: "other", rootPath: other.rootURL.path, isActive: false)),
        ])

        if case .worktree(let openSnapshot) = rows[2],
           case .worktree(let closedSnapshot) = rows[5] {
            #expect(openSnapshot.isOpen == true)
            #expect(closedSnapshot.isOpen == false)
        } else {
            Issue.record("Expected worktree rows at indices 2 and 5")
        }
    }

    @Test("selects active worktree row or its active terminal and detects worktree-nested rows")
    func selectsWorktreeRowsAndDetectsNesting() {
        let parent = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/repo"), name: "repo")
        let child = WorkspaceContext(
            rootURL: URL(fileURLWithPath: "/tmp/repo-worktrees/feat-a"),
            name: "feat-a",
            parentWorkspaceID: parent.id
        )
        let parentTerm = makeTerminalWork(workspace: parent, title: "zsh", cwd: "/tmp/repo")
        let childSub = AgentSubagentState(id: "sub-1", name: "Tester", status: .working, startedAt: Date(timeIntervalSince1970: 600))
        let childTerm = makeTerminalWork(
            workspace: child,
            title: "codex",
            cwd: "/tmp/repo-worktrees/feat-a",
            agentState: AgentSessionState(status: .working, subagents: [childSub], statusSource: .osc7501)
        )

        let summary = WorkspaceWorktreeSummary(
            path: URL(fileURLWithPath: "/tmp/repo-worktrees/feat-a"),
            branch: "feat/a"
        )

        let rows = WorkspaceSidebarBuilder.buildRows(
            workspaces: [parent, child],
            activeWorkspaceID: child.id,
            terminalWorks: [parentTerm, childTerm],
            worktreesByWorkspace: [parent.id: [summary]]
        )

        // Expected layout:
        // 0: workspace(parent)
        // 1: terminal(parentTerm)
        // 2: worktree(child)
        // 3: terminal(childTerm)
        // 4: subagent(childSub)
        #expect(WorkspaceSidebarBuilder.selectedRowIndex(
            in: rows,
            activeWorkspaceID: child.id,
            activeTabID: childTerm.tabID
        ) == 3)

        #expect(WorkspaceSidebarBuilder.selectedRowIndex(
            in: rows,
            activeWorkspaceID: child.id,
            activeTabID: nil
        ) == 2)

        #expect(WorkspaceSidebarBuilder.selectedRowIndex(
            in: rows,
            activeWorkspaceID: child.id,
            activeTabID: parentTerm.tabID
        ) == 2)

        #expect(WorkspaceSidebarBuilder.isNestedUnderWorktree(at: 0, in: rows) == false)
        #expect(WorkspaceSidebarBuilder.isNestedUnderWorktree(at: 1, in: rows) == false)
        #expect(WorkspaceSidebarBuilder.isNestedUnderWorktree(at: 2, in: rows) == false)
        #expect(WorkspaceSidebarBuilder.isNestedUnderWorktree(at: 3, in: rows) == true)
        #expect(WorkspaceSidebarBuilder.isNestedUnderWorktree(at: 4, in: rows) == true)
        #expect(WorkspaceSidebarBuilder.isNestedUnderWorktree(at: -1, in: rows) == false)
        #expect(WorkspaceSidebarBuilder.isNestedUnderWorktree(at: 99, in: rows) == false)
    }

    @Test("computes worktree context menu merge and remove eligibility")
    func computesWorktreeContextMenuEligibility() {
        let parentID = UUID()

        let clean = WorktreeRowSnapshot(
            parentWorkspaceID: parentID,
            rootPath: "/tmp/wt-clean",
            displayName: "feat/clean",
            branch: "feat/clean",
            dirtyCount: 0
        )
        let cleanMenu = WorktreeContextMenuModel(worktree: clean, parentBranch: "main")
        #expect(cleanMenu.canOpenTerminal == true)
        #expect(cleanMenu.canLaunchAgent == true)
        #expect(cleanMenu.canMergeAndRemove == true)
        #expect(cleanMenu.mergeMenuTitle == "Merge into main & Remove")
        #expect(cleanMenu.canRemove == true)
        #expect(cleanMenu.requiresForceRemovalConfirmation == false)
        #expect(cleanMenu.canRevealInFinder == true)

        let dirty = WorktreeRowSnapshot(
            parentWorkspaceID: parentID,
            rootPath: "/tmp/wt-dirty",
            displayName: "feat/dirty",
            branch: "feat/dirty",
            dirtyCount: 2
        )
        let dirtyMenu = WorktreeContextMenuModel(worktree: dirty, parentBranch: "main")
        #expect(dirtyMenu.canMergeAndRemove == false)
        #expect(dirtyMenu.canRemove == true)
        #expect(dirtyMenu.requiresForceRemovalConfirmation == true)

        let locked = WorktreeRowSnapshot(
            parentWorkspaceID: parentID,
            rootPath: "/tmp/wt-locked",
            displayName: "feat/locked",
            branch: "feat/locked",
            isLocked: true
        )
        let lockedMenu = WorktreeContextMenuModel(worktree: locked, parentBranch: "main")
        #expect(lockedMenu.requiresForceRemovalConfirmation == true)

        let detached = WorktreeRowSnapshot(
            parentWorkspaceID: parentID,
            rootPath: "/tmp/wt-detached",
            displayName: "wt-detached",
            branch: nil
        )
        #expect(WorktreeContextMenuModel(worktree: detached, parentBranch: "main").canMergeAndRemove == false)

        let sameBranchMenu = WorktreeContextMenuModel(worktree: clean, parentBranch: "feat/clean")
        #expect(sameBranchMenu.canMergeAndRemove == false)

        let noParentBranchMenu = WorktreeContextMenuModel(worktree: clean, parentBranch: "HEAD")
        #expect(noParentBranchMenu.canMergeAndRemove == false)
        #expect(noParentBranchMenu.mergeMenuTitle == "Merge & Remove")

        let detachedParentBranchMenu = WorktreeContextMenuModel(worktree: clean, parentBranch: "(detached)")
        #expect(detachedParentBranchMenu.canMergeAndRemove == false)
        #expect(detachedParentBranchMenu.mergeMenuTitle == "Merge & Remove")

        let prunable = WorktreeRowSnapshot(
            parentWorkspaceID: parentID,
            rootPath: "/tmp/wt-stale",
            displayName: "stale",
            branch: "stale",
            isPrunable: true
        )
        let prunableMenu = WorktreeContextMenuModel(worktree: prunable, parentBranch: "main")
        #expect(prunableMenu.canOpenTerminal == false)
        #expect(prunableMenu.canLaunchAgent == false)
        #expect(prunableMenu.canMergeAndRemove == false)
        #expect(prunableMenu.canRevealInFinder == false)
        #expect(prunableMenu.canRemove == true)
    }

    @Test("deduplicates deleted open worktree behind a symlinked ancestor and preserves nested terminal")
    func deduplicatesDeletedOpenWorktreeBehindSymlink() throws {
        let fm = FileManager.default
        let baseDir = fm.temporaryDirectory.appendingPathComponent("phasm-wt-symlink-\(UUID().uuidString)", isDirectory: true)
        let realContainer = baseDir.appendingPathComponent("real", isDirectory: true)
        let symlinkContainer = baseDir.appendingPathComponent("link", isDirectory: true)
        let realRepo = realContainer.appendingPathComponent("repo", isDirectory: true)
        let realWorktree = realContainer.appendingPathComponent("wt-stale", isDirectory: true)

        try fm.createDirectory(at: realRepo, withIntermediateDirectories: true)
        try fm.createDirectory(at: realWorktree, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: symlinkContainer, withDestinationURL: realContainer)
        defer { try? fm.removeItem(at: baseDir) }

        let symlinkRepo = symlinkContainer.appendingPathComponent("repo", isDirectory: true)
        let symlinkWorktree = symlinkContainer.appendingPathComponent("wt-stale", isDirectory: true)
        let resolvedWorktreeURL = realWorktree.standardizedFileURL.resolvingSymlinksInPath()

        let parent = WorkspaceContext(rootURL: symlinkRepo, name: "repo")
        let child = WorkspaceContext(rootURL: symlinkWorktree, name: "wt-stale", parentWorkspaceID: parent.id)
        let childTerm = makeTerminalWork(workspace: child, title: "zsh", cwd: symlinkWorktree.path)

        try fm.removeItem(at: realWorktree)

        #expect(WorkspaceSidebarBuilder.canonicalPath(for: symlinkWorktree) == resolvedWorktreeURL.path)

        for summaryPath in [resolvedWorktreeURL, symlinkWorktree] {
            let summary = WorkspaceWorktreeSummary(
                path: summaryPath,
                branch: "feat/stale",
                isPrunable: true
            )

            let rows = WorkspaceSidebarBuilder.buildRows(
                workspaces: [parent, child],
                activeWorkspaceID: child.id,
                terminalWorks: [childTerm],
                worktreesByWorkspace: [parent.id: [summary]]
            )

            let worktreeRows = rows.compactMap { row -> WorktreeRowSnapshot? in
                if case .worktree(let snapshot) = row { return snapshot }
                return nil
            }
            #expect(worktreeRows.count == 1)
            #expect(worktreeRows[0].isPrunable == true)
            #expect(worktreeRows[0].workspaceID == child.id)
            #expect(rows == [
                .workspace(WorkspaceRowSnapshot(id: parent.id, name: "repo", rootPath: parent.rootURL.path, isActive: false, hasChildren: true)),
                .worktree(WorktreeRowSnapshot(
                    parentWorkspaceID: parent.id,
                    workspaceID: child.id,
                    rootPath: child.rootURL.path,
                    displayName: "feat/stale",
                    branch: "feat/stale",
                    dirtyCount: 0,
                    ahead: 0,
                    behind: 0,
                    isLocked: false,
                    isPrunable: true,
                    isActive: true
                )),
                .terminal(childTerm, isExpanded: false),
            ])
        }
    }

    @Test("collapses workspaces by omitting child rows while preserving hasChildren and isCollapsed")
    func collapsesWorkspaces() {
        let wsA = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/alpha"), name: "alpha")
        let wsB = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/beta"), name: "beta")
        let termA = makeTerminalWork(workspace: wsA, title: "zsh", cwd: "/tmp/alpha")
        let worktreeA = WorkspaceWorktreeSummary(
            path: URL(fileURLWithPath: "/tmp/alpha-wt"),
            branch: "feat/x"
        )
        let termB = makeTerminalWork(workspace: wsB, title: "zsh", cwd: "/tmp/beta")

        let rows = WorkspaceSidebarBuilder.buildRows(
            workspaces: [wsA, wsB],
            activeWorkspaceID: wsA.id,
            terminalWorks: [termA, termB],
            worktreesByWorkspace: [wsA.id: [worktreeA]],
            collapsedWorkspaceIDs: [wsA.id]
        )

        #expect(rows == [
            .workspace(WorkspaceRowSnapshot(
                id: wsA.id,
                name: "alpha",
                rootPath: wsA.rootURL.path,
                isActive: true,
                isCollapsed: true,
                hasChildren: true
            )),
            .workspace(WorkspaceRowSnapshot(
                id: wsB.id,
                name: "beta",
                rootPath: wsB.rootURL.path,
                isActive: false,
                isCollapsed: false,
                hasChildren: true
            )),
            .terminal(termB, isExpanded: false),
        ])
    }

    @Test("filters out non-agent terminals when showNonAgentTerminals is false")
    func filtersNonAgentTerminals() {
        let ws = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/phasm"), name: "phasm")
        let plainTerm = makeTerminalWork(workspace: ws, title: "zsh", cwd: "/tmp/phasm")
        let cmdAgent = makeTerminalWork(
            workspace: ws,
            title: "Claude",
            cwd: "/tmp/phasm",
            initialCommand: "claude"
        )
        let oscAgent = makeTerminalWork(
            workspace: ws,
            title: "Codex",
            cwd: "/tmp/phasm",
            agentState: AgentSessionState(status: .working, statusSource: .osc7501)
        )
        let extAgent = makeTerminalWork(
            workspace: ws,
            title: "Resumed",
            cwd: "/tmp/phasm",
            externalSessionID: "sess-123"
        )

        let filtered = WorkspaceSidebarBuilder.buildRows(
            workspaces: [ws],
            activeWorkspaceID: ws.id,
            terminalWorks: [plainTerm, cmdAgent, oscAgent, extAgent],
            showAgentStatus: false,
            showNonAgentTerminals: false
        )

        #expect(filtered == [
            .workspace(WorkspaceRowSnapshot(id: ws.id, name: "phasm", rootPath: ws.rootURL.path, isActive: true, hasChildren: true)),
            .terminal(cmdAgent, isExpanded: false),
            .terminal(oscAgent, isExpanded: false),
            .terminal(extAgent, isExpanded: false),
        ])

        let onlyPlainFiltered = WorkspaceSidebarBuilder.buildRows(
            workspaces: [ws],
            activeWorkspaceID: ws.id,
            terminalWorks: [plainTerm],
            showAgentStatus: false,
            showNonAgentTerminals: false
        )
        #expect(onlyPlainFiltered == [
            .workspace(WorkspaceRowSnapshot(id: ws.id, name: "phasm", rootPath: ws.rootURL.path, isActive: true, hasChildren: false)),
        ])
    }

    @Test("computes classic tree guide states across direct terminals, worktrees, and nested subagents")
    func computesTreeGuideStates() {
        let parent = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/repo"), name: "repo")
        let wt1 = WorkspaceContext(
            rootURL: URL(fileURLWithPath: "/tmp/repo-wt-1"),
            name: "wt-1",
            parentWorkspaceID: parent.id
        )
        let wt2 = WorkspaceContext(
            rootURL: URL(fileURLWithPath: "/tmp/repo-wt-2"),
            name: "wt-2",
            parentWorkspaceID: parent.id
        )

        let directSub1 = AgentSubagentState(id: "d1", name: "Planner", status: .working, startedAt: Date(timeIntervalSince1970: 10))
        let directSub2 = AgentSubagentState(id: "d2", name: "Tester", status: .done, startedAt: Date(timeIntervalSince1970: 20))
        let directTerm = makeTerminalWork(
            workspace: parent,
            title: "claude",
            cwd: "/tmp/repo",
            agentState: AgentSessionState(status: .working, subagents: [directSub1, directSub2], statusSource: .osc7501)
        )

        let wtSub = AgentSubagentState(id: "w1", name: "Builder", status: .working, startedAt: Date(timeIntervalSince1970: 30))
        let wt1Term1 = makeTerminalWork(
            workspace: wt1,
            title: "codex",
            cwd: "/tmp/repo-wt-1",
            agentState: AgentSessionState(status: .working, subagents: [wtSub], statusSource: .osc7501)
        )
        let wt1Term2 = makeTerminalWork(workspace: wt1, title: "zsh", cwd: "/tmp/repo-wt-1")

        let rows = WorkspaceSidebarBuilder.buildRows(
            workspaces: [parent, wt1, wt2],
            activeWorkspaceID: parent.id,
            terminalWorks: [directTerm, wt1Term1, wt1Term2],
            worktreesByWorkspace: [
                parent.id: [
                    WorkspaceWorktreeSummary(path: wt1.rootURL, branch: "feat/1"),
                    WorkspaceWorktreeSummary(path: wt2.rootURL, branch: "feat/2"),
                ],
            ]
        )

        // Layout:
        // 0: workspace(parent)       -> nil
        // 1: terminal(directTerm)    -> depth 1, ├, []
        // 2:   subagent(directSub1)  -> depth 2, ├, [true]
        // 3:   subagent(directSub2)  -> depth 2, └, [true]
        // 4: worktree(wt1)           -> depth 1, ├, []
        // 5:   terminal(wt1Term1)    -> depth 2, ├, [true]
        // 6:     subagent(wtSub)     -> depth 3, └, [true, true]
        // 7:   terminal(wt1Term2)    -> depth 2, └, [true]
        // 8: worktree(wt2)           -> depth 1, └, []
        #expect(rows.count == 9)
        #expect(WorkspaceSidebarBuilder.treeGuideState(at: 0, in: rows) == nil)
        #expect(WorkspaceSidebarBuilder.treeGuideState(at: 1, in: rows) == SidebarTreeGuideState(depth: 1, isLastSibling: false, ancestorContinuations: []))
        #expect(WorkspaceSidebarBuilder.treeGuideState(at: 2, in: rows) == SidebarTreeGuideState(depth: 2, isLastSibling: false, ancestorContinuations: [true]))
        #expect(WorkspaceSidebarBuilder.treeGuideState(at: 3, in: rows) == SidebarTreeGuideState(depth: 2, isLastSibling: true, ancestorContinuations: [true]))
        #expect(WorkspaceSidebarBuilder.treeGuideState(at: 4, in: rows) == SidebarTreeGuideState(depth: 1, isLastSibling: false, ancestorContinuations: []))
        #expect(WorkspaceSidebarBuilder.treeGuideState(at: 5, in: rows) == SidebarTreeGuideState(depth: 2, isLastSibling: false, ancestorContinuations: [true]))
        #expect(WorkspaceSidebarBuilder.treeGuideState(at: 6, in: rows) == SidebarTreeGuideState(depth: 3, isLastSibling: true, ancestorContinuations: [true, true]))
        #expect(WorkspaceSidebarBuilder.treeGuideState(at: 7, in: rows) == SidebarTreeGuideState(depth: 2, isLastSibling: true, ancestorContinuations: [true]))
        #expect(WorkspaceSidebarBuilder.treeGuideState(at: 8, in: rows) == SidebarTreeGuideState(depth: 1, isLastSibling: true, ancestorContinuations: []))
    }

    @Test("identifies rows belonging to the active workspace block across direct, worktree, and collapsed workspaces")
    func identifiesActiveWorkspaceBlockRows() {
        let wsA = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/alpha"), name: "alpha")
        let wsB = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/beta"), name: "beta")
        let wtB = WorkspaceContext(
            rootURL: URL(fileURLWithPath: "/tmp/beta-wt"),
            name: "beta-wt",
            parentWorkspaceID: wsB.id
        )
        let wsC = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/gamma"), name: "gamma")

        let termB = makeTerminalWork(workspace: wsB, title: "zsh", cwd: "/tmp/beta")
        let wtSub = AgentSubagentState(id: "sub-1", name: "Worker", status: .working, startedAt: Date(timeIntervalSince1970: 100))
        let wtTerm = makeTerminalWork(
            workspace: wtB,
            title: "claude",
            cwd: "/tmp/beta-wt",
            agentState: AgentSessionState(status: .working, subagents: [wtSub], statusSource: .osc7501)
        )
        let wtSummary = WorkspaceWorktreeSummary(path: wtB.rootURL, branch: "feat/card")

        let rows = WorkspaceSidebarBuilder.buildRows(
            workspaces: [wsA, wsB, wtB, wsC],
            activeWorkspaceID: wsB.id,
            terminalWorks: [termB, wtTerm],
            worktreesByWorkspace: [wsB.id: [wtSummary]]
        )

        // Layout:
        // 0: workspace(wsA)
        // 1: workspace(wsB)
        // 2:   terminal(termB)
        // 3:   worktree(wtB)
        // 4:     terminal(wtTerm)
        // 5:       subagent(wtSub)
        // 6: workspace(wsC)
        #expect(rows.count == 7)

        // Active top-level workspace with children -> true for entire block
        let activeForB = rows.indices.map {
            WorkspaceSidebarBuilder.isInActiveWorkspace(at: $0, in: rows, activeWorkspaceID: wsB.id)
        }
        #expect(activeForB == [false, true, true, true, true, true, false])

        // Active linked worktree -> true for entire parent workspace block
        let activeForWorktree = rows.indices.map {
            WorkspaceSidebarBuilder.isInActiveWorkspace(at: $0, in: rows, activeWorkspaceID: wtB.id)
        }
        #expect(activeForWorktree == [false, true, true, true, true, true, false])

        // Active childless workspace -> true for that workspace row only
        let activeForA = rows.indices.map {
            WorkspaceSidebarBuilder.isInActiveWorkspace(at: $0, in: rows, activeWorkspaceID: wsA.id)
        }
        #expect(activeForA == [true, false, false, false, false, false, false])

        // Collapsed active workspace -> true for the collapsed workspace row
        let collapsedRows = WorkspaceSidebarBuilder.buildRows(
            workspaces: [wsA, wsB, wtB],
            activeWorkspaceID: wsB.id,
            terminalWorks: [termB, wtTerm],
            worktreesByWorkspace: [wsB.id: [wtSummary]],
            collapsedWorkspaceIDs: [wsB.id]
        )
        #expect(WorkspaceSidebarBuilder.isInActiveWorkspace(at: 0, in: collapsedRows, activeWorkspaceID: wsB.id) == false)
        #expect(WorkspaceSidebarBuilder.isInActiveWorkspace(at: 1, in: collapsedRows, activeWorkspaceID: wsB.id) == true)

        // Edge cases: nil activeWorkspaceID and out-of-bounds indices
        #expect(WorkspaceSidebarBuilder.isInActiveWorkspace(at: 0, in: rows, activeWorkspaceID: nil) == false)
        #expect(WorkspaceSidebarBuilder.isInActiveWorkspace(at: -1, in: rows, activeWorkspaceID: wsB.id) == false)
        #expect(WorkspaceSidebarBuilder.isInActiveWorkspace(at: 99, in: rows, activeWorkspaceID: wsB.id) == false)
    }

    private func makeTerminalWork(
        workspace: WorkspaceContext,
        title: String,
        cwd: String,
        agentState: AgentSessionState = AgentSessionState(),
        initialCommand: String? = nil,
        externalSessionID: String? = nil
    ) -> TerminalWorkItem {
        let session = TerminalSession(
            title: title,
            workingDirectory: URL(fileURLWithPath: cwd),
            initialCommand: initialCommand,
            externalSessionID: externalSessionID,
            agentState: agentState
        )
        return TerminalWorkItem(
            workspaceID: workspace.id,
            workspaceName: workspace.name,
            tabID: UUID(),
            groupID: workspace.activeGroupID,
            session: session
        )
    }
}

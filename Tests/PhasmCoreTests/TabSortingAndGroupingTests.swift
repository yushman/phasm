import Foundation
import Testing
@testable import PhasmCore

@Suite("Tab Sorting and Grouping")
struct TabSortingAndGroupingTests {
    private let rootURL = URL(fileURLWithPath: "/tmp/phasm-tabs-test")

    @Test("classifies tabs into canonical categories")
    func classifiesTabCategories() {
        let filesTab = MainTabItem(title: "Files", fileURL: rootURL, kind: .projectTree)
        let cmdAgentTab = MainTabItem(kind: .terminal(TerminalSession(
            title: "Claude",
            workingDirectory: rootURL,
            initialCommand: "claude"
        )))
        let oscAgentTab = MainTabItem(kind: .terminal(TerminalSession(
            title: "OSC",
            workingDirectory: rootURL,
            agentState: AgentSessionState(status: .working, statusSource: .osc7501)
        )))
        let hookAgentTab = MainTabItem(kind: .terminal(TerminalSession(
            title: "Hook",
            workingDirectory: rootURL,
            agentState: AgentSessionState(status: .working, statusSource: .hook)
        )))
        let plainTerminalTab = MainTabItem(kind: .terminal(TerminalSession(
            title: "zsh",
            workingDirectory: rootURL
        )))
        let editorTab = MainTabItem(fileURL: rootURL.appendingPathComponent("main.swift"), kind: .file())
        let diffTab = MainTabItem(fileURL: rootURL.appendingPathComponent("main.swift"), kind: .diff(staged: false))
        let compareTab = MainTabItem(kind: .compareFiles(
            left: rootURL.appendingPathComponent("a.swift"),
            right: rootURL.appendingPathComponent("b.swift")
        ))
        let commitDiffTab = MainTabItem(kind: .commitDiff(commitHash: "abc1234", shortHash: "abc1234", subject: "fix", path: "a.swift"))
        let turnDiffTab = MainTabItem(kind: .turnDiff(baselineTreeSHA: "111", afterTreeSHA: "222", path: "a.swift"))
        let pushPreviewTab = MainTabItem(kind: .pushPreview)

        #expect(filesTab.category(showAgentStatus: false) == .files)
        #expect(cmdAgentTab.category(showAgentStatus: false) == .agents)
        #expect(oscAgentTab.category(showAgentStatus: false) == .agents)
        #expect(hookAgentTab.category(showAgentStatus: false) == .terminals)
        #expect(hookAgentTab.category(showAgentStatus: true) == .agents)
        #expect(plainTerminalTab.category(showAgentStatus: true) == .terminals)
        #expect(editorTab.category(showAgentStatus: false) == .codeEditors)
        #expect(diffTab.category(showAgentStatus: false) == .diffs)
        #expect(compareTab.category(showAgentStatus: false) == .diffs)
        #expect(commitDiffTab.category(showAgentStatus: false) == .diffs)
        #expect(turnDiffTab.category(showAgentStatus: false) == .diffs)
        #expect(pushPreviewTab.category(showAgentStatus: false) == .diffs)
    }

    @Test("sorts tabs stably by category preserving relative order within each category")
    func sortsTabsStably() {
        let diff1 = MainTabItem(fileURL: rootURL.appendingPathComponent("d1.swift"), kind: .diff(staged: false))
        let editor1 = MainTabItem(fileURL: rootURL.appendingPathComponent("e1.swift"), kind: .file())
        let term1 = MainTabItem(kind: .terminal(TerminalSession(title: "zsh 1", workingDirectory: rootURL)))
        let agent1 = MainTabItem(kind: .terminal(TerminalSession(title: "Claude", workingDirectory: rootURL, initialCommand: "claude")))
        let files = MainTabItem(title: "Files", fileURL: rootURL, kind: .projectTree)
        let editor2 = MainTabItem(fileURL: rootURL.appendingPathComponent("e2.swift"), kind: .file())
        let diff2 = MainTabItem(kind: .pushPreview)
        let term2 = MainTabItem(kind: .terminal(TerminalSession(title: "zsh 2", workingDirectory: rootURL)))
        let agent2 = MainTabItem(kind: .terminal(TerminalSession(title: "Codex", workingDirectory: rootURL, initialCommand: "codex")))

        var group = MainTabGroup(tabs: [diff1, editor1, term1, agent1, files, editor2, diff2, term2, agent2])
        group.sortTabs(showAgentStatus: false)

        #expect(group.tabs.map(\.id) == [
            files.id,
            agent1.id,
            agent2.id,
            term1.id,
            term2.id,
            editor1.id,
            editor2.id,
            diff1.id,
            diff2.id,
        ])
    }

    @Test("inserts new tabs into their category range when grouping is enabled")
    func insertsNewTabsIntoCategoryRangeWhenGrouped() {
        var workspace = WorkspaceContext(rootURL: rootURL, groupTabs: true)

        let editor1 = workspace.openFile(rootURL.appendingPathComponent("a.swift"))
        let diff1 = workspace.openDiff(rootURL.appendingPathComponent("a.swift"), staged: false)
        let files = workspace.openProjectTree()
        let term1 = workspace.openTerminal(TerminalSession(title: "zsh 1", workingDirectory: rootURL))
        let agent1 = workspace.openTerminal(TerminalSession(title: "Claude", workingDirectory: rootURL, initialCommand: "claude"))
        let editor2 = workspace.openFile(rootURL.appendingPathComponent("b.swift"))
        let term2 = workspace.openTerminal(TerminalSession(title: "zsh 2", workingDirectory: rootURL))

        #expect(workspace.activeGroup?.tabs.map(\.id) == [
            files.id,
            agent1.id,
            term1.id,
            term2.id,
            editor1.id,
            editor2.id,
            diff1.id,
        ])
    }

    @Test("clamps same-group moveTab to category bounds and inserts cross-group moveTab into category range")
    func clampsMoveTabWhenGrouped() {
        var workspace = WorkspaceContext(rootURL: rootURL, groupTabs: true)
        let group1ID = workspace.activeGroupID

        let files = workspace.openProjectTree()
        let agent1 = workspace.openTerminal(TerminalSession(title: "Claude", workingDirectory: rootURL, initialCommand: "claude"))
        let agent2 = workspace.openTerminal(TerminalSession(title: "Codex", workingDirectory: rootURL, initialCommand: "codex"))
        let editor1 = workspace.openFile(rootURL.appendingPathComponent("a.swift"))
        let editor2 = workspace.openFile(rootURL.appendingPathComponent("b.swift"))

        // Attempting to drag editor2 to index 0 (before Files) clamps to start of codeEditors (index 3)
        let movedEditor = workspace.moveTab(id: editor2.id, from: group1ID, to: group1ID, at: 0)
        #expect(movedEditor)
        #expect(workspace.mainPaneRoot.group(for: group1ID)?.tabs.map(\.id) == [
            files.id,
            agent1.id,
            agent2.id,
            editor2.id,
            editor1.id,
        ])

        // Attempting to drag agent1 past the end clamps to end of agents (index 2)
        let movedAgent = workspace.moveTab(id: agent1.id, from: group1ID, to: group1ID, at: 99)
        #expect(movedAgent)
        #expect(workspace.mainPaneRoot.group(for: group1ID)?.tabs.map(\.id) == [
            files.id,
            agent2.id,
            agent1.id,
            editor2.id,
            editor1.id,
        ])

        // Cross-group move inserts into target group's category range
        let diffInGroup2 = MainTabItem(fileURL: rootURL.appendingPathComponent("x.swift"), kind: .diff(staged: false))
        let group2ID = workspace.splitGroup(id: group1ID, axis: .vertical, newTab: diffInGroup2)
        let filesInGroup2 = workspace.openProjectTree(inGroup: group2ID)

        // Move agent1 into group2 with targetIndex 99 -> lands between filesInGroup2 and diffInGroup2
        let movedAcross = workspace.moveTab(id: agent1.id, from: group1ID, to: group2ID, at: 99)
        #expect(movedAcross)
        #expect(workspace.mainPaneRoot.group(for: group2ID)?.tabs.map(\.id) == [
            filesInGroup2.id,
            agent1.id,
            diffInGroup2.id,
        ])
    }

    @Test("re-groups tabs when a terminal dynamically becomes an agent while grouping is enabled")
    func regroupsWhenTerminalBecomesAgent() {
        var workspace = WorkspaceContext(rootURL: rootURL, groupTabs: true)

        let term1 = workspace.openTerminal(TerminalSession(title: "zsh 1", workingDirectory: rootURL))
        let term2 = workspace.openTerminal(TerminalSession(title: "zsh 2", workingDirectory: rootURL))
        let editor1 = workspace.openFile(rootURL.appendingPathComponent("a.swift"))

        #expect(workspace.activeGroup?.tabs.map(\.id) == [term1.id, term2.id, editor1.id])

        // Promote term2 to an OSC 7501 agent -> moves ahead of plain terminal term1
        _ = workspace.updateTerminalSession(tabID: term2.id) { session in
            session.applyProgramStatus(ProgramStatusReport(state: .working))
        }

        #expect(workspace.activeGroup?.tabs.map(\.id) == [term2.id, term1.id, editor1.id])
    }

    @Test("checks category sort order across groups, splits, and workspaces")
    func checksIsSortedByCategory() {
        let files = MainTabItem(title: "Files", fileURL: rootURL, kind: .projectTree)
        let agent = MainTabItem(kind: .terminal(TerminalSession(title: "Claude", workingDirectory: rootURL, initialCommand: "claude")))
        let hookAgent = MainTabItem(kind: .terminal(TerminalSession(
            title: "Hook",
            workingDirectory: rootURL,
            agentState: AgentSessionState(status: .working, statusSource: .hook)
        )))
        let terminal = MainTabItem(kind: .terminal(TerminalSession(title: "zsh", workingDirectory: rootURL)))
        let editor = MainTabItem(fileURL: rootURL.appendingPathComponent("a.swift"), kind: .file())
        let diff = MainTabItem(fileURL: rootURL.appendingPathComponent("a.swift"), kind: .diff(staged: false))

        let emptyGroup = MainTabGroup(tabs: [])
        #expect(emptyGroup.isSortedByCategory(showAgentStatus: false) == true)

        let sortedGroup = MainTabGroup(tabs: [files, agent, terminal, editor, diff])
        #expect(sortedGroup.isSortedByCategory(showAgentStatus: false) == true)

        let unsortedGroup = MainTabGroup(tabs: [files, editor, terminal, diff])
        #expect(unsortedGroup.isSortedByCategory(showAgentStatus: false) == false)

        // Hook agent after plain terminal: sorted when showAgentStatus == false (both .terminals),
        // unsorted when showAgentStatus == true (hookAgent becomes .agents before .terminals).
        let hookGroup = MainTabGroup(tabs: [terminal, hookAgent])
        #expect(hookGroup.isSortedByCategory(showAgentStatus: false) == true)
        #expect(hookGroup.isSortedByCategory(showAgentStatus: true) == false)

        var splitNode = MainPaneNode.split(
            axis: .vertical,
            ratio: 0.5,
            first: .tabs(sortedGroup),
            second: .tabs(unsortedGroup)
        )
        #expect(splitNode.isSortedByCategory(showAgentStatus: false) == false)
        splitNode.sortTabs(showAgentStatus: false)
        #expect(splitNode.isSortedByCategory(showAgentStatus: false) == true)
    }

    @Test("sorts all workspaces when enabling grouping across multiple workspaces")
    func sortsAllWorkspacesWhenGroupingEnabled() {
        let wsAURL = URL(fileURLWithPath: "/tmp/phasm-tabs-a")
        let wsBURL = URL(fileURLWithPath: "/tmp/phasm-tabs-b")

        var wsA = WorkspaceContext(rootURL: wsAURL, name: "A", groupTabs: false)
        let aDiff = wsA.openDiff(wsAURL.appendingPathComponent("a.swift"), staged: false)
        let aFiles = wsA.openProjectTree()

        var wsB = WorkspaceContext(rootURL: wsBURL, name: "B", groupTabs: false)
        let bEditor = wsB.openFile(wsBURL.appendingPathComponent("b.swift"))
        let bTerm = wsB.openTerminal(TerminalSession(title: "zsh", workingDirectory: wsBURL))
        let bAgent = wsB.openTerminal(TerminalSession(title: "Claude", workingDirectory: wsBURL, initialCommand: "claude"))

        var appState = AppWorkspaceState(workspaces: [wsA, wsB], activeWorkspaceID: wsA.id)
        #expect(appState.workspaces[0].isSortedByCategory() == false)
        #expect(appState.workspaces[1].isSortedByCategory() == false)

        for index in appState.workspaces.indices {
            appState.workspaces[index].groupTabs = true
            if !appState.workspaces[index].isSortedByCategory() {
                appState.workspaces[index].sortTabs()
            }
        }

        #expect(appState.workspaces[0].isSortedByCategory() == true)
        #expect(appState.workspaces[0].activeGroup?.tabs.map(\.id) == [aFiles.id, aDiff.id])
        #expect(appState.workspaces[1].isSortedByCategory() == true)
        #expect(appState.workspaces[1].activeGroup?.tabs.map(\.id) == [bAgent.id, bTerm.id, bEditor.id])
    }
}

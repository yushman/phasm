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
            .workspace(WorkspaceRowSnapshot(id: wsA.id, name: "alpha", rootPath: wsA.rootURL.path, isActive: false)),
            .terminal(termA1, isExpanded: false),
            .terminal(termA2, isExpanded: false),
            .workspace(WorkspaceRowSnapshot(id: wsB.id, name: "beta", rootPath: wsB.rootURL.path, isActive: true)),
            .workspace(WorkspaceRowSnapshot(id: wsC.id, name: "gamma", rootPath: wsC.rootURL.path, isActive: false)),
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
            .workspace(WorkspaceRowSnapshot(id: ws.id, name: "phasm", rootPath: ws.rootURL.path, isActive: true)),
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
            .workspace(WorkspaceRowSnapshot(id: ws.id, name: "phasm", rootPath: ws.rootURL.path, isActive: true)),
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
            .workspace(WorkspaceRowSnapshot(id: ws.id, name: "phasm", rootPath: ws.rootURL.path, isActive: true)),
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

    private func makeTerminalWork(
        workspace: WorkspaceContext,
        title: String,
        cwd: String,
        agentState: AgentSessionState = AgentSessionState()
    ) -> TerminalWorkItem {
        let session = TerminalSession(
            title: title,
            workingDirectory: URL(fileURLWithPath: cwd),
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

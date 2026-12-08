import Foundation
import Testing
@testable import PhasmCore

@Suite("Attention Inbox")
struct AttentionInboxTests {
    private func makeWorkspace(name: String, path: String) -> WorkspaceContext {
        WorkspaceContext(rootURL: URL(fileURLWithPath: path), name: name)
    }

    @Test("urgentAttentionItems includes only needsInput and error, excluding done/working/idle")
    func filtersUrgentOnly() {
        let wsA = makeWorkspace(name: "alpha", path: "/tmp/alpha")
        let wsB = makeWorkspace(name: "beta-wt", path: "/tmp/beta-wt")
        var state = AppWorkspaceState(workspaces: [wsA, wsB])

        var idleTab: MainTabItem!
        var workingTab: MainTabItem!
        var doneTab: MainTabItem!
        var permissionTab: MainTabItem!
        state.updateWorkspace(id: wsA.id) { ctx in
            var sIdle = TerminalSession(title: "shell", workingDirectory: wsA.rootURL)
            sIdle.agentState = AgentSessionState(status: .idle, statusSource: .osc7501)
            idleTab = ctx.openTerminal(sIdle)

            var sWorking = TerminalSession(title: "claude-work", workingDirectory: wsA.rootURL)
            sWorking.agentState = AgentSessionState(status: .working, currentTask: "Building", statusSource: .osc7501)
            workingTab = ctx.openTerminal(sWorking)

            var sDone = TerminalSession(title: "claude-done", workingDirectory: wsA.rootURL)
            sDone.agentState = AgentSessionState(status: .done, currentTask: "All tests pass", statusSource: .osc7501)
            doneTab = ctx.openTerminal(sDone)

            var sPerm = TerminalSession(title: "claude-perm", workingDirectory: wsA.rootURL)
            sPerm.agentState = AgentSessionState(
                status: .needsInput,
                currentTask: "Deploy",
                attentionReason: "Allow bash tool?",
                blockKind: .permission,
                statusSource: .osc7501
            )
            permissionTab = ctx.openTerminal(sPerm)
        }

        var errorTab: MainTabItem!
        var questionTab: MainTabItem!
        state.updateWorkspace(id: wsB.id) { ctx in
            var sErr = TerminalSession(title: "codex-err", workingDirectory: wsB.rootURL)
            sErr.agentState = AgentSessionState(
                status: .error,
                attentionReason: "Rate limit exceeded",
                statusSource: .hook
            )
            errorTab = ctx.openTerminal(sErr)

            var sQuestion = TerminalSession(title: "agy-q", workingDirectory: wsB.rootURL)
            sQuestion.agentState = AgentSessionState(
                status: .needsInput,
                attentionReason: "Which database?",
                blockKind: .question,
                statusSource: .osc7501
            )
            questionTab = ctx.openTerminal(sQuestion)
        }

        _ = (idleTab, workingTab, doneTab)

        let allUrgent = state.urgentAttentionItems(includeHookStatuses: true)
        #expect(allUrgent.count == 3)
        #expect(allUrgent.map(\.tabID) == [permissionTab.id, errorTab.id, questionTab.id])

        #expect(allUrgent[0].workspaceID == wsA.id)
        #expect(allUrgent[0].workspaceName == "alpha")
        #expect(allUrgent[0].terminalTitle == "claude-perm")
        #expect(allUrgent[0].status == .needsInput)
        #expect(allUrgent[0].blockKind == .permission)
        #expect(allUrgent[0].reasonBadge == "Permission")
        #expect(allUrgent[0].detail == "Allow bash tool?")

        #expect(allUrgent[1].workspaceID == wsB.id)
        #expect(allUrgent[1].workspaceName == "beta-wt")
        #expect(allUrgent[1].terminalTitle == "codex-err")
        #expect(allUrgent[1].status == .error)
        #expect(allUrgent[1].blockKind == nil)
        #expect(allUrgent[1].reasonBadge == "Error")
        #expect(allUrgent[1].detail == "Rate limit exceeded")

        #expect(allUrgent[2].reasonBadge == "Question")
        #expect(allUrgent[2].detail == "Which database?")
    }

    @Test("urgentAttentionItems respects OSC 7501 vs hook gating")
    func respectsOSC7501AndHookGating() {
        let ws = makeWorkspace(name: "repo", path: "/tmp/repo")
        var state = AppWorkspaceState(workspaces: [ws])

        var oscAuthTab: MainTabItem!
        var hookBlockedTab: MainTabItem!
        var hookErrorTab: MainTabItem!
        state.updateWorkspace(id: ws.id) { ctx in
            var sOSC = TerminalSession(title: "opencode", workingDirectory: ws.rootURL)
            sOSC.agentState = AgentSessionState(
                status: .needsInput,
                attentionReason: "Sign in required",
                blockKind: .auth,
                statusSource: .osc7501
            )
            oscAuthTab = ctx.openTerminal(sOSC)

            var sHookBlocked = TerminalSession(title: "claude-hook", workingDirectory: ws.rootURL)
            sHookBlocked.agentState = AgentSessionState(
                status: .needsInput,
                attentionReason: "Waiting",
                statusSource: .hook
            )
            hookBlockedTab = ctx.openTerminal(sHookBlocked)

            var sHookErr = TerminalSession(title: "codex-hook", workingDirectory: ws.rootURL)
            sHookErr.agentState = AgentSessionState(
                status: .error,
                attentionReason: "Crash",
                statusSource: .hook
            )
            hookErrorTab = ctx.openTerminal(sHookErr)
        }

        let oscOnly = state.urgentAttentionItems(includeHookStatuses: false)
        #expect(oscOnly.count == 1)
        #expect(oscOnly[0].tabID == oscAuthTab.id)
        #expect(oscOnly[0].reasonBadge == "Auth")

        let all = state.urgentAttentionItems(includeHookStatuses: true)
        #expect(all.map(\.tabID) == [oscAuthTab.id, hookBlockedTab.id, hookErrorTab.id])
        #expect(all[1].reasonBadge == "Needs Input")
    }

    @Test("isFocusTargetAlive validates workspaces, tabs, and terminal split leaves")
    func focusTargetLiveness() {
        let ws = makeWorkspace(name: "repo", path: "/tmp/repo")
        var state = AppWorkspaceState(workspaces: [ws])

        var fileTab: MainTabItem!
        var termTab: MainTabItem!
        var leaf1: UUID!
        var leaf2: UUID!
        state.updateWorkspace(id: ws.id) { ctx in
            fileTab = ctx.openFile(URL(fileURLWithPath: "/tmp/repo/README.md"))
            let session = TerminalSession(title: "zsh", workingDirectory: ws.rootURL)
            leaf1 = session.id
            termTab = ctx.openTerminal(session)
            leaf2 = ctx.splitTerminalLeaf(tabID: termTab.id, targetLeafID: leaf1, axis: .vertical)
        }

        #expect(state.isFocusTargetAlive(FocusHistoryEntry(workspaceID: ws.id, tabID: fileTab.id)))
        #expect(!state.isFocusTargetAlive(FocusHistoryEntry(workspaceID: ws.id, tabID: fileTab.id, terminalLeafID: leaf1)))
        #expect(state.isFocusTargetAlive(FocusHistoryEntry(workspaceID: ws.id, tabID: termTab.id, terminalLeafID: leaf1)))
        #expect(state.isFocusTargetAlive(FocusHistoryEntry(workspaceID: ws.id, tabID: termTab.id, terminalLeafID: leaf2)))
        #expect(state.isFocusTargetAlive(FocusHistoryEntry(workspaceID: ws.id, tabID: termTab.id, terminalLeafID: nil)))
        #expect(!state.isFocusTargetAlive(FocusHistoryEntry(workspaceID: ws.id, tabID: termTab.id, terminalLeafID: UUID())))
        #expect(!state.isFocusTargetAlive(FocusHistoryEntry(workspaceID: UUID(), tabID: fileTab.id)))
        #expect(!state.isFocusTargetAlive(FocusHistoryEntry(workspaceID: ws.id, tabID: UUID())))
    }
}

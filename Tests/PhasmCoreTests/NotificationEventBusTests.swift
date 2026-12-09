import Foundation
import Testing
@testable import PhasmCore

@Suite("NotificationEventBus and Agent Sync")
struct NotificationEventBusTests {
    private func makeWorkspace(name: String, path: String) -> WorkspaceContext {
        WorkspaceContext(rootURL: URL(fileURLWithPath: path), name: name)
    }

    @Test("syncAgentNotifications deduplicates urgent terminals, suppresses dismissed signatures until new urgent transition, and auto-clears on recovery")
    func agentSyncLifecycle() throws {
        let ws = makeWorkspace(name: "alpha", path: "/tmp/alpha")
        var state = AppWorkspaceState(workspaces: [ws])
        let t0 = Date(timeIntervalSince1970: 10_000)

        var tabID: UUID!
        var sessionID: UUID!
        state.updateWorkspace(id: ws.id) { ctx in
            var session = TerminalSession(title: "claude", workingDirectory: ws.rootURL)
            sessionID = session.id
            session.agentState = AgentSessionState(
                status: .needsInput,
                currentTask: "Deploy",
                attentionReason: "Allow bash tool?",
                updatedAt: t0,
                blockKind: .permission,
                statusSource: .osc7501
            )
            tabID = ctx.openTerminal(session).id
        }

        var store = AppNotificationStore()
        let firstChanged = store.syncAgentNotifications(from: state, includeHookStatuses: true, now: t0)
        #expect(firstChanged)
        #expect(store.count == 1)

        let notification = try #require(store.notifications.first)
        #expect(notification.source == .agent)
        #expect(notification.sourceLabel == "alpha")
        #expect(notification.severity == .warning)
        #expect(notification.kind == .important)
        #expect(notification.dedupeKey == AppNotificationStore.agentDedupeKey(workspaceID: ws.id, tabID: tabID))
        #expect(notification.action == .focusTerminal(workspaceID: ws.id, tabID: tabID))
        #expect(notification.body == "Allow bash tool?")
        #expect(notification.badge == "Permission")

        // Repeated sync with unchanged urgent state does not duplicate or churn ID.
        let secondChanged = store.syncAgentNotifications(from: state, includeHookStatuses: true, now: t0.addingTimeInterval(1))
        #expect(!secondChanged)
        #expect(store.count == 1)
        #expect(store.notifications.first?.id == notification.id)

        // Dismissing suppresses the same urgent signature across subsequent syncs.
        let dismissed = store.dismiss(id: notification.id)
        #expect(dismissed?.id == notification.id)
        #expect(store.isEmpty)

        let suppressedChanged = store.syncAgentNotifications(from: state, includeHookStatuses: true, now: t0.addingTimeInterval(2))
        #expect(!suppressedChanged)
        #expect(store.isEmpty)

        // Transitioning to a new urgent state (error) breaks suppression and publishes a new notification.
        let t1 = t0.addingTimeInterval(5)
        _ = state.applyProgramStatus(
            ProgramStatusReport(state: .error, message: "Rate limit exceeded", timestamp: t1),
            matchingSessionID: sessionID
        )
        let errorChanged = store.syncAgentNotifications(from: state, includeHookStatuses: true, now: t1)
        #expect(errorChanged)
        #expect(store.count == 1)
        #expect(store.notifications.first?.severity == .error)
        #expect(store.notifications.first?.body == "Rate limit exceeded")
        #expect(store.hasError)

        // Recovering to working auto-clears the persistent agent notification.
        let t2 = t0.addingTimeInterval(10)
        _ = state.applyProgramStatus(
            ProgramStatusReport(state: .working, message: "Retrying", timestamp: t2),
            matchingSessionID: sessionID
        )
        let recoveredChanged = store.syncAgentNotifications(from: state, includeHookStatuses: true, now: t2)
        #expect(recoveredChanged)
        #expect(store.isEmpty)
        #expect(!store.hasError)
    }

    @Test("clearAll suppresses active agent signatures until recovery or new urgent state")
    func clearAllSuppressesUntilRecovery() {
        let ws = makeWorkspace(name: "alpha", path: "/tmp/alpha")
        var state = AppWorkspaceState(workspaces: [ws])
        let t0 = Date(timeIntervalSince1970: 20_000)

        var sessionID: UUID!
        state.updateWorkspace(id: ws.id) { ctx in
            var session = TerminalSession(title: "codex", workingDirectory: ws.rootURL)
            sessionID = session.id
            session.agentState = AgentSessionState(
                status: .needsInput,
                attentionReason: "Which DB?",
                updatedAt: t0,
                blockKind: .question,
                statusSource: .osc7501
            )
            _ = ctx.openTerminal(session)
        }

        var store = AppNotificationStore()
        _ = store.syncAgentNotifications(from: state, includeHookStatuses: true, now: t0)
        #expect(store.count == 1)

        store.clearAll()
        #expect(store.isEmpty)

        // Still suppressed on next sync with identical signature.
        let resync = store.syncAgentNotifications(from: state, includeHookStatuses: true, now: t0.addingTimeInterval(1))
        #expect(!resync)
        #expect(store.isEmpty)

        // Recover to idle, then return to the same urgent state -> should reappear.
        _ = state.applyProgramStatus(
            ProgramStatusReport(state: .idle, timestamp: t0.addingTimeInterval(2)),
            matchingSessionID: sessionID
        )
        _ = store.syncAgentNotifications(from: state, includeHookStatuses: true, now: t0.addingTimeInterval(2))

        _ = state.applyProgramStatus(
            ProgramStatusReport(state: .blocked, blockKind: .question, message: "Which DB?", timestamp: t0),
            matchingSessionID: sessionID
        )
        let reappeared = store.syncAgentNotifications(from: state, includeHookStatuses: true, now: t0.addingTimeInterval(3))
        #expect(reappeared)
        #expect(store.count == 1)
    }

    @Test("syncAgentNotifications respects OSC 7501 vs hook gating")
    func respectsOSC7501VsHookGating() {
        let ws = makeWorkspace(name: "repo", path: "/tmp/repo")
        var state = AppWorkspaceState(workspaces: [ws])
        let t0 = Date(timeIntervalSince1970: 30_000)

        var oscTabID: UUID!
        var hookTabID: UUID!
        state.updateWorkspace(id: ws.id) { ctx in
            var oscSession = TerminalSession(title: "opencode", workingDirectory: ws.rootURL)
            oscSession.agentState = AgentSessionState(
                status: .needsInput,
                attentionReason: "Sign in",
                updatedAt: t0,
                blockKind: .auth,
                statusSource: .osc7501
            )
            oscTabID = ctx.openTerminal(oscSession).id

            var hookSession = TerminalSession(title: "claude-hook", workingDirectory: ws.rootURL)
            hookSession.agentState = AgentSessionState(
                status: .error,
                attentionReason: "Hook error",
                updatedAt: t0,
                statusSource: .hook
            )
            hookTabID = ctx.openTerminal(hookSession).id
        }

        var store = AppNotificationStore()
        _ = store.syncAgentNotifications(from: state, includeHookStatuses: false, now: t0)
        #expect(store.count == 1)
        #expect(store.notifications.first?.dedupeKey == AppNotificationStore.agentDedupeKey(workspaceID: ws.id, tabID: oscTabID))

        _ = store.syncAgentNotifications(from: state, includeHookStatuses: true, now: t0)
        #expect(store.count == 2)
        let keys = Set(store.notifications.compactMap(\.dedupeKey))
        #expect(keys == Set([
            AppNotificationStore.agentDedupeKey(workspaceID: ws.id, tabID: oscTabID),
            AppNotificationStore.agentDedupeKey(workspaceID: ws.id, tabID: hookTabID),
        ]))

        // Disabling hook statuses removes the hook notification while preserving OSC 7501.
        _ = store.syncAgentNotifications(from: state, includeHookStatuses: false, now: t0)
        #expect(store.count == 1)
        #expect(store.notifications.first?.dedupeKey == AppNotificationStore.agentDedupeKey(workspaceID: ws.id, tabID: oscTabID))
    }

    @Test("NotificationEventBus notifies subscribers, respects unsubscribe, auto-expires common notifications, and handles pinImportantNotifications toggling")
    @MainActor
    func eventBusSubscribersAndAutoExpiration() async {
        let bus = NotificationEventBus()
        var snapshots: [[UUID]] = []

        let token = bus.subscribe { store in
            snapshots.append(store.notifications.map(\.id))
        }

        let common = AppNotification(
            title: "Git pushed",
            source: .git,
            severity: .success,
            kind: .common(duration: 0.05)
        )
        let published = bus.publish(common)
        #expect(published)
        #expect(bus.count == 1)
        #expect(snapshots == [[common.id]])

        // Wait for common auto-expiration timer to fire.
        try? await Task.sleep(nanoseconds: 150_000_000)
        #expect(bus.isEmpty)
        #expect(snapshots == [[common.id], []])

        // Unsubscribe stops further callbacks.
        bus.unsubscribe(token)
        let afterUnsub = AppNotification(title: "Important", kind: .important)
        _ = bus.publish(afterUnsub)
        #expect(bus.count == 1)
        #expect(bus.notifications.first?.expiresAt == nil)
        #expect(snapshots.count == 2)

        // Switching pinImportantNotifications true -> false schedules expiration without wiping immediately
        bus.setPinImportantNotifications(false)
        #expect(!bus.pinImportantNotifications)
        #expect(bus.count == 1)
        #expect(bus.notifications.first?.expiresAt != nil)

        // Switching false -> true re-pins the visible important notification
        bus.setPinImportantNotifications(true)
        #expect(bus.pinImportantNotifications)
        #expect(bus.count == 1)
        #expect(bus.notifications.first?.expiresAt == nil)

        bus.invalidate()
    }

    @Test("unpinned important agent notification auto-expires without re-appearing until re-pinned or new urgent transition")
    func unpinnedAgentNotificationLifecycle() throws {
        let ws = makeWorkspace(name: "alpha", path: "/tmp/alpha")
        var state = AppWorkspaceState(workspaces: [ws])
        let t0 = Date(timeIntervalSince1970: 50_000)

        state.updateWorkspace(id: ws.id) { ctx in
            var session = TerminalSession(title: "claude", workingDirectory: ws.rootURL)
            session.agentState = AgentSessionState(
                status: .needsInput,
                attentionReason: "Allow swift test?",
                updatedAt: t0,
                blockKind: .permission,
                statusSource: .osc7501
            )
            _ = ctx.openTerminal(session)
        }

        var store = AppNotificationStore(pinImportantNotifications: false)
        let initialChanged = store.syncAgentNotifications(from: state, includeHookStatuses: true, now: t0)
        #expect(initialChanged)
        #expect(store.count == 1)
        let initial = try #require(store.notifications.first)
        #expect(initial.expiresAt == t0.addingTimeInterval(AppNotificationKind.defaultDuration))

        // Auto-expires after defaultDuration
        let expired = store.pruneExpired(now: t0.addingTimeInterval(AppNotificationKind.defaultDuration))
        #expect(expired.map(\.id) == [initial.id])
        #expect(store.isEmpty)

        // Subsequent sync with unchanged state does not re-publish while unpinned
        let resyncUnpinned = store.syncAgentNotifications(from: state, includeHookStatuses: true, now: t0.addingTimeInterval(6))
        #expect(!resyncUnpinned)
        #expect(store.isEmpty)

        // Re-enabling pinImportantNotifications allows active urgent agent to re-sync as pinned
        store.setPinImportantNotifications(true, now: t0.addingTimeInterval(7))
        let resyncPinned = store.syncAgentNotifications(from: state, includeHookStatuses: true, now: t0.addingTimeInterval(7))
        #expect(resyncPinned)
        #expect(store.count == 1)
        #expect(store.notifications.first?.expiresAt == nil)
    }

    @Test("workspaceSourceLabels formats workspace + branch/worktree and updates active agent notifications in place")
    func workspaceSourceLabelsAndInPlaceUpdate() throws {
        let parent = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/phasm"), name: "phasm")
        let worktree = WorkspaceContext(
            rootURL: URL(fileURLWithPath: "/tmp/phasm-worktrees/fix-scroll"),
            name: "fix-scroll",
            parentWorkspaceID: parent.id
        )
        let plain = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/notes"), name: "notes")

        let gitStatuses: [UUID: GitRepositoryStatus] = [
            parent.id: GitRepositoryStatus(branch: GitBranchStatus(head: "main"), entries: []),
            worktree.id: GitRepositoryStatus(branch: GitBranchStatus(head: "fix/diff-scroll"), entries: []),
        ]

        let labels = AppNotificationStore.workspaceSourceLabels(
            for: [parent, worktree, plain],
            gitStatuses: gitStatuses
        )
        #expect(labels[parent.id] == "phasm · main")
        #expect(labels[worktree.id] == "phasm · fix/diff-scroll")
        #expect(labels[plain.id] == "notes")

        // Detached HEAD or missing gitStatus on worktree falls back to worktree summary / directory name.
        let worktreeSummary = WorkspaceWorktreeSummary(
            path: worktree.rootURL,
            branch: "feat/sidebar"
        )
        let fallbackLabels = AppNotificationStore.workspaceSourceLabels(
            for: [parent, worktree],
            gitStatuses: [
                parent.id: GitRepositoryStatus(branch: GitBranchStatus(head: "(detached)"), entries: []),
            ],
            worktreesByWorkspace: [parent.id: [worktreeSummary]]
        )
        #expect(fallbackLabels[parent.id] == "phasm")
        #expect(fallbackLabels[worktree.id] == "phasm · feat/sidebar")

        // Active agent notification updates sourceLabel in place when git status arrives.
        var state = AppWorkspaceState(workspaces: [parent])
        let t0 = Date(timeIntervalSince1970: 40_000)
        state.updateWorkspace(id: parent.id) { ctx in
            var session = TerminalSession(title: "Claude Code", workingDirectory: parent.rootURL)
            session.agentState = AgentSessionState(
                status: .needsInput,
                attentionReason: "Run tests?",
                updatedAt: t0,
                blockKind: .permission,
                statusSource: .osc7501
            )
            _ = ctx.openTerminal(session)
        }

        var store = AppNotificationStore()
        _ = store.syncAgentNotifications(from: state, includeHookStatuses: true, now: t0)
        let initial = try #require(store.notifications.first)
        #expect(initial.sourceLabel == "phasm")

        let updated = store.syncAgentNotifications(
            from: state,
            includeHookStatuses: true,
            workspaceSourceLabels: [parent.id: "phasm · main"],
            now: t0
        )
        #expect(updated)
        #expect(store.notifications.first?.id == initial.id)
        #expect(store.notifications.first?.sourceLabel == "phasm · main")
    }
}

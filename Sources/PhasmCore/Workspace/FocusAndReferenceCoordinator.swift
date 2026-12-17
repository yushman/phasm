import Foundation

public enum ReferenceSendResult: Sendable, Equatable {
    case sent(text: String, tabID: UUID, workspaceID: UUID)
    case noOpenTerminal
    case unavailable
}

public enum NotificationActivationResult: Sendable, Equatable {
    case focusTerminal(workspaceID: UUID, tabID: UUID)
    case openGitConsole
    case none
}

public enum FocusHistoryApplyOutcome: Sendable, Equatable {
    case focusedTerminal(tabID: UUID, leafID: UUID?)
    case focusedEditor(tabID: UUID)
    case focusedOther
    case skipped
}

@MainActor
public final class FocusAndReferenceCoordinator {
    public private(set) var isReplayingFocusHistory = false

    public init() {}

    public func recordCurrentFocusIfNeeded(
        hasFinishedInit: Bool,
        appState: AppWorkspaceState,
        focusHistory: inout FocusHistory,
        activeLeafIDProvider: (UUID) -> UUID?
    ) {
        guard hasFinishedInit,
              !isReplayingFocusHistory,
              let workspace = appState.activeWorkspace,
              let activeTab = workspace.activeTab else {
            return
        }
        let leafID: UUID?
        if case .terminal(let session) = activeTab.kind {
            leafID = activeLeafIDProvider(activeTab.id)
                ?? session.splitRoot.leafSessionIDs.first
        } else {
            leafID = nil
        }
        focusHistory.record(
            FocusHistoryEntry(
                workspaceID: workspace.id,
                tabID: activeTab.id,
                terminalLeafID: leafID
            )
        )
    }

    @discardableResult
    public func applyFocusHistoryEntry(
        _ entry: FocusHistoryEntry,
        appState: inout AppWorkspaceState,
        focusHistory: inout FocusHistory,
        clearTerminalBell: (UUID) -> Void,
        applyActiveTheme: () -> Void,
        syncUI: () -> Void,
        activeLeafIDProvider: (UUID) -> UUID?
    ) -> FocusHistoryApplyOutcome {
        guard let wsIndex = appState.workspaces.firstIndex(where: { $0.id == entry.workspaceID }) else {
            return .skipped
        }
        isReplayingFocusHistory = true
        defer { isReplayingFocusHistory = false }

        appState.selectWorkspace(id: entry.workspaceID)
        var targetTab: MainTabItem?
        for group in appState.workspaces[wsIndex].mainPaneRoot.allTabGroups {
            if let tab = group.tabs.first(where: { $0.id == entry.tabID }) {
                appState.workspaces[wsIndex].mainPaneRoot.selectTab(id: entry.tabID, in: group.id)
                appState.workspaces[wsIndex].activeGroupID = group.id
                targetTab = tab
                break
            }
        }
        guard let targetTab else { return .skipped }

        if case .terminal = targetTab.kind {
            appState.workspaces[wsIndex].recordFocusedTerminal(tabID: targetTab.id)
            _ = appState.clearDoneAgentStatus(tabID: targetTab.id)
            clearTerminalBell(targetTab.id)
        }

        applyActiveTheme()
        syncUI()

        switch targetTab.kind {
        case .terminal(let session):
            let resolvedLeafID = entry.terminalLeafID
                ?? activeLeafIDProvider(targetTab.id)
                ?? session.splitRoot.leafSessionIDs.first
            if entry.terminalLeafID == nil, let resolvedLeafID {
                focusHistory.replaceCurrent(
                    FocusHistoryEntry(
                        workspaceID: entry.workspaceID,
                        tabID: targetTab.id,
                        terminalLeafID: resolvedLeafID
                    )
                )
            }
            return .focusedTerminal(tabID: targetTab.id, leafID: resolvedLeafID)
        case .file:
            return .focusedEditor(tabID: targetTab.id)
        default:
            return .focusedOther
        }
    }

    @discardableResult
    public func sendSelectionToAgent(
        in workspace: WorkspaceContext?,
        selectionReference: String?,
        pasteText: (String, UUID, UUID) -> Bool
    ) -> ReferenceSendResult {
        guard let workspace, let reference = selectionReference else {
            return .unavailable
        }
        guard let targetTabID = workspace.preferredTerminalTabID() else {
            return .noOpenTerminal
        }
        _ = pasteText(reference, targetTabID, workspace.id)
        return .sent(text: reference, tabID: targetTabID, workspaceID: workspace.id)
    }

    @discardableResult
    public func sendCommitToAgent(
        in workspace: WorkspaceContext?,
        shortHash: String,
        subject: String,
        fileURL: URL? = nil,
        line: Int? = nil,
        pasteText: (String, UUID, UUID) -> Bool
    ) -> ReferenceSendResult {
        guard let workspace else { return .unavailable }
        let reference: String
        if let fileURL {
            reference = InlineReviewFormatter.formatCommitFileReference(
                fileURL: fileURL,
                workspaceRoot: workspace.rootURL,
                lineRange: line.map { $0...$0 },
                shortHash: shortHash,
                subject: subject
            )
        } else {
            reference = InlineReviewFormatter.formatCommitReference(
                shortHash: shortHash,
                subject: subject
            )
        }
        guard let targetTabID = workspace.preferredTerminalTabID() else {
            return .noOpenTerminal
        }
        _ = pasteText(reference, targetTabID, workspace.id)
        return .sent(text: reference, tabID: targetTabID, workspaceID: workspace.id)
    }

    @discardableResult
    public func sendReviewCommentsToTerminal(
        in appState: inout AppWorkspaceState,
        targetTabID: UUID?,
        pasteText: (String, UUID, UUID) -> Bool
    ) -> ReferenceSendResult {
        guard let workspace = appState.activeWorkspace,
              let prompt = InlineReviewFormatter.formatReviewPrompt(comments: workspace.reviewComments) else {
            return .unavailable
        }
        guard let resolvedTabID = targetTabID ?? workspace.preferredTerminalTabID() else {
            return .noOpenTerminal
        }
        if pasteText(prompt, resolvedTabID, workspace.id) {
            appState.updateWorkspace(id: workspace.id) { context in
                context.clearReviewComments()
            }
            return .sent(text: prompt, tabID: resolvedTabID, workspaceID: workspace.id)
        }
        return .unavailable
    }

    public func handleNotificationActivation(
        _ notification: AppNotification,
        notificationBus: NotificationEventBus
    ) -> NotificationActivationResult {
        notificationBus.dismiss(id: notification.id)
        switch notification.action {
        case .focusTerminal(let workspaceID, let tabID):
            return .focusTerminal(workspaceID: workspaceID, tabID: tabID)
        case .openGitConsole:
            return .openGitConsole
        case .none:
            return .none
        }
    }
}

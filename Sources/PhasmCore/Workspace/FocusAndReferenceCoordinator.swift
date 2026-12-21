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
        mutateAppState: ((inout AppWorkspaceState) -> Void) -> Void,
        mutateFocusHistory: ((inout FocusHistory) -> Void) -> Void,
        applyActiveTheme: () -> Void,
        syncUI: () -> Void,
        activeLeafIDProvider: (UUID) -> UUID?
    ) -> FocusHistoryApplyOutcome {
        isReplayingFocusHistory = true
        defer { isReplayingFocusHistory = false }

        var resolvedTargetTab: MainTabItem?
        mutateAppState { appState in
            guard let wsIndex = appState.workspaces.firstIndex(where: { $0.id == entry.workspaceID }) else {
                return
            }
            appState.selectWorkspace(id: entry.workspaceID)
            var foundTab: MainTabItem?
            for group in appState.workspaces[wsIndex].mainPaneRoot.allTabGroups {
                if let tab = group.tabs.first(where: { $0.id == entry.tabID }) {
                    appState.workspaces[wsIndex].mainPaneRoot.selectTab(id: entry.tabID, in: group.id)
                    appState.workspaces[wsIndex].activeGroupID = group.id
                    foundTab = tab
                    break
                }
            }
            guard let foundTab else { return }

            if case .terminal = foundTab.kind {
                appState.workspaces[wsIndex].recordFocusedTerminal(tabID: foundTab.id)
                _ = appState.clearDoneAgentStatus(tabID: foundTab.id)
                _ = TerminalSessionEventReducer.clearBell(tabID: foundTab.id, in: &appState)
            }
            resolvedTargetTab = foundTab
        }

        guard let targetTab = resolvedTargetTab else { return .skipped }

        applyActiveTheme()
        syncUI()

        switch targetTab.kind {
        case .terminal(let session):
            let resolvedLeafID = entry.terminalLeafID
                ?? activeLeafIDProvider(targetTab.id)
                ?? session.splitRoot.leafSessionIDs.first
            if entry.terminalLeafID == nil, let resolvedLeafID {
                mutateFocusHistory { focusHistory in
                    focusHistory.replaceCurrent(
                        FocusHistoryEntry(
                            workspaceID: entry.workspaceID,
                            tabID: targetTab.id,
                            terminalLeafID: resolvedLeafID
                        )
                    )
                }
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
        in workspace: WorkspaceContext?,
        targetTabID: UUID?,
        pasteText: (String, UUID, UUID) -> Bool,
        clearComments: (UUID) -> Void
    ) -> ReferenceSendResult {
        guard let workspace,
              let prompt = InlineReviewFormatter.formatReviewPrompt(comments: workspace.reviewComments) else {
            return .unavailable
        }
        guard let resolvedTabID = targetTabID ?? workspace.preferredTerminalTabID() else {
            return .noOpenTerminal
        }
        if pasteText(prompt, resolvedTabID, workspace.id) {
            clearComments(workspace.id)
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

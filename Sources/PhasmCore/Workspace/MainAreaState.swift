import Foundation

public struct MainHeaderMoreActionsState: Sendable, Equatable {
    public let pinImportantNotifications: Bool
    public let hasNotifications: Bool
    public let hasAttentionTerminal: Bool
    public let canNavigateBack: Bool
    public let canNavigateForward: Bool
    public let groupTabs: Bool

    public init(
        pinImportantNotifications: Bool,
        hasNotifications: Bool,
        hasAttentionTerminal: Bool,
        canNavigateBack: Bool,
        canNavigateForward: Bool,
        groupTabs: Bool = true
    ) {
        self.pinImportantNotifications = pinImportantNotifications
        self.hasNotifications = hasNotifications
        self.hasAttentionTerminal = hasAttentionTerminal
        self.canNavigateBack = canNavigateBack
        self.canNavigateForward = canNavigateForward
        self.groupTabs = groupTabs
    }
}

public struct MainTabDragPayload: Codable, Sendable, Equatable {
    public let tabID: UUID
    public let sourceGroupID: UUID
    public let categoryRawValue: Int?

    public init(tabID: UUID, sourceGroupID: UUID, categoryRawValue: Int?) {
        self.tabID = tabID
        self.sourceGroupID = sourceGroupID
        self.categoryRawValue = categoryRawValue
    }
}

public enum MainAreaState {
    public static func isDiffKind(_ kind: MainTabKind) -> Bool {
        switch kind {
        case .diff, .compareFiles, .commitDiff, .turnDiff, .pushPreview:
            return true
        case .file, .projectTree, .terminal, .pluginView:
            return false
        }
    }

    public static func isShowingDiff(in workspace: WorkspaceContext) -> Bool {
        guard let activeTab = workspace.activeTab else { return false }
        return isDiffKind(activeTab.kind)
    }

    public static func topRightGroupID(in node: MainPaneNode) -> UUID {
        switch node {
        case .tabs(let group):
            return group.id
        case .split(let axis, _, let first, let second):
            switch axis {
            case .vertical:
                return topRightGroupID(in: second)
            case .horizontal:
                return topRightGroupID(in: first)
            }
        }
    }

    public static func associatedFileURL(for tab: MainTabItem) -> URL? {
        switch tab.kind {
        case .file, .diff:
            return tab.fileURL
        case .compareFiles, .commitDiff, .turnDiff, .pushPreview, .projectTree, .terminal, .pluginView:
            return nil
        }
    }

    public static func draggedCategory(
        for payload: MainTabDragPayload,
        currentTabs: [MainTabItem],
        showAgentStatus: Bool
    ) -> MainTabCategory? {
        if let localTab = currentTabs.first(where: { $0.id == payload.tabID }) {
            return localTab.category(showAgentStatus: showAgentStatus)
        }
        if let raw = payload.categoryRawValue {
            return MainTabCategory(rawValue: raw)
        }
        return nil
    }

    public static func clampedInsertionIndex(
        rawIndex: Int,
        payload: MainTabDragPayload?,
        currentTabs: [MainTabItem],
        groupTabsEnabled: Bool,
        showAgentStatus: Bool
    ) -> (index: Int, clampedCategoryBounds: ClosedRange<Int>?) {
        var insertionIndex = rawIndex
        var clampedCategoryBounds: ClosedRange<Int>?

        if groupTabsEnabled,
           let payload,
           let category = draggedCategory(for: payload, currentTabs: currentTabs, showAgentStatus: showAgentStatus) {
            let categories = currentTabs.map { $0.category(showAgentStatus: showAgentStatus) }
            if let first = categories.firstIndex(of: category),
               let last = categories.lastIndex(of: category) {
                clampedCategoryBounds = first...last
                insertionIndex = min(max(insertionIndex, first), last + 1)
            } else if let lastLE = categories.lastIndex(where: { $0 <= category }) {
                insertionIndex = lastLE + 1
            } else {
                insertionIndex = 0
            }
        }

        return (insertionIndex, clampedCategoryBounds)
    }

    public static func canCloseOtherTabs(in tabs: [MainTabItem]) -> Bool {
        tabs.count > 1
    }

    public static func canCloseUnmodifiedTabs(in tabs: [MainTabItem]) -> Bool {
        tabs.contains(where: \.isUnmodifiedClosable)
    }

    public static func isAgentTerminal(
        tabID: UUID,
        in workspace: WorkspaceContext,
        showAgentStatus: Bool
    ) -> Bool {
        guard let tab = workspace.mainPaneRoot.tab(withID: tabID),
              case .terminal(let session) = tab.kind
        else {
            return false
        }
        return session.isAgentSession(showAgentStatus: showAgentStatus)
    }
}

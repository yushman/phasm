import Foundation

public enum NotificationOverlayPresentation: Equatable, Sendable {
    case hidden
    case single(AppNotification)
    case deck(top: AppNotification, totalCount: Int)
    case expanded([AppNotification])
}

public struct NotificationOverlayTransition: Equatable, Sendable {
    public let notificationsChanged: Bool
    public let expandedChanged: Bool
    public let shouldRebuild: Bool
    public let isExpanded: Bool
    public let presentation: NotificationOverlayPresentation

    public init(
        notificationsChanged: Bool,
        expandedChanged: Bool,
        shouldRebuild: Bool,
        isExpanded: Bool,
        presentation: NotificationOverlayPresentation
    ) {
        self.notificationsChanged = notificationsChanged
        self.expandedChanged = expandedChanged
        self.shouldRebuild = shouldRebuild
        self.isExpanded = isExpanded
        self.presentation = presentation
    }
}

public struct NotificationOverlayState: Equatable, Sendable {
    public private(set) var notifications: [AppNotification]
    public private(set) var isExpanded: Bool

    public init(notifications: [AppNotification] = [], isExpanded: Bool = false) {
        self.notifications = notifications
        self.isExpanded = isExpanded && notifications.count > 1
    }

    public var canExpand: Bool {
        notifications.count > 1
    }

    public var presentation: NotificationOverlayPresentation {
        if notifications.isEmpty {
            return .hidden
        }
        if notifications.count == 1 {
            return .single(notifications[0])
        }
        if isExpanded {
            return .expanded(notifications)
        }
        return .deck(top: notifications[0], totalCount: notifications.count)
    }

    @discardableResult
    public mutating func update(
        notifications newNotifications: [AppNotification]
    ) -> NotificationOverlayTransition {
        let changed = notifications != newNotifications
        notifications = newNotifications

        var expandedDidChange = false
        if notifications.count <= 1, isExpanded {
            isExpanded = false
            expandedDidChange = true
        }

        return NotificationOverlayTransition(
            notificationsChanged: changed,
            expandedChanged: expandedDidChange,
            shouldRebuild: changed || expandedDidChange,
            isExpanded: isExpanded,
            presentation: presentation
        )
    }

    @discardableResult
    public mutating func setExpanded(_ expanded: Bool) -> NotificationOverlayTransition {
        let targetExpanded = expanded && notifications.count > 1
        let expandedDidChange = isExpanded != targetExpanded
        isExpanded = targetExpanded

        return NotificationOverlayTransition(
            notificationsChanged: false,
            expandedChanged: expandedDidChange,
            shouldRebuild: expandedDidChange,
            isExpanded: isExpanded,
            presentation: presentation
        )
    }

    @discardableResult
    public mutating func collapse() -> NotificationOverlayTransition {
        setExpanded(false)
    }
}

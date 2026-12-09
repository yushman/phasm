import Foundation

public enum AppNotificationKind: Sendable, Equatable {
    public static let defaultDuration: TimeInterval = 4.5

    case common(duration: TimeInterval)
    case important

    public static var common: AppNotificationKind {
        .common(duration: defaultDuration)
    }

    public var isCommon: Bool {
        if case .common = self { return true }
        return false
    }

    public var isImportant: Bool {
        if case .important = self { return true }
        return false
    }

    public var duration: TimeInterval? {
        if case .common(let duration) = self {
            return max(0, duration)
        }
        return nil
    }
}

public enum AppNotificationSeverity: String, Sendable, Equatable, CaseIterable {
    case info
    case success
    case warning
    case error
}

public enum AppNotificationSource: String, Sendable, Equatable, CaseIterable {
    case agent
    case git
    case app
}

public enum AppNotificationAction: Sendable, Equatable {
    case focusTerminal(workspaceID: UUID, tabID: UUID)
    case openFile(URL)
    case openGitConsole
    case none
}

public struct AppNotification: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let title: String
    public let body: String?
    public let sourceLabel: String?
    public let source: AppNotificationSource
    public let severity: AppNotificationSeverity
    public let kind: AppNotificationKind
    public let action: AppNotificationAction
    public let dedupeKey: String?
    public let badge: String?
    public let createdAt: Date
    public let expiresAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        body: String? = nil,
        sourceLabel: String? = nil,
        source: AppNotificationSource = .app,
        severity: AppNotificationSeverity = .info,
        kind: AppNotificationKind = .common,
        action: AppNotificationAction = .none,
        dedupeKey: String? = nil,
        badge: String? = nil,
        createdAt: Date = Date(),
        expiresAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.sourceLabel = sourceLabel
        self.source = source
        self.severity = severity
        self.kind = kind
        self.action = action
        self.dedupeKey = dedupeKey
        self.badge = badge
        self.createdAt = createdAt
        switch kind {
        case .common(let duration):
            self.expiresAt = expiresAt ?? createdAt.addingTimeInterval(max(0, duration))
        case .important:
            self.expiresAt = expiresAt
        }
    }

    public func withExpiresAt(_ expiresAt: Date?) -> AppNotification {
        AppNotification(
            id: id,
            title: title,
            body: body,
            sourceLabel: sourceLabel,
            source: source,
            severity: severity,
            kind: kind,
            action: action,
            dedupeKey: dedupeKey,
            badge: badge,
            createdAt: createdAt,
            expiresAt: expiresAt
        )
    }

    public func isExpired(at now: Date) -> Bool {
        guard let expiresAt else { return false }
        return now >= expiresAt
    }
}

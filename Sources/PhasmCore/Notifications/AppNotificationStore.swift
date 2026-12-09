import Foundation

public struct AppNotificationStore: Sendable, Equatable {
    private struct AgentNotificationSignature: Sendable, Equatable {
        let status: AgentSessionStatus
        let blockKind: AgentBlockKind?
        let detail: String?
        let updatedAt: Date?
    }

    public private(set) var notifications: [AppNotification] = []
    public private(set) var pinImportantNotifications: Bool
    private var activeAgentSignatures: [String: AgentNotificationSignature] = [:]
    private var dismissedAgentSignatures: [String: AgentNotificationSignature] = [:]
    private var expiredAgentSignatures: [String: AgentNotificationSignature] = [:]

    public init(pinImportantNotifications: Bool = true) {
        self.pinImportantNotifications = pinImportantNotifications
    }

    public var count: Int { notifications.count }
    public var isEmpty: Bool { notifications.isEmpty }
    public var hasError: Bool {
        notifications.contains { $0.severity == .error }
    }
    public var nextExpirationDate: Date? {
        notifications.compactMap(\.expiresAt).min()
    }

    @discardableResult
    public mutating func publish(_ notification: AppNotification, now: Date? = nil) -> Bool {
        let resolved: AppNotification
        if notification.kind.isImportant {
            if pinImportantNotifications {
                resolved = notification.expiresAt == nil ? notification : notification.withExpiresAt(nil)
            } else {
                let expiration = notification.expiresAt
                    ?? (now ?? notification.createdAt).addingTimeInterval(AppNotificationKind.defaultDuration)
                resolved = notification.withExpiresAt(expiration)
            }
        } else {
            resolved = notification
        }
        if let key = resolved.dedupeKey, !key.isEmpty {
            notifications.removeAll { $0.dedupeKey == key }
        }
        notifications.removeAll { $0.id == resolved.id }
        notifications.insert(resolved, at: 0)
        return true
    }

    @discardableResult
    public mutating func pruneExpired(now: Date = Date()) -> [AppNotification] {
        var removed: [AppNotification] = []
        notifications.removeAll { notification in
            if notification.isExpired(at: now) {
                removed.append(notification)
                if notification.source == .agent,
                   let key = notification.dedupeKey,
                   let signature = activeAgentSignatures.removeValue(forKey: key) {
                    expiredAgentSignatures[key] = signature
                }
                return true
            }
            return false
        }
        return removed
    }

    @discardableResult
    public mutating func dismiss(id: UUID) -> AppNotification? {
        guard let index = notifications.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let removed = notifications.remove(at: index)
        if removed.source == .agent,
           let key = removed.dedupeKey,
           let signature = activeAgentSignatures.removeValue(forKey: key) {
            dismissedAgentSignatures[key] = signature
            expiredAgentSignatures.removeValue(forKey: key)
        }
        return removed
    }

    public mutating func clearAll() {
        for notification in notifications where notification.source == .agent {
            if let key = notification.dedupeKey, let signature = activeAgentSignatures[key] {
                dismissedAgentSignatures[key] = signature
                expiredAgentSignatures.removeValue(forKey: key)
            }
        }
        activeAgentSignatures.removeAll()
        notifications.removeAll()
    }

    public mutating func setPinImportantNotifications(_ pinned: Bool, now: Date = Date()) {
        guard pinImportantNotifications != pinned else { return }
        pinImportantNotifications = pinned
        if pinned {
            expiredAgentSignatures.removeAll()
            for index in notifications.indices where notifications[index].kind.isImportant {
                if notifications[index].expiresAt != nil {
                    notifications[index] = notifications[index].withExpiresAt(nil)
                }
            }
        } else {
            let expiration = now.addingTimeInterval(AppNotificationKind.defaultDuration)
            for index in notifications.indices where notifications[index].kind.isImportant {
                if notifications[index].expiresAt == nil {
                    notifications[index] = notifications[index].withExpiresAt(expiration)
                }
            }
        }
    }

    public static func agentDedupeKey(workspaceID: UUID, tabID: UUID) -> String {
        "agent:\(workspaceID.uuidString):\(tabID.uuidString)"
    }

    public static func workspaceSourceLabels(
        for workspaces: [WorkspaceContext],
        gitStatuses: [UUID: GitRepositoryStatus] = [:],
        worktreesByWorkspace: [UUID: [WorkspaceWorktreeSummary]] = [:]
    ) -> [UUID: String] {
        let workspacesByID = Dictionary(uniqueKeysWithValues: workspaces.map { ($0.id, $0) })
        var labels: [UUID: String] = [:]
        labels.reserveCapacity(workspaces.count)

        for workspace in workspaces {
            let parent = workspace.parentWorkspaceID.flatMap { workspacesByID[$0] }
            let baseName = parent?.name ?? workspace.name

            var qualifier: String?
            if let branchStatus = gitStatuses[workspace.id]?.branch,
               !branchStatus.isDetached,
               let head = branchStatus.head?.trimmingCharacters(in: .whitespacesAndNewlines),
               !head.isEmpty {
                qualifier = head
            } else if let parentID = workspace.parentWorkspaceID,
                      let match = worktreesByWorkspace[parentID]?.first(where: {
                          let wtPath = $0.path.standardizedFileURL.path
                          return wtPath == workspace.rootURL.standardizedFileURL.path
                              || wtPath == workspace.resolvedRootPath
                      }) {
                let candidate = match.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty {
                    qualifier = candidate
                }
            } else if parent != nil {
                let trimmedName = workspace.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedName.isEmpty, trimmedName != baseName {
                    qualifier = trimmedName
                }
            }

            if let qualifier, !qualifier.isEmpty {
                labels[workspace.id] = "\(baseName) · \(qualifier)"
            } else {
                labels[workspace.id] = baseName
            }
        }

        return labels
    }

    @discardableResult
    public mutating func syncAgentNotifications(
        from state: AppWorkspaceState,
        includeHookStatuses: Bool = true,
        workspaceSourceLabels: [UUID: String] = [:],
        now: Date = Date()
    ) -> Bool {
        let urgentItems = state.urgentAttentionItems(includeHookStatuses: includeHookStatuses)
        return syncAgentUrgentItems(
            urgentItems,
            workspaceSourceLabels: workspaceSourceLabels,
            now: now
        )
    }

    @discardableResult
    public mutating func syncAgentUrgentItems(
        _ urgentItems: [AttentionInboxItem],
        workspaceSourceLabels: [UUID: String] = [:],
        now: Date = Date()
    ) -> Bool {
        let previousNotifications = notifications
        let activeKeys = Set(urgentItems.map {
            Self.agentDedupeKey(workspaceID: $0.workspaceID, tabID: $0.tabID)
        })

        // Clear dismissed/expired/active tracking and stale notifications for terminals no longer urgent.
        dismissedAgentSignatures = dismissedAgentSignatures.filter { activeKeys.contains($0.key) }
        expiredAgentSignatures = expiredAgentSignatures.filter { activeKeys.contains($0.key) }
        activeAgentSignatures = activeAgentSignatures.filter { activeKeys.contains($0.key) }
        notifications.removeAll { notification in
            guard notification.source == .agent, let key = notification.dedupeKey else {
                return false
            }
            return !activeKeys.contains(key)
        }

        for item in urgentItems {
            let key = Self.agentDedupeKey(workspaceID: item.workspaceID, tabID: item.tabID)
            let signature = AgentNotificationSignature(
                status: item.status,
                blockKind: item.blockKind,
                detail: item.detail,
                updatedAt: item.updatedAt
            )

            if dismissedAgentSignatures[key] == signature || expiredAgentSignatures[key] == signature {
                continue
            }

            dismissedAgentSignatures.removeValue(forKey: key)
            expiredAgentSignatures.removeValue(forKey: key)

            let resolvedSourceLabel = Self.resolveAgentSourceLabel(
                for: item,
                workspaceSourceLabels: workspaceSourceLabels
            )

            if activeAgentSignatures[key] == signature,
               let existingIndex = notifications.firstIndex(where: { $0.dedupeKey == key }) {
                if notifications[existingIndex].sourceLabel != resolvedSourceLabel {
                    let existing = notifications[existingIndex]
                    notifications[existingIndex] = AppNotification(
                        id: existing.id,
                        title: existing.title,
                        body: existing.body,
                        sourceLabel: resolvedSourceLabel,
                        source: existing.source,
                        severity: existing.severity,
                        kind: existing.kind,
                        action: existing.action,
                        dedupeKey: existing.dedupeKey,
                        badge: existing.badge,
                        createdAt: existing.createdAt,
                        expiresAt: existing.expiresAt
                    )
                }
                continue
            }

            let notification = Self.makeAgentNotification(
                for: item,
                dedupeKey: key,
                sourceLabel: resolvedSourceLabel,
                now: now
            )
            _ = publish(notification, now: now)
            activeAgentSignatures[key] = signature
        }

        return notifications != previousNotifications
    }

    private static func resolveAgentSourceLabel(
        for item: AttentionInboxItem,
        workspaceSourceLabels: [UUID: String]
    ) -> String {
        if let custom = workspaceSourceLabels[item.workspaceID]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return item.workspaceName
    }

    private static func makeAgentNotification(
        for item: AttentionInboxItem,
        dedupeKey: String,
        sourceLabel: String,
        now: Date
    ) -> AppNotification {
        let severity: AppNotificationSeverity = item.status == .error ? .error : .warning
        let title: String
        switch item.status {
        case .error:
            title = "\(item.terminalTitle) encountered an error"
        case .needsInput:
            switch item.blockKind {
            case .permission:
                title = "\(item.terminalTitle) needs permission"
            case .question:
                title = "\(item.terminalTitle) has a question"
            case .auth:
                title = "\(item.terminalTitle) needs authentication"
            case nil:
                title = "\(item.terminalTitle) needs input"
            }
        default:
            title = "\(item.terminalTitle) — \(item.reasonBadge)"
        }

        return AppNotification(
            title: title,
            body: item.detail,
            sourceLabel: sourceLabel,
            source: .agent,
            severity: severity,
            kind: .important,
            action: .focusTerminal(workspaceID: item.workspaceID, tabID: item.tabID),
            dedupeKey: dedupeKey,
            badge: item.reasonBadge,
            createdAt: item.updatedAt ?? now
        )
    }
}

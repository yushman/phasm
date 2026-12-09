import Foundation

@MainActor
public final class NotificationEventBus {
    public typealias Subscriber = @MainActor (AppNotificationStore) -> Void

    public private(set) var store: AppNotificationStore
    private let nowProvider: @MainActor () -> Date
    private var subscribers: [UUID: Subscriber] = [:]
    private var subscriberOrder: [UUID] = []
    private var expirationTask: Task<Void, Never>?

    public init(
        pinImportantNotifications: Bool = true,
        nowProvider: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.store = AppNotificationStore(pinImportantNotifications: pinImportantNotifications)
        self.nowProvider = nowProvider
    }

    public var notifications: [AppNotification] { store.notifications }
    public var count: Int { store.count }
    public var isEmpty: Bool { store.isEmpty }
    public var hasError: Bool { store.hasError }
    public var pinImportantNotifications: Bool { store.pinImportantNotifications }

    @discardableResult
    public func subscribe(_ handler: @escaping Subscriber) -> UUID {
        let token = UUID()
        subscribers[token] = handler
        subscriberOrder.append(token)
        return token
    }

    public func unsubscribe(_ token: UUID) {
        subscribers.removeValue(forKey: token)
        subscriberOrder.removeAll { $0 == token }
    }

    @discardableResult
    public func publish(_ notification: AppNotification) -> Bool {
        let inserted = store.publish(notification, now: nowProvider())
        guard inserted else { return false }
        rescheduleExpirationTimer()
        notifySubscribers()
        return true
    }

    @discardableResult
    public func dismiss(id: UUID) -> AppNotification? {
        guard let removed = store.dismiss(id: id) else { return nil }
        rescheduleExpirationTimer()
        notifySubscribers()
        return removed
    }

    public func clearAll() {
        let wasEmpty = store.isEmpty
        store.clearAll()
        rescheduleExpirationTimer()
        if !wasEmpty {
            notifySubscribers()
        }
    }

    public func setPinImportantNotifications(_ pinned: Bool) {
        guard store.pinImportantNotifications != pinned else { return }
        store.setPinImportantNotifications(pinned, now: nowProvider())
        rescheduleExpirationTimer()
        notifySubscribers()
    }

    @discardableResult
    public func syncAgentNotifications(
        from state: AppWorkspaceState,
        includeHookStatuses: Bool = true,
        workspaceSourceLabels: [UUID: String] = [:]
    ) -> Bool {
        let changed = store.syncAgentNotifications(
            from: state,
            includeHookStatuses: includeHookStatuses,
            workspaceSourceLabels: workspaceSourceLabels,
            now: nowProvider()
        )
        if changed {
            rescheduleExpirationTimer()
            notifySubscribers()
        }
        return changed
    }

    @discardableResult
    public func pruneExpired(now: Date? = nil) -> [AppNotification] {
        let removed = store.pruneExpired(now: now ?? nowProvider())
        rescheduleExpirationTimer()
        if !removed.isEmpty {
            notifySubscribers()
        }
        return removed
    }

    public func invalidate() {
        expirationTask?.cancel()
        expirationTask = nil
        subscribers.removeAll()
        subscriberOrder.removeAll()
    }

    private func notifySubscribers() {
        let snapshot = store
        let orderedTokens = subscriberOrder
        for token in orderedTokens {
            subscribers[token]?(snapshot)
        }
    }

    private func rescheduleExpirationTimer() {
        expirationTask?.cancel()
        expirationTask = nil

        guard let nextDate = store.nextExpirationDate else { return }
        let delay = max(0, nextDate.timeIntervalSince(nowProvider()))
        let nanoseconds = UInt64(min(delay, 3600) * 1_000_000_000)

        expirationTask = Task { [weak self] in
            if nanoseconds > 0 {
                try? await Task.sleep(nanoseconds: nanoseconds)
            }
            guard !Task.isCancelled else { return }
            self?.pruneExpired()
        }
    }
}

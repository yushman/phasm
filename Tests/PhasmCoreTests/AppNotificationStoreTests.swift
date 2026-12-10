import Foundation
import Testing
@testable import PhasmCore

@Suite("AppNotificationStore")
struct AppNotificationStoreTests {
    @Test("publishes common and important notifications newest first with default duration")
    func publishesCommonAndImportant() {
        var store = AppNotificationStore()
        let t0 = Date(timeIntervalSince1970: 1_000)

        let common = AppNotification(
            title: "Pushed to origin",
            body: "main -> origin/main",
            sourceLabel: "Git · phasm",
            source: .git,
            severity: .success,
            kind: .common,
            action: .none,
            createdAt: t0
        )
        let important = AppNotification(
            title: "Push failed",
            body: "non-fast-forward",
            sourceLabel: "Git · phasm",
            source: .git,
            severity: .error,
            kind: .important,
            action: .openGitConsole,
            createdAt: t0.addingTimeInterval(1)
        )

        let publishedCommon = store.publish(common)
        let publishedImportant = store.publish(important)
        #expect(publishedCommon)
        #expect(publishedImportant)

        #expect(store.count == 2)
        #expect(!store.isEmpty)
        #expect(store.hasError)
        #expect(store.notifications.map(\.id) == [important.id, common.id])
        #expect(common.expiresAt == t0.addingTimeInterval(AppNotificationKind.defaultDuration))
        #expect(important.expiresAt == nil)
        #expect(store.nextExpirationDate == common.expiresAt)
    }

    @Test("deduplicates notifications sharing a non-empty dedupeKey by replacing existing entry")
    func deduplicatesByKey() {
        var store = AppNotificationStore()
        let t0 = Date(timeIntervalSince1970: 2_000)

        let first = AppNotification(
            title: "Agent needs permission",
            body: "Run bash?",
            source: .agent,
            severity: .warning,
            kind: .important,
            dedupeKey: "agent:ws1:tab1",
            createdAt: t0
        )
        let other = AppNotification(
            title: "Git fetched",
            source: .git,
            severity: .info,
            kind: .common,
            dedupeKey: nil,
            createdAt: t0.addingTimeInterval(1)
        )
        let updated = AppNotification(
            title: "Agent encountered error",
            body: "Rate limit exceeded",
            source: .agent,
            severity: .error,
            kind: .important,
            dedupeKey: "agent:ws1:tab1",
            createdAt: t0.addingTimeInterval(2)
        )

        store.publish(first)
        store.publish(other)
        store.publish(updated)

        #expect(store.count == 2)
        #expect(store.notifications.map(\.id) == [updated.id, other.id])
        #expect(store.notifications.first?.title == "Agent encountered error")
        #expect(store.hasError)
    }

    @Test("pruneExpired removes only expired common notifications and keeps pinned important ones")
    func prunesExpiredCommonOnly() {
        var store = AppNotificationStore()
        let t0 = Date(timeIntervalSince1970: 3_000)

        let shortCommon = AppNotification(
            title: "Short",
            kind: .common(duration: 2.0),
            createdAt: t0
        )
        let longCommon = AppNotification(
            title: "Long",
            kind: .common(duration: 5.0),
            createdAt: t0
        )
        let important = AppNotification(
            title: "Important",
            severity: .warning,
            kind: .important,
            createdAt: t0
        )

        store.publish(shortCommon)
        store.publish(longCommon)
        store.publish(important)

        let removedBefore = store.pruneExpired(now: t0.addingTimeInterval(1.9))
        #expect(removedBefore.isEmpty)
        #expect(store.count == 3)
        #expect(store.nextExpirationDate == t0.addingTimeInterval(2.0))

        let removedAt2 = store.pruneExpired(now: t0.addingTimeInterval(2.0))
        #expect(removedAt2.map(\.id) == [shortCommon.id])
        #expect(store.notifications.map(\.id) == [important.id, longCommon.id])
        #expect(store.nextExpirationDate == t0.addingTimeInterval(5.0))

        let removedAt10 = store.pruneExpired(now: t0.addingTimeInterval(10.0))
        #expect(removedAt10.map(\.id) == [longCommon.id])
        #expect(store.notifications.map(\.id) == [important.id])
        #expect(store.nextExpirationDate == nil)
    }

    @Test("dismiss and clearAll remove notifications cleanly")
    func dismissAndClearAll() {
        var store = AppNotificationStore()
        let a = AppNotification(title: "A", severity: .info, kind: .important)
        let b = AppNotification(title: "B", severity: .error, kind: .important)
        let c = AppNotification(title: "C", severity: .success, kind: .common)

        store.publish(a)
        store.publish(b)
        store.publish(c)

        let dismissed = store.dismiss(id: b.id)
        #expect(dismissed?.id == b.id)
        #expect(store.notifications.map(\.id) == [c.id, a.id])
        #expect(!store.hasError)

        let missingDismiss = store.dismiss(id: UUID())
        #expect(missingDismiss == nil)

        store.clearAll()
        #expect(store.isEmpty)
        // swiftlint:disable:next empty_count
        #expect(store.count == 0)
    }

    @Test("pinImportantNotifications controls pinning without ever disabling notifications")
    func pinImportantNotificationsSemantics() {
        let t0 = Date(timeIntervalSince1970: 5_000)
        var store = AppNotificationStore(pinImportantNotifications: false)

        // Common and important notifications both publish when pinImportantNotifications == false
        let common = AppNotification(title: "Fetched", kind: .common(duration: 2.0), createdAt: t0)
        let important = AppNotification(title: "Push failed", severity: .error, kind: .important, createdAt: t0)
        let publishedCommon = store.publish(common, now: t0)
        let publishedImportant = store.publish(important, now: t0)
        #expect(publishedCommon)
        #expect(publishedImportant)
        #expect(store.count == 2)
        #expect(store.notifications.first(where: { $0.id == important.id })?.expiresAt == t0.addingTimeInterval(AppNotificationKind.defaultDuration))

        // Toggling false -> true clears expiresAt on currently visible important notifications while keeping common expiration
        let t1 = t0.addingTimeInterval(1.0)
        store.setPinImportantNotifications(true, now: t1)
        #expect(store.pinImportantNotifications)
        #expect(store.notifications.first(where: { $0.id == important.id })?.expiresAt == nil)
        #expect(store.notifications.first(where: { $0.id == common.id })?.expiresAt == t0.addingTimeInterval(2.0))

        // Common expires at t0 + 2s, important stays pinned
        let removedCommon = store.pruneExpired(now: t0.addingTimeInterval(2.0))
        #expect(removedCommon.map(\.id) == [common.id])
        #expect(store.notifications.map(\.id) == [important.id])

        // Toggling true -> false assigns expiresAt = now + defaultDuration without wiping immediately
        let t2 = t0.addingTimeInterval(10.0)
        store.setPinImportantNotifications(false, now: t2)
        #expect(!store.pinImportantNotifications)
        #expect(store.count == 1)
        #expect(store.notifications.first?.expiresAt == t2.addingTimeInterval(AppNotificationKind.defaultDuration))

        // Important notification fades out naturally after defaultDuration
        let removedBeforeExpiry = store.pruneExpired(now: t2.addingTimeInterval(4.4))
        #expect(removedBeforeExpiry.isEmpty)
        let removedImportant = store.pruneExpired(now: t2.addingTimeInterval(AppNotificationKind.defaultDuration))
        #expect(removedImportant.map(\.id) == [important.id])
        #expect(store.isEmpty)
    }
}

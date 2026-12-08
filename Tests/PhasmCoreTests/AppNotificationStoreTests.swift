import Foundation
import Testing
@testable import PhasmCore

@Suite("AppNotificationStore")
struct AppNotificationStoreTests {
    @Test("publishes temporary and persistent notifications newest first with default temporary duration")
    func publishesTemporaryAndPersistent() {
        var store = AppNotificationStore()
        let t0 = Date(timeIntervalSince1970: 1_000)

        let temp = AppNotification(
            title: "Pushed to origin",
            body: "main -> origin/main",
            sourceLabel: "Git · phasm",
            source: .git,
            severity: .success,
            kind: .temporary,
            action: .none,
            createdAt: t0
        )
        let persistent = AppNotification(
            title: "Push failed",
            body: "non-fast-forward",
            sourceLabel: "Git · phasm",
            source: .git,
            severity: .error,
            kind: .persistent,
            action: .openGitConsole,
            createdAt: t0.addingTimeInterval(1)
        )

        let publishedTemp = store.publish(temp)
        let publishedPersistent = store.publish(persistent)
        #expect(publishedTemp)
        #expect(publishedPersistent)

        #expect(store.count == 2)
        #expect(!store.isEmpty)
        #expect(store.hasError)
        #expect(store.notifications.map(\.id) == [persistent.id, temp.id])
        #expect(temp.expiresAt == t0.addingTimeInterval(AppNotificationKind.defaultTemporaryDuration))
        #expect(persistent.expiresAt == nil)
        #expect(store.nextExpirationDate == temp.expiresAt)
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
            kind: .persistent,
            dedupeKey: "agent:ws1:tab1",
            createdAt: t0
        )
        let other = AppNotification(
            title: "Git fetched",
            source: .git,
            severity: .info,
            kind: .temporary,
            dedupeKey: nil,
            createdAt: t0.addingTimeInterval(1)
        )
        let updated = AppNotification(
            title: "Agent encountered error",
            body: "Rate limit exceeded",
            source: .agent,
            severity: .error,
            kind: .persistent,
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

    @Test("pruneExpired removes only expired temporary notifications and keeps persistent ones")
    func prunesExpiredTemporaryOnly() {
        var store = AppNotificationStore()
        let t0 = Date(timeIntervalSince1970: 3_000)

        let shortTemp = AppNotification(
            title: "Short",
            kind: .temporary(duration: 2.0),
            createdAt: t0
        )
        let longTemp = AppNotification(
            title: "Long",
            kind: .temporary(duration: 5.0),
            createdAt: t0
        )
        let persistent = AppNotification(
            title: "Persistent",
            severity: .warning,
            kind: .persistent,
            createdAt: t0
        )

        store.publish(shortTemp)
        store.publish(longTemp)
        store.publish(persistent)

        let removedBefore = store.pruneExpired(now: t0.addingTimeInterval(1.9))
        #expect(removedBefore.isEmpty)
        #expect(store.count == 3)
        #expect(store.nextExpirationDate == t0.addingTimeInterval(2.0))

        let removedAt2 = store.pruneExpired(now: t0.addingTimeInterval(2.0))
        #expect(removedAt2.map(\.id) == [shortTemp.id])
        #expect(store.notifications.map(\.id) == [persistent.id, longTemp.id])
        #expect(store.nextExpirationDate == t0.addingTimeInterval(5.0))

        let removedAt10 = store.pruneExpired(now: t0.addingTimeInterval(10.0))
        #expect(removedAt10.map(\.id) == [longTemp.id])
        #expect(store.notifications.map(\.id) == [persistent.id])
        #expect(store.nextExpirationDate == nil)
    }

    @Test("dismiss and clearAll remove notifications cleanly")
    func dismissAndClearAll() {
        var store = AppNotificationStore()
        let a = AppNotification(title: "A", severity: .info, kind: .persistent)
        let b = AppNotification(title: "B", severity: .error, kind: .persistent)
        let c = AppNotification(title: "C", severity: .success, kind: .temporary)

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
        #expect(store.count == 0)
    }

    @Test("disabled store drops incoming publishes and clears existing notifications when disabled")
    func disabledGating() {
        var store = AppNotificationStore(isEnabled: true)
        let existing = AppNotification(title: "Existing", kind: .persistent)
        let publishedExisting = store.publish(existing)
        #expect(publishedExisting)
        #expect(store.count == 1)

        store.setEnabled(false)
        #expect(!store.isEnabled)
        #expect(store.isEmpty)

        let dropped = AppNotification(title: "Dropped", kind: .temporary)
        let publishedWhileDisabled = store.publish(dropped)
        #expect(!publishedWhileDisabled)
        #expect(store.isEmpty)

        store.setEnabled(true)
        #expect(store.isEnabled)
        let publishedAfterReenable = store.publish(dropped)
        #expect(publishedAfterReenable)
        #expect(store.count == 1)
    }
}

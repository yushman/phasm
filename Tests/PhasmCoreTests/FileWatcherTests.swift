import Foundation
import Testing
@testable import PhasmCore

@Suite("FileWatcherTests")
struct FileWatcherTests {
    @Test("FileWatcher releasing last reference from onChange callback does not deadlock or crash in deinit")
    func releasingLastReferenceFromOnChangeDoesNotDeadlockOrCrash() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-fw-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        final class Holder: @unchecked Sendable {
            let lock = NSLock()
            var watcher: FileWatcher?
            var callbackCompleted = false
            var receivedURLs: [URL] = []
        }

        let holder = Holder()
        let semaphore = DispatchSemaphore(value: 0)

        var watcher: FileWatcher? = FileWatcher(rootURL: tempDir, debounceInterval: 0.02) { urls in
            holder.lock.withLock {
                holder.receivedURLs = urls
                // Drop the last strong reference to FileWatcher from inside onChange.
                holder.watcher = nil
                holder.callbackCompleted = true
            }
            semaphore.signal()
        }

        holder.lock.withLock {
            holder.watcher = watcher
        }

        watcher?.start()
        let filePath = tempDir.appendingPathComponent("hello.swift").path
        watcher?.simulateEvents(paths: [filePath])

        // Release local reference so holder holds the only remaining reference.
        watcher = nil

        let completed = semaphore.wait(timeout: .now() + 2.0) == .success

        #expect(completed)
        let (didComplete, urls) = holder.lock.withLock {
            (holder.callbackCompleted, holder.receivedURLs)
        }
        #expect(didComplete)
        #expect(urls.contains(URL(fileURLWithPath: filePath).standardizedFileURL))
    }

    @Test("FileWatcher flushes pending changes within max-wait cap under continuous event bursts")
    func flushesPendingChangesWithinMaxWaitCapUnderContinuousBursts() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-fw-burst-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        final class Counter: @unchecked Sendable {
            let lock = NSLock()
            var flushCount = 0
            var receivedURLs: Set<URL> = []
        }

        let counter = Counter()
        let firstFlush = DispatchSemaphore(value: 0)

        let watcher = FileWatcher(
            rootURL: tempDir,
            debounceInterval: 0.10,
            maxCoalesceInterval: 0.15
        ) { urls in
            let isFirst = counter.lock.withLock { () -> Bool in
                counter.flushCount += 1
                counter.receivedURLs.formUnion(urls)
                return counter.flushCount == 1
            }
            if isFirst {
                firstFlush.signal()
            }
        }
        defer { watcher.stop() }

        // Continuously fire events every 25ms for 400ms (> debounceInterval, > maxCoalesceInterval).
        // Without a max-wait cap, debounce keeps resetting and zero flushes occur during the burst.
        var flushedDuringBurst = false
        for i in 0..<16 {
            let path = tempDir.appendingPathComponent("file-\(i).swift").path
            watcher.simulateEvents(paths: [path])
            if firstFlush.wait(timeout: .now() + 0.025) == .success {
                flushedDuringBurst = true
                break
            }
        }

        let count = counter.lock.withLock { counter.flushCount }
        #expect(flushedDuringBurst)
        #expect(count >= 1)
    }

    @Test("Recognizes .git/worktrees metadata changes while ignoring lock and object files")
    func recognizesWorktreeGitMetadataChanges() {
        #expect(FileWatcher.isGitMetadataChange(path: "/tmp/repo/.git/worktrees/feature-a/HEAD"))
        #expect(FileWatcher.isGitMetadataChange(path: "/tmp/repo/.git/worktrees/feature-a/index"))
        #expect(FileWatcher.isGitMetadataChange(path: "/tmp/repo/.git/worktrees/feature-a/gitdir"))
        #expect(FileWatcher.isGitMetadataChange(path: "/tmp/repo/.git/HEAD"))
        #expect(FileWatcher.isGitMetadataChange(path: "/tmp/repo/.git/refs/heads/main"))

        #expect(!FileWatcher.isGitMetadataChange(path: "/tmp/repo/.git/worktrees/feature-a/HEAD.lock"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/tmp/repo/.git/worktrees/feature-a/index.lock"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/tmp/repo/.git/worktrees/feature-a/gitdir.lock"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/tmp/repo/.git/worktrees/feature-a/logs/HEAD"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/tmp/repo/.git/worktrees/feature-a/objects/ab/cdef"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/tmp/repo/.git/index.lock"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/tmp/repo/.git/objects/ab/cdef"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/tmp/repo/.git/logs/HEAD"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/tmp/repo/Sources/App.swift"))
    }
}

import CoreServices
import Foundation

public final class FileWatcher: @unchecked Sendable {
    public static let defaultIgnoredComponents: Set<String> = [".git", ".build", ".Trash", "node_modules"]

    public static func shouldWatchRoot(
        _ rootURL: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        let resolvedRoot = rootURL.standardizedFileURL.resolvingSymlinksInPath().path
        let rawRoots = [
            "/",
            "/Users",
            homeDirectory.standardizedFileURL.path,
            "/Volumes",
            "/System",
            "/Library",
            "/Applications",
            "/private",
            "/var",
            "/tmp",
        ]
        var blockedPaths = Set<String>()
        for path in rawRoots {
            let standardized = URL(fileURLWithPath: path).standardizedFileURL
            blockedPaths.insert(standardized.path)
            blockedPaths.insert(standardized.resolvingSymlinksInPath().path)
        }
        return !blockedPaths.contains(resolvedRoot)
    }

    private final class CallbackBox: @unchecked Sendable {
        let queue: DispatchQueue
        let handler: @Sendable ([String]) -> Void

        init(queue: DispatchQueue, handler: @escaping @Sendable ([String]) -> Void) {
            self.queue = queue
            self.handler = handler
        }
    }

    public let rootURL: URL
    public let debounceInterval: TimeInterval
    public let maxCoalesceInterval: TimeInterval

    private let onChange: @Sendable ([URL]) -> Void
    private let onGitMetadataChange: (@Sendable () -> Void)?
    private let queue = DispatchQueue(label: "com.phasm.filewatcher")
    private let callbackQueue = DispatchQueue(label: "com.phasm.filewatcher.callback")
    private let queueKey = DispatchSpecificKey<Void>()
    private var stream: FSEventStreamRef?
    private var pendingURLs: Set<URL> = []
    private var hasPendingGitMetadataChange = false
    private var debounceWorkItem: DispatchWorkItem?
    private var firstPendingEventTime: DispatchTime?
    private var isRunning = false

    public init(
        rootURL: URL,
        debounceInterval: TimeInterval = 0.15,
        maxCoalesceInterval: TimeInterval = 1.0,
        onGitMetadataChange: (@Sendable () -> Void)? = nil,
        onChange: @escaping @Sendable ([URL]) -> Void
    ) {
        self.rootURL = rootURL.standardizedFileURL
        let clampedDebounce = max(0, debounceInterval)
        self.debounceInterval = clampedDebounce
        self.maxCoalesceInterval = max(clampedDebounce, maxCoalesceInterval)
        self.onGitMetadataChange = onGitMetadataChange
        self.onChange = onChange
        self.queue.setSpecific(key: queueKey, value: ())
    }

    deinit {
        stopOnQueue()
    }

    public static func shouldIgnore(path: String) -> Bool {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let components = url.pathComponents
        if components.contains(where: { defaultIgnoredComponents.contains($0) }) {
            return true
        }
        for index in components.indices.dropLast() {
            if components[index] == "Library"
                && (components[index + 1] == "Caches" || components[index + 1] == "Logs") {
                return true
            }
        }
        return false
    }

    public static func filterRelevantURLs(from paths: [String]) -> [URL] {
        var unique: Set<URL> = []
        for path in paths where !shouldIgnore(path: path) {
            unique.insert(URL(fileURLWithPath: path).standardizedFileURL)
        }
        return unique.sorted { $0.path < $1.path }
    }

    private static let gitMetadataFileNames: Set<String> = [
        "HEAD",
        "index",
        "packed-refs",
        "MERGE_HEAD",
        "REBASE_HEAD",
        "CHERRY_PICK_HEAD",
        "REVERT_HEAD",
    ]

    private static let worktreeMetadataFileNames: Set<String> = gitMetadataFileNames.union([
        "gitdir",
        "locked",
    ])

    public static func isGitMetadataChange(path: String) -> Bool {
        let components = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        guard let gitIndex = components.lastIndex(of: ".git") else { return false }
        let relative = components[(gitIndex + 1)...]
        guard let first = relative.first,
              let last = relative.last,
              !last.hasSuffix(".lock")
        else {
            return false
        }
        if first == "objects" || first == "logs" {
            return false
        }
        if relative.count == 1 {
            return gitMetadataFileNames.contains(first)
        }
        if first == "worktrees" {
            let worktreeRelative = relative.dropFirst(2)
            guard worktreeRelative.count == 1, let fileName = worktreeRelative.first else {
                return false
            }
            return worktreeMetadataFileNames.contains(fileName)
        }
        return first == "refs"
    }

    public func start() {
        queue.sync {
            guard !isRunning else { return }

            let box = CallbackBox(queue: queue) { [weak self] paths in
                self?.enqueue(paths: paths)
            }

            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passRetained(box).toOpaque(),
                retain: { info in
                    guard let info else { return nil }
                    _ = Unmanaged<CallbackBox>.fromOpaque(info).retain()
                    return info
                },
                release: { info in
                    guard let info else { return }
                    Unmanaged<CallbackBox>.fromOpaque(info).release()
                },
                copyDescription: nil
            )

            let pathsToWatch = [rootURL.path] as CFArray
            let flags = FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagUseCFTypes
                    | kFSEventStreamCreateFlagFileEvents
                    | kFSEventStreamCreateFlagNoDefer
            )

            guard let createdStream = FSEventStreamCreate(
                kCFAllocatorDefault,
                { _, clientCallBackInfo, _, eventPaths, _, _ in
                    guard let clientCallBackInfo else { return }
                    let box = Unmanaged<CallbackBox>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
                    let paths = (unsafeBitCast(eventPaths, to: NSArray.self) as? [String]) ?? []
                    guard !paths.isEmpty else { return }
                    box.handler(paths)
                },
                &context,
                pathsToWatch,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.05,
                flags
            ) else {
                Unmanaged<CallbackBox>.fromOpaque(context.info!).release()
                return
            }

            Unmanaged<CallbackBox>.fromOpaque(context.info!).release()

            FSEventStreamSetDispatchQueue(createdStream, queue)
            if FSEventStreamStart(createdStream) {
                stream = createdStream
                isRunning = true
            } else {
                FSEventStreamInvalidate(createdStream)
                FSEventStreamRelease(createdStream)
            }
        }
    }

    public func stop() {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            stopOnQueue()
        } else {
            queue.sync {
                stopOnQueue()
            }
        }
    }

    private func stopOnQueue() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        firstPendingEventTime = nil
        pendingURLs.removeAll()
        hasPendingGitMetadataChange = false

        guard let activeStream = stream else {
            isRunning = false
            return
        }

        FSEventStreamStop(activeStream)
        FSEventStreamInvalidate(activeStream)
        FSEventStreamRelease(activeStream)
        stream = nil
        isRunning = false
    }

    internal func simulateEvents(paths: [String]) {
        queue.async { [weak self] in
            self?.enqueue(paths: paths)
        }
    }

    private func enqueue(paths: [String]) {
        let filtered = Self.filterRelevantURLs(from: paths)
        let hasGitMetadata = onGitMetadataChange != nil
            && paths.contains(where: { Self.isGitMetadataChange(path: $0) })
        guard !filtered.isEmpty || hasGitMetadata else { return }

        if !filtered.isEmpty {
            pendingURLs.formUnion(filtered)
        }
        if hasGitMetadata {
            hasPendingGitMetadataChange = true
        }
        debounceWorkItem?.cancel()

        let now = DispatchTime.now()
        if firstPendingEventTime == nil {
            firstPendingEventTime = now
        }
        let elapsedNanos = now.uptimeNanoseconds &- (firstPendingEventTime?.uptimeNanoseconds ?? now.uptimeNanoseconds)
        let elapsed = TimeInterval(elapsedNanos) / 1_000_000_000
        if elapsed >= maxCoalesceInterval {
            flushPending()
            return
        }

        let remainingCap = max(0, maxCoalesceInterval - elapsed)
        let delay = min(debounceInterval, remainingCap)
        let workItem = DispatchWorkItem { [weak self] in
            self?.flushPending()
        }
        debounceWorkItem = workItem
        queue.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func flushPending() {
        debounceWorkItem = nil
        firstPendingEventTime = nil
        let urls = pendingURLs.sorted { $0.path < $1.path }
        let shouldNotifyGit = hasPendingGitMetadataChange
        pendingURLs.removeAll()
        hasPendingGitMetadataChange = false

        let onChange = self.onChange
        let onGitMetadataChange = self.onGitMetadataChange
        guard !urls.isEmpty || shouldNotifyGit else { return }

        callbackQueue.async {
            if !urls.isEmpty {
                onChange(urls)
            }
            if shouldNotifyGit {
                onGitMetadataChange?()
            }
        }
    }
}

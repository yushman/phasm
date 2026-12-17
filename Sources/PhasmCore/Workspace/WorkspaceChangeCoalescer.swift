import Foundation

public enum WorkspacePathChangeKind: Sendable, Equatable {
    case ignored
    case gitMetadata
    case workingTree
}

public struct WorkspaceChangeBatch: Sendable, Equatable {
    public let workspaceID: UUID
    public let changedURLs: [URL]
    public let hasGitMetadataChange: Bool

    public var isEmpty: Bool {
        changedURLs.isEmpty && !hasGitMetadataChange
    }

    public init(workspaceID: UUID, changedURLs: [URL], hasGitMetadataChange: Bool) {
        self.workspaceID = workspaceID
        self.changedURLs = changedURLs
        self.hasGitMetadataChange = hasGitMetadataChange
    }
}

@MainActor
public final class WorkspaceChangeCoalescer {
    private let debounceNanoseconds: UInt64
    private let onFlush: (WorkspaceChangeBatch) -> Void

    private var pendingChanges: [UUID: [URL]] = [:]
    private var pendingGitMetadataChanges: Set<UUID> = []
    private var pendingTasks: [UUID: Task<Void, Never>] = [:]

    public init(
        debounceNanoseconds: UInt64 = 0,
        onFlush: @escaping (WorkspaceChangeBatch) -> Void
    ) {
        self.debounceNanoseconds = debounceNanoseconds
        self.onFlush = onFlush
    }

    public static func classify(path: String) -> WorkspacePathChangeKind {
        if FileWatcher.isGitMetadataChange(path: path) {
            return .gitMetadata
        }
        if FileWatcher.shouldIgnore(path: path) {
            return .ignored
        }
        return .workingTree
    }

    public static func classify(url: URL) -> WorkspacePathChangeKind {
        classify(path: url.standardizedFileURL.path)
    }

    public static func deduplicate(_ urls: [URL]) -> [URL] {
        var seen: Set<URL> = []
        var uniqueURLs: [URL] = []
        uniqueURLs.reserveCapacity(urls.count)
        for url in urls {
            let normalized = url.standardizedFileURL
            if seen.insert(normalized).inserted {
                uniqueURLs.append(normalized)
            }
        }
        return uniqueURLs
    }

    public func hasPendingChanges(for workspaceID: UUID) -> Bool {
        !(pendingChanges[workspaceID]?.isEmpty ?? true)
            || pendingGitMetadataChanges.contains(workspaceID)
    }

    public func enqueueGitMetadataChange(in workspaceID: UUID) {
        pendingGitMetadataChanges.insert(workspaceID)
        scheduleFlush(for: workspaceID)
    }

    public func enqueueChanges(_ urls: [URL], in workspaceID: UUID) {
        guard !urls.isEmpty else { return }
        pendingChanges[workspaceID, default: []].append(contentsOf: urls)
        scheduleFlush(for: workspaceID)
    }

    public func enqueueRawPaths(_ paths: [String], in workspaceID: UUID) {
        var workingTreeURLs: [URL] = []
        var sawGitMetadata = false
        for path in paths {
            switch Self.classify(path: path) {
            case .ignored:
                continue
            case .gitMetadata:
                sawGitMetadata = true
            case .workingTree:
                workingTreeURLs.append(URL(fileURLWithPath: path).standardizedFileURL)
            }
        }
        if sawGitMetadata {
            enqueueGitMetadataChange(in: workspaceID)
        }
        if !workingTreeURLs.isEmpty {
            enqueueChanges(workingTreeURLs, in: workspaceID)
        }
    }

    public func flushNow(for workspaceID: UUID) {
        pendingTasks.removeValue(forKey: workspaceID)?.cancel()
        let pendingURLs = pendingChanges.removeValue(forKey: workspaceID) ?? []
        let hasGitMetadataChange = pendingGitMetadataChanges.remove(workspaceID) != nil
        guard !pendingURLs.isEmpty || hasGitMetadataChange else {
            return
        }
        let uniqueURLs = Self.deduplicate(pendingURLs)
        onFlush(
            WorkspaceChangeBatch(
                workspaceID: workspaceID,
                changedURLs: uniqueURLs,
                hasGitMetadataChange: hasGitMetadataChange
            )
        )
    }

    public func cancel(for workspaceID: UUID) {
        pendingTasks.removeValue(forKey: workspaceID)?.cancel()
        pendingChanges.removeValue(forKey: workspaceID)
        pendingGitMetadataChanges.remove(workspaceID)
    }

    public func cancelAll() {
        for task in pendingTasks.values {
            task.cancel()
        }
        pendingTasks.removeAll()
        pendingChanges.removeAll()
        pendingGitMetadataChanges.removeAll()
    }

    private func scheduleFlush(for workspaceID: UUID) {
        guard pendingTasks[workspaceID] == nil else { return }
        let delay = debounceNanoseconds
        pendingTasks[workspaceID] = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            } else {
                await Task.yield()
            }
            guard let self, !Task.isCancelled else { return }
            self.flushNow(for: workspaceID)
        }
    }
}

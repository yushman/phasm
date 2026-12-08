import Foundation

public struct FocusHistoryEntry: Equatable, Hashable, Sendable {
    public var workspaceID: UUID
    public var tabID: UUID
    public var terminalLeafID: UUID?

    public init(workspaceID: UUID, tabID: UUID, terminalLeafID: UUID? = nil) {
        self.workspaceID = workspaceID
        self.tabID = tabID
        self.terminalLeafID = terminalLeafID
    }
}

public struct FocusHistory: Equatable, Sendable {
    public static let defaultCapacity = 50

    public let capacity: Int
    public private(set) var entries: [FocusHistoryEntry] = []
    public private(set) var currentIndex: Int?

    public init(capacity: Int = defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    public var current: FocusHistoryEntry? {
        guard let currentIndex, entries.indices.contains(currentIndex) else {
            return nil
        }
        return entries[currentIndex]
    }

    public mutating func record(_ entry: FocusHistoryEntry) {
        if let currentIndex, entries.indices.contains(currentIndex) {
            if entries[currentIndex] == entry {
                return
            }
            if currentIndex + 1 < entries.count {
                entries.removeSubrange((currentIndex + 1)..<entries.count)
            }
        } else {
            entries.removeAll(keepingCapacity: true)
        }

        entries.append(entry)
        if entries.count > capacity {
            let overflow = entries.count - capacity
            entries.removeFirst(overflow)
        }
        currentIndex = entries.count - 1
    }

    public func canGoBack(isAlive: (FocusHistoryEntry) -> Bool) -> Bool {
        nextLiveIndex(direction: -1, isAlive: isAlive) != nil
    }

    public func canGoForward(isAlive: (FocusHistoryEntry) -> Bool) -> Bool {
        nextLiveIndex(direction: 1, isAlive: isAlive) != nil
    }

    @discardableResult
    public mutating func goBack(isAlive: (FocusHistoryEntry) -> Bool) -> FocusHistoryEntry? {
        guard let target = nextLiveIndex(direction: -1, isAlive: isAlive) else {
            return nil
        }
        currentIndex = target.index
        entries[target.index] = target.entry
        return target.entry
    }

    @discardableResult
    public mutating func goForward(isAlive: (FocusHistoryEntry) -> Bool) -> FocusHistoryEntry? {
        guard let target = nextLiveIndex(direction: 1, isAlive: isAlive) else {
            return nil
        }
        currentIndex = target.index
        entries[target.index] = target.entry
        return target.entry
    }

    public mutating func reset() {
        entries.removeAll(keepingCapacity: false)
        currentIndex = nil
    }

    public mutating func replaceCurrent(_ entry: FocusHistoryEntry) {
        guard let currentIndex, entries.indices.contains(currentIndex) else {
            return
        }
        entries[currentIndex] = entry
    }

    private func nextLiveIndex(
        direction: Int,
        isAlive: (FocusHistoryEntry) -> Bool
    ) -> (index: Int, entry: FocusHistoryEntry)? {
        guard let currentIndex, entries.indices.contains(currentIndex) else {
            return nil
        }
        let origin = entries[currentIndex]
        var idx = currentIndex + direction
        while entries.indices.contains(idx) {
            if let resolved = resolveLiveEntry(entries[idx], isAlive: isAlive),
               !isRedundantTarget(resolved, relativeTo: origin) {
                return (idx, resolved)
            }
            idx += direction
        }
        return nil
    }

    private func resolveLiveEntry(
        _ entry: FocusHistoryEntry,
        isAlive: (FocusHistoryEntry) -> Bool
    ) -> FocusHistoryEntry? {
        if isAlive(entry) {
            return entry
        }
        if entry.terminalLeafID != nil {
            let tabFallback = FocusHistoryEntry(
                workspaceID: entry.workspaceID,
                tabID: entry.tabID,
                terminalLeafID: nil
            )
            if isAlive(tabFallback) {
                return tabFallback
            }
        }
        return nil
    }

    private func isRedundantTarget(
        _ candidate: FocusHistoryEntry,
        relativeTo origin: FocusHistoryEntry
    ) -> Bool {
        if candidate == origin {
            return true
        }
        if candidate.terminalLeafID == nil
            && candidate.workspaceID == origin.workspaceID
            && candidate.tabID == origin.tabID {
            return true
        }
        return false
    }
}

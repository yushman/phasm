import Foundation

public enum SidebarSection: String, Sendable, Equatable, Codable, CaseIterable {
    case workspaces
    case git

    public static let defaultVisibleSections: Set<SidebarSection> = [.workspaces, .git]
}

public enum GitPanelTab: String, Sendable, Equatable, Codable, CaseIterable {
    case branches
    case changes
    case history
}

public enum MainTabCategory: Int, CaseIterable, Comparable, Sendable, Equatable {
    case files = 0
    case agents = 1
    case terminals = 2
    case codeEditors = 3
    case diffs = 4
    case plugins = 5

    public static func < (lhs: MainTabCategory, rhs: MainTabCategory) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

extension TerminalSession {
    public func isAgentSession(showAgentStatus: Bool) -> Bool {
        initialCommand != nil
            || agentState.shouldShowStatusChrome(agentControlEnabled: showAgentStatus)
            || externalSessionID != nil
            || detectedAgentKind != nil
    }
}

public enum MainTabKind: Sendable, Equatable {
    case file(line: Int? = nil, column: Int? = nil)
    case diff(staged: Bool)
    case compareFiles(left: URL, right: URL)
    case commitDiff(commitHash: String, shortHash: String, subject: String, path: String)
    case turnDiff(baselineTreeSHA: String, afterTreeSHA: String, path: String)
    case pushPreview
    case projectTree
    case terminal(TerminalSession)
    case pluginView(PluginView)
}

public struct MainTabItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var title: String
    public var fileURL: URL? {
        didSet {
            if fileURL != oldValue {
                resolvedFilePath = fileURL?.standardizedFileURL.resolvingSymlinksInPath().path
            }
        }
    }
    public private(set) var resolvedFilePath: String?
    public var kind: MainTabKind
    public var isDirty: Bool
    public var hasExternalUpdate: Bool
    public var isPinned: Bool

    public init(
        id: UUID = UUID(),
        title: String? = nil,
        fileURL: URL? = nil,
        kind: MainTabKind,
        isDirty: Bool = false,
        hasExternalUpdate: Bool = false,
        isPinned: Bool = false
    ) {
        let normalizedURL = fileURL?.standardizedFileURL
        self.id = id
        self.fileURL = normalizedURL
        self.resolvedFilePath = normalizedURL?.resolvingSymlinksInPath().path
        self.kind = kind
        self.isDirty = isDirty
        self.hasExternalUpdate = hasExternalUpdate
        self.isPinned = isPinned
        self.title = title ?? Self.defaultTitle(for: kind, fileURL: normalizedURL)
    }

    public static func defaultTitle(for kind: MainTabKind, fileURL: URL?) -> String {
        switch kind {
        case .file:
            return fileURL?.lastPathComponent ?? "Untitled"
        case .diff:
            let name = fileURL?.lastPathComponent ?? "Diff"
            return "\(name) (Diff)"
        case .compareFiles(let left, let right):
            return "\(left.lastPathComponent) ↔ \(right.lastPathComponent)"
        case .commitDiff(_, let shortHash, _, let path):
            let name = fileURL?.lastPathComponent ?? URL(fileURLWithPath: path).lastPathComponent
            return "\(name) (\(shortHash))"
        case .turnDiff(_, _, let path):
            let name = fileURL?.lastPathComponent ?? URL(fileURLWithPath: path).lastPathComponent
            return "\(name) (Last Turn)"
        case .pushPreview:
            return "Push"
        case .projectTree:
            return "Files"
        case .terminal(let session):
            return session.title
        case .pluginView(let view):
            return view.name
        }
    }

    public var isUnmodifiedClosable: Bool {
        guard !isDirty else { return false }
        switch kind {
        case .file, .diff, .compareFiles, .commitDiff, .turnDiff, .pushPreview:
            return true
        case .terminal, .projectTree, .pluginView:
            return false
        }
    }

    public func category(showAgentStatus: Bool) -> MainTabCategory {
        switch kind {
        case .projectTree:
            return .files
        case .terminal(let session):
            return session.isAgentSession(showAgentStatus: showAgentStatus) ? .agents : .terminals
        case .file:
            return .codeEditors
        case .diff, .compareFiles, .commitDiff, .turnDiff, .pushPreview:
            return .diffs
        case .pluginView:
            return .plugins
        }
    }
}

public struct MainTabGroup: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var tabs: [MainTabItem]
    public var activeTabID: UUID?
    public var tabAccessOrder: [UUID]

    public init(
        id: UUID = UUID(),
        tabs: [MainTabItem] = [],
        activeTabID: UUID? = nil,
        tabAccessOrder: [UUID]? = nil
    ) {
        self.id = id
        self.tabs = tabs
        if let activeTabID, tabs.contains(where: { $0.id == activeTabID }) {
            self.activeTabID = activeTabID
        } else {
            self.activeTabID = tabs.first?.id
        }

        let validIDs = Set(tabs.map(\.id))
        var order: [UUID] = []
        if let tabAccessOrder {
            var seen: Set<UUID> = []
            for tabID in tabAccessOrder where validIDs.contains(tabID) && seen.insert(tabID).inserted {
                order.append(tabID)
            }
            for tab in tabs where seen.insert(tab.id).inserted {
                order.append(tab.id)
            }
        } else {
            order = tabs.map(\.id)
            if let resolvedActive = self.activeTabID,
               let idx = order.firstIndex(of: resolvedActive) {
                order.remove(at: idx)
                order.append(resolvedActive)
            }
        }
        self.tabAccessOrder = order
    }

    public var activeTab: MainTabItem? {
        guard let activeTabID else { return nil }
        return tabs.first { $0.id == activeTabID }
    }

    public mutating func touchTab(_ tabID: UUID) {
        guard tabs.contains(where: { $0.id == tabID }) else { return }
        tabAccessOrder.removeAll { $0 == tabID }
        tabAccessOrder.append(tabID)
    }

    public mutating func removeAccessRecord(for tabID: UUID) {
        tabAccessOrder.removeAll { $0 == tabID }
    }

    public mutating func enforceTabLimit(_ tabLimit: Int) {
        guard tabLimit > 0, tabs.count > tabLimit else { return }

        while tabs.count > tabLimit {
            let candidateID = tabAccessOrder.first(where: { id in
                guard let tab = tabs.first(where: { $0.id == id }) else { return false }
                return isAutoEvictable(tab)
            }) ?? tabs.first(where: { isAutoEvictable($0) })?.id

            guard let evictID = candidateID else { break }
            tabs.removeAll { $0.id == evictID }
            tabAccessOrder.removeAll { $0 == evictID }
        }
    }

    public func isSortedByCategory(showAgentStatus: Bool) -> Bool {
        guard tabs.count > 1 else { return true }
        var previousCategory = tabs[0].category(showAgentStatus: showAgentStatus)
        for index in 1..<tabs.count {
            let currentCategory = tabs[index].category(showAgentStatus: showAgentStatus)
            if currentCategory < previousCategory {
                return false
            }
            previousCategory = currentCategory
        }
        return true
    }

    public mutating func sortTabs(showAgentStatus: Bool) {
        tabs = tabs
            .enumerated()
            .sorted { lhs, rhs in
                let lhsCategory = lhs.element.category(showAgentStatus: showAgentStatus)
                let rhsCategory = rhs.element.category(showAgentStatus: showAgentStatus)
                if lhsCategory != rhsCategory {
                    return lhsCategory < rhsCategory
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    public func categoryBounds(for category: MainTabCategory, showAgentStatus: Bool) -> ClosedRange<Int>? {
        var firstIndex: Int?
        var lastIndex: Int?
        for (index, tab) in tabs.enumerated() where tab.category(showAgentStatus: showAgentStatus) == category {
            if firstIndex == nil {
                firstIndex = index
            }
            lastIndex = index
        }
        guard let firstIndex, let lastIndex else { return nil }
        return firstIndex...lastIndex
    }

    public func groupedInsertionIndex(for category: MainTabCategory, showAgentStatus: Bool) -> Int {
        if let lastMatch = tabs.lastIndex(where: { $0.category(showAgentStatus: showAgentStatus) <= category }) {
            return lastMatch + 1
        }
        return 0
    }

    private func isAutoEvictable(_ tab: MainTabItem) -> Bool {
        guard tab.id != activeTabID, !tab.isDirty, !tab.isPinned else {
            return false
        }
        switch tab.kind {
        case .file, .diff, .compareFiles, .commitDiff, .turnDiff, .pushPreview:
            return true
        case .terminal, .projectTree, .pluginView:
            return false
        }
    }
}

public indirect enum MainPaneNode: Sendable, Equatable {
    case tabs(MainTabGroup)
    case split(axis: TerminalSplitAxis, ratio: Double, first: MainPaneNode, second: MainPaneNode)

    public var allTabGroups: [MainTabGroup] {
        switch self {
        case .tabs(let group):
            return [group]
        case .split(_, _, let first, let second):
            return first.allTabGroups + second.allTabGroups
        }
    }

    public func group(for id: UUID) -> MainTabGroup? {
        switch self {
        case .tabs(let group):
            return group.id == id ? group : nil
        case .split(_, _, let first, let second):
            return first.group(for: id) ?? second.group(for: id)
        }
    }

    public func tab(withID id: UUID) -> MainTabItem? {
        switch self {
        case .tabs(let group):
            return group.tabs.first { $0.id == id }
        case .split(_, _, let first, let second):
            return first.tab(withID: id) ?? second.tab(withID: id)
        }
    }

    public func isSortedByCategory(showAgentStatus: Bool) -> Bool {
        switch self {
        case .tabs(let group):
            return group.isSortedByCategory(showAgentStatus: showAgentStatus)
        case .split(_, _, let first, let second):
            return first.isSortedByCategory(showAgentStatus: showAgentStatus)
                && second.isSortedByCategory(showAgentStatus: showAgentStatus)
        }
    }

    public mutating func sortTabs(showAgentStatus: Bool) {
        switch self {
        case .tabs(var group):
            group.sortTabs(showAgentStatus: showAgentStatus)
            self = .tabs(group)
        case .split(let axis, let ratio, var first, var second):
            first.sortTabs(showAgentStatus: showAgentStatus)
            second.sortTabs(showAgentStatus: showAgentStatus)
            self = .split(axis: axis, ratio: ratio, first: first, second: second)
        }
    }

    @discardableResult
    public mutating func openTab(
        _ tab: MainTabItem,
        in groupID: UUID,
        tabLimit: Int = 0,
        groupTabs: Bool = false,
        showAgentStatus: Bool = false
    ) -> Bool {
        switch self {
        case .tabs(var group):
            guard group.id == groupID else { return false }
            if let existingIndex = group.tabs.firstIndex(where: { $0.id == tab.id }) {
                group.tabs[existingIndex] = tab
            } else if groupTabs {
                let category = tab.category(showAgentStatus: showAgentStatus)
                let insertIdx = group.groupedInsertionIndex(for: category, showAgentStatus: showAgentStatus)
                group.tabs.insert(tab, at: insertIdx)
            } else {
                group.tabs.append(tab)
            }
            group.activeTabID = tab.id
            group.touchTab(tab.id)
            group.enforceTabLimit(tabLimit)
            self = .tabs(group)
            return true
        case .split(let axis, let ratio, var first, var second):
            if first.openTab(tab, in: groupID, tabLimit: tabLimit, groupTabs: groupTabs, showAgentStatus: showAgentStatus) {
                self = .split(axis: axis, ratio: ratio, first: first, second: second)
                return true
            }
            if second.openTab(tab, in: groupID, tabLimit: tabLimit, groupTabs: groupTabs, showAgentStatus: showAgentStatus) {
                self = .split(axis: axis, ratio: ratio, first: first, second: second)
                return true
            }
            return false
        }
    }

    @discardableResult
    public mutating func selectTab(id tabID: UUID, in groupID: UUID) -> Bool {
        switch self {
        case .tabs(var group):
            guard group.id == groupID,
                  group.tabs.contains(where: { $0.id == tabID }) else {
                return false
            }
            group.activeTabID = tabID
            group.touchTab(tabID)
            self = .tabs(group)
            return true
        case .split(let axis, let ratio, var first, var second):
            if first.selectTab(id: tabID, in: groupID) {
                self = .split(axis: axis, ratio: ratio, first: first, second: second)
                return true
            }
            if second.selectTab(id: tabID, in: groupID) {
                self = .split(axis: axis, ratio: ratio, first: first, second: second)
                return true
            }
            return false
        }
    }

    @discardableResult
    public mutating func moveTab(
        id tabID: UUID,
        from sourceGroupID: UUID,
        to targetGroupID: UUID,
        at targetIndex: Int?,
        tabLimit: Int = 0,
        groupTabs: Bool = false,
        showAgentStatus: Bool = false
    ) -> Bool {
        if sourceGroupID == targetGroupID {
            return reorderTab(
                id: tabID,
                in: sourceGroupID,
                to: targetIndex,
                groupTabs: groupTabs,
                showAgentStatus: showAgentStatus
            )
        }

        guard let sourceGroup = group(for: sourceGroupID),
              let tab = sourceGroup.tabs.first(where: { $0.id == tabID }),
              group(for: targetGroupID) != nil else {
            return false
        }

        let original = self
        let removed = removingTab(id: tabID, in: sourceGroupID)
        guard removed.didClose, var nextNode = removed.node else {
            return false
        }
        guard nextNode.insertTab(
            tab,
            in: targetGroupID,
            at: targetIndex,
            tabLimit: tabLimit,
            groupTabs: groupTabs,
            showAgentStatus: showAgentStatus
        ) else {
            self = original
            return false
        }
        self = nextNode
        return true
    }

    private mutating func reorderTab(
        id tabID: UUID,
        in groupID: UUID,
        to targetIndex: Int?,
        groupTabs: Bool = false,
        showAgentStatus: Bool = false
    ) -> Bool {
        switch self {
        case .tabs(var group):
            guard group.id == groupID,
                  let oldIndex = group.tabs.firstIndex(where: { $0.id == tabID }) else {
                return false
            }
            let clampedRawTarget: Int
            if groupTabs {
                let category = group.tabs[oldIndex].category(showAgentStatus: showAgentStatus)
                if let bounds = group.categoryBounds(for: category, showAgentStatus: showAgentStatus) {
                    let minSlot = bounds.lowerBound
                    let maxSlot = bounds.upperBound + 1
                    clampedRawTarget = targetIndex.map { min(max($0, minSlot), maxSlot) } ?? maxSlot
                } else {
                    clampedRawTarget = targetIndex.map { min(max($0, 0), group.tabs.count) } ?? group.tabs.count
                }
            } else {
                clampedRawTarget = targetIndex.map { min(max($0, 0), group.tabs.count) } ?? group.tabs.count
            }
            let tab = group.tabs.remove(at: oldIndex)
            let adjustedTarget = clampedRawTarget > oldIndex ? clampedRawTarget - 1 : clampedRawTarget
            let finalIndex = min(max(adjustedTarget, 0), group.tabs.count)
            group.tabs.insert(tab, at: finalIndex)
            group.activeTabID = tab.id
            group.touchTab(tab.id)
            self = .tabs(group)
            return true
        case .split(let axis, let ratio, var first, var second):
            if first.reorderTab(id: tabID, in: groupID, to: targetIndex, groupTabs: groupTabs, showAgentStatus: showAgentStatus) {
                self = .split(axis: axis, ratio: ratio, first: first, second: second)
                return true
            }
            if second.reorderTab(id: tabID, in: groupID, to: targetIndex, groupTabs: groupTabs, showAgentStatus: showAgentStatus) {
                self = .split(axis: axis, ratio: ratio, first: first, second: second)
                return true
            }
            return false
        }
    }

    private mutating func insertTab(
        _ tab: MainTabItem,
        in groupID: UUID,
        at targetIndex: Int?,
        tabLimit: Int,
        groupTabs: Bool = false,
        showAgentStatus: Bool = false
    ) -> Bool {
        switch self {
        case .tabs(var group):
            guard group.id == groupID else { return false }
            group.tabs.removeAll { $0.id == tab.id }
            let insertIdx: Int
            if groupTabs {
                let category = tab.category(showAgentStatus: showAgentStatus)
                if let bounds = group.categoryBounds(for: category, showAgentStatus: showAgentStatus) {
                    let minSlot = bounds.lowerBound
                    let maxSlot = bounds.upperBound + 1
                    insertIdx = targetIndex.map { min(max($0, minSlot), maxSlot) } ?? maxSlot
                } else {
                    insertIdx = group.groupedInsertionIndex(for: category, showAgentStatus: showAgentStatus)
                }
            } else {
                insertIdx = targetIndex.map { min(max($0, 0), group.tabs.count) } ?? group.tabs.count
            }
            group.tabs.insert(tab, at: insertIdx)
            group.activeTabID = tab.id
            group.touchTab(tab.id)
            group.enforceTabLimit(tabLimit)
            self = .tabs(group)
            return true
        case .split(let axis, let ratio, var first, var second):
            if first.insertTab(tab, in: groupID, at: targetIndex, tabLimit: tabLimit, groupTabs: groupTabs, showAgentStatus: showAgentStatus) {
                self = .split(axis: axis, ratio: ratio, first: first, second: second)
                return true
            }
            if second.insertTab(tab, in: groupID, at: targetIndex, tabLimit: tabLimit, groupTabs: groupTabs, showAgentStatus: showAgentStatus) {
                self = .split(axis: axis, ratio: ratio, first: first, second: second)
                return true
            }
            return false
        }
    }

    @discardableResult
    public mutating func closeTab(id tabID: UUID, in groupID: UUID) -> Bool {
        let result = removingTab(id: tabID, in: groupID)
        guard result.didClose else { return false }
        self = result.node ?? .tabs(MainTabGroup())
        return true
    }

    @discardableResult
    public mutating func closeGroup(id groupID: UUID) -> Bool {
        let result = removingGroup(id: groupID)
        guard result.didClose, let nextNode = result.node else { return false }
        self = nextNode
        return true
    }

    @discardableResult
    public mutating func splitGroup(
        id groupID: UUID,
        axis: TerminalSplitAxis,
        newTab: MainTabItem? = nil,
        ratio: Double = 0.5
    ) -> UUID {
        let clampedRatio = min(max(ratio, 0.1), 0.9)
        switch self {
        case .tabs(let group):
            guard group.id == groupID else {
                return group.id
            }
            let newGroup = MainTabGroup(
                tabs: newTab.map { [$0] } ?? [],
                activeTabID: newTab?.id
            )
            self = .split(
                axis: axis,
                ratio: clampedRatio,
                first: .tabs(group),
                second: .tabs(newGroup)
            )
            return newGroup.id
        case .split(let currentAxis, let currentRatio, var first, var second):
            if first.group(for: groupID) != nil {
                let createdID = first.splitGroup(id: groupID, axis: axis, newTab: newTab, ratio: clampedRatio)
                self = .split(axis: currentAxis, ratio: currentRatio, first: first, second: second)
                return createdID
            }
            if second.group(for: groupID) != nil {
                let createdID = second.splitGroup(id: groupID, axis: axis, newTab: newTab, ratio: clampedRatio)
                self = .split(axis: currentAxis, ratio: currentRatio, first: first, second: second)
                return createdID
            }
            return allTabGroups.first?.id ?? groupID
        }
    }

    @discardableResult
    public mutating func splitAndMoveTab(
        id tabID: UUID,
        from groupID: UUID,
        axis: TerminalSplitAxis,
        ratio: Double = 0.5
    ) -> UUID? {
        guard let sourceGroup = group(for: groupID),
              sourceGroup.tabs.count > 1,
              let movedTab = sourceGroup.tabs.first(where: { $0.id == tabID }) else {
            return nil
        }

        let removed = removingTab(id: tabID, in: groupID)
        guard removed.didClose, var nextNode = removed.node else {
            return nil
        }
        let newGroupID = nextNode.splitGroup(id: groupID, axis: axis, newTab: movedTab, ratio: ratio)
        self = nextNode
        return newGroupID
    }

    @discardableResult
    public mutating func updateTab(id tabID: UUID, transform: (inout MainTabItem) -> Void) -> Bool {
        switch self {
        case .tabs(var group):
            guard let index = group.tabs.firstIndex(where: { $0.id == tabID }) else {
                return false
            }
            transform(&group.tabs[index])
            self = .tabs(group)
            return true
        case .split(let axis, let ratio, var first, var second):
            if first.updateTab(id: tabID, transform: transform) {
                self = .split(axis: axis, ratio: ratio, first: first, second: second)
                return true
            }
            if second.updateTab(id: tabID, transform: transform) {
                self = .split(axis: axis, ratio: ratio, first: first, second: second)
                return true
            }
            return false
        }
    }

    private func removingTab(id tabID: UUID, in groupID: UUID) -> (didClose: Bool, node: MainPaneNode?) {
        switch self {
        case .tabs(var group):
            guard group.id == groupID,
                  let index = group.tabs.firstIndex(where: { $0.id == tabID }) else {
                return (false, self)
            }
            group.tabs.remove(at: index)
            group.removeAccessRecord(for: tabID)
            if group.tabs.isEmpty {
                return (true, nil)
            }
            if group.activeTabID == tabID {
                let nextIndex = min(index, group.tabs.count - 1)
                let nextID = group.tabs[nextIndex].id
                group.activeTabID = nextID
                group.touchTab(nextID)
            }
            return (true, .tabs(group))
        case .split(let axis, let ratio, let first, let second):
            let firstResult = first.removingTab(id: tabID, in: groupID)
            if firstResult.didClose {
                switch (firstResult.node, second) {
                case (.none, let remaining):
                    return (true, remaining)
                case (.some(let updatedFirst), let currentSecond):
                    return (true, .split(axis: axis, ratio: ratio, first: updatedFirst, second: currentSecond))
                }
            }
            let secondResult = second.removingTab(id: tabID, in: groupID)
            if secondResult.didClose {
                switch (first, secondResult.node) {
                case (let currentFirst, .none):
                    return (true, currentFirst)
                case (let currentFirst, .some(let updatedSecond)):
                    return (true, .split(axis: axis, ratio: ratio, first: currentFirst, second: updatedSecond))
                }
            }
            return (false, self)
        }
    }

    private func removingGroup(id groupID: UUID) -> (didClose: Bool, node: MainPaneNode?) {
        switch self {
        case .tabs(let group):
            guard group.id == groupID else {
                return (false, self)
            }
            return (true, nil)
        case .split(let axis, let ratio, let first, let second):
            let firstResult = first.removingGroup(id: groupID)
            if firstResult.didClose {
                switch (firstResult.node, second) {
                case (.none, let remaining):
                    return (true, remaining)
                case (.some(let updatedFirst), let currentSecond):
                    return (true, .split(axis: axis, ratio: ratio, first: updatedFirst, second: currentSecond))
                }
            }
            let secondResult = second.removingGroup(id: groupID)
            if secondResult.didClose {
                switch (first, secondResult.node) {
                case (let currentFirst, .none):
                    return (true, currentFirst)
                case (let currentFirst, .some(let updatedSecond)):
                    return (true, .split(axis: axis, ratio: ratio, first: currentFirst, second: updatedSecond))
                }
            }
            return (false, self)
        }
    }
}

public struct WorkspaceContext: Identifiable, Sendable {
    public let id: UUID
    public var rootURL: URL {
        didSet {
            if rootURL != oldValue {
                resolvedRootPath = rootURL.standardizedFileURL.resolvingSymlinksInPath().path
            }
        }
    }
    public private(set) var resolvedRootPath: String
    public var name: String
    public var parentWorkspaceID: UUID?
    public var mainPaneRoot: MainPaneNode
    public var activeGroupID: UUID
    public var recentFileURLs: [URL]
    public var agentTracker: AgentChangeTracker
    public var reviewComments: [InlineReviewComment]
    public var lastFocusedTerminalTabID: UUID?
    public var tabLimit: Int
    public var groupTabs: Bool
    public var showAgentStatus: Bool
    private var resolvedPathCache: [URL: String]

    public init(
        id: UUID = UUID(),
        rootURL: URL,
        name: String? = nil,
        parentWorkspaceID: UUID? = nil,
        mainPaneRoot: MainPaneNode? = nil,
        activeGroupID: UUID? = nil,
        recentFileURLs: [URL] = [],
        agentTracker: AgentChangeTracker = AgentChangeTracker(),
        reviewComments: [InlineReviewComment] = [],
        lastFocusedTerminalTabID: UUID? = nil,
        tabLimit: Int = 10,
        groupTabs: Bool = false,
        showAgentStatus: Bool = false
    ) {
        let normalizedRoot = rootURL.standardizedFileURL
        self.id = id
        self.rootURL = normalizedRoot
        self.resolvedRootPath = normalizedRoot.resolvingSymlinksInPath().path
        self.name = name ?? (normalizedRoot.lastPathComponent.isEmpty ? normalizedRoot.path : normalizedRoot.lastPathComponent)
        self.parentWorkspaceID = parentWorkspaceID

        if let mainPaneRoot {
            self.mainPaneRoot = mainPaneRoot
            if let activeGroupID, mainPaneRoot.group(for: activeGroupID) != nil {
                self.activeGroupID = activeGroupID
            } else if let firstGroupID = mainPaneRoot.allTabGroups.first?.id {
                self.activeGroupID = firstGroupID
            } else {
                let fallback = MainTabGroup()
                self.mainPaneRoot = .tabs(fallback)
                self.activeGroupID = fallback.id
            }
        } else {
            let initialGroup = MainTabGroup()
            self.mainPaneRoot = .tabs(initialGroup)
            self.activeGroupID = initialGroup.id
        }

        let normalizedRecents = recentFileURLs.map(\.standardizedFileURL)
        self.recentFileURLs = normalizedRecents
        var cache: [URL: String] = [:]
        cache.reserveCapacity(normalizedRecents.count)
        for url in normalizedRecents {
            cache[url] = url.resolvingSymlinksInPath().path
        }
        self.resolvedPathCache = cache
        self.agentTracker = agentTracker
        self.reviewComments = reviewComments
        self.lastFocusedTerminalTabID = lastFocusedTerminalTabID
        self.tabLimit = max(0, tabLimit)
        self.groupTabs = groupTabs
        self.showAgentStatus = showAgentStatus
    }

    public func isSortedByCategory(showAgentStatus: Bool? = nil) -> Bool {
        mainPaneRoot.isSortedByCategory(showAgentStatus: showAgentStatus ?? self.showAgentStatus)
    }

    public mutating func sortTabs(showAgentStatus: Bool? = nil) {
        mainPaneRoot.sortTabs(showAgentStatus: showAgentStatus ?? self.showAgentStatus)
    }

    @discardableResult
    public mutating func openFile(
        _ url: URL,
        line: Int? = nil,
        column: Int? = nil,
        inGroup groupID: UUID? = nil
    ) -> MainTabItem {
        let normalized = url.standardizedFileURL
        let targetPath = resolvedPath(for: normalized)
        resolvedPathCache[normalized] = targetPath
        recordRecentFile(normalized, resolvedPath: targetPath)
        let targetGroupID = resolvedGroupID(groupID)
        activeGroupID = targetGroupID

        if let group = mainPaneRoot.group(for: targetGroupID),
           let existing = group.tabs.first(where: {
               if case .file = $0.kind {
                   return $0.resolvedFilePath == targetPath
               }
               return false
           }) {
            if line != nil || column != nil {
                mainPaneRoot.updateTab(id: existing.id) { tab in
                    tab.kind = .file(line: line, column: column)
                }
            }
            mainPaneRoot.selectTab(id: existing.id, in: targetGroupID)
            return mainPaneRoot.tab(withID: existing.id) ?? existing
        }

        let tab = MainTabItem(
            fileURL: normalized,
            kind: .file(line: line, column: column)
        )
        mainPaneRoot.openTab(
            tab,
            in: targetGroupID,
            tabLimit: tabLimit,
            groupTabs: groupTabs,
            showAgentStatus: showAgentStatus
        )
        return tab
    }

    @discardableResult
    public mutating func openDiff(
        _ url: URL,
        staged: Bool,
        inGroup groupID: UUID? = nil
    ) -> MainTabItem {
        let normalized = url.standardizedFileURL
        let targetPath = resolvedPath(for: normalized)
        resolvedPathCache[normalized] = targetPath
        let targetGroupID = resolvedGroupID(groupID)
        activeGroupID = targetGroupID

        if let group = mainPaneRoot.group(for: targetGroupID),
           let existing = group.tabs.first(where: {
               if case .diff = $0.kind {
                   return $0.resolvedFilePath == targetPath
               }
               return false
           }) {
            if existing.kind != .diff(staged: staged) {
                mainPaneRoot.updateTab(id: existing.id) { tab in
                    tab.kind = .diff(staged: staged)
                }
            }
            mainPaneRoot.selectTab(id: existing.id, in: targetGroupID)
            return mainPaneRoot.tab(withID: existing.id) ?? existing
        }

        let tab = MainTabItem(
            fileURL: normalized,
            kind: .diff(staged: staged)
        )
        mainPaneRoot.openTab(
            tab,
            in: targetGroupID,
            tabLimit: tabLimit,
            groupTabs: groupTabs,
            showAgentStatus: showAgentStatus
        )
        return tab
    }

    @discardableResult
    public mutating func openCompareFiles(
        left: URL,
        right: URL,
        inGroup groupID: UUID? = nil
    ) -> MainTabItem {
        let normalizedLeft = left.standardizedFileURL
        let normalizedRight = right.standardizedFileURL
        let leftPath = resolvedPath(for: normalizedLeft)
        let rightPath = resolvedPath(for: normalizedRight)
        resolvedPathCache[normalizedLeft] = leftPath
        resolvedPathCache[normalizedRight] = rightPath
        let targetGroupID = resolvedGroupID(groupID)
        activeGroupID = targetGroupID

        if let group = mainPaneRoot.group(for: targetGroupID),
           let existing = group.tabs.first(where: { tab in
               guard case .compareFiles(let existingLeft, let existingRight) = tab.kind else {
                   return false
               }
               return resolvedPath(for: existingLeft) == leftPath
                   && resolvedPath(for: existingRight) == rightPath
           }) {
            mainPaneRoot.selectTab(id: existing.id, in: targetGroupID)
            return existing
        }

        let tab = MainTabItem(
            fileURL: normalizedRight,
            kind: .compareFiles(left: normalizedLeft, right: normalizedRight)
        )
        mainPaneRoot.openTab(
            tab,
            in: targetGroupID,
            tabLimit: tabLimit,
            groupTabs: groupTabs,
            showAgentStatus: showAgentStatus
        )
        return tab
    }

    @discardableResult
    public mutating func openCommitDiff(
        commitHash: String,
        shortHash: String,
        subject: String,
        path: String,
        inGroup groupID: UUID? = nil
    ) -> MainTabItem {
        let resolvedShortHash = shortHash.isEmpty ? String(commitHash.prefix(7)) : shortHash
        let fileURL = rootURL.appendingPathComponent(path).standardizedFileURL
        let targetGroupID = resolvedGroupID(groupID)
        activeGroupID = targetGroupID

        if let group = mainPaneRoot.group(for: targetGroupID),
           let existing = group.tabs.first(where: { tab in
               guard case .commitDiff(let existingHash, _, _, let existingPath) = tab.kind else {
                   return false
               }
               return existingHash == commitHash && existingPath == path
           }) {
            mainPaneRoot.selectTab(id: existing.id, in: targetGroupID)
            return existing
        }

        let tab = MainTabItem(
            fileURL: fileURL,
            kind: .commitDiff(
                commitHash: commitHash,
                shortHash: resolvedShortHash,
                subject: subject,
                path: path
            )
        )
        mainPaneRoot.openTab(
            tab,
            in: targetGroupID,
            tabLimit: tabLimit,
            groupTabs: groupTabs,
            showAgentStatus: showAgentStatus
        )
        return tab
    }

    @discardableResult
    public mutating func openTurnDiff(
        baselineTreeSHA: String,
        afterTreeSHA: String,
        path: String,
        inGroup groupID: UUID? = nil
    ) -> MainTabItem {
        let fileURL = rootURL.appendingPathComponent(path).standardizedFileURL
        let targetGroupID = resolvedGroupID(groupID)
        activeGroupID = targetGroupID

        if let group = mainPaneRoot.group(for: targetGroupID),
           let existing = group.tabs.first(where: { tab in
               guard case .turnDiff(let existingBaseline, let existingAfter, let existingPath) = tab.kind else {
                   return false
               }
               return existingBaseline == baselineTreeSHA
                   && existingAfter == afterTreeSHA
                   && existingPath == path
           }) {
            mainPaneRoot.selectTab(id: existing.id, in: targetGroupID)
            return existing
        }

        let tab = MainTabItem(
            fileURL: fileURL,
            kind: .turnDiff(
                baselineTreeSHA: baselineTreeSHA,
                afterTreeSHA: afterTreeSHA,
                path: path
            )
        )
        mainPaneRoot.openTab(
            tab,
            in: targetGroupID,
            tabLimit: tabLimit,
            groupTabs: groupTabs,
            showAgentStatus: showAgentStatus
        )
        return tab
    }

    @discardableResult
    public mutating func openPushPreview(inGroup groupID: UUID? = nil) -> MainTabItem {
        for group in mainPaneRoot.allTabGroups {
            if let existing = group.tabs.first(where: {
                if case .pushPreview = $0.kind { return true }
                return false
            }) {
                activeGroupID = group.id
                mainPaneRoot.selectTab(id: existing.id, in: group.id)
                return existing
            }
        }

        let targetGroupID = resolvedGroupID(groupID)
        activeGroupID = targetGroupID
        let tab = MainTabItem(
            title: "Push",
            fileURL: rootURL,
            kind: .pushPreview
        )
        mainPaneRoot.openTab(
            tab,
            in: targetGroupID,
            tabLimit: tabLimit,
            groupTabs: groupTabs,
            showAgentStatus: showAgentStatus
        )
        return tab
    }

    @discardableResult
    public mutating func swapCompareFiles(tabID: UUID) -> MainTabItem? {
        var updatedTab: MainTabItem?
        let didUpdate = mainPaneRoot.updateTab(id: tabID) { item in
            guard case .compareFiles(let left, let right) = item.kind else { return }
            let nextKind: MainTabKind = .compareFiles(left: right, right: left)
            item.kind = nextKind
            item.fileURL = left
            item.title = MainTabItem.defaultTitle(for: nextKind, fileURL: left)
            updatedTab = item
        }
        return didUpdate ? updatedTab : nil
    }

    @discardableResult
    public mutating func openProjectTree(inGroup groupID: UUID? = nil) -> MainTabItem {
        let targetGroupID = resolvedGroupID(groupID)
        activeGroupID = targetGroupID

        if let group = mainPaneRoot.group(for: targetGroupID),
           let existing = group.tabs.first(where: {
               if case .projectTree = $0.kind {
                   return true
               }
               return false
           }) {
            mainPaneRoot.selectTab(id: existing.id, in: targetGroupID)
            return existing
        }

        let tab = MainTabItem(
            title: "Files",
            fileURL: rootURL,
            kind: .projectTree
        )
        mainPaneRoot.openTab(
            tab,
            in: targetGroupID,
            tabLimit: tabLimit,
            groupTabs: groupTabs,
            showAgentStatus: showAgentStatus
        )
        return tab
    }

    @discardableResult
    public mutating func openTerminal(
        _ session: TerminalSession,
        inGroup groupID: UUID? = nil
    ) -> MainTabItem {
        let targetGroupID = resolvedGroupID(groupID)
        activeGroupID = targetGroupID

        if let group = mainPaneRoot.group(for: targetGroupID),
           let existing = group.tabs.first(where: {
               if case .terminal(let existingSession) = $0.kind {
                   return existingSession.id == session.id
               }
               return false
           }) {
            mainPaneRoot.selectTab(id: existing.id, in: targetGroupID)
            lastFocusedTerminalTabID = existing.id
            return existing
        }

        let tab = MainTabItem(
            title: session.title,
            fileURL: session.workingDirectory,
            kind: .terminal(session)
        )
        mainPaneRoot.openTab(
            tab,
            in: targetGroupID,
            tabLimit: tabLimit,
            groupTabs: groupTabs,
            showAgentStatus: showAgentStatus
        )
        lastFocusedTerminalTabID = tab.id
        return tab
    }

    @discardableResult
    public mutating func openPluginView(
        _ view: PluginView,
        inGroup groupID: UUID? = nil
    ) -> MainTabItem {
        if view.singleton {
            for group in mainPaneRoot.allTabGroups {
                if let existing = group.tabs.first(where: { tab in
                    guard case .pluginView(let existingView) = tab.kind else {
                        return false
                    }
                    return existingView.pluginID == view.pluginID && existingView.id == view.id
                }) {
                    activeGroupID = group.id
                    mainPaneRoot.selectTab(id: existing.id, in: group.id)
                    return existing
                }
            }
        }

        let targetGroupID = resolvedGroupID(groupID)
        activeGroupID = targetGroupID
        let tab = MainTabItem(
            title: view.name,
            fileURL: view.pluginDirectory,
            kind: .pluginView(view)
        )
        mainPaneRoot.openTab(
            tab,
            in: targetGroupID,
            tabLimit: tabLimit,
            groupTabs: groupTabs,
            showAgentStatus: showAgentStatus
        )
        return tab
    }

    @discardableResult
    public mutating func closeTab(id tabID: UUID, inGroup groupID: UUID? = nil) -> Bool {
        let targetGroupID = resolvedGroupID(groupID)
        let closed = mainPaneRoot.closeTab(id: tabID, in: targetGroupID)
        if closed {
            if mainPaneRoot.group(for: activeGroupID) == nil {
                activeGroupID = mainPaneRoot.allTabGroups.first?.id ?? activeGroupID
            }
            if lastFocusedTerminalTabID == tabID {
                lastFocusedTerminalTabID = nil
            }
        }
        return closed
    }

    @discardableResult
    public mutating func closeGroup(id groupID: UUID? = nil) -> Bool {
        let targetGroupID = resolvedGroupID(groupID)
        let terminalTabIDs = Set(
            (mainPaneRoot.group(for: targetGroupID)?.tabs ?? []).compactMap { tab -> UUID? in
                if case .terminal = tab.kind {
                    return tab.id
                }
                return nil
            }
        )
        let closed = mainPaneRoot.closeGroup(id: targetGroupID)
        if closed {
            if mainPaneRoot.group(for: activeGroupID) == nil {
                activeGroupID = mainPaneRoot.allTabGroups.first?.id ?? activeGroupID
            }
            if let lastTerminalID = lastFocusedTerminalTabID, terminalTabIDs.contains(lastTerminalID) {
                lastFocusedTerminalTabID = nil
            }
        }
        return closed
    }

    @discardableResult
    public mutating func closeTabs(ids tabIDs: [UUID], inGroup groupID: UUID? = nil) -> [UUID] {
        let targetGroupID = resolvedGroupID(groupID)
        var closed: [UUID] = []
        for tabID in tabIDs where closeTab(id: tabID, inGroup: targetGroupID) {
            closed.append(tabID)
        }
        return closed
    }

    @discardableResult
    public mutating func closeOtherTabs(keeping tabID: UUID, inGroup groupID: UUID? = nil) -> [UUID] {
        let targetGroupID = resolvedGroupID(groupID)
        guard let group = mainPaneRoot.group(for: targetGroupID),
              group.tabs.contains(where: { $0.id == tabID }) else {
            return []
        }
        let idsToClose = group.tabs.filter { $0.id != tabID }.map(\.id)
        return closeTabs(ids: idsToClose, inGroup: targetGroupID)
    }

    @discardableResult
    public mutating func closeAllTabs(inGroup groupID: UUID? = nil) -> [UUID] {
        let targetGroupID = resolvedGroupID(groupID)
        guard let group = mainPaneRoot.group(for: targetGroupID) else {
            return []
        }
        return closeTabs(ids: group.tabs.map(\.id), inGroup: targetGroupID)
    }

    @discardableResult
    public mutating func closeUnmodifiedTabs(inGroup groupID: UUID? = nil) -> [UUID] {
        let targetGroupID = resolvedGroupID(groupID)
        guard let group = mainPaneRoot.group(for: targetGroupID) else {
            return []
        }
        let idsToClose = group.tabs.filter(\.isUnmodifiedClosable).map(\.id)
        return closeTabs(ids: idsToClose, inGroup: targetGroupID)
    }

    @discardableResult
    public mutating func splitGroup(
        id groupID: UUID? = nil,
        axis: TerminalSplitAxis,
        newTab: MainTabItem? = nil,
        ratio: Double = 0.5
    ) -> UUID {
        let targetGroupID = resolvedGroupID(groupID)
        let newGroupID = mainPaneRoot.splitGroup(
            id: targetGroupID,
            axis: axis,
            newTab: newTab,
            ratio: ratio
        )
        activeGroupID = newGroupID
        return newGroupID
    }

    @discardableResult
    public mutating func splitAndMoveTab(
        id tabID: UUID,
        fromGroup groupID: UUID,
        axis: TerminalSplitAxis,
        ratio: Double = 0.5
    ) -> UUID? {
        guard let newGroupID = mainPaneRoot.splitAndMoveTab(
            id: tabID,
            from: groupID,
            axis: axis,
            ratio: ratio
        ) else {
            return nil
        }
        activeGroupID = newGroupID
        if let tab = mainPaneRoot.tab(withID: tabID), case .terminal = tab.kind {
            lastFocusedTerminalTabID = tabID
        }
        return newGroupID
    }

    public mutating func applyExternalFileChange(at url: URL) -> ExternalReloadAction {
        let outcome = agentTracker.handleFileSystemEvent(for: url)
        guard outcome == .externalAgentChange else {
            return .suppressed
        }

        let normalized = url.standardizedFileURL
        let targetPath = normalized.resolvingSymlinksInPath().path
        resolvedPathCache[normalized] = targetPath
        var firstAction: ExternalReloadAction = .noOpenTab

        for group in mainPaneRoot.allTabGroups {
            for tab in group.tabs where tab.resolvedFilePath == targetPath {
                guard case .file = tab.kind else { continue }
                if tab.isDirty {
                    mainPaneRoot.updateTab(id: tab.id) { $0.hasExternalUpdate = true }
                    if firstAction == .noOpenTab {
                        firstAction = .promptConflictBanner(tabID: tab.id)
                    }
                } else {
                    mainPaneRoot.updateTab(id: tab.id) { $0.hasExternalUpdate = false }
                    if firstAction == .noOpenTab {
                        firstAction = .autoReload(tabID: tab.id)
                    }
                }
            }
        }

        return firstAction
    }

    public func recentAndAgentFiles() -> [(url: URL, isAgentTouched: Bool)] {
        var result: [(url: URL, isAgentTouched: Bool)] = []
        var seen: Set<String> = []

        for url in agentTracker.agentTouchedURLs {
            let normalized = url.standardizedFileURL
            let key = resolvedPath(for: normalized)
            if seen.insert(key).inserted {
                result.append((url: normalized, isAgentTouched: true))
            }
        }

        for url in recentFileURLs {
            let normalized = url.standardizedFileURL
            let key = resolvedPath(for: normalized)
            if seen.insert(key).inserted {
                result.append((url: normalized, isAgentTouched: false))
            }
        }

        return result
    }

    public var activeGroup: MainTabGroup? {
        mainPaneRoot.group(for: activeGroupID) ?? mainPaneRoot.allTabGroups.first
    }

    public var activeTab: MainTabItem? {
        activeGroup?.activeTab
    }

    public mutating func openTab(_ tab: MainTabItem, inGroup groupID: UUID? = nil) {
        let targetGroupID = resolvedGroupID(groupID)
        activeGroupID = targetGroupID
        mainPaneRoot.openTab(
            tab,
            in: targetGroupID,
            tabLimit: tabLimit,
            groupTabs: groupTabs,
            showAgentStatus: showAgentStatus
        )
        if case .terminal = tab.kind {
            lastFocusedTerminalTabID = tab.id
        }
    }

    @discardableResult
    public mutating func moveTab(
        id tabID: UUID,
        from sourceGroupID: UUID,
        to targetGroupID: UUID,
        at targetIndex: Int?,
        groupTabs: Bool? = nil,
        showAgentStatus: Bool? = nil
    ) -> Bool {
        let moved = mainPaneRoot.moveTab(
            id: tabID,
            from: sourceGroupID,
            to: targetGroupID,
            at: targetIndex,
            tabLimit: tabLimit,
            groupTabs: groupTabs ?? self.groupTabs,
            showAgentStatus: showAgentStatus ?? self.showAgentStatus
        )
        if moved {
            if mainPaneRoot.group(for: targetGroupID) != nil {
                activeGroupID = targetGroupID
            } else if mainPaneRoot.group(for: activeGroupID) == nil {
                activeGroupID = mainPaneRoot.allTabGroups.first?.id ?? activeGroupID
            }
            if let tab = mainPaneRoot.tab(withID: tabID), case .terminal = tab.kind {
                lastFocusedTerminalTabID = tabID
            }
        }
        return moved
    }

    @discardableResult
    public mutating func selectTab(id tabID: UUID, inGroup groupID: UUID? = nil) -> Bool {
        let targetGroupID = resolvedGroupID(groupID)
        guard mainPaneRoot.selectTab(id: tabID, in: targetGroupID) else {
            return false
        }
        activeGroupID = targetGroupID
        if let tab = mainPaneRoot.tab(withID: tabID), case .terminal = tab.kind {
            lastFocusedTerminalTabID = tabID
        }
        return true
    }

    public mutating func markTabDirty(id tabID: UUID, isDirty: Bool) {
        mainPaneRoot.updateTab(id: tabID) { tab in
            tab.isDirty = isDirty
            if !isDirty {
                tab.hasExternalUpdate = false
            }
        }
    }

    public mutating func clearExternalUpdate(id tabID: UUID) {
        mainPaneRoot.updateTab(id: tabID) { tab in
            tab.hasExternalUpdate = false
        }
    }

    @discardableResult
    public mutating func updateTerminalSession(
        tabID: UUID,
        transform: (inout TerminalSession) -> Void
    ) -> Bool {
        let showAgentStatus = self.showAgentStatus
        var categoryChanged = false
        let updated = mainPaneRoot.updateTab(id: tabID) { tab in
            guard case .terminal(var session) = tab.kind else { return }
            let previousCategory = tab.category(showAgentStatus: showAgentStatus)
            transform(&session)
            tab.kind = .terminal(session)
            tab.title = session.title
            let workingDir = session.workingDirectory.standardizedFileURL
            if tab.fileURL != workingDir {
                tab.fileURL = workingDir
            }
            if tab.category(showAgentStatus: showAgentStatus) != previousCategory {
                categoryChanged = true
            }
        }
        if updated && groupTabs && categoryChanged {
            mainPaneRoot.sortTabs(showAgentStatus: showAgentStatus)
        }
        return updated
    }

    @discardableResult
    public mutating func splitTerminalLeaf(
        tabID: UUID,
        targetLeafID: UUID,
        axis: TerminalSplitAxis,
        newLeafID: UUID = UUID()
    ) -> UUID? {
        guard let existingTab = mainPaneRoot.tab(withID: tabID),
              case .terminal(let session) = existingTab.kind,
              session.splitRoot.leafSessionIDs.contains(targetLeafID)
        else {
            return nil
        }

        _ = updateTerminalSession(tabID: tabID) { session in
            session.splitRoot = session.splitRoot.splitting(
                targetID: targetLeafID,
                axis: axis,
                newSessionID: newLeafID
            )
        }
        return newLeafID
    }

    @discardableResult
    public mutating func closeTerminalLeaf(tabID: UUID, leafID: UUID) -> TerminalLeafCloseOutcome {
        for group in mainPaneRoot.allTabGroups {
            guard let tab = group.tabs.first(where: { $0.id == tabID }),
                  case .terminal(var session) = tab.kind
            else {
                continue
            }

            let existingLeaves = session.splitRoot.leafSessionIDs
            guard let leafIndex = existingLeaves.firstIndex(of: leafID) else {
                return .notFound
            }

            if let updatedRoot = session.splitRoot.removing(sessionID: leafID) {
                session.splitRoot = updatedRoot
                _ = updateTerminalSession(tabID: tabID) { $0.splitRoot = updatedRoot }
                let remaining = updatedRoot.leafSessionIDs
                let fallbackIndex = min(max(0, leafIndex - 1), remaining.count - 1)
                return .closedLeaf(tabID: tabID, nextFocusLeafID: remaining[fallbackIndex])
            }

            _ = closeTab(id: tabID, inGroup: group.id)
            return .closedTab(closedTabID: tabID, nextActiveTabID: activeTab?.id)
        }
        return .notFound
    }

    @discardableResult
    public mutating func handleRenamedItem(from oldURL: URL, to newURL: URL) -> [UUID] {
        let normalizedOld = oldURL.standardizedFileURL
        let normalizedNew = newURL.standardizedFileURL
        let oldPath = resolvedPath(for: normalizedOld)
        var updatedTabIDs: [UUID] = []

        for group in mainPaneRoot.allTabGroups {
            for tab in group.tabs {
                switch tab.kind {
                case .file, .diff:
                    guard let tabPath = tab.resolvedFilePath,
                          let remapped = Self.remappedURL(itemPath: tabPath, fromOldPath: oldPath, to: normalizedNew) else {
                        continue
                    }
                    mainPaneRoot.updateTab(id: tab.id) { item in
                        item.fileURL = remapped
                        switch item.kind {
                        case .file:
                            item.title = remapped.lastPathComponent
                        case .diff:
                            item.title = "\(remapped.lastPathComponent) (Diff)"
                        case .compareFiles, .commitDiff, .turnDiff, .pushPreview, .projectTree, .terminal, .pluginView:
                            break
                        }
                    }
                    resolvedPathCache[remapped] = remapped.resolvingSymlinksInPath().path
                    updatedTabIDs.append(tab.id)
                case .compareFiles(let left, let right):
                    let remappedLeft = Self.remappedURL(itemPath: resolvedPath(for: left), fromOldPath: oldPath, to: normalizedNew)
                    let remappedRight = Self.remappedURL(itemPath: resolvedPath(for: right), fromOldPath: oldPath, to: normalizedNew)
                    guard remappedLeft != nil || remappedRight != nil else { continue }
                    let nextLeft = remappedLeft ?? left
                    let nextRight = remappedRight ?? right
                    mainPaneRoot.updateTab(id: tab.id) { item in
                        let nextKind: MainTabKind = .compareFiles(left: nextLeft, right: nextRight)
                        item.kind = nextKind
                        item.fileURL = nextRight
                        item.title = MainTabItem.defaultTitle(for: nextKind, fileURL: nextRight)
                    }
                    if let remappedLeft {
                        resolvedPathCache[remappedLeft] = remappedLeft.resolvingSymlinksInPath().path
                    }
                    if let remappedRight {
                        resolvedPathCache[remappedRight] = remappedRight.resolvingSymlinksInPath().path
                    }
                    updatedTabIDs.append(tab.id)
                case .commitDiff, .turnDiff, .pushPreview, .projectTree, .terminal, .pluginView:
                    continue
                }
            }
        }

        recentFileURLs = recentFileURLs.map { url in
            let itemPath = resolvedPath(for: url)
            guard let remapped = Self.remappedURL(itemPath: itemPath, fromOldPath: oldPath, to: normalizedNew) else {
                return url
            }
            resolvedPathCache.removeValue(forKey: url.standardizedFileURL)
            resolvedPathCache[remapped] = remapped.resolvingSymlinksInPath().path
            return remapped
        }

        return updatedTabIDs
    }

    @discardableResult
    public mutating func handleDeletedItems(at deletedURLs: [URL]) -> [UUID] {
        let normalizedDeleted = deletedURLs.map(\.standardizedFileURL)
        guard !normalizedDeleted.isEmpty else { return [] }
        let targetPaths = normalizedDeleted.map { resolvedPath(for: $0) }

        var tabsToClose: [(groupID: UUID, tabID: UUID)] = []
        for group in mainPaneRoot.allTabGroups {
            for tab in group.tabs {
                switch tab.kind {
                case .file, .diff:
                    guard let tabPath = tab.resolvedFilePath else { continue }
                    if Self.matchesAnyPath(tabPath, targetPaths: targetPaths) {
                        tabsToClose.append((group.id, tab.id))
                    }
                case .compareFiles(let left, let right):
                    if Self.matchesAnyPath(resolvedPath(for: left), targetPaths: targetPaths)
                        || Self.matchesAnyPath(resolvedPath(for: right), targetPaths: targetPaths) {
                        tabsToClose.append((group.id, tab.id))
                    }
                case .commitDiff, .turnDiff, .pushPreview, .projectTree, .terminal, .pluginView:
                    continue
                }
            }
        }

        var closedTabIDs: [UUID] = []
        for entry in tabsToClose where closeTab(id: entry.tabID, inGroup: entry.groupID) {
            closedTabIDs.append(entry.tabID)
        }

        var remainingRecentURLs: [URL] = []
        remainingRecentURLs.reserveCapacity(recentFileURLs.count)
        for url in recentFileURLs {
            if Self.matchesAnyPath(resolvedPath(for: url), targetPaths: targetPaths) {
                resolvedPathCache.removeValue(forKey: url.standardizedFileURL)
            } else {
                remainingRecentURLs.append(url)
            }
        }
        recentFileURLs = remainingRecentURLs

        return closedTabIDs
    }

    @discardableResult
    public mutating func addReviewComment(_ comment: InlineReviewComment) -> InlineReviewComment {
        reviewComments.append(comment)
        return comment
    }

    @discardableResult
    public mutating func updateReviewComment(id: UUID, body: String) -> Bool {
        guard let index = reviewComments.firstIndex(where: { $0.id == id }) else {
            return false
        }
        reviewComments[index].body = body
        return true
    }

    @discardableResult
    public mutating func removeReviewComment(id: UUID) -> Bool {
        guard let index = reviewComments.firstIndex(where: { $0.id == id }) else {
            return false
        }
        reviewComments.remove(at: index)
        return true
    }

    public mutating func clearReviewComments() {
        reviewComments.removeAll()
    }

    public func reviewComments(for fileURL: URL) -> [InlineReviewComment] {
        let targetPath = resolvedPath(for: fileURL.standardizedFileURL)
        return reviewComments.filter {
            resolvedPath(for: $0.fileURL.standardizedFileURL) == targetPath
        }
    }

    public func terminalTabs() -> [MainTabItem] {
        var result: [MainTabItem] = []
        for group in mainPaneRoot.allTabGroups {
            for tab in group.tabs {
                if case .terminal = tab.kind {
                    result.append(tab)
                }
            }
        }
        return result
    }

    public mutating func recordFocusedTerminal(tabID: UUID) {
        guard let tab = mainPaneRoot.tab(withID: tabID), case .terminal = tab.kind else {
            return
        }
        lastFocusedTerminalTabID = tabID
    }

    public func preferredTerminalTabID() -> UUID? {
        if let active = activeTab, case .terminal = active.kind {
            return active.id
        }
        if let lastID = lastFocusedTerminalTabID,
           let tab = mainPaneRoot.tab(withID: lastID),
           case .terminal = tab.kind {
            return lastID
        }
        for group in mainPaneRoot.allTabGroups {
            if let active = group.activeTab, case .terminal = active.kind {
                return active.id
            }
        }
        return terminalTabs().first?.id
    }

    private static func remappedURL(itemPath: String, fromOldPath oldPath: String, to newURL: URL) -> URL? {
        if itemPath == oldPath {
            return newURL.standardizedFileURL
        }
        let oldPrefix = oldPath.hasSuffix("/") ? oldPath : oldPath + "/"
        if itemPath.hasPrefix(oldPrefix) {
            let suffix = String(itemPath.dropFirst(oldPrefix.count))
            return newURL.appendingPathComponent(suffix).standardizedFileURL
        }
        return nil
    }

    private static func matchesAnyPath(_ itemPath: String, targetPaths: [String]) -> Bool {
        for targetPath in targetPaths {
            if itemPath == targetPath {
                return true
            }
            let prefix = targetPath.hasSuffix("/") ? targetPath : targetPath + "/"
            if itemPath.hasPrefix(prefix) {
                return true
            }
        }
        return false
    }

    private func resolvedPath(for url: URL) -> String {
        let normalized = url.standardizedFileURL
        return resolvedPathCache[normalized] ?? normalized.resolvingSymlinksInPath().path
    }

    private func resolvedGroupID(_ groupID: UUID?) -> UUID {
        if let groupID, mainPaneRoot.group(for: groupID) != nil {
            return groupID
        }
        if mainPaneRoot.group(for: activeGroupID) != nil {
            return activeGroupID
        }
        return mainPaneRoot.allTabGroups.first?.id ?? activeGroupID
    }

    private mutating func recordRecentFile(_ url: URL, resolvedPath key: String? = nil) {
        let normalized = url.standardizedFileURL
        let resolvedKey = key ?? resolvedPath(for: normalized)
        resolvedPathCache[normalized] = resolvedKey
        var filteredRecentURLs: [URL] = []
        filteredRecentURLs.reserveCapacity(recentFileURLs.count + 1)
        filteredRecentURLs.append(normalized)
        for existingURL in recentFileURLs where resolvedPath(for: existingURL) != resolvedKey {
            filteredRecentURLs.append(existingURL)
        }
        recentFileURLs = filteredRecentURLs
        if recentFileURLs.count > 100 {
            let evicted = recentFileURLs.suffix(from: 100)
            recentFileURLs.removeLast(recentFileURLs.count - 100)
            let remaining = Set(recentFileURLs)
            for evictedURL in evicted where !remaining.contains(evictedURL) {
                resolvedPathCache.removeValue(forKey: evictedURL)
            }
        }
    }
}

public struct AttentionInboxItem: Identifiable, Sendable, Equatable {
    public var id: UUID { tabID }
    public let workspaceID: UUID
    public let workspaceName: String
    public let tabID: UUID
    public let terminalTitle: String
    public let status: AgentSessionStatus
    public let blockKind: AgentBlockKind?
    public let reasonBadge: String
    public let detail: String?
    public let updatedAt: Date?
    public let statusSource: AgentStatusSource?

    public init(
        workspaceID: UUID,
        workspaceName: String,
        tabID: UUID,
        terminalTitle: String,
        status: AgentSessionStatus,
        blockKind: AgentBlockKind?,
        reasonBadge: String,
        detail: String?,
        updatedAt: Date? = nil,
        statusSource: AgentStatusSource? = nil
    ) {
        self.workspaceID = workspaceID
        self.workspaceName = workspaceName
        self.tabID = tabID
        self.terminalTitle = terminalTitle
        self.status = status
        self.blockKind = blockKind
        self.reasonBadge = reasonBadge
        self.detail = detail
        self.updatedAt = updatedAt
        self.statusSource = statusSource
    }
}

public struct TerminalWorkItem: Identifiable, Sendable, Equatable {
    public var id: UUID { tabID }
    public let workspaceID: UUID
    public let workspaceName: String
    public let tabID: UUID
    public let groupID: UUID
    public let session: TerminalSession
    public let lastCommandDurationNanos: UInt64?
    public let lastExitCode: Int?

    public init(
        workspaceID: UUID,
        workspaceName: String,
        tabID: UUID,
        groupID: UUID,
        session: TerminalSession,
        lastCommandDurationNanos: UInt64? = nil,
        lastExitCode: Int? = nil
    ) {
        self.workspaceID = workspaceID
        self.workspaceName = workspaceName
        self.tabID = tabID
        self.groupID = groupID
        self.session = session
        self.lastCommandDurationNanos = lastCommandDurationNanos
        self.lastExitCode = lastExitCode
    }
}

public struct AppWorkspaceState: Sendable {
    public var workspaces: [WorkspaceContext]
    public var activeWorkspaceID: UUID?
    public var isSidebarVisible: Bool
    public var visibleSections: Set<SidebarSection>
    public var focusedSection: SidebarSection?
    public var sidebarWidth: Double

    public init(
        workspaces: [WorkspaceContext] = [],
        activeWorkspaceID: UUID? = nil,
        isSidebarVisible: Bool = true,
        visibleSections: Set<SidebarSection> = SidebarSection.defaultVisibleSections,
        focusedSection: SidebarSection? = .workspaces,
        sidebarWidth: Double = 260
    ) {
        self.workspaces = workspaces
        if let activeWorkspaceID, workspaces.contains(where: { $0.id == activeWorkspaceID }) {
            self.activeWorkspaceID = activeWorkspaceID
        } else {
            self.activeWorkspaceID = workspaces.first?.id
        }
        self.isSidebarVisible = isSidebarVisible
        self.visibleSections = visibleSections
        self.focusedSection = focusedSection
        self.sidebarWidth = sidebarWidth
    }

    public var activeWorkspace: WorkspaceContext? {
        guard let activeWorkspaceID else { return nil }
        return workspaces.first { $0.id == activeWorkspaceID }
    }

    @discardableResult
    public mutating func addOrSelectWorkspace(
        rootURL: URL,
        name: String? = nil,
        parentWorkspaceID: UUID? = nil
    ) -> WorkspaceContext {
        let normalized = rootURL.standardizedFileURL
        let resolvedPath = normalized.resolvingSymlinksInPath().path

        if let existingIndex = workspaces.firstIndex(where: {
            $0.resolvedRootPath == resolvedPath
        }) {
            if let parentWorkspaceID, parentWorkspaceID != workspaces[existingIndex].id {
                workspaces[existingIndex].parentWorkspaceID = parentWorkspaceID
            }
            activeWorkspaceID = workspaces[existingIndex].id
            return workspaces[existingIndex]
        }

        let context = WorkspaceContext(
            rootURL: normalized,
            name: name,
            parentWorkspaceID: parentWorkspaceID
        )
        workspaces.append(context)
        activeWorkspaceID = context.id
        return context
    }

    public mutating func removeWorkspace(id: UUID) {
        guard let index = workspaces.firstIndex(where: { $0.id == id }) else {
            return
        }
        workspaces.remove(at: index)
        for childIndex in workspaces.indices where workspaces[childIndex].parentWorkspaceID == id {
            workspaces[childIndex].parentWorkspaceID = nil
        }
        if activeWorkspaceID == id {
            if workspaces.isEmpty {
                activeWorkspaceID = nil
            } else {
                let nextIndex = min(index, workspaces.count - 1)
                activeWorkspaceID = workspaces[nextIndex].id
            }
        }
    }

    public mutating func selectWorkspace(id: UUID) {
        guard workspaces.contains(where: { $0.id == id }) else {
            return
        }
        activeWorkspaceID = id
    }

    public mutating func updateActiveWorkspace(_ transform: (inout WorkspaceContext) -> Void) {
        guard let activeWorkspaceID else { return }
        updateWorkspace(id: activeWorkspaceID, transform)
    }

    public mutating func updateWorkspace(id: UUID, _ transform: (inout WorkspaceContext) -> Void) {
        guard let index = workspaces.firstIndex(where: { $0.id == id }) else {
            return
        }
        transform(&workspaces[index])
    }

    @discardableResult
    public mutating func openFile(
        _ url: URL,
        inWorkspace workspaceID: UUID,
        selectWorkspace: Bool = true
    ) -> MainTabItem? {
        guard let index = workspaces.firstIndex(where: { $0.id == workspaceID }) else {
            return nil
        }
        let tab = workspaces[index].openFile(url)
        if selectWorkspace {
            activeWorkspaceID = workspaceID
        }
        return tab
    }

    @discardableResult
    public mutating func openPluginView(
        _ view: PluginView,
        inWorkspace workspaceID: UUID? = nil,
        selectWorkspace: Bool = true
    ) -> MainTabItem? {
        let resolvedWorkspaceID = workspaceID ?? activeWorkspaceID
        guard let resolvedWorkspaceID,
              let index = workspaces.firstIndex(where: { $0.id == resolvedWorkspaceID }) else {
            return nil
        }
        let tab = workspaces[index].openPluginView(view)
        if selectWorkspace {
            activeWorkspaceID = resolvedWorkspaceID
        }
        return tab
    }

    public func allTerminalWorks() -> [TerminalWorkItem] {
        var items: [TerminalWorkItem] = []
        for workspace in workspaces {
            for group in workspace.mainPaneRoot.allTabGroups {
                for tab in group.tabs {
                    if case .terminal(let session) = tab.kind {
                        items.append(
                            TerminalWorkItem(
                                workspaceID: workspace.id,
                                workspaceName: workspace.name,
                                tabID: tab.id,
                                groupID: group.id,
                                session: session,
                                lastCommandDurationNanos: session.lastCommandDurationNanos,
                                lastExitCode: session.lastExitCode
                            )
                        )
                    }
                }
            }
        }
        return items
    }

    public mutating func focusTerminal(tabID: UUID, in workspaceID: UUID) {
        guard let wsIndex = workspaces.firstIndex(where: { $0.id == workspaceID }) else {
            return
        }
        activeWorkspaceID = workspaceID
        for group in workspaces[wsIndex].mainPaneRoot.allTabGroups
        where group.tabs.contains(where: { $0.id == tabID }) {
            workspaces[wsIndex].mainPaneRoot.selectTab(id: tabID, in: group.id)
            workspaces[wsIndex].activeGroupID = group.id
            workspaces[wsIndex].recordFocusedTerminal(tabID: tabID)
            clearDoneAgentStatus(tabID: tabID)
            return
        }
    }

    public func nextAttentionTerminal(
        after currentTabID: UUID?,
        includeHookStatuses: Bool = true
    ) -> TerminalWorkItem? {
        let works = allTerminalWorks().filter {
            includeHookStatuses || $0.session.agentState.statusSource == .osc7501
        }
        let urgent = works.filter {
            $0.session.agentState.status == .needsInput || $0.session.agentState.status == .error
        }
        let done = works.filter { $0.session.agentState.status == .done }
        let queue = urgent + done
        guard !queue.isEmpty else { return nil }

        if let currentTabID,
           let currentIndex = queue.firstIndex(where: { $0.tabID == currentTabID }) {
            let nextIndex = (currentIndex + 1) % queue.count
            return queue[nextIndex]
        }
        return queue.first
    }

    public func urgentAttentionItems(includeHookStatuses: Bool = true) -> [AttentionInboxItem] {
        allTerminalWorks().compactMap { work in
            let state = work.session.agentState
            guard includeHookStatuses || state.statusSource == .osc7501 else {
                return nil
            }
            guard state.status == .needsInput || state.status == .error else {
                return nil
            }
            let badge = state.statusBadgeText ?? (state.status == .error ? "Error" : "Needs Input")
            return AttentionInboxItem(
                workspaceID: work.workspaceID,
                workspaceName: work.workspaceName,
                tabID: work.tabID,
                terminalTitle: work.session.title,
                status: state.status,
                blockKind: state.blockKind,
                reasonBadge: badge,
                detail: state.attentionReason ?? state.currentTask,
                updatedAt: state.updatedAt,
                statusSource: state.statusSource
            )
        }
    }

    public func isFocusTargetAlive(_ entry: FocusHistoryEntry) -> Bool {
        guard let workspace = workspaces.first(where: { $0.id == entry.workspaceID }),
              let tab = workspace.mainPaneRoot.tab(withID: entry.tabID) else {
            return false
        }
        guard let leafID = entry.terminalLeafID else {
            return true
        }
        guard case .terminal(let session) = tab.kind else {
            return false
        }
        return session.splitRoot.leafSessionIDs.contains(leafID)
    }

    @discardableResult
    public mutating func applyProgramStatus(
        _ report: ProgramStatusReport,
        matchingSessionID sessionID: UUID
    ) -> (workspaceID: UUID, tabID: UUID, previousStatus: AgentSessionStatus, newStatus: AgentSessionStatus)? {
        for wsIndex in workspaces.indices {
            let workspaceID = workspaces[wsIndex].id
            for group in workspaces[wsIndex].mainPaneRoot.allTabGroups {
                for tab in group.tabs {
                    guard case .terminal(let session) = tab.kind else { continue }
                    if session.id == sessionID
                        || tab.id == sessionID
                        || session.splitRoot.leafSessionIDs.contains(sessionID) {
                        let previous = session.agentState.status
                        var updatedStatus = previous
                        _ = workspaces[wsIndex].updateTerminalSession(tabID: tab.id) { mutableSession in
                            mutableSession.applyProgramStatus(report)
                            updatedStatus = mutableSession.agentState.status
                        }
                        return (workspaceID, tab.id, previous, updatedStatus)
                    }
                }
            }
        }
        return nil
    }

    @discardableResult
    public mutating func clearDoneAgentStatus(tabID: UUID) -> Bool {
        var didChange = false
        for wsIndex in workspaces.indices where workspaces[wsIndex].mainPaneRoot.tab(withID: tabID) != nil {
            _ = workspaces[wsIndex].updateTerminalSession(tabID: tabID) { session in
                if session.agentState.status == .done || session.agentState.status == .needsInput {
                    session.agentState.status = .idle
                    session.agentState.attentionReason = nil
                    session.agentState.blockKind = nil
                    session.agentState.progress = nil
                    didChange = true
                }
            }
            break
        }
        return didChange
    }

    @discardableResult
    public mutating func applyAgentEvent(
        _ event: ControlAgentEvent,
        matchingSessionID sessionID: UUID
    ) -> (workspaceID: UUID, tabID: UUID, previousStatus: AgentSessionStatus, newStatus: AgentSessionStatus)? {
        for wsIndex in workspaces.indices {
            let workspaceID = workspaces[wsIndex].id
            for group in workspaces[wsIndex].mainPaneRoot.allTabGroups {
                for tab in group.tabs {
                    guard case .terminal(let session) = tab.kind else { continue }
                    if session.id == sessionID
                        || tab.id == sessionID
                        || session.splitRoot.leafSessionIDs.contains(sessionID) {
                        let previous = session.agentState.status
                        var updatedStatus = previous
                        _ = workspaces[wsIndex].updateTerminalSession(tabID: tab.id) { mutableSession in
                            mutableSession.applyAgentEvent(event)
                            updatedStatus = mutableSession.agentState.status
                        }
                        return (workspaceID, tab.id, previous, updatedStatus)
                    }
                }
            }
        }
        return nil
    }

    @discardableResult
    public mutating func applyAgentEvent(
        _ event: ControlAgentEvent,
        matchingCWD cwd: String,
        preferredAgentHint: String? = nil
    ) -> (workspaceID: UUID, tabID: UUID, previousStatus: AgentSessionStatus, newStatus: AgentSessionStatus)? {
        let trimmedCWD = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCWD.isEmpty else { return nil }
        let normalizedCWD = URL(fileURLWithPath: trimmedCWD).standardizedFileURL.resolvingSymlinksInPath().path
        let normalizedHint = preferredAgentHint?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        struct Candidate {
            let wsIndex: Int
            let workspaceID: UUID
            let tabID: UUID
            let previousStatus: AgentSessionStatus
            let matchesHint: Bool
            let exactWorkingDirectoryMatch: Bool
            let isActiveTab: Bool
            let isActiveWorkspace: Bool
            let order: Int
        }

        var candidates: [Candidate] = []

        for (wsIndex, workspace) in workspaces.enumerated() {
            let rootPath = workspace.resolvedRootPath
            let workspaceMatches = PathUtilities.isSameOrSubpath(normalizedCWD, of: rootPath)
            let isActiveWorkspace = workspace.id == activeWorkspaceID
            let activeTabID = workspace.activeTab?.id

            for group in workspace.mainPaneRoot.allTabGroups {
                for tab in group.tabs {
                    guard case .terminal(let session) = tab.kind else { continue }
                    let sessionPath: String
                    if let cachedPath = tab.resolvedFilePath,
                       tab.fileURL?.standardizedFileURL == session.workingDirectory.standardizedFileURL {
                        sessionPath = cachedPath
                    } else {
                        sessionPath = session.workingDirectory.standardizedFileURL.resolvingSymlinksInPath().path
                    }
                    let exactCWD = normalizedCWD == sessionPath
                    let cwdMatches = exactCWD || PathUtilities.isSameOrSubpath(normalizedCWD, of: sessionPath)
                    guard cwdMatches || workspaceMatches else { continue }

                    let matchesHint: Bool
                    if let hint = normalizedHint, !hint.isEmpty {
                        matchesHint = session.title.lowercased().contains(hint)
                            || (session.initialCommand?.lowercased().contains(hint) ?? false)
                            || (session.foregroundProcess?.lowercased().contains(hint) ?? false)
                    } else {
                        matchesHint = false
                    }

                    candidates.append(
                        Candidate(
                            wsIndex: wsIndex,
                            workspaceID: workspace.id,
                            tabID: tab.id,
                            previousStatus: session.agentState.status,
                            matchesHint: matchesHint,
                            exactWorkingDirectoryMatch: exactCWD,
                            isActiveTab: tab.id == activeTabID,
                            isActiveWorkspace: isActiveWorkspace,
                            order: candidates.count
                        )
                    )
                }
            }
        }

        guard !candidates.isEmpty else { return nil }

        let hintMatches = candidates.filter(\.matchesHint)
        let selected: Candidate
        if !hintMatches.isEmpty {
            selected = hintMatches.min { lhs, rhs in
                if lhs.exactWorkingDirectoryMatch != rhs.exactWorkingDirectoryMatch {
                    return lhs.exactWorkingDirectoryMatch
                }
                if (lhs.isActiveWorkspace && lhs.isActiveTab) != (rhs.isActiveWorkspace && rhs.isActiveTab) {
                    return lhs.isActiveWorkspace && lhs.isActiveTab
                }
                if lhs.isActiveTab != rhs.isActiveTab {
                    return lhs.isActiveTab
                }
                if lhs.isActiveWorkspace != rhs.isActiveWorkspace {
                    return lhs.isActiveWorkspace
                }
                return lhs.order < rhs.order
            }!
        } else {
            selected = candidates.min { lhs, rhs in
                if (lhs.isActiveWorkspace && lhs.isActiveTab) != (rhs.isActiveWorkspace && rhs.isActiveTab) {
                    return lhs.isActiveWorkspace && lhs.isActiveTab
                }
                if lhs.isActiveTab != rhs.isActiveTab {
                    return lhs.isActiveTab
                }
                if lhs.exactWorkingDirectoryMatch != rhs.exactWorkingDirectoryMatch {
                    return lhs.exactWorkingDirectoryMatch
                }
                if lhs.isActiveWorkspace != rhs.isActiveWorkspace {
                    return lhs.isActiveWorkspace
                }
                return lhs.order < rhs.order
            }!
        }

        var updatedStatus = selected.previousStatus
        _ = workspaces[selected.wsIndex].updateTerminalSession(tabID: selected.tabID) { mutableSession in
            mutableSession.applyAgentEvent(event)
            updatedStatus = mutableSession.agentState.status
        }
        return (selected.workspaceID, selected.tabID, selected.previousStatus, updatedStatus)
    }

    public func workspaceID(forSessionID sessionID: UUID) -> UUID? {
        for workspace in workspaces {
            for group in workspace.mainPaneRoot.allTabGroups {
                for tab in group.tabs {
                    guard case .terminal(let session) = tab.kind else { continue }
                    if session.id == sessionID
                        || tab.id == sessionID
                        || session.splitRoot.leafSessionIDs.contains(sessionID) {
                        return workspace.id
                    }
                }
            }
        }
        return nil
    }

    public mutating func toggleSidebarCollapse() {
        isSidebarVisible.toggle()
        if isSidebarVisible && visibleSections.isEmpty {
            visibleSections = SidebarSection.defaultVisibleSections
        }
    }

    public mutating func openOnlySection(_ section: SidebarSection) {
        visibleSections = [section]
        focusedSection = section
        isSidebarVisible = true
    }

    public mutating func toggleSection(_ section: SidebarSection) {
        if !isSidebarVisible {
            openOnlySection(section)
            return
        }
        if visibleSections.contains(section) {
            if visibleSections.count == 1 {
                isSidebarVisible = false
                return
            }
            visibleSections.remove(section)
            if focusedSection == section {
                focusedSection = SidebarSection.allCases.first { visibleSections.contains($0) }
            }
        } else {
            visibleSections.insert(section)
            focusedSection = section
        }
    }

    public mutating func toggleSidebar(section: SidebarSection? = nil) {
        if let section {
            toggleSection(section)
            return
        }
        toggleSidebarCollapse()
    }
}

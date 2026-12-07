import Foundation

public enum SidebarMode: String, Sendable, Equatable, Codable {
    case projectTree
    case git
}

public struct LayoutState: Sendable, Equatable {
    public var isLeftVisible: Bool
    public var isCenterVisible: Bool
    public var isRightVisible: Bool
    public var sidebarMode: SidebarMode
    public var leftWidth: Double
    public var rightWidth: Double

    public init(
        isLeftVisible: Bool = true,
        isCenterVisible: Bool = true,
        isRightVisible: Bool = true,
        sidebarMode: SidebarMode = .projectTree,
        leftWidth: Double = 250,
        rightWidth: Double = 420
    ) {
        self.isLeftVisible = isLeftVisible
        self.isCenterVisible = isCenterVisible
        self.isRightVisible = isRightVisible
        self.sidebarMode = sidebarMode
        self.leftWidth = leftWidth
        self.rightWidth = rightWidth
    }

    public mutating func toggleLeft(mode: SidebarMode? = nil) {
        if let mode, isLeftVisible, sidebarMode != mode {
            sidebarMode = mode
            return
        }
        if let mode {
            sidebarMode = mode
        }
        isLeftVisible.toggle()
    }

    public mutating func toggleCenter() {
        isCenterVisible.toggle()
    }

    public mutating func toggleRight() {
        isRightVisible.toggle()
    }

    public mutating func ensureCenterVisible() {
        isCenterVisible = true
    }
}

public enum EditorTabKind: Sendable, Equatable {
    case file(line: Int? = nil, column: Int? = nil)
    case diff(staged: Bool)
}

public struct EditorTabItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var fileURL: URL
    public var kind: EditorTabKind
    public var isDirty: Bool
    public var hasExternalUpdate: Bool
    public var isPinned: Bool

    public init(
        id: UUID = UUID(),
        fileURL: URL,
        kind: EditorTabKind = .file(),
        isDirty: Bool = false,
        hasExternalUpdate: Bool = false,
        isPinned: Bool = false
    ) {
        self.id = id
        self.fileURL = fileURL.standardizedFileURL
        self.kind = kind
        self.isDirty = isDirty
        self.hasExternalUpdate = hasExternalUpdate
        self.isPinned = isPinned
    }

    public var title: String {
        let name = fileURL.lastPathComponent
        switch kind {
        case .file:
            return name
        case .diff:
            return "\(name) (Diff)"
        }
    }
}

public enum TerminalActivityState: String, Sendable, Equatable {
    case idle
    case running
    case bell
}

public enum TerminalSplitAxis: String, Sendable, Equatable, Codable {
    case horizontal
    case vertical
}

public indirect enum TerminalSplitNode: Sendable, Equatable, Codable {
    case leaf(sessionID: UUID)
    case split(axis: TerminalSplitAxis, ratio: Double, first: TerminalSplitNode, second: TerminalSplitNode)

    public var leafSessionIDs: [UUID] {
        switch self {
        case .leaf(let id):
            [id]
        case .split(_, _, let first, let second):
            first.leafSessionIDs + second.leafSessionIDs
        }
    }

    public func splitting(
        targetID: UUID,
        axis: TerminalSplitAxis,
        newSessionID: UUID,
        ratio: Double = 0.5
    ) -> TerminalSplitNode {
        switch self {
        case .leaf(let id) where id == targetID:
            return .split(axis: axis, ratio: ratio, first: .leaf(sessionID: id), second: .leaf(sessionID: newSessionID))
        case .leaf:
            return self
        case .split(let currentAxis, let currentRatio, let first, let second):
            return .split(
                axis: currentAxis,
                ratio: currentRatio,
                first: first.splitting(targetID: targetID, axis: axis, newSessionID: newSessionID, ratio: ratio),
                second: second.splitting(targetID: targetID, axis: axis, newSessionID: newSessionID, ratio: ratio)
            )
        }
    }

    public func removing(sessionID: UUID) -> TerminalSplitNode? {
        switch self {
        case .leaf(let id):
            return id == sessionID ? nil : self
        case .split(let axis, let ratio, let first, let second):
            let updatedFirst = first.removing(sessionID: sessionID)
            let updatedSecond = second.removing(sessionID: sessionID)
            switch (updatedFirst, updatedSecond) {
            case (.none, .none):
                return nil
            case (.some(let remaining), .none), (.none, .some(let remaining)):
                return remaining
            case (.some(let f), .some(let s)):
                return .split(axis: axis, ratio: ratio, first: f, second: s)
            }
        }
    }
}

public enum TerminalLeafCloseOutcome: Sendable, Equatable {
    case closedLeaf(tabID: UUID, nextFocusLeafID: UUID)
    case closedTab(closedTabID: UUID, nextActiveTabID: UUID?)
    case notFound
}

public struct TerminalSession: Identifiable, Sendable, Equatable {
    public let id: UUID
    public var title: String
    public var workingDirectory: URL
    public var foregroundProcess: String?
    public var activity: TerminalActivityState
    public var splitRoot: TerminalSplitNode
    public var initialCommand: String?
    public var persistedInitialCommand: String?
    public var externalSessionID: String?
    public var externalAgentKind: AgentResumeKind?
    public var lastCommandDurationNanos: UInt64?
    public var lastExitCode: Int?
    public var agentState: AgentSessionState

    public init(
        id: UUID = UUID(),
        title: String = "Terminal",
        workingDirectory: URL,
        foregroundProcess: String? = nil,
        activity: TerminalActivityState = .idle,
        splitRoot: TerminalSplitNode? = nil,
        initialCommand: String? = nil,
        persistedInitialCommand: String? = nil,
        externalSessionID: String? = nil,
        externalAgentKind: AgentResumeKind? = nil,
        lastCommandDurationNanos: UInt64? = nil,
        lastExitCode: Int? = nil,
        agentState: AgentSessionState = AgentSessionState()
    ) {
        self.id = id
        self.title = title
        self.workingDirectory = workingDirectory.standardizedFileURL
        self.foregroundProcess = foregroundProcess
        self.activity = activity
        self.splitRoot = splitRoot ?? .leaf(sessionID: id)
        self.initialCommand = initialCommand
        self.persistedInitialCommand = persistedInitialCommand
        self.externalSessionID = externalSessionID
        self.externalAgentKind = externalAgentKind
        self.lastCommandDurationNanos = lastCommandDurationNanos
        self.lastExitCode = lastExitCode
        self.agentState = agentState
    }

    public mutating func applyAgentEvent(_ event: ControlAgentEvent) {
        if event.event == .sessionExit {
            agentState = AgentSessionState()
            persistedInitialCommand = nil
            initialCommand = nil
            externalSessionID = nil
            externalAgentKind = nil
            foregroundProcess = nil
            activity = .idle
            return
        }
        agentState.applyAgentEvent(event)
        if let rawExternalID = event.externalSessionID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawExternalID.isEmpty {
            externalSessionID = rawExternalID
        }
        if let kind = event.externalAgentKind {
            externalAgentKind = kind
        }
    }

    public mutating func applyProgramStatus(_ report: ProgramStatusReport) {
        agentState.applyProgramStatus(report)
        if externalAgentKind == nil,
           let app = report.app,
           let inferred = Self.detectAgentKind(fromProcessName: app) {
            externalAgentKind = inferred
        }
    }

    public var detectedAgentKind: AgentResumeKind? {
        if let externalAgentKind {
            return externalAgentKind
        }
        if let persistedInitialCommand,
           let kind = AgentSessionResume.detectKind(inCommand: persistedInitialCommand) {
            return kind
        }
        if let initialCommand,
           let kind = AgentSessionResume.detectKind(inCommand: initialCommand) {
            return kind
        }
        if let foregroundProcess {
            return Self.detectAgentKind(fromProcessName: foregroundProcess)
        }
        return nil
    }

    private static func detectAgentKind(fromProcessName raw: String) -> AgentResumeKind? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = URL(fileURLWithPath: trimmed).lastPathComponent.lowercased()
        switch normalized {
        case "claude", "claude-code", "claude code":
            return .claude
        case "codex":
            return .codex
        case "agy", "antigravity":
            return .agy
        case "opencode", "open-code", "open code":
            return .opencode
        default:
            return nil
        }
    }
}

public enum FileChangeOutcome: Sendable, Equatable {
    case suppressedEditorSave
    case externalAgentChange
}

public struct AgentChangeTracker: Sendable {
    private struct AgentTouchEntry: Sendable {
        let url: URL
        let timestamp: Date
    }

    public let suppressionWindow: TimeInterval
    public let maxTrackedEntries: Int
    private let clock: @Sendable () -> Date
    private var recentEditorSaves: [String: Date] = [:]
    private var agentTouchedTimestamps: [String: AgentTouchEntry] = [:]

    public init(
        suppressionWindow: TimeInterval = 0.5,
        maxTrackedEntries: Int = 500,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.suppressionWindow = suppressionWindow
        self.maxTrackedEntries = max(1, maxTrackedEntries)
        self.clock = clock
    }

    public mutating func recordEditorSave(for url: URL) {
        let key = Self.normalizedKey(for: url)
        recentEditorSaves[key] = clock()
        agentTouchedTimestamps.removeValue(forKey: key)
    }

    public mutating func handleFileSystemEvent(for url: URL) -> FileChangeOutcome {
        let normalized = url.standardizedFileURL
        let key = Self.normalizedKey(for: normalized)
        let now = clock()

        if let savedAt = recentEditorSaves[key] {
            let elapsed = now.timeIntervalSince(savedAt)
            if elapsed >= 0, elapsed <= suppressionWindow {
                return .suppressedEditorSave
            }
            recentEditorSaves.removeValue(forKey: key)
        }

        recentEditorSaves = recentEditorSaves.filter { _, savedAt in
            let elapsed = now.timeIntervalSince(savedAt)
            return elapsed >= 0 && elapsed <= suppressionWindow
        }

        agentTouchedTimestamps[key] = AgentTouchEntry(url: normalized, timestamp: now)
        if agentTouchedTimestamps.count > maxTrackedEntries,
           let oldestKey = agentTouchedTimestamps.min(by: { $0.value.timestamp < $1.value.timestamp })?.key {
            agentTouchedTimestamps.removeValue(forKey: oldestKey)
        }
        return .externalAgentChange
    }

    public func isAgentTouched(_ url: URL) -> Bool {
        agentTouchedTimestamps[Self.normalizedKey(for: url)] != nil
    }

    public var agentTouchedPaths: Set<String> {
        Set(agentTouchedTimestamps.keys)
    }

    public var agentTouchedURLs: [URL] {
        agentTouchedTimestamps.values
            .sorted { $0.timestamp > $1.timestamp }
            .map(\.url)
    }

    public mutating func clearAgentTouch(for url: URL) {
        agentTouchedTimestamps.removeValue(forKey: Self.normalizedKey(for: url))
    }

    private static func normalizedKey(for url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}

public enum ExternalReloadAction: Sendable, Equatable {
    case suppressed
    case autoReload(tabID: UUID)
    case promptConflictBanner(tabID: UUID)
    case noOpenTab
}

public struct WorkspaceState: Sendable {
    public var rootURL: URL?
    public var layout: LayoutState
    public var editorTabs: [EditorTabItem]
    public var activeEditorTabID: UUID?
    public var terminalSessions: [TerminalSession]
    public var activeTerminalSessionID: UUID?
    public var agentTracker: AgentChangeTracker
    public var recentFileURLs: [URL]

    public init(
        rootURL: URL? = nil,
        layout: LayoutState = LayoutState(),
        editorTabs: [EditorTabItem] = [],
        activeEditorTabID: UUID? = nil,
        terminalSessions: [TerminalSession] = [],
        activeTerminalSessionID: UUID? = nil,
        agentTracker: AgentChangeTracker = AgentChangeTracker(),
        recentFileURLs: [URL] = []
    ) {
        self.rootURL = rootURL?.standardizedFileURL
        self.layout = layout
        self.editorTabs = editorTabs
        self.activeEditorTabID = activeEditorTabID
        self.terminalSessions = terminalSessions
        self.activeTerminalSessionID = activeTerminalSessionID
        self.agentTracker = agentTracker
        self.recentFileURLs = recentFileURLs.map(\.standardizedFileURL)
    }

    public var activeEditorTab: EditorTabItem? {
        guard let activeEditorTabID else { return nil }
        return editorTabs.first { $0.id == activeEditorTabID }
    }

    public var activeTerminalSession: TerminalSession? {
        guard let activeTerminalSessionID else { return nil }
        return terminalSessions.first { $0.id == activeTerminalSessionID }
    }

    public mutating func toggleLeftPane(mode: SidebarMode? = nil) {
        layout.toggleLeft(mode: mode)
    }

    public mutating func toggleCenterPane() {
        layout.toggleCenter()
    }

    public mutating func toggleRightPane() {
        layout.toggleRight()
    }

    @discardableResult
    public mutating func openFile(
        _ url: URL,
        line: Int? = nil,
        column: Int? = nil
    ) -> EditorTabItem {
        let normalized = url.standardizedFileURL
        let targetPath = normalized.resolvingSymlinksInPath().path
        layout.ensureCenterVisible()
        recordRecentFile(normalized)

        if let index = editorTabs.firstIndex(where: {
            if case .file = $0.kind {
                return $0.fileURL.standardizedFileURL.resolvingSymlinksInPath().path == targetPath
            }
            return false
        }) {
            if line != nil || column != nil {
                editorTabs[index].kind = .file(line: line, column: column)
            }
            activeEditorTabID = editorTabs[index].id
            return editorTabs[index]
        }

        let tab = EditorTabItem(
            fileURL: normalized,
            kind: .file(line: line, column: column)
        )
        editorTabs.append(tab)
        activeEditorTabID = tab.id
        return tab
    }

    public func recentAndAgentFiles() -> [(url: URL, isAgentTouched: Bool)] {
        var result: [(url: URL, isAgentTouched: Bool)] = []
        var seen: Set<String> = []

        for url in agentTracker.agentTouchedURLs {
            let normalized = url.standardizedFileURL
            let key = normalized.resolvingSymlinksInPath().path
            if seen.insert(key).inserted {
                result.append((url: normalized, isAgentTouched: true))
            }
        }

        for url in recentFileURLs {
            let normalized = url.standardizedFileURL
            let key = normalized.resolvingSymlinksInPath().path
            if seen.insert(key).inserted {
                result.append((url: normalized, isAgentTouched: false))
            }
        }

        return result
    }

    private mutating func recordRecentFile(_ url: URL) {
        let key = url.standardizedFileURL.resolvingSymlinksInPath().path
        recentFileURLs.removeAll { $0.standardizedFileURL.resolvingSymlinksInPath().path == key }
        recentFileURLs.insert(url.standardizedFileURL, at: 0)
        if recentFileURLs.count > 100 {
            recentFileURLs.removeLast(recentFileURLs.count - 100)
        }
    }

    @discardableResult
    public mutating func openDiff(
        _ url: URL,
        staged: Bool
    ) -> EditorTabItem {
        let normalized = url.standardizedFileURL
        let targetPath = normalized.resolvingSymlinksInPath().path
        layout.ensureCenterVisible()

        if let index = editorTabs.firstIndex(where: {
            $0.fileURL.standardizedFileURL.resolvingSymlinksInPath().path == targetPath
                && $0.kind == .diff(staged: staged)
        }) {
            activeEditorTabID = editorTabs[index].id
            return editorTabs[index]
        }

        let tab = EditorTabItem(
            fileURL: normalized,
            kind: .diff(staged: staged)
        )
        editorTabs.append(tab)
        activeEditorTabID = tab.id
        return tab
    }

    public mutating func closeEditorTab(id: UUID) {
        guard let index = editorTabs.firstIndex(where: { $0.id == id }) else {
            return
        }
        editorTabs.remove(at: index)
        if activeEditorTabID == id {
            if editorTabs.isEmpty {
                activeEditorTabID = nil
            } else {
                let nextIndex = min(index, editorTabs.count - 1)
                activeEditorTabID = editorTabs[nextIndex].id
            }
        }
    }

    public mutating func markTabDirty(id: UUID, isDirty: Bool) {
        guard let index = editorTabs.firstIndex(where: { $0.id == id }) else {
            return
        }
        editorTabs[index].isDirty = isDirty
        if !isDirty {
            editorTabs[index].hasExternalUpdate = false
        }
    }

    public mutating func clearExternalUpdate(id: UUID) {
        guard let index = editorTabs.firstIndex(where: { $0.id == id }) else {
            return
        }
        editorTabs[index].hasExternalUpdate = false
    }

    public mutating func applyExternalFileChange(at url: URL) -> ExternalReloadAction {
        let outcome = agentTracker.handleFileSystemEvent(for: url)
        guard outcome == .externalAgentChange else {
            return .suppressed
        }

        let targetPath = url.standardizedFileURL.resolvingSymlinksInPath().path
        var firstAction: ExternalReloadAction = .noOpenTab

        for index in editorTabs.indices where editorTabs[index].fileURL.standardizedFileURL.resolvingSymlinksInPath().path == targetPath {
            if case .diff = editorTabs[index].kind {
                continue
            }
            if editorTabs[index].isDirty {
                editorTabs[index].hasExternalUpdate = true
                if firstAction == .noOpenTab {
                    firstAction = .promptConflictBanner(tabID: editorTabs[index].id)
                }
            } else {
                editorTabs[index].hasExternalUpdate = false
                if firstAction == .noOpenTab {
                    firstAction = .autoReload(tabID: editorTabs[index].id)
                }
            }
        }

        return firstAction
    }

    @discardableResult
    public mutating func addTerminalSession(
        title: String? = nil,
        workingDirectory: URL,
        foregroundProcess: String? = "zsh"
    ) -> TerminalSession {
        layout.isRightVisible = true
        let resolvedTitle = title ?? "zsh \(terminalSessions.count + 1)"
        let session = TerminalSession(
            title: resolvedTitle,
            workingDirectory: workingDirectory,
            foregroundProcess: foregroundProcess,
            activity: .idle
        )
        terminalSessions.append(session)
        activeTerminalSessionID = session.id
        return session
    }

    @discardableResult
    public mutating func splitTerminalSession(
        tabID: UUID,
        targetLeafID: UUID,
        axis: TerminalSplitAxis,
        newLeafID: UUID = UUID()
    ) -> UUID? {
        guard let index = terminalSessions.firstIndex(where: { $0.id == tabID }) else {
            return nil
        }
        guard terminalSessions[index].splitRoot.leafSessionIDs.contains(targetLeafID) else {
            return nil
        }
        layout.isRightVisible = true
        terminalSessions[index].splitRoot = terminalSessions[index].splitRoot.splitting(
            targetID: targetLeafID,
            axis: axis,
            newSessionID: newLeafID
        )
        return newLeafID
    }

    @discardableResult
    public mutating func closeTerminalLeaf(tabID: UUID, leafID: UUID) -> TerminalLeafCloseOutcome {
        guard let index = terminalSessions.firstIndex(where: { $0.id == tabID }) else {
            return .notFound
        }
        let existingLeaves = terminalSessions[index].splitRoot.leafSessionIDs
        guard let leafIndex = existingLeaves.firstIndex(of: leafID) else {
            return .notFound
        }

        if let updatedRoot = terminalSessions[index].splitRoot.removing(sessionID: leafID) {
            terminalSessions[index].splitRoot = updatedRoot
            let remaining = updatedRoot.leafSessionIDs
            let fallbackIndex = min(max(0, leafIndex - 1), remaining.count - 1)
            return .closedLeaf(tabID: tabID, nextFocusLeafID: remaining[fallbackIndex])
        }

        terminalSessions.remove(at: index)
        if activeTerminalSessionID == tabID {
            if terminalSessions.isEmpty {
                activeTerminalSessionID = nil
            } else {
                let nextIndex = min(index, terminalSessions.count - 1)
                activeTerminalSessionID = terminalSessions[nextIndex].id
            }
        }
        return .closedTab(closedTabID: tabID, nextActiveTabID: activeTerminalSessionID)
    }
}

import Foundation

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
        let isSubagentEvent = event.event == .subagentStart
            || event.event == .subagentEnd
            || (event.parentAgentID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        if let rawExternalID = event.externalSessionID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawExternalID.isEmpty,
           !isSubagentEvent || (externalSessionID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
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
           let inferred = AgentSessionResume.detectKind(fromName: app, allowAliases: true) {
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
            return AgentSessionResume.detectKind(fromName: foregroundProcess, allowAliases: true)
        }
        return nil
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

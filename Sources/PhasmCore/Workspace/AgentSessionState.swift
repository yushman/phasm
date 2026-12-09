import Foundation

public enum AgentSessionStatus: String, Codable, Sendable, Equatable {
    case idle
    case working
    case needsInput
    case done
    case error
}

public enum AgentBlockKind: String, Codable, Sendable, Equatable, CaseIterable {
    case permission
    case question
    case auth
}

public enum AgentStatusSource: String, Codable, Sendable, Equatable {
    case hook
    case osc7501
}

public enum ProgramStatusState: String, Codable, Sendable, Equatable, CaseIterable {
    case idle
    case working
    case done
    case blocked
    case error
    case clear
}

public struct ProgramStatusReport: Codable, Sendable, Equatable {
    public var state: ProgramStatusState
    public var id: String?
    public var blockKind: AgentBlockKind?
    public var progress: Int?
    public var app: String?
    public var title: String?
    public var message: String?
    public var timestamp: Date

    public init(
        state: ProgramStatusState,
        id: String? = nil,
        blockKind: AgentBlockKind? = nil,
        progress: Int? = nil,
        app: String? = nil,
        title: String? = nil,
        message: String? = nil,
        timestamp: Date = Date()
    ) {
        self.state = state
        self.id = id
        self.blockKind = blockKind
        self.progress = progress
        self.app = app
        self.title = title
        self.message = message
        self.timestamp = timestamp
    }
}

public struct AgentSubagentState: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var status: AgentSessionStatus
    public var startedAt: Date

    public init(
        id: String,
        name: String,
        status: AgentSessionStatus = .working,
        startedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.status = status
        self.startedAt = startedAt
    }
}

public struct AgentSessionState: Codable, Sendable, Equatable {
    public var status: AgentSessionStatus
    public var currentTask: String?
    public var attentionReason: String?
    public var subagents: [AgentSubagentState]
    public var updatedAt: Date?
    public var blockKind: AgentBlockKind?
    public var progress: Int?
    public var appName: String?
    public var statusSource: AgentStatusSource?

    public init(
        status: AgentSessionStatus = .idle,
        currentTask: String? = nil,
        attentionReason: String? = nil,
        subagents: [AgentSubagentState] = [],
        updatedAt: Date? = nil,
        blockKind: AgentBlockKind? = nil,
        progress: Int? = nil,
        appName: String? = nil,
        statusSource: AgentStatusSource? = nil
    ) {
        self.status = status
        self.currentTask = currentTask
        self.attentionReason = attentionReason
        self.subagents = subagents
        self.updatedAt = updatedAt
        self.blockKind = blockKind
        self.progress = progress
        self.appName = appName
        self.statusSource = statusSource
    }

    public var isActiveOrAnnotated: Bool {
        status != .idle
            || currentTask != nil
            || attentionReason != nil
            || !subagents.isEmpty
            || blockKind != nil
            || progress != nil
    }

    public func shouldShowStatusChrome(agentControlEnabled: Bool) -> Bool {
        guard isActiveOrAnnotated else { return false }
        return agentControlEnabled || statusSource == .osc7501
    }

    public var statusBadgeText: String? {
        switch status {
        case .idle:
            return nil
        case .working:
            if let progress {
                return "Working \(progress)%"
            }
            return "Working"
        case .needsInput:
            switch blockKind {
            case .permission:
                return "Permission"
            case .question:
                return "Question"
            case .auth:
                return "Auth"
            case nil:
                return "Needs Input"
            }
        case .done:
            return "Done"
        case .error:
            return "Error"
        }
    }

    public func tabTooltip(sessionTitle: String) -> String {
        guard let badge = statusBadgeText else {
            return sessionTitle
        }
        if let detail = displaySubtitle {
            return "\(sessionTitle) — \(badge): \(detail)"
        }
        return "\(sessionTitle) — \(badge)"
    }

    public func notificationContent(terminalTitle: String) -> (title: String, body: String?)? {
        switch status {
        case .needsInput:
            let title: String
            switch blockKind {
            case .permission:
                title = "\(terminalTitle) needs permission"
            case .question:
                title = "\(terminalTitle) has a question"
            case .auth:
                title = "\(terminalTitle) needs authentication"
            case nil:
                title = "\(terminalTitle) needs input"
            }
            return (title, attentionReason ?? currentTask)
        case .done:
            return ("\(terminalTitle) finished", currentTask)
        case .error:
            return ("\(terminalTitle) encountered an error", attentionReason ?? currentTask)
        case .idle, .working:
            return nil
        }
    }

    public mutating func applyProgramStatus(_ report: ProgramStatusReport) {
        let cleanID = Self.sanitizeSingleLine(report.id)
        let cleanApp = Self.sanitizeSingleLine(report.app)
        let cleanTitle = Self.sanitizeSingleLine(report.title)
        let cleanMessage = Self.sanitizeSingleLine(report.message)
        let clampedProgress = report.progress.map { min(max($0, 0), 100) }

        if let cleanApp {
            appName = cleanApp
        }
        statusSource = .osc7501
        updatedAt = report.timestamp

        if let childID = cleanID {
            if report.state == .clear {
                subagents.removeAll { $0.id == childID }
                return
            }
            let mappedStatus = Self.sessionStatus(for: report.state)
            let resolvedName = cleanTitle ?? cleanMessage
            if let index = subagents.firstIndex(where: { $0.id == childID }) {
                subagents[index].status = mappedStatus
                if let resolvedName {
                    subagents[index].name = resolvedName
                }
            } else {
                subagents.append(
                    AgentSubagentState(
                        id: childID,
                        name: resolvedName ?? cleanApp ?? childID,
                        status: mappedStatus,
                        startedAt: report.timestamp
                    )
                )
            }
            return
        }

        switch report.state {
        case .clear:
            status = .idle
            blockKind = nil
            progress = nil
            attentionReason = nil
            currentTask = nil

        case .idle:
            status = .idle
            blockKind = nil
            progress = nil
            attentionReason = nil
            if let subtitle = cleanMessage ?? cleanTitle {
                currentTask = subtitle
            }

        case .working:
            status = .working
            blockKind = nil
            progress = clampedProgress
            attentionReason = nil
            if let subtitle = cleanMessage ?? cleanTitle {
                currentTask = subtitle
            }

        case .done:
            status = .done
            blockKind = nil
            progress = nil
            attentionReason = nil
            if let subtitle = cleanMessage ?? cleanTitle {
                currentTask = subtitle
            }

        case .blocked:
            status = .needsInput
            blockKind = report.blockKind
            progress = nil
            attentionReason = cleanMessage
                ?? cleanTitle
                ?? Self.defaultAttentionReason(for: report.blockKind)
            if currentTask == nil, let cleanTitle {
                currentTask = cleanTitle
            }

        case .error:
            status = .error
            blockKind = nil
            progress = nil
            attentionReason = cleanMessage ?? cleanTitle ?? "Error"
        }
    }

    public var needsAttention: Bool {
        switch status {
        case .needsInput, .error, .done:
            return true
        case .idle, .working:
            return false
        }
    }

    public var displaySubtitle: String? {
        switch status {
        case .needsInput, .error:
            return attentionReason ?? currentTask
        case .working, .done, .idle:
            return currentTask
        }
    }

    public mutating func applyAgentEvent(_ event: ControlAgentEvent) {
        switch event.event {
        case .taskStart:
            status = .working
            blockKind = nil
            progress = nil
            statusSource = .hook
            if let cleaned = Self.sanitizeSingleLine(event.title) {
                currentTask = cleaned
            }
            attentionReason = nil
            subagents.removeAll { $0.status != .working }
            updatedAt = event.timestamp

        case .subagentStart:
            let subID = Self.sanitizeSingleLine(event.agentID) ?? UUID().uuidString
            let subName = Self.sanitizeSingleLine(event.title)
                ?? Self.sanitizeSingleLine(event.tool)
                ?? "Subagent"
            if let index = subagents.firstIndex(where: { $0.id == subID }) {
                subagents[index].name = subName
                subagents[index].status = .working
            } else {
                subagents.append(
                    AgentSubagentState(
                        id: subID,
                        name: subName,
                        status: .working,
                        startedAt: event.timestamp
                    )
                )
            }
            if status == .idle || status == .done {
                status = .working
            }
            if statusSource == nil {
                statusSource = .hook
            }
            updatedAt = event.timestamp

        case .subagentEnd:
            if let rawID = Self.sanitizeSingleLine(event.agentID),
               let index = subagents.firstIndex(where: { $0.id == rawID }) {
                subagents[index].status = .done
            } else if let index = subagents.lastIndex(where: { $0.status == .working }) {
                subagents[index].status = .done
            }
            updatedAt = event.timestamp

        case .needsInput:
            let incomingReason = Self.sanitizeSingleLine(event.reason)
                ?? Self.sanitizeSingleLine(event.title)
            if status == .needsInput && statusSource == .osc7501 {
                let currentIsGenericOrMissing = attentionReason == nil
                    || attentionReason == Self.defaultAttentionReason(for: blockKind)
                if currentIsGenericOrMissing, let incomingReason, incomingReason != attentionReason {
                    attentionReason = incomingReason
                    updatedAt = event.timestamp
                }
                return
            }
            status = .needsInput
            blockKind = nil
            progress = nil
            statusSource = .hook
            attentionReason = incomingReason ?? "Waiting for input"
            updatedAt = event.timestamp

        case .taskEnd:
            for index in subagents.indices where subagents[index].status == .working {
                subagents[index].status = .done
            }
            if status != .needsInput {
                status = .done
                blockKind = nil
                progress = nil
                statusSource = .hook
                attentionReason = nil
            }
            updatedAt = event.timestamp

        case .idle:
            status = .idle
            blockKind = nil
            progress = nil
            statusSource = .hook
            attentionReason = nil
            updatedAt = event.timestamp

        case .error:
            status = .error
            blockKind = nil
            progress = nil
            statusSource = .hook
            attentionReason = Self.sanitizeSingleLine(event.reason)
                ?? Self.sanitizeSingleLine(event.title)
                ?? "Error"
            updatedAt = event.timestamp

        case .sessionExit:
            self = AgentSessionState()
        }
    }

    private static func sessionStatus(for state: ProgramStatusState) -> AgentSessionStatus {
        switch state {
        case .idle, .clear:
            return .idle
        case .working:
            return .working
        case .done:
            return .done
        case .blocked:
            return .needsInput
        case .error:
            return .error
        }
    }

    private static func defaultAttentionReason(for blockKind: AgentBlockKind?) -> String {
        switch blockKind {
        case .permission:
            return "Permission required"
        case .question:
            return "Question pending"
        case .auth:
            return "Authentication required"
        case nil:
            return "Waiting for input"
        }
    }

    public static func sanitizeSingleLine(_ text: String?, maxLength: Int = 160) -> String? {
        guard let text else { return nil }
        let collapsed = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        if collapsed.count <= maxLength {
            return collapsed
        }
        return String(collapsed.prefix(maxLength - 1)) + "…"
    }
}

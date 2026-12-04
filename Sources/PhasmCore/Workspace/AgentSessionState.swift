import Foundation

public enum AgentSessionStatus: String, Codable, Sendable, Equatable {
    case idle
    case working
    case needsInput
    case done
    case error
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

    public init(
        status: AgentSessionStatus = .idle,
        currentTask: String? = nil,
        attentionReason: String? = nil,
        subagents: [AgentSubagentState] = [],
        updatedAt: Date? = nil
    ) {
        self.status = status
        self.currentTask = currentTask
        self.attentionReason = attentionReason
        self.subagents = subagents
        self.updatedAt = updatedAt
    }

    public var isActiveOrAnnotated: Bool {
        status != .idle || currentTask != nil || attentionReason != nil || !subagents.isEmpty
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
            status = .needsInput
            attentionReason = Self.sanitizeSingleLine(event.reason)
                ?? Self.sanitizeSingleLine(event.title)
                ?? "Waiting for input"
            updatedAt = event.timestamp

        case .taskEnd:
            for index in subagents.indices where subagents[index].status == .working {
                subagents[index].status = .done
            }
            if status != .needsInput {
                status = .done
                attentionReason = nil
            }
            updatedAt = event.timestamp

        case .idle:
            status = .idle
            attentionReason = nil
            updatedAt = event.timestamp

        case .error:
            status = .error
            attentionReason = Self.sanitizeSingleLine(event.reason)
                ?? Self.sanitizeSingleLine(event.title)
                ?? "Error"
            updatedAt = event.timestamp

        case .sessionExit:
            self = AgentSessionState()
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

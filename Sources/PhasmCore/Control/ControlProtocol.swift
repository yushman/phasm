import Darwin
import Foundation

public enum AgentResumeKind: String, Codable, Sendable, Equatable, CaseIterable {
    case claude
    case codex
    case agy
    case opencode
}

public enum ControlAgentEventKind: String, Codable, Sendable, Equatable, CaseIterable {
    case taskStart = "task_start"
    case taskEnd = "task_end"
    case subagentStart = "subagent_start"
    case subagentEnd = "subagent_end"
    case needsInput = "needs_input"
    case idle = "idle"
    case error = "error"
    case sessionExit = "session_exit"
}

public struct ControlAgentEvent: Codable, Sendable, Equatable {
    public var sessionID: UUID?
    public var event: ControlAgentEventKind
    public var title: String?
    public var agentID: String?
    public var parentAgentID: String?
    public var tool: String?
    public var reason: String?
    public var cwd: String?
    public var externalSessionID: String?
    public var externalAgentKind: AgentResumeKind?
    public var timestamp: Date

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case event
        case title
        case agentID = "agent_id"
        case parentAgentID = "parent_agent_id"
        case tool
        case reason
        case cwd
        case externalSessionID = "external_session_id"
        case externalAgentKind = "external_agent_kind"
        case timestamp
    }

    public init(
        sessionID: UUID? = nil,
        event: ControlAgentEventKind,
        title: String? = nil,
        agentID: String? = nil,
        parentAgentID: String? = nil,
        tool: String? = nil,
        reason: String? = nil,
        cwd: String? = nil,
        externalSessionID: String? = nil,
        externalAgentKind: AgentResumeKind? = nil,
        timestamp: Date = Date()
    ) {
        self.sessionID = sessionID
        self.event = event
        self.title = title
        self.agentID = agentID
        self.parentAgentID = parentAgentID
        self.tool = tool
        self.reason = reason
        self.cwd = cwd
        self.externalSessionID = externalSessionID
        self.externalAgentKind = externalAgentKind
        self.timestamp = timestamp
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let rawSessionID = try container.decodeIfPresent(String.self, forKey: .sessionID) {
            self.sessionID = UUID(uuidString: rawSessionID)
        } else {
            self.sessionID = nil
        }
        self.event = try container.decode(ControlAgentEventKind.self, forKey: .event)
        self.title = try container.decodeIfPresent(String.self, forKey: .title)
        self.agentID = try container.decodeIfPresent(String.self, forKey: .agentID)
        self.parentAgentID = try container.decodeIfPresent(String.self, forKey: .parentAgentID)
        self.tool = try container.decodeIfPresent(String.self, forKey: .tool)
        self.reason = try container.decodeIfPresent(String.self, forKey: .reason)
        self.cwd = try container.decodeIfPresent(String.self, forKey: .cwd)
        self.externalSessionID = try container.decodeIfPresent(String.self, forKey: .externalSessionID)
        self.externalAgentKind = try container.decodeIfPresent(AgentResumeKind.self, forKey: .externalAgentKind)
        self.timestamp = try container.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(sessionID?.uuidString, forKey: .sessionID)
        try container.encode(event, forKey: .event)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(agentID, forKey: .agentID)
        try container.encodeIfPresent(parentAgentID, forKey: .parentAgentID)
        try container.encodeIfPresent(tool, forKey: .tool)
        try container.encodeIfPresent(reason, forKey: .reason)
        try container.encodeIfPresent(cwd, forKey: .cwd)
        try container.encodeIfPresent(externalSessionID, forKey: .externalSessionID)
        try container.encodeIfPresent(externalAgentKind, forKey: .externalAgentKind)
        try container.encode(timestamp, forKey: .timestamp)
    }
}

public enum ControlRequest: Sendable, Equatable, Codable {
    case event(ControlAgentEvent)
    case open(path: String, line: Int? = nil, column: Int? = nil, sessionID: UUID? = nil)
    case diff(path: String, sessionID: UUID? = nil)
    case notify(sessionID: UUID? = nil, title: String, body: String? = nil)

    enum CodingKeys: String, CodingKey {
        case cmd
        case sessionID = "session_id"
        case event
        case title
        case agentID = "agent_id"
        case parentAgentID = "parent_agent_id"
        case tool
        case reason
        case cwd
        case externalSessionID = "external_session_id"
        case externalAgentKind = "external_agent_kind"
        case timestamp
        case path
        case line
        case column
        case body
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let cmd = try container.decode(String.self, forKey: .cmd)
        let sessionID: UUID? = try container.decodeIfPresent(String.self, forKey: .sessionID).flatMap(UUID.init(uuidString:))

        switch cmd {
        case "event":
            let kind = try container.decode(ControlAgentEventKind.self, forKey: .event)
            let event = ControlAgentEvent(
                sessionID: sessionID,
                event: kind,
                title: try container.decodeIfPresent(String.self, forKey: .title),
                agentID: try container.decodeIfPresent(String.self, forKey: .agentID),
                parentAgentID: try container.decodeIfPresent(String.self, forKey: .parentAgentID),
                tool: try container.decodeIfPresent(String.self, forKey: .tool),
                reason: try container.decodeIfPresent(String.self, forKey: .reason),
                cwd: try container.decodeIfPresent(String.self, forKey: .cwd),
                externalSessionID: try container.decodeIfPresent(String.self, forKey: .externalSessionID),
                externalAgentKind: try container.decodeIfPresent(AgentResumeKind.self, forKey: .externalAgentKind),
                timestamp: try container.decodeIfPresent(Date.self, forKey: .timestamp) ?? Date()
            )
            self = .event(event)

        case "open":
            let path = try container.decode(String.self, forKey: .path)
            let line = try container.decodeIfPresent(Int.self, forKey: .line)
            let column = try container.decodeIfPresent(Int.self, forKey: .column)
            self = .open(path: path, line: line, column: column, sessionID: sessionID)

        case "diff":
            let path = try container.decode(String.self, forKey: .path)
            self = .diff(path: path, sessionID: sessionID)

        case "notify":
            let title = try container.decode(String.self, forKey: .title)
            let body = try container.decodeIfPresent(String.self, forKey: .body)
            self = .notify(sessionID: sessionID, title: title, body: body)

        default:
            throw DecodingError.dataCorruptedError(
                forKey: .cmd,
                in: container,
                debugDescription: "Unknown control command: \(cmd)"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .event(let event):
            try container.encode("event", forKey: .cmd)
            try container.encodeIfPresent(event.sessionID?.uuidString, forKey: .sessionID)
            try container.encode(event.event, forKey: .event)
            try container.encodeIfPresent(event.title, forKey: .title)
            try container.encodeIfPresent(event.agentID, forKey: .agentID)
            try container.encodeIfPresent(event.parentAgentID, forKey: .parentAgentID)
            try container.encodeIfPresent(event.tool, forKey: .tool)
            try container.encodeIfPresent(event.reason, forKey: .reason)
            try container.encodeIfPresent(event.cwd, forKey: .cwd)
            try container.encodeIfPresent(event.externalSessionID, forKey: .externalSessionID)
            try container.encodeIfPresent(event.externalAgentKind, forKey: .externalAgentKind)
            try container.encode(event.timestamp, forKey: .timestamp)

        case .open(let path, let line, let column, let sessionID):
            try container.encode("open", forKey: .cmd)
            try container.encode(path, forKey: .path)
            try container.encodeIfPresent(line, forKey: .line)
            try container.encodeIfPresent(column, forKey: .column)
            try container.encodeIfPresent(sessionID?.uuidString, forKey: .sessionID)

        case .diff(let path, let sessionID):
            try container.encode("diff", forKey: .cmd)
            try container.encode(path, forKey: .path)
            try container.encodeIfPresent(sessionID?.uuidString, forKey: .sessionID)

        case .notify(let sessionID, let title, let body):
            try container.encode("notify", forKey: .cmd)
            try container.encodeIfPresent(sessionID?.uuidString, forKey: .sessionID)
            try container.encode(title, forKey: .title)
            try container.encodeIfPresent(body, forKey: .body)
        }
    }
}

public struct ControlResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let error: String?

    public init(ok: Bool, error: String? = nil) {
        self.ok = ok
        self.error = error
    }

    public static let success = ControlResponse(ok: true, error: nil)

    public static func failure(_ message: String) -> ControlResponse {
        ControlResponse(ok: false, error: message)
    }
}

public enum ControlSocketPath {
    public static var defaultCacheDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/Phasm", isDirectory: true)
    }

    public static var devCacheDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/Phasm-Dev", isDirectory: true)
    }

    public static func socketURL(
        pid: Int32 = getpid(),
        directory: URL = defaultCacheDirectory
    ) -> URL {
        directory.appendingPathComponent("control-\(pid).sock", isDirectory: false)
    }

    public static func symlinkURL(directory: URL = defaultCacheDirectory) -> URL {
        directory.appendingPathComponent("control.sock", isDirectory: false)
    }

    public static func defaultSymlinkURL(forExecutablePath executablePath: String) -> URL {
        if executablePath.contains("Phasm-Dev.app/") {
            return symlinkURL(directory: devCacheDirectory)
        }
        return symlinkURL(directory: defaultCacheDirectory)
    }
}

public enum ControlPathParser {
    public static func parsePathWithLocation(
        _ raw: String,
        currentDirectory: String = FileManager.default.currentDirectoryPath
    ) -> (path: String, line: Int?, column: Int?) {
        var pathPart = raw
        var line: Int?
        var column: Int?

        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count >= 3,
           let parsedCol = Int(parts[parts.count - 1]),
           let parsedLine = Int(parts[parts.count - 2]),
           parsedLine > 0, parsedCol > 0 {
            let candidatePath = parts.dropLast(2).joined(separator: ":")
            if !candidatePath.isEmpty {
                pathPart = candidatePath
                line = parsedLine
                column = parsedCol
            }
        } else if parts.count >= 2,
                  let parsedLine = Int(parts[parts.count - 1]),
                  parsedLine > 0 {
            let candidatePath = parts.dropLast().joined(separator: ":")
            if !candidatePath.isEmpty {
                pathPart = candidatePath
                line = parsedLine
            }
        }

        let resolved = resolvePath(pathPart, currentDirectory: currentDirectory)
        return (resolved, line, column)
    }

    public static func resolvePath(
        _ raw: String,
        currentDirectory: String = FileManager.default.currentDirectoryPath
    ) -> String {
        let expanded = (raw as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded).standardizedFileURL.path
        }
        let base = URL(fileURLWithPath: currentDirectory, isDirectory: true)
        return URL(fileURLWithPath: expanded, relativeTo: base).standardizedFileURL.path
    }
}

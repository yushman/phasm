import Foundation

public enum PhasmCLICommand: Sendable, Equatable {
    case event(ControlAgentEvent)
    case hookClaude(sessionID: UUID?, socketPath: String?)
    case hookAgy(sessionID: UUID?, socketPath: String?)
    case hookCodex(sessionID: UUID?, socketPath: String?)
    case hookOpenCode(sessionID: UUID?, socketPath: String?)
    case installHooksClaude(uninstall: Bool)
    case installHooksAgy(uninstall: Bool)
    case installHooksCodex(uninstall: Bool)
    case installHooksOpenCode(uninstall: Bool)
    case open(path: String, line: Int?, column: Int?, sessionID: UUID?)
    case diff(path: String, sessionID: UUID?)
    case notify(sessionID: UUID?, title: String, body: String?)
    case help
}

public enum PhasmCLIParseError: Error, LocalizedError, Sendable, Equatable {
    case missingSubcommand
    case unknownSubcommand(String)
    case invalidArguments(String)

    public var errorDescription: String? {
        switch self {
        case .missingSubcommand:
            return "Missing command. Run `phasm --help` for usage."
        case .unknownSubcommand(let cmd):
            return "Unknown command: \(cmd)"
        case .invalidArguments(let message):
            return message
        }
    }
}

public enum PhasmCLIParser {
    public static func parse(
        arguments: [String],
        environment: [String: String] = ProcessInfo.processInfo.environment,
        currentDirectory: String = FileManager.default.currentDirectoryPath
    ) throws -> PhasmCLICommand {
        guard let subcommand = arguments.first else {
            throw PhasmCLIParseError.missingSubcommand
        }

        let rest = Array(arguments.dropFirst())
        let envSessionID = environment["PHASM_SESSION_ID"].flatMap(UUID.init(uuidString:))
        let rawEnvSocket = environment["PHASM_SOCKET"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let envSocketPath = (rawEnvSocket?.isEmpty == false) ? rawEnvSocket : nil

        switch subcommand {
        case "-h", "--help", "help":
            return .help

        case "event":
            guard let rawKind = rest.first,
                  let kind = ControlAgentEventKind(rawValue: rawKind) else {
                let valid = ControlAgentEventKind.allCases.map(\.rawValue).joined(separator: ", ")
                throw PhasmCLIParseError.invalidArguments("Expected event type (\(valid))")
            }

            var sessionID = envSessionID
            var title: String?
            var agentID: String?
            var parentAgentID: String?
            var tool: String?
            var reason: String?

            var index = 1
            while index < rest.count {
                let flag = rest[index]
                let nextIndex = index + 1
                guard nextIndex < rest.count else {
                    throw PhasmCLIParseError.invalidArguments("Missing value for \(flag)")
                }
                let value = rest[nextIndex]
                switch flag {
                case "--session":
                    sessionID = UUID(uuidString: value)
                case "--title":
                    title = value
                case "--agent-id":
                    agentID = value
                case "--parent-agent-id":
                    parentAgentID = value
                case "--tool":
                    tool = value
                case "--reason":
                    reason = value
                default:
                    throw PhasmCLIParseError.invalidArguments("Unknown option: \(flag)")
                }
                index += 2
            }

            return .event(
                ControlAgentEvent(
                    sessionID: sessionID,
                    event: kind,
                    title: title,
                    agentID: agentID,
                    parentAgentID: parentAgentID,
                    tool: tool,
                    reason: reason
                )
            )

        case "hook":
            guard let target = rest.first,
                  target == "claude" || target == "agy" || target == "codex" || target == "opencode" else {
                throw PhasmCLIParseError.invalidArguments("Usage: phasm hook <claude|agy|codex|opencode> [--session <uuid>] [--socket <path>]")
            }
            var sessionID = envSessionID
            var socketPath = envSocketPath
            var index = 1
            while index < rest.count {
                let flag = rest[index]
                let nextIndex = index + 1
                guard nextIndex < rest.count else {
                    throw PhasmCLIParseError.invalidArguments("Missing value for \(flag)")
                }
                let value = rest[nextIndex]
                switch flag {
                case "--session":
                    guard let parsed = UUID(uuidString: value) else {
                        throw PhasmCLIParseError.invalidArguments("Invalid UUID for --session: \(value)")
                    }
                    sessionID = parsed
                case "--socket":
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    socketPath = trimmed.isEmpty ? nil : trimmed
                default:
                    throw PhasmCLIParseError.invalidArguments("Unknown option: \(flag)")
                }
                index += 2
            }
            switch target {
            case "agy":
                return .hookAgy(sessionID: sessionID, socketPath: socketPath)
            case "codex":
                return .hookCodex(sessionID: sessionID, socketPath: socketPath)
            case "opencode":
                return .hookOpenCode(sessionID: sessionID, socketPath: socketPath)
            default:
                return .hookClaude(sessionID: sessionID, socketPath: socketPath)
            }

        case "install-hooks":
            guard let target = rest.first,
                  target == "claude" || target == "agy" || target == "codex" || target == "opencode" else {
                throw PhasmCLIParseError.invalidArguments("Usage: phasm install-hooks <claude|agy|codex|opencode> [--uninstall]")
            }
            let flags = rest.dropFirst()
            var uninstall = false
            for flag in flags {
                if flag == "--uninstall" {
                    uninstall = true
                } else {
                    throw PhasmCLIParseError.invalidArguments("Unknown option: \(flag)")
                }
            }
            switch target {
            case "agy":
                return .installHooksAgy(uninstall: uninstall)
            case "codex":
                return .installHooksCodex(uninstall: uninstall)
            case "opencode":
                return .installHooksOpenCode(uninstall: uninstall)
            default:
                return .installHooksClaude(uninstall: uninstall)
            }

        case "open":
            guard let rawTarget = rest.first, !rawTarget.isEmpty else {
                throw PhasmCLIParseError.invalidArguments("Usage: phasm open <path[:line[:col]]>")
            }
            let parsed = ControlPathParser.parsePathWithLocation(rawTarget, currentDirectory: currentDirectory)
            return .open(path: parsed.path, line: parsed.line, column: parsed.column, sessionID: envSessionID)

        case "diff":
            guard let rawTarget = rest.first, !rawTarget.isEmpty else {
                throw PhasmCLIParseError.invalidArguments("Usage: phasm diff <path>")
            }
            let resolved = ControlPathParser.resolvePath(rawTarget, currentDirectory: currentDirectory)
            return .diff(path: resolved, sessionID: envSessionID)

        case "notify":
            guard let title = rest.first, !title.isEmpty else {
                throw PhasmCLIParseError.invalidArguments("Usage: phasm notify <title> [body]")
            }
            let body = rest.count > 1 ? rest.dropFirst().joined(separator: " ") : nil
            return .notify(sessionID: envSessionID, title: title, body: body)

        default:
            throw PhasmCLIParseError.unknownSubcommand(subcommand)
        }
    }

    public static func resolveSocketPath(
        for command: PhasmCLICommand,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        defaultSymlinkURL: URL = ControlSocketPath.symlinkURL()
    ) -> String? {
        let explicitSocketPath: String?
        let allowDefaultFallback: Bool

        switch command {
        case .hookClaude(_, let socketPath),
             .hookAgy(_, let socketPath),
             .hookCodex(_, let socketPath):
            if isHeadlessEnvironment(environment) {
                return nil
            }
            explicitSocketPath = socketPath
            allowDefaultFallback = false
        case .hookOpenCode(_, let socketPath):
            if isHeadlessEnvironment(environment) {
                return nil
            }
            explicitSocketPath = socketPath
            allowDefaultFallback = true
        case .event:
            explicitSocketPath = nil
            allowDefaultFallback = false
        case .open, .diff, .notify:
            explicitSocketPath = nil
            allowDefaultFallback = true
        case .help, .installHooksClaude, .installHooksAgy, .installHooksCodex, .installHooksOpenCode:
            return nil
        }

        if let trimmedExplicit = explicitSocketPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedExplicit.isEmpty {
            return trimmedExplicit
        }
        if let envPath = environment["PHASM_SOCKET"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envPath.isEmpty {
            return envPath
        }
        if allowDefaultFallback, FileManager.default.fileExists(atPath: defaultSymlinkURL.path) {
            return defaultSymlinkURL.path
        }
        return nil
    }

    private static func isHeadlessEnvironment(_ environment: [String: String]) -> Bool {
        let value = environment["PHASM_HEADLESS"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return value == "1" || value == "true"
    }
}

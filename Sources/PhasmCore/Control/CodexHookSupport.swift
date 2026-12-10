import Foundation

public enum CodexHookMapper {
    public static func mapHookPayload(_ data: Data, sessionID: UUID?) -> ControlAgentEvent? {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let eventName = json["hook_event_name"] as? String else {
            return nil
        }

        let tool = stringValue(json["tool_name"])
        let parentAgentID = stringValue(json["parent_agent_id"])
        let cwd = stringValue(json["cwd"])
        let externalSessionID = extractExternalSessionID(from: json)

        switch eventName {
        case "UserPromptSubmit":
            let prompt = stringValue(json["prompt"]) ?? stringValue(json["user_prompt"])
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .taskStart,
                title: prompt,
                parentAgentID: parentAgentID,
                tool: tool,
                cwd: cwd,
                externalSessionID: externalSessionID,
                externalAgentKind: .codex
            )

        case "SubagentStart":
            let agentID = stringValue(json["agent_id"])
                ?? stringValue(json["subagent_id"])
                ?? stringValue(json["tool_use_id"])
            let title = stringValue(json["agent_type"])
                ?? stringValue(json["subagent_type"])
                ?? stringValue(json["description"])
                ?? stringValue(json["name"])
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .subagentStart,
                title: title,
                agentID: agentID,
                parentAgentID: parentAgentID,
                tool: tool,
                cwd: cwd,
                externalSessionID: externalSessionID,
                externalAgentKind: .codex
            )

        case "SubagentStop":
            let agentID = stringValue(json["agent_id"])
                ?? stringValue(json["subagent_id"])
                ?? stringValue(json["tool_use_id"])
            let title = stringValue(json["agent_type"])
                ?? stringValue(json["subagent_type"])
                ?? stringValue(json["description"])
                ?? stringValue(json["name"])
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .subagentEnd,
                title: title,
                agentID: agentID,
                parentAgentID: parentAgentID,
                tool: tool,
                cwd: cwd,
                externalSessionID: externalSessionID,
                externalAgentKind: .codex
            )

        case "PermissionRequest", "Notification":
            let reason = stringValue(json["message"])
                ?? stringValue(json["reason"])
                ?? tool
                ?? stringValue(json["title"])
                ?? stringValue(json["notification_type"])
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .needsInput,
                title: stringValue(json["title"]),
                parentAgentID: parentAgentID,
                tool: tool,
                reason: reason,
                cwd: cwd,
                externalSessionID: externalSessionID,
                externalAgentKind: .codex
            )

        case "PreToolUse":
            guard tool == CodexHooksConfig.userInputToolMatcher else {
                return nil
            }
            let toolInput = json["tool_input"] as? [String: Any]
            let reason = firstQuestionText(from: toolInput) ?? "Waiting for user input"
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .needsInput,
                parentAgentID: parentAgentID,
                tool: tool,
                reason: reason,
                cwd: cwd,
                externalSessionID: externalSessionID,
                externalAgentKind: .codex
            )

        case "PostToolUse":
            guard tool == CodexHooksConfig.userInputToolMatcher else {
                return nil
            }
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .taskStart,
                parentAgentID: parentAgentID,
                tool: tool,
                cwd: cwd,
                externalSessionID: externalSessionID,
                externalAgentKind: .codex
            )

        case "Stop":
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .taskEnd,
                parentAgentID: parentAgentID,
                tool: tool,
                cwd: cwd,
                externalSessionID: externalSessionID,
                externalAgentKind: .codex
            )

        default:
            return nil
        }
    }

    private static func extractExternalSessionID(from json: [String: Any]) -> String? {
        HookSupportHelpers.extractExternalSessionID(
            from: json,
            keys: ["session_id", "thread_id", "sessionId", "conversation_id", "conversationId"]
        )
    }

    private static func firstQuestionText(from toolInput: [String: Any]?) -> String? {
        HookSupportHelpers.firstQuestionText(from: toolInput)
    }

    private static func stringValue(_ raw: Any?) -> String? {
        HookSupportHelpers.stringValue(raw)
    }
}

public enum CodexHooksConfig {
    public static let defaultTimeoutSeconds = 5
    public static let userInputToolMatcher = "request_user_input"
    public static let supportedEvents: [String] = [
        "UserPromptSubmit",
        "SubagentStart",
        "SubagentStop",
        "PermissionRequest",
        "Notification",
        "Stop",
        "PreToolUse",
        "PostToolUse",
    ]

    public static func matcher(for event: String) -> String {
        switch event {
        case "PreToolUse", "PostToolUse":
            return userInputToolMatcher
        default:
            return ""
        }
    }

    public static func hookCommand(
        phasmExecutablePath: String,
        sessionID: UUID? = nil,
        socketPath: String? = nil
    ) -> String {
        var parts = [ShellQuoting.quoteIfNeeded(phasmExecutablePath), "hook", "codex"]
        if let sessionID {
            parts.append("--session")
            parts.append(sessionID.uuidString)
        }
        if let socketPath, !socketPath.isEmpty {
            parts.append("--socket")
            parts.append(ShellQuoting.quoteIfNeeded(socketPath))
        }
        return parts.joined(separator: " ")
    }

    static func hookGroupEntry(command: String, matcher: String = "") -> [String: Any] {
        [
            "matcher": matcher,
            "hooks": [
                [
                    "type": "command",
                    "command": command,
                    "timeout": defaultTimeoutSeconds,
                ]
            ],
        ]
    }
}

public enum CodexHooksInstaller {
    public static var defaultHooksURL: URL {
        hooksURL()
    }

    public static func hooksURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let codexHome = environment["CODEX_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !codexHome.isEmpty {
            let expanded = (codexHome as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
                .appendingPathComponent("hooks.json", isDirectory: false)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/hooks.json", isDirectory: false)
    }

    public static func isInstalled(
        hooksURL: URL = defaultHooksURL,
        expectedExecutablePath: String? = nil,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> Bool {
        guard let root = try? readHooksObject(at: hooksURL),
              let hooks = root["hooks"] as? [String: Any] else {
            return false
        }
        return CodexHooksConfig.supportedEvents.allSatisfy { event in
            guard let entries = hooks[event] as? [[String: Any]] else {
                return false
            }
            let expectedMatcher = CodexHooksConfig.matcher(for: event)
            return entries.contains { entry in
                let matcher = (entry["matcher"] as? String) ?? ""
                return matcher == expectedMatcher
                    && isPhasmHookEntry(
                        entry,
                        expectedExecutablePath: expectedExecutablePath,
                        isExecutable: isExecutable
                    )
            }
        }
    }

    public static func hasPhasmHooks(hooksURL: URL = defaultHooksURL) -> Bool {
        guard let root = try? readHooksObject(at: hooksURL),
              let hooks = root["hooks"] as? [String: Any] else {
            return false
        }
        return hooks.values.contains { value in
            guard let entries = value as? [[String: Any]] else {
                return false
            }
            return entries.contains { isPhasmHookEntry($0) }
        }
    }

    @discardableResult
    public static func refreshIfInstalled(
        hooksURL: URL = defaultHooksURL,
        phasmExecutablePath: String,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) throws -> Bool {
        guard hasPhasmHooks(hooksURL: hooksURL) else {
            return false
        }
        guard !isInstalled(
            hooksURL: hooksURL,
            expectedExecutablePath: phasmExecutablePath,
            isExecutable: isExecutable
        ) else {
            return false
        }
        try install(hooksURL: hooksURL, phasmExecutablePath: phasmExecutablePath)
        return true
    }

    public static func install(hooksURL: URL = defaultHooksURL, phasmExecutablePath: String) throws {
        var root = try readHooksObject(at: hooksURL)
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let command = CodexHooksConfig.hookCommand(phasmExecutablePath: phasmExecutablePath)

        for event in CodexHooksConfig.supportedEvents {
            let newEntry = CodexHooksConfig.hookGroupEntry(
                command: command,
                matcher: CodexHooksConfig.matcher(for: event)
            )
            var entries = (hooks[event] as? [[String: Any]]) ?? []
            entries.removeAll { isPhasmHookEntry($0) }
            entries.append(newEntry)
            hooks[event] = entries
        }

        root["hooks"] = hooks
        try writeHooksObject(root, to: hooksURL)
    }

    public static func uninstall(hooksURL: URL = defaultHooksURL) throws {
        guard FileManager.default.fileExists(atPath: hooksURL.path) else {
            return
        }
        var root = try readHooksObject(at: hooksURL)
        guard var hooks = root["hooks"] as? [String: Any] else {
            return
        }

        for event in CodexHooksConfig.supportedEvents {
            guard var entries = hooks[event] as? [[String: Any]] else { continue }
            entries.removeAll { isPhasmHookEntry($0) }
            if entries.isEmpty {
                hooks.removeValue(forKey: event)
            } else {
                hooks[event] = entries
            }
        }

        if hooks.isEmpty {
            root.removeValue(forKey: "hooks")
        } else {
            root["hooks"] = hooks
        }

        try writeHooksObject(root, to: hooksURL)
    }

    private static func isPhasmHookEntry(
        _ entry: [String: Any],
        expectedExecutablePath: String? = nil,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> Bool {
        guard let innerHooks = entry["hooks"] as? [[String: Any]] else {
            return false
        }
        return innerHooks.contains { hook in
            guard let command = hook["command"] as? String else { return false }
            guard command.contains("hook codex") && command.lowercased().contains("phasm") else {
                return false
            }
            return HookCommandParser.matchesExpectedExecutable(
                command: command,
                expectedExecutablePath: expectedExecutablePath,
                isExecutable: isExecutable
            )
        }
    }

    private static func readHooksObject(at url: URL) throws -> [String: Any] {
        try HookSupportHelpers.readJSONObject(at: url)
    }

    private static func writeHooksObject(_ object: [String: Any], to url: URL) throws {
        try HookSupportHelpers.writeJSONObject(object, to: url)
    }
}

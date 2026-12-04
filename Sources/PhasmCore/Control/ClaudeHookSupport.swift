import Foundation

public enum ClaudeHookMapper {
    public static func mapHookPayload(_ data: Data, sessionID: UUID?) -> ControlAgentEvent? {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let eventName = json["hook_event_name"] as? String else {
            return nil
        }

        let tool = stringValue(json["tool_name"])
        let parentAgentID = stringValue(json["parent_agent_id"])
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
                externalSessionID: externalSessionID,
                externalAgentKind: .claude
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
                externalSessionID: externalSessionID,
                externalAgentKind: .claude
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
                externalSessionID: externalSessionID,
                externalAgentKind: .claude
            )

        case "Notification":
            let reason = stringValue(json["message"])
                ?? stringValue(json["title"])
                ?? stringValue(json["notification_type"])
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .needsInput,
                title: stringValue(json["title"]),
                parentAgentID: parentAgentID,
                tool: tool,
                reason: reason,
                externalSessionID: externalSessionID,
                externalAgentKind: .claude
            )

        case "Stop":
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .taskEnd,
                parentAgentID: parentAgentID,
                tool: tool,
                externalSessionID: externalSessionID,
                externalAgentKind: .claude
            )

        default:
            return nil
        }
    }

    private static func extractExternalSessionID(from json: [String: Any]) -> String? {
        stringValue(json["session_id"])
            ?? stringValue(json["sessionId"])
            ?? stringValue(json["conversation_id"])
            ?? stringValue(json["conversationId"])
            ?? stringValue(json["thread_id"])
    }

    private static func stringValue(_ raw: Any?) -> String? {
        guard let str = raw as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

public enum ClaudeHooksConfig {
    public static let supportedEvents: [String] = [
        "UserPromptSubmit",
        "SubagentStart",
        "SubagentStop",
        "Notification",
        "Stop",
    ]

    public static func hookCommand(
        phasmExecutablePath: String,
        sessionID: UUID? = nil,
        socketPath: String? = nil
    ) -> String {
        var parts = [shellQuoteIfNeeded(phasmExecutablePath), "hook", "claude"]
        if let sessionID {
            parts.append("--session")
            parts.append(sessionID.uuidString)
        }
        if let socketPath, !socketPath.isEmpty {
            parts.append("--socket")
            parts.append(shellQuoteIfNeeded(socketPath))
        }
        return parts.joined(separator: " ")
    }

    public static func settingsJSONData(
        phasmExecutablePath: String,
        sessionID: UUID? = nil,
        socketPath: String? = nil
    ) throws -> Data {
        let command = hookCommand(
            phasmExecutablePath: phasmExecutablePath,
            sessionID: sessionID,
            socketPath: socketPath
        )
        let entry = hookGroupEntry(command: command)

        var hooksDict: [String: Any] = [:]
        for event in supportedEvents {
            hooksDict[event] = [entry]
        }

        let root: [String: Any] = ["hooks": hooksDict]
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    static func hookGroupEntry(command: String) -> [String: Any] {
        [
            "matcher": "",
            "hooks": [
                [
                    "type": "command",
                    "command": command,
                ]
            ],
        ]
    }

    public static func isClaudePreset(id: String, command: String) -> Bool {
        if id.lowercased() == "claude-code" {
            return true
        }
        return isClaudeCommand(command)
    }

    public static func isClaudeCommand(_ command: String) -> Bool {
        let tokens = command
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
        for token in tokens {
            let str = String(token)
            if let eqIndex = str.firstIndex(of: "="), eqIndex != str.startIndex, !str.hasPrefix("-") {
                continue
            }
            let basename = URL(fileURLWithPath: str).lastPathComponent.lowercased()
            return basename == "claude"
        }
        return false
    }

    public static func commandWithSettings(_ command: String, settingsFilePath: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if tokens.contains(where: { $0 == "--settings" || $0.hasPrefix("--settings=") }) {
            return trimmed
        }
        let quotedPath = shellQuoteIfNeeded(settingsFilePath)
        return "\(trimmed) --settings \(quotedPath)"
    }

    private static func shellQuoteIfNeeded(_ value: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-"))
        if !value.isEmpty && value.unicodeScalars.allSatisfy({ safe.contains($0) }) {
            return value
        }
        return shellQuoteSingle(value)
    }

    private static func shellQuoteSingle(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}

public enum ClaudeHooksInstaller {
    public static var defaultSettingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/settings.json", isDirectory: false)
    }

    public static func isInstalled(
        settingsURL: URL = defaultSettingsURL,
        expectedExecutablePath: String? = nil,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> Bool {
        guard let root = try? readSettingsObject(at: settingsURL),
              let hooks = root["hooks"] as? [String: Any] else {
            return false
        }
        return ClaudeHooksConfig.supportedEvents.allSatisfy { event in
            guard let entries = hooks[event] as? [[String: Any]] else {
                return false
            }
            return entries.contains { entry in
                isPhasmHookEntry(
                    entry,
                    expectedExecutablePath: expectedExecutablePath,
                    isExecutable: isExecutable
                )
            }
        }
    }

    public static func hasPhasmHooks(settingsURL: URL = defaultSettingsURL) -> Bool {
        guard let root = try? readSettingsObject(at: settingsURL),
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
        settingsURL: URL = defaultSettingsURL,
        phasmExecutablePath: String,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) throws -> Bool {
        guard hasPhasmHooks(settingsURL: settingsURL) else {
            return false
        }
        guard !isInstalled(
            settingsURL: settingsURL,
            expectedExecutablePath: phasmExecutablePath,
            isExecutable: isExecutable
        ) else {
            return false
        }
        try install(settingsURL: settingsURL, phasmExecutablePath: phasmExecutablePath)
        return true
    }

    public static func install(settingsURL: URL = defaultSettingsURL, phasmExecutablePath: String) throws {
        var root = try readSettingsObject(at: settingsURL)
        var hooks = (root["hooks"] as? [String: Any]) ?? [:]
        let command = ClaudeHooksConfig.hookCommand(phasmExecutablePath: phasmExecutablePath)
        let newEntry = ClaudeHooksConfig.hookGroupEntry(command: command)

        for event in ClaudeHooksConfig.supportedEvents {
            var entries = (hooks[event] as? [[String: Any]]) ?? []
            entries.removeAll { isPhasmHookEntry($0) }
            entries.append(newEntry)
            hooks[event] = entries
        }

        root["hooks"] = hooks
        try writeSettingsObject(root, to: settingsURL)
    }

    public static func uninstall(settingsURL: URL = defaultSettingsURL) throws {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else {
            return
        }
        var root = try readSettingsObject(at: settingsURL)
        guard var hooks = root["hooks"] as? [String: Any] else {
            return
        }

        for event in ClaudeHooksConfig.supportedEvents {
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

        try writeSettingsObject(root, to: settingsURL)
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
            guard command.contains("hook claude") && command.lowercased().contains("phasm") else {
                return false
            }
            return HookCommandParser.matchesExpectedExecutable(
                command: command,
                expectedExecutablePath: expectedExecutablePath,
                isExecutable: isExecutable
            )
        }
    }

    private static func readSettingsObject(at url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return [:]
        }
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else { return [:] }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    private static func writeSettingsObject(_ object: [String: Any], to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }
}

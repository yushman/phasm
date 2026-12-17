import Foundation

public enum AgyHookMapper {
    public static func mapHookPayload(_ data: Data, sessionID: UUID?) -> ControlAgentEvent? {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let eventName = json["hookEventName"] as? String else {
            return nil
        }

        let toolCall = json["toolCall"] as? [String: Any]
        let toolName = stringValue(toolCall?["name"]) ?? stringValue(json["toolName"])
        let externalSessionID = isSubagentPayload(json)
            ? extractParentSessionID(from: json)
            : extractExternalSessionID(from: json)

        switch eventName {
        case "PreInvocation":
            let prompt = stringValue(json["lastUserInput"])
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .taskStart,
                title: prompt,
                externalSessionID: externalSessionID,
                externalAgentKind: .agy
            )

        case "PreToolUse":
            guard let toolName else { return nil }
            let args = toolCall?["args"] as? [String: Any]
            switch toolName {
            case "ask_question":
                let question = firstQuestionText(from: args)
                return ControlAgentEvent(
                    sessionID: sessionID,
                    event: .needsInput,
                    tool: toolName,
                    reason: question,
                    externalSessionID: externalSessionID,
                    externalAgentKind: .agy
                )

            case "invoke_subagent":
                let agentID = stringValue(toolCall?["id"])
                let role = stringValue(args?["Role"])
                    ?? stringValue(args?["role"])
                    ?? stringValue(args?["AgentName"])
                    ?? stringValue(args?["agentName"])
                return ControlAgentEvent(
                    sessionID: sessionID,
                    event: .subagentStart,
                    title: role,
                    agentID: agentID,
                    tool: toolName,
                    externalSessionID: externalSessionID,
                    externalAgentKind: .agy
                )

            default:
                return nil
            }

        case "PostToolUse":
            guard toolName == "ask_question" else { return nil }
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .taskStart,
                tool: toolName,
                externalSessionID: externalSessionID,
                externalAgentKind: .agy
            )

        case "Stop":
            let terminationReason = stringValue(json["terminationReason"])
            if terminationReason == "ERROR" {
                let reason = stringValue(json["error"]) ?? stringValue(json["errorMessage"]) ?? terminationReason
                return ControlAgentEvent(
                    sessionID: sessionID,
                    event: .error,
                    reason: reason,
                    externalSessionID: externalSessionID,
                    externalAgentKind: .agy
                )
            }
            if terminationReason == "TERMINAL_STEP_TYPE" {
                return nil
            }
            if (json["fullyIdle"] as? Bool) != false {
                return ControlAgentEvent(
                    sessionID: sessionID,
                    event: .taskEnd,
                    externalSessionID: externalSessionID,
                    externalAgentKind: .agy
                )
            }
            return nil

        default:
            return nil
        }
    }

    private static func extractExternalSessionID(from json: [String: Any]) -> String? {
        HookSupportHelpers.extractExternalSessionID(
            from: json,
            keys: ["conversationId", "conversation_id", "sessionId", "session_id", "thread_id"]
        )
    }

    private static func extractParentSessionID(from json: [String: Any]) -> String? {
        HookSupportHelpers.extractExternalSessionID(
            from: json,
            keys: ["parentConversationId", "parent_conversation_id", "parentSessionId", "parent_session_id"]
        )
    }

    private static func isSubagentPayload(_ json: [String: Any]) -> Bool {
        if (json["isSubagent"] as? Bool) == true || (json["is_subagent"] as? Bool) == true {
            return true
        }
        if extractParentSessionID(from: json) != nil {
            return true
        }
        for key in ["agentType", "agent_type", "source"] {
            if let value = stringValue(json[key]), value.lowercased().contains("subagent") {
                return true
            }
        }
        return false
    }

    public static func stdoutResponse(for data: Data) -> String {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let eventName = json["hookEventName"] as? String else {
            return "{}"
        }
        return eventName == "PreToolUse" ? #"{"decision":"allow"}"# : "{}"
    }

    private static func firstQuestionText(from args: [String: Any]?) -> String? {
        HookSupportHelpers.firstQuestionText(
            from: args,
            itemKeys: ["question", "text", "header"],
            fallbackKeys: ["question"]
        )
    }

    private static func stringValue(_ raw: Any?) -> String? {
        HookSupportHelpers.stringValue(raw)
    }
}

public enum AgyHooksConfig {
    public static let entryKey = "phasm"
    public static let toolMatcher = "ask_question|invoke_subagent"
    public static let defaultTimeoutSeconds = 5
    public static let groupedEvents: [String] = [
        "PreToolUse",
        "PostToolUse",
    ]
    public static let supportedEvents: [String] = [
        "PreInvocation",
        "PreToolUse",
        "PostToolUse",
        "Stop",
    ]

    public static func hookCommand(
        phasmExecutablePath: String,
        sessionID: UUID? = nil,
        socketPath: String? = nil
    ) -> String {
        var parts = [ShellQuoting.quoteIfNeeded(phasmExecutablePath), "hook", "agy"]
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

    public static func phasmEntry(
        phasmExecutablePath: String,
        sessionID: UUID? = nil,
        socketPath: String? = nil
    ) -> [String: Any] {
        let command = hookCommand(
            phasmExecutablePath: phasmExecutablePath,
            sessionID: sessionID,
            socketPath: socketPath
        )
        return [
            "PreInvocation": [hookHandlerEntry(command: command)],
            "PreToolUse": [hookGroupEntry(command: command, matcher: toolMatcher)],
            "PostToolUse": [hookGroupEntry(command: command, matcher: toolMatcher)],
            "Stop": [hookHandlerEntry(command: command)],
        ]
    }

    static func hookHandlerEntry(command: String) -> [String: Any] {
        [
            "type": "command",
            "command": command,
            "timeout": defaultTimeoutSeconds,
        ]
    }

    static func hookGroupEntry(command: String, matcher: String) -> [String: Any] {
        [
            "matcher": matcher,
            "hooks": [hookHandlerEntry(command: command)],
        ]
    }
}

public enum AgyHooksInstaller {
    public static var defaultHooksURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/config/hooks.json", isDirectory: false)
    }

    public static func isInstalled(
        hooksURL: URL = defaultHooksURL,
        expectedExecutablePath: String? = nil,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> Bool {
        guard let root = try? readHooksObject(at: hooksURL),
              let phasmEntry = root[AgyHooksConfig.entryKey] as? [String: Any] else {
            return false
        }
        return AgyHooksConfig.supportedEvents.allSatisfy { event in
            guard let entries = phasmEntry[event] as? [[String: Any]] else {
                return false
            }
            if AgyHooksConfig.groupedEvents.contains(event) {
                return entries.contains { entry in
                    let matcher = entry["matcher"] as? String
                    return matcher == AgyHooksConfig.toolMatcher
                        && isPhasmHookGroup(
                            entry,
                            expectedExecutablePath: expectedExecutablePath,
                            isExecutable: isExecutable
                        )
                }
            }
            return entries.contains { entry in
                isPhasmHookHandler(
                    entry,
                    expectedExecutablePath: expectedExecutablePath,
                    isExecutable: isExecutable
                )
            }
        }
    }

    public static func hasPhasmHooks(hooksURL: URL = defaultHooksURL) -> Bool {
        guard let root = try? readHooksObject(at: hooksURL),
              let phasmEntry = root[AgyHooksConfig.entryKey] as? [String: Any] else {
            return false
        }
        return phasmEntry.values.contains { value in
            guard let entries = value as? [[String: Any]] else {
                return false
            }
            return entries.contains { entry in
                isPhasmHookHandler(entry) || isPhasmHookGroup(entry)
            }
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
        root[AgyHooksConfig.entryKey] = AgyHooksConfig.phasmEntry(phasmExecutablePath: phasmExecutablePath)
        try writeHooksObject(root, to: hooksURL)
    }

    public static func uninstall(hooksURL: URL = defaultHooksURL) throws {
        guard FileManager.default.fileExists(atPath: hooksURL.path) else {
            return
        }
        var root = try readHooksObject(at: hooksURL)
        guard root.removeValue(forKey: AgyHooksConfig.entryKey) != nil else {
            return
        }
        try writeHooksObject(root, to: hooksURL)
    }

    private static func isPhasmHookHandler(
        _ handler: [String: Any],
        expectedExecutablePath: String? = nil,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> Bool {
        guard let command = handler["command"] as? String else { return false }
        guard command.contains("hook agy") && command.lowercased().contains("phasm") else {
            return false
        }
        return HookCommandParser.matchesExpectedExecutable(
            command: command,
            expectedExecutablePath: expectedExecutablePath,
            isExecutable: isExecutable
        )
    }

    private static func isPhasmHookGroup(
        _ group: [String: Any],
        expectedExecutablePath: String? = nil,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> Bool {
        guard let innerHooks = group["hooks"] as? [[String: Any]] else {
            return false
        }
        return innerHooks.contains { handler in
            isPhasmHookHandler(
                handler,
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

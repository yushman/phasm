import Foundation

public enum OpenCodeHookMapper {
    public static func mapHookPayload(_ data: Data, sessionID: UUID?) -> ControlAgentEvent? {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let eventName = stringValue(json["hook_event"]) ?? stringValue(json["type"]) else {
            return nil
        }

        let properties = (json["properties"] as? [String: Any])
            ?? (json["data"] as? [String: Any])
            ?? [:]
        let cwd = stringValue(json["directory"])
            ?? stringValue(json["cwd"])
            ?? stringValue(properties["directory"])
            ?? stringValue(properties["cwd"])
        let externalSessionID = extractExternalSessionID(from: json, properties: properties)

        switch eventName {
        case "session.status":
            let (statusType, statusMessage) = extractStatus(from: properties["status"] ?? json["status"])
            switch statusType {
            case "busy", "retry", "active":
                return ControlAgentEvent(
                    sessionID: sessionID,
                    event: .taskStart,
                    title: statusMessage ?? stringValue(properties["title"]),
                    cwd: cwd,
                    externalSessionID: externalSessionID,
                    externalAgentKind: .opencode
                )
            case "idle":
                return ControlAgentEvent(
                    sessionID: sessionID,
                    event: .taskEnd,
                    cwd: cwd,
                    externalSessionID: externalSessionID,
                    externalAgentKind: .opencode
                )
            case "error":
                let reason = statusMessage
                    ?? extractErrorMessage(from: properties["error"] ?? json["error"])
                    ?? stringValue(properties["message"])
                    ?? stringValue(json["message"])
                    ?? "OpenCode session error"
                return ControlAgentEvent(
                    sessionID: sessionID,
                    event: .error,
                    reason: reason,
                    cwd: cwd,
                    externalSessionID: externalSessionID,
                    externalAgentKind: .opencode
                )
            default:
                return nil
            }

        case "session.prompt", "session.execution.started":
            let title = stringValue(properties["title"])
                ?? stringValue(json["title"])
                ?? stringValue(properties["prompt"])
                ?? stringValue(json["prompt"])
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .taskStart,
                title: title,
                cwd: cwd,
                externalSessionID: externalSessionID,
                externalAgentKind: .opencode
            )

        case "session.idle", "session.execution.succeeded", "session.execution.interrupted":
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .taskEnd,
                cwd: cwd,
                externalSessionID: externalSessionID,
                externalAgentKind: .opencode
            )

        case "session.error", "session.execution.failed":
            let reason = extractErrorMessage(from: properties["error"] ?? json["error"])
                ?? stringValue(properties["message"])
                ?? stringValue(json["message"])
                ?? "OpenCode session error"
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .error,
                reason: reason,
                cwd: cwd,
                externalSessionID: externalSessionID,
                externalAgentKind: .opencode
            )

        case "permission.asked", "permission.updated":
            let permission = stringValue(properties["permission"])
                ?? stringValue(properties["type"])
                ?? stringValue(properties["tool"])
            let title = stringValue(properties["title"])
            let patternText = (properties["patterns"] as? [String])?
                .compactMap(stringValue)
                .joined(separator: ", ")
            let reason = title
                ?? stringValue(properties["message"])
                ?? stringValue(properties["description"])
                ?? (patternText?.isEmpty == false ? patternText : nil)
                ?? permission
                ?? "Permission requested"
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .needsInput,
                title: title,
                tool: permission,
                reason: reason,
                cwd: cwd,
                externalSessionID: externalSessionID,
                externalAgentKind: .opencode
            )

        case "permission.replied":
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .taskStart,
                cwd: cwd,
                externalSessionID: externalSessionID,
                externalAgentKind: .opencode
            )

        case "question.asked":
            let reason = firstQuestionText(from: properties)
                ?? stringValue(properties["title"])
                ?? stringValue(properties["message"])
                ?? "Waiting for user input"
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .needsInput,
                tool: "question",
                reason: reason,
                cwd: cwd,
                externalSessionID: externalSessionID,
                externalAgentKind: .opencode
            )

        case "question.replied", "question.rejected":
            return ControlAgentEvent(
                sessionID: sessionID,
                event: .taskStart,
                tool: "question",
                cwd: cwd,
                externalSessionID: externalSessionID,
                externalAgentKind: .opencode
            )

        case "tool.execute.before":
            let tool = stringValue(json["tool"]) ?? stringValue(properties["tool"])
            let callID = stringValue(json["callID"])
                ?? stringValue(json["call_id"])
                ?? stringValue(properties["callID"])
                ?? stringValue(properties["call_id"])
            let args = (json["args"] as? [String: Any])
                ?? (json["input"] as? [String: Any])
                ?? (properties["args"] as? [String: Any])
                ?? (properties["input"] as? [String: Any])

            switch tool {
            case "task":
                let title = stringValue(args?["description"])
                    ?? stringValue(args?["subagent_type"])
                    ?? stringValue(args?["prompt"])
                    ?? "Subagent"
                return ControlAgentEvent(
                    sessionID: sessionID,
                    event: .subagentStart,
                    title: title,
                    agentID: callID,
                    tool: "task",
                    cwd: cwd,
                    externalSessionID: externalSessionID,
                    externalAgentKind: .opencode
                )

            case "question":
                let reason = firstQuestionText(from: args) ?? "Waiting for user input"
                return ControlAgentEvent(
                    sessionID: sessionID,
                    event: .needsInput,
                    tool: "question",
                    reason: reason,
                    cwd: cwd,
                    externalSessionID: externalSessionID,
                    externalAgentKind: .opencode
                )

            default:
                return nil
            }

        case "tool.execute.after":
            let tool = stringValue(json["tool"]) ?? stringValue(properties["tool"])
            let callID = stringValue(json["callID"])
                ?? stringValue(json["call_id"])
                ?? stringValue(properties["callID"])
                ?? stringValue(properties["call_id"])
            let args = (json["args"] as? [String: Any])
                ?? (json["input"] as? [String: Any])
                ?? (properties["args"] as? [String: Any])
                ?? (properties["input"] as? [String: Any])

            switch tool {
            case "task":
                let title = stringValue(json["title"])
                    ?? stringValue(args?["description"])
                    ?? stringValue(args?["subagent_type"])
                return ControlAgentEvent(
                    sessionID: sessionID,
                    event: .subagentEnd,
                    title: title,
                    agentID: callID,
                    tool: "task",
                    cwd: cwd,
                    externalSessionID: externalSessionID,
                    externalAgentKind: .opencode
                )

            case "question":
                return ControlAgentEvent(
                    sessionID: sessionID,
                    event: .taskStart,
                    tool: "question",
                    cwd: cwd,
                    externalSessionID: externalSessionID,
                    externalAgentKind: .opencode
                )

            default:
                return nil
            }

        default:
            return nil
        }
    }

    private static func extractStatus(from raw: Any?) -> (type: String?, message: String?) {
        if let str = stringValue(raw) {
            return (str.lowercased(), nil)
        }
        if let dict = raw as? [String: Any] {
            let type = stringValue(dict["type"])?.lowercased()
            let message = stringValue(dict["message"])
            return (type, message)
        }
        return (nil, nil)
    }

    private static func extractErrorMessage(from raw: Any?) -> String? {
        if let str = stringValue(raw) {
            return str
        }
        if let dict = raw as? [String: Any] {
            if let data = dict["data"] as? [String: Any],
               let message = stringValue(data["message"]) {
                return message
            }
            return stringValue(dict["message"]) ?? stringValue(dict["name"])
        }
        return nil
    }

    private static func extractExternalSessionID(from json: [String: Any], properties: [String: Any]) -> String? {
        let info = properties["info"] as? [String: Any]
        let session = properties["session"] as? [String: Any]
        return stringValue(properties["sessionID"])
            ?? stringValue(properties["session_id"])
            ?? stringValue(properties["sessionId"])
            ?? stringValue(info?["id"])
            ?? stringValue(session?["id"])
            ?? stringValue(json["sessionID"])
            ?? stringValue(json["session_id"])
            ?? stringValue(json["sessionId"])
    }

    private static func firstQuestionText(from container: [String: Any]?) -> String? {
        guard let container else { return nil }
        if let questions = container["questions"] as? [[String: Any]] {
            for item in questions {
                if let text = stringValue(item["question"])
                    ?? stringValue(item["header"])
                    ?? stringValue(item["text"]) {
                    return text
                }
            }
        }
        if let questions = container["questions"] as? [String] {
            for item in questions {
                if let text = stringValue(item) {
                    return text
                }
            }
        }
        return stringValue(container["question"]) ?? stringValue(container["header"])
    }

    private static func stringValue(_ raw: Any?) -> String? {
        guard let str = raw as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

public enum OpenCodeHooksConfig {
    public static let pluginFilename = "phasm.js"
    public static let pluginMarker = "// phasm-managed-opencode-plugin"
    public static let pluginVersion = 4
    static let pluginVersionPrefix = "// phasm-plugin-version: "
    static let phasmBinPrefix = "const PHASM_BIN = "

    public static func pluginSource(phasmExecutablePath: String) -> String {
        let encodedBin = jsonStringLiteral(phasmExecutablePath)
        return """
        \(pluginMarker)
        \(pluginVersionPrefix)\(pluginVersion)
        import { spawn } from "node:child_process";

        \(phasmBinPrefix)\(encodedBin);

        const FORWARDED_EVENTS = new Set([
          "session.status",
          "session.idle",
          "session.execution.started",
          "session.execution.succeeded",
          "session.execution.failed",
          "session.execution.interrupted",
          "permission.asked",
          "permission.replied",
        ]);

        const FORWARDED_TOOLS = new Set(["task", "question"]);

        function send(payload) {
          try {
            const child = spawn(PHASM_BIN, ["hook", "opencode"], {
              env: process.env,
              stdio: ["pipe", "ignore", "ignore"],
            });
            child.on("error", () => {});
            if (child.stdin) {
              child.stdin.on("error", () => {});
              child.stdin.end(JSON.stringify(payload));
            }
            if (typeof child.unref === "function") {
              child.unref();
            }
          } catch {}
        }

        export default {
          id: "phasm",
          async setup(ctx = {}) {
            const directory = ctx?.location?.directory ?? ctx?.location?.project?.canonical ?? ctx?.directory ?? ctx?.worktree;
            const ac = new AbortController();

            if (typeof ctx?.event?.subscribe === "function") {
              try {
                const sub = await ctx.event.subscribe({ types: [...FORWARDED_EVENTS], signal: ac.signal });
                const stream = sub?.stream ?? sub;
                if (stream && typeof stream[Symbol.asyncIterator] === "function") {
                  void (async () => {
                    try {
                      for await (const raw of stream) {
                        const event = raw?.event ?? raw;
                        if (!event || !FORWARDED_EVENTS.has(event.type)) continue;
                        send({
                          hook_event: event.type,
                          properties: event.data ?? event.properties ?? event,
                          directory,
                        });
                      }
                    } catch {}
                  })();
                }
              } catch {}
            }

            if (typeof ctx?.tool?.hook === "function") {
              try {
                await ctx.tool.hook("execute.before", (event, output) => {
                  const tool = event?.tool;
                  if (!tool || !FORWARDED_TOOLS.has(tool)) return;
                  send({
                    hook_event: "tool.execute.before",
                    tool,
                    sessionID: event?.sessionID,
                    callID: event?.callID,
                    args: event?.input ?? output?.args ?? event?.args,
                    directory,
                  });
                });
                await ctx.tool.hook("execute.after", (event, output) => {
                  const tool = event?.tool;
                  if (!tool || !FORWARDED_TOOLS.has(tool)) return;
                  send({
                    hook_event: "tool.execute.after",
                    tool,
                    sessionID: event?.sessionID,
                    callID: event?.callID,
                    args: event?.input ?? event?.args,
                    title: output?.title ?? event?.output?.title ?? event?.title,
                    directory,
                  });
                });
              } catch {}
            }

            if (typeof ctx?.session?.hook === "function") {
              try {
                await ctx.session.hook("prompt", (event) => {
                  send({
                    hook_event: "session.prompt",
                    sessionID: event?.sessionID ?? event?.session?.id,
                    title: event?.prompt ?? event?.text ?? event?.message,
                    directory,
                  });
                });
              } catch {}
            }

            return () => ac.abort();
          },
        };
        """ + "\n"
    }

    static func extractExecutablePath(from source: String) -> String? {
        for line in source.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(phasmBinPrefix) else { continue }
            var literal = String(trimmed.dropFirst(phasmBinPrefix.count))
            if literal.hasSuffix(";") {
                literal.removeLast()
            }
            if let data = literal.data(using: .utf8),
               let decoded = try? JSONDecoder().decode(String.self, from: data),
               !decoded.isEmpty {
                return decoded
            }
        }
        return nil
    }

    private static func jsonStringLiteral(_ value: String) -> String {
        if let data = try? JSONEncoder().encode(value),
           let encoded = String(data: data, encoding: .utf8) {
            return encoded
        }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
        return "\"\(escaped)\""
    }
}

public enum OpenCodeHooksInstaller {
    public static var defaultPluginURL: URL {
        pluginURL()
    }

    public static func pluginURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let configDir = environment["OPENCODE_CONFIG_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !configDir.isEmpty {
            let expanded = (configDir as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
                .appendingPathComponent("plugins", isDirectory: true)
                .appendingPathComponent(OpenCodeHooksConfig.pluginFilename, isDirectory: false)
        }
        if let xdgConfigHome = environment["XDG_CONFIG_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !xdgConfigHome.isEmpty {
            let expanded = (xdgConfigHome as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
                .appendingPathComponent("opencode/plugins", isDirectory: true)
                .appendingPathComponent(OpenCodeHooksConfig.pluginFilename, isDirectory: false)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/opencode/plugins/\(OpenCodeHooksConfig.pluginFilename)", isDirectory: false)
    }

    public static func hasPhasmPlugin(pluginURL: URL = defaultPluginURL) -> Bool {
        guard let source = try? String(contentsOf: pluginURL, encoding: .utf8) else {
            return false
        }
        return source.contains(OpenCodeHooksConfig.pluginMarker)
    }

    public static func isInstalled(
        pluginURL: URL = defaultPluginURL,
        expectedExecutablePath: String? = nil,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> Bool {
        guard let source = try? String(contentsOf: pluginURL, encoding: .utf8),
              source.contains(OpenCodeHooksConfig.pluginMarker),
              source.contains("\(OpenCodeHooksConfig.pluginVersionPrefix)\(OpenCodeHooksConfig.pluginVersion)"),
              let parsedPath = OpenCodeHooksConfig.extractExecutablePath(from: source) else {
            return false
        }
        guard let expectedExecutablePath else {
            return true
        }
        let standardizedParsed = URL(fileURLWithPath: parsedPath).standardizedFileURL.path
        let standardizedExpected = URL(fileURLWithPath: expectedExecutablePath).standardizedFileURL.path
        return standardizedParsed == standardizedExpected && isExecutable(standardizedParsed)
    }

    public static func install(pluginURL: URL = defaultPluginURL, phasmExecutablePath: String) throws {
        let dir = pluginURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let source = OpenCodeHooksConfig.pluginSource(phasmExecutablePath: phasmExecutablePath)
        try source.write(to: pluginURL, atomically: true, encoding: .utf8)
    }

    public static func uninstall(pluginURL: URL = defaultPluginURL) throws {
        guard FileManager.default.fileExists(atPath: pluginURL.path),
              hasPhasmPlugin(pluginURL: pluginURL) else {
            return
        }
        try FileManager.default.removeItem(at: pluginURL)
    }

    @discardableResult
    public static func refreshIfInstalled(
        pluginURL: URL = defaultPluginURL,
        phasmExecutablePath: String,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) throws -> Bool {
        guard hasPhasmPlugin(pluginURL: pluginURL) else {
            return false
        }
        guard !isInstalled(
            pluginURL: pluginURL,
            expectedExecutablePath: phasmExecutablePath,
            isExecutable: isExecutable
        ) else {
            return false
        }
        try install(pluginURL: pluginURL, phasmExecutablePath: phasmExecutablePath)
        return true
    }
}

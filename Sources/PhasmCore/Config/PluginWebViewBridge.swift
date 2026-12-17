import Foundation

public struct PluginWebViewThemePayload: Sendable, Equatable {
    public let appearance: String
    public let colors: [String: String]

    public init(appearance: String, colors: [String: String]) {
        self.appearance = appearance
        self.colors = colors
    }

    public static let defaultDark = PluginWebViewThemePayload(
        appearance: "dark",
        colors: [
            "bg": "#141416",
            "surface": "#1a1a1d",
            "surfaceElevated": "rgba(255, 255, 255, 0.08)",
            "text": "#f2f2f5",
            "textSecondary": "#8e9098",
            "border": "rgba(255, 255, 255, 0.10)",
            "accent": "#4e8ef7",
            "danger": "#f87171",
            "warning": "#fbbf24",
            "success": "#4ade80",
        ]
    )

    public func dictionaryRepresentation() -> [String: Any] {
        [
            "appearance": appearance,
            "colors": colors,
        ]
    }

    public func cssVariablesDocument() -> String {
        """
        :root {
            color-scheme: \(appearance);
            --phasm-bg: \(colors["bg"] ?? "#141416");
            --phasm-surface: \(colors["surface"] ?? "#1a1a1d");
            --phasm-surface-elevated: \(colors["surfaceElevated"] ?? "rgba(255, 255, 255, 0.08)");
            --phasm-text: \(colors["text"] ?? "#f2f2f5");
            --phasm-text-secondary: \(colors["textSecondary"] ?? "#8e9098");
            --phasm-border: \(colors["border"] ?? "rgba(255, 255, 255, 0.10)");
            --phasm-accent: \(colors["accent"] ?? "#4e8ef7");
            --phasm-danger: \(colors["danger"] ?? "#f87171");
            --phasm-warning: \(colors["warning"] ?? "#fbbf24");
            --phasm-success: \(colors["success"] ?? "#4ade80");
            --phasm-font-sans: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
            --phasm-font-mono: "SF Mono", ui-monospace, Menlo, Monaco, monospace;
        }
        """
    }

    public func injectThemeVariablesScript() -> String? {
        guard let jsonCSS = PluginWebViewBridgeJSON.encode(cssVariablesDocument()) else { return nil }
        return """
        (function() {
            var css = \(jsonCSS);
            var el = document.getElementById('phasm-theme-vars');
            if (!el) {
                el = document.createElement('style');
                el.id = 'phasm-theme-vars';
                (document.head || document.documentElement).appendChild(el);
            }
            el.textContent = css;
        })();
        """
    }
}

public struct PluginWebViewContextPayload: Sendable, Equatable {
    public let workspaceRootPath: String?
    public let pluginDirectoryPath: String
    public let pluginID: String
    public let viewID: String
    public let theme: PluginWebViewThemePayload

    public init(
        workspaceRootPath: String?,
        pluginDirectoryPath: String,
        pluginID: String,
        viewID: String,
        theme: PluginWebViewThemePayload
    ) {
        self.workspaceRootPath = workspaceRootPath
        self.pluginDirectoryPath = pluginDirectoryPath
        self.pluginID = pluginID
        self.viewID = viewID
        self.theme = theme
    }

    public func dictionaryRepresentation() -> [String: Any] {
        [
            "workspaceRoot": workspaceRootPath ?? NSNull(),
            "pluginDir": pluginDirectoryPath,
            "pluginId": pluginID,
            "viewId": viewID,
            "theme": theme.dictionaryRepresentation(),
        ]
    }
}

public struct PluginWebViewBridgeRequest {
    public let id: String
    public let method: String
    public let params: [String: Any]

    public init(id: String, method: String, params: [String: Any] = [:]) {
        self.id = id
        self.method = method
        self.params = params
    }

    public static func parse(body: Any) -> PluginWebViewBridgeRequest? {
        guard let dictionary = body as? [String: Any],
              let requestID = dictionary["id"] as? String,
              let method = dictionary["method"] as? String else {
            return nil
        }
        let params = dictionary["params"] as? [String: Any] ?? [:]
        return PluginWebViewBridgeRequest(id: requestID, method: method, params: params)
    }
}

public enum PluginWebViewBridgeJSON {
    public static func encode(_ value: Any) -> String? {
        if JSONSerialization.isValidJSONObject(value) {
            guard let data = try? JSONSerialization.data(withJSONObject: value, options: []),
                  let str = String(data: data, encoding: .utf8) else {
                return nil
            }
            return str
        }
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: []),
              let arrayStr = String(data: data, encoding: .utf8),
              arrayStr.count >= 2 else {
            return nil
        }
        return String(arrayStr.dropFirst().dropLast())
    }

    public static func resolveScript(id: String, value: Any) -> String? {
        guard let idJSON = encode(id),
              let valJSON = encode(value) else {
            return nil
        }
        return "window.__phasmBridge && window.__phasmBridge._resolve(\(idJSON), \(valJSON));"
    }

    public static func rejectScript(id: String, message: String) -> String? {
        guard let idJSON = encode(id),
              let msgJSON = encode(message) else {
            return nil
        }
        return "window.__phasmBridge && window.__phasmBridge._reject(\(idJSON), \(msgJSON));"
    }

    public static func processOutputScript(pid: String, stream: PluginProcessStream, data: String) -> String? {
        guard !pid.isEmpty,
              let pidJSON = encode(pid),
              let payloadJSON = encode(["stream": stream.rawValue, "data": data]) else {
            return nil
        }
        return "window.__phasmBridge && window.__phasmBridge._emitProcessOutput(\(pidJSON), \(payloadJSON));"
    }

    public static func processExitScript(pid: String, exitCode: Int32) -> String? {
        guard !pid.isEmpty,
              let pidJSON = encode(pid),
              let payloadJSON = encode(["exitCode": Int(exitCode)]) else {
            return nil
        }
        return "window.__phasmBridge && window.__phasmBridge._emitProcessExit(\(pidJSON), \(payloadJSON));"
    }

    public static func themeChangeScript(theme: PluginWebViewThemePayload) -> String? {
        guard let payloadJSON = encode(theme.dictionaryRepresentation()) else {
            return nil
        }
        return "window.__phasmBridge && window.__phasmBridge._emitThemeChange(\(payloadJSON));"
    }

    public static func contextChangeScript(context: PluginWebViewContextPayload) -> String? {
        guard let payloadJSON = encode(context.dictionaryRepresentation()) else {
            return nil
        }
        return "window.__phasmBridge && window.__phasmBridge._emitContextChange(\(payloadJSON));"
    }
}

public enum PluginWebViewURLBuilder {
    public static let schemeName = "phasm-plugin"

    public static func sanitizedHost(from pluginID: String) -> String {
        let lowercased = pluginID.lowercased()
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        let filtered = lowercased.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(filtered).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return collapsed.isEmpty ? "plugin" : collapsed
    }

    public static func entryURL(for pluginView: PluginView) -> URL? {
        let host = sanitizedHost(from: pluginView.pluginID)
        var entryPath = pluginView.entry.trimmingCharacters(in: .whitespacesAndNewlines)
        while entryPath.hasPrefix("./") {
            entryPath = String(entryPath.dropFirst(2))
        }
        while entryPath.hasPrefix("/") {
            entryPath.removeFirst()
        }

        var components = URLComponents()
        components.scheme = schemeName
        components.host = host
        components.path = "/" + entryPath
        return components.url
    }
}

@MainActor
public final class PluginWebViewBridge {
    public nonisolated static let defaultWebKitPostMessageExpression = "window.webkit.messageHandlers.phasm.postMessage"

    public let pluginView: PluginView
    public private(set) var workspaceRoot: URL?
    public private(set) var isTornDown = false

    public var evaluateJavaScript: ((String) -> Void)?
    public var themeProvider: (() -> PluginWebViewThemePayload)?
    public var onOpenFile: ((URL, Int?, Int?) -> Void)?
    public var onPasteToTerminal: ((String, Bool) -> Bool)?

    private let processRunner: PluginProcessRunner
    private var inFlightTasks: [UUID: Task<Void, Never>] = [:]

    public var inFlightTaskCount: Int {
        inFlightTasks.count
    }

    public init(
        pluginView: PluginView,
        workspaceRoot: URL?,
        processRunner: PluginProcessRunner = PluginProcessRunner()
    ) {
        self.pluginView = pluginView
        self.workspaceRoot = workspaceRoot?.standardizedFileURL
        self.processRunner = processRunner
    }

    @discardableResult
    public func updateWorkspaceRoot(_ workspaceRoot: URL?) -> Bool {
        let normalized = workspaceRoot?.standardizedFileURL
        guard normalized != self.workspaceRoot else { return false }
        self.workspaceRoot = normalized
        pushContextChanged()
        return true
    }

    public func cancelInFlightWork() {
        let tasks = Array(inFlightTasks.values)
        inFlightTasks.removeAll()
        for task in tasks {
            task.cancel()
        }
        processRunner.killAll()
    }

    public func tearDown() {
        guard !isTornDown else { return }
        isTornDown = true
        cancelInFlightWork()
    }

    public func handleMessageBody(_ body: Any) {
        guard !isTornDown,
              let request = PluginWebViewBridgeRequest.parse(body: body) else {
            return
        }
        handleRequest(request)
    }

    public func handleRequest(_ request: PluginWebViewBridgeRequest) {
        guard !isTornDown else { return }
        let requestID = request.id
        let params = request.params

        switch request.method {
        case "getContext":
            resolveRequest(id: requestID, value: currentContextPayload().dictionaryRepresentation())

        case "openFile":
            guard let rawPath = params["path"] as? String,
                  !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                rejectRequest(id: requestID, message: "Missing file path.")
                return
            }
            let fileURL = resolvePathURL(rawPath)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else {
                rejectRequest(id: requestID, message: "File not found: \(fileURL.path)")
                return
            }
            let line = params["line"] as? Int
            let column = params["column"] as? Int
            onOpenFile?(fileURL, line, column)
            resolveRequest(id: requestID, value: NSNull())

        case "pasteToTerminal":
            guard let text = params["text"] as? String else {
                rejectRequest(id: requestID, message: "Missing text to paste.")
                return
            }
            let sendEnter = params["sendEnter"] as? Bool ?? false
            let pasted = onPasteToTerminal?(text, sendEnter) ?? false
            resolveRequest(id: requestID, value: pasted)

        case "exec":
            handleExecRequest(id: requestID, params: params)

        case "spawn":
            handleSpawnRequest(id: requestID, params: params)

        case "kill":
            guard let pid = params["pid"] as? String, !pid.isEmpty else {
                rejectRequest(id: requestID, message: "Missing process id.")
                return
            }
            processRunner.kill(processID: pid)
            resolveRequest(id: requestID, value: NSNull())

        default:
            rejectRequest(id: requestID, message: "Unknown bridge method: \(request.method)")
        }
    }

    public func currentThemePayload() -> PluginWebViewThemePayload {
        themeProvider?() ?? .defaultDark
    }

    public func currentContextPayload() -> PluginWebViewContextPayload {
        PluginWebViewContextPayload(
            workspaceRootPath: workspaceRoot?.path,
            pluginDirectoryPath: pluginView.pluginDirectory.path,
            pluginID: pluginView.pluginID,
            viewID: pluginView.id,
            theme: currentThemePayload()
        )
    }

    public func resolvePathURL(_ rawPath: String) -> URL {
        PluginPathResolver.resolvePathURL(
            rawPath,
            workspaceRoot: workspaceRoot,
            pluginDirectory: pluginView.pluginDirectory
        )
    }

    public func injectThemeVariables() {
        guard !isTornDown,
              let script = currentThemePayload().injectThemeVariablesScript() else {
            return
        }
        evaluateJavaScript?(script)
    }

    public func pushThemeChanged() {
        guard !isTornDown,
              let script = PluginWebViewBridgeJSON.themeChangeScript(theme: currentThemePayload()) else {
            return
        }
        evaluateJavaScript?(script)
    }

    public func pushContextChanged() {
        guard !isTornDown,
              let script = PluginWebViewBridgeJSON.contextChangeScript(context: currentContextPayload()) else {
            return
        }
        evaluateJavaScript?(script)
    }

    public nonisolated static func bridgeJavaScriptSource(
        postMessageExpression: String = defaultWebKitPostMessageExpression
    ) -> String {
        """
        (function() {
            if (window.phasm) { return; }
            let nextId = 1;
            const pending = new Map();
            const outputListeners = new Map();
            const exitListeners = new Map();
            const pendingOutputs = new Map();
            const pendingExits = new Map();
            const themeListeners = new Set();
            const contextListeners = new Set();

            function invoke(method, params) {
                return new Promise((resolve, reject) => {
                    const id = String(nextId++);
                    pending.set(id, { resolve, reject });
                    \(postMessageExpression)({
                        id,
                        method,
                        params: params || {}
                    });
                });
            }

            window.__phasmBridge = {
                _resolve(id, value) {
                    const entry = pending.get(id);
                    if (!entry) return;
                    pending.delete(id);
                    entry.resolve(value);
                },
                _reject(id, message) {
                    const entry = pending.get(id);
                    if (!entry) return;
                    pending.delete(id);
                    entry.reject(new Error(message || 'Bridge call failed'));
                },
                _emitProcessOutput(pid, event) {
                    const listeners = outputListeners.get(pid);
                    if (!listeners || listeners.size === 0) {
                        let queue = pendingOutputs.get(pid);
                        if (!queue) {
                            queue = [];
                            pendingOutputs.set(pid, queue);
                        }
                        queue.push(event);
                        return;
                    }
                    for (const cb of Array.from(listeners)) {
                        try { cb(event); } catch (_) {}
                    }
                },
                _emitProcessExit(pid, event) {
                    const listeners = exitListeners.get(pid);
                    if (!listeners || listeners.size === 0) {
                        pendingExits.set(pid, event);
                        return;
                    }
                    for (const cb of Array.from(listeners)) {
                        try { cb(event); } catch (_) {}
                    }
                    outputListeners.delete(pid);
                    exitListeners.delete(pid);
                    pendingOutputs.delete(pid);
                    pendingExits.delete(pid);
                },
                _emitThemeChange(theme) {
                    for (const cb of Array.from(themeListeners)) {
                        try { cb(theme); } catch (_) {}
                    }
                },
                _emitContextChange(ctx) {
                    for (const cb of Array.from(contextListeners)) {
                        try { cb(ctx); } catch (_) {}
                    }
                }
            };

            window.phasm = {
                getContext() {
                    return invoke('getContext', {});
                },
                openFile(path, line, column) {
                    const params = { path };
                    if (typeof line === 'number') params.line = line;
                    if (typeof column === 'number') params.column = column;
                    return invoke('openFile', params);
                },
                pasteToTerminal(text, sendEnter) {
                    return invoke('pasteToTerminal', {
                        text,
                        sendEnter: Boolean(sendEnter)
                    });
                },
                exec(command, args, options) {
                    return invoke('exec', {
                        command,
                        args: Array.isArray(args) ? args : [],
                        options: options || {}
                    });
                },
                spawn(command, args, options) {
                    return invoke('spawn', {
                        command,
                        args: Array.isArray(args) ? args : [],
                        options: options || {}
                    });
                },
                kill(pid) {
                    pendingOutputs.delete(pid);
                    pendingExits.delete(pid);
                    return invoke('kill', { pid });
                },
                onProcessOutput(pid, cb) {
                    let set = outputListeners.get(pid);
                    if (!set) {
                        set = new Set();
                        outputListeners.set(pid, set);
                    }
                    set.add(cb);
                    const buffered = pendingOutputs.get(pid);
                    if (buffered && buffered.length > 0) {
                        pendingOutputs.delete(pid);
                        queueMicrotask(() => {
                            for (const event of buffered) {
                                try { cb(event); } catch (_) {}
                            }
                        });
                    }
                    return () => {
                        const current = outputListeners.get(pid);
                        if (!current) return;
                        current.delete(cb);
                        if (current.size === 0) outputListeners.delete(pid);
                    };
                },
                onProcessExit(pid, cb) {
                    let set = exitListeners.get(pid);
                    if (!set) {
                        set = new Set();
                        exitListeners.set(pid, set);
                    }
                    set.add(cb);
                    if (pendingExits.has(pid)) {
                        const exitEvent = pendingExits.get(pid);
                        pendingExits.delete(pid);
                        queueMicrotask(() => {
                            outputListeners.delete(pid);
                            exitListeners.delete(pid);
                            pendingOutputs.delete(pid);
                            try { cb(exitEvent); } catch (_) {}
                        });
                    }
                    return () => {
                        const current = exitListeners.get(pid);
                        if (!current) return;
                        current.delete(cb);
                        if (current.size === 0) exitListeners.delete(pid);
                    };
                },
                onThemeChange(cb) {
                    themeListeners.add(cb);
                    return () => { themeListeners.delete(cb); };
                },
                onContextChange(cb) {
                    contextListeners.add(cb);
                    return () => { contextListeners.delete(cb); };
                }
            };
        })();
        """
    }

    private func handleExecRequest(id requestID: String, params: [String: Any]) {
        guard let command = params["command"] as? String,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            rejectRequest(id: requestID, message: "Missing command.")
            return
        }
        let args = params["args"] as? [String] ?? []
        let options = params["options"] as? [String: Any] ?? [:]
        let cwd = (options["cwd"] as? String).map { resolvePathURL($0) } ?? workspaceRoot ?? pluginView.pluginDirectory
        let env = options["env"] as? [String: String] ?? [:]
        let pluginDirectory = pluginView.pluginDirectory
        let runner = processRunner
        let taskID = UUID()

        inFlightTasks[taskID] = Task { [weak self] in
            defer { self?.inFlightTasks.removeValue(forKey: taskID) }
            do {
                let result = try await runner.exec(
                    command: command,
                    args: args,
                    cwd: cwd,
                    env: env,
                    pluginDirectory: pluginDirectory
                )
                guard !Task.isCancelled else { return }
                self?.resolveRequest(
                    id: requestID,
                    value: [
                        "exitCode": Int(result.exitCode),
                        "stdout": result.stdout,
                        "stderr": result.stderr,
                    ]
                )
            } catch {
                guard !Task.isCancelled else { return }
                self?.rejectRequest(id: requestID, message: error.localizedDescription)
            }
        }
    }

    private func handleSpawnRequest(id requestID: String, params: [String: Any]) {
        guard let command = params["command"] as? String,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            rejectRequest(id: requestID, message: "Missing command.")
            return
        }
        let args = params["args"] as? [String] ?? []
        let options = params["options"] as? [String: Any] ?? [:]
        let cwd = (options["cwd"] as? String).map { resolvePathURL($0) } ?? workspaceRoot ?? pluginView.pluginDirectory
        let env = options["env"] as? [String: String] ?? [:]
        let pluginDirectory = pluginView.pluginDirectory
        let runner = processRunner
        let pid = UUID().uuidString
        let taskID = UUID()

        inFlightTasks[taskID] = Task { [weak self] in
            defer { self?.inFlightTasks.removeValue(forKey: taskID) }
            do {
                try await runner.spawn(
                    processID: pid,
                    command: command,
                    args: args,
                    cwd: cwd,
                    env: env,
                    pluginDirectory: pluginDirectory,
                    onOutput: { [weak self] stream, text in
                        Task { @MainActor [weak self] in
                            self?.emitProcessOutput(pid: pid, stream: stream, data: text)
                        }
                    },
                    onExit: { [weak self] exitCode in
                        Task { @MainActor [weak self] in
                            self?.emitProcessExit(pid: pid, exitCode: exitCode)
                        }
                    }
                )
                guard !Task.isCancelled else {
                    runner.kill(processID: pid)
                    return
                }
                self?.resolveRequest(id: requestID, value: ["pid": pid])
            } catch {
                guard !Task.isCancelled else { return }
                self?.rejectRequest(id: requestID, message: error.localizedDescription)
            }
        }
    }

    private func resolveRequest(id: String, value: Any) {
        guard !isTornDown,
              let script = PluginWebViewBridgeJSON.resolveScript(id: id, value: value) else {
            return
        }
        evaluateJavaScript?(script)
    }

    private func rejectRequest(id: String, message: String) {
        guard !isTornDown,
              let script = PluginWebViewBridgeJSON.rejectScript(id: id, message: message) else {
            return
        }
        evaluateJavaScript?(script)
    }

    private func emitProcessOutput(pid: String, stream: PluginProcessStream, data: String) {
        guard !isTornDown,
              let script = PluginWebViewBridgeJSON.processOutputScript(pid: pid, stream: stream, data: data) else {
            return
        }
        evaluateJavaScript?(script)
    }

    private func emitProcessExit(pid: String, exitCode: Int32) {
        guard !isTornDown,
              let script = PluginWebViewBridgeJSON.processExitScript(pid: pid, exitCode: exitCode) else {
            return
        }
        evaluateJavaScript?(script)
    }
}

import AppKit
import PhasmCore
import WebKit

@MainActor
final class PluginWebViewTabView: NSView, WKNavigationDelegate, WKUIDelegate, PhasmThemeRefreshable {
    let tabID: UUID
    let pluginView: PluginView

    var onOpenFile: ((URL, Int?, Int?) -> Void)?
    var onPasteToTerminal: ((String, Bool) -> Bool)?

    private static let bridgeHandlerName = "phasm"
    private static let schemeName = "phasm-plugin"

    private let processRunner = PluginProcessRunner()
    private let userContentController = WKUserContentController()
    private let webView: WKWebView
    private let allowedDevOrigin: AllowedOrigin?

    private var workspaceRoot: URL?
    private var isTornDown = false
    private var hasLoadedInitialURL = false
    private var hasFinishedInitialNavigation = false
    private var inFlightTasks: [UUID: Task<Void, Never>] = [:]

    private struct AllowedOrigin: Equatable {
        let scheme: String
        let host: String
        let port: Int?

        init?(urlString: String?) {
            guard let urlString,
                  let url = URL(string: urlString),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = Self.normalizedHost(from: url),
                  host == "localhost" || host == "127.0.0.1" || host == "::1" else {
                return nil
            }
            self.scheme = scheme
            self.host = host
            self.port = url.port
        }

        func matches(_ url: URL) -> Bool {
            guard let urlScheme = url.scheme?.lowercased(),
                  let urlHost = Self.normalizedHost(from: url) else {
                return false
            }
            return urlScheme == scheme && urlHost == host && url.port == port
        }

        private static func normalizedHost(from url: URL) -> String? {
            guard let raw = url.host?.lowercased(), !raw.isEmpty else {
                return nil
            }
            return raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        }
    }

    init(tabID: UUID, pluginView: PluginView, workspaceRoot: URL?) {
        self.tabID = tabID
        self.pluginView = pluginView
        self.workspaceRoot = workspaceRoot?.standardizedFileURL
        self.allowedDevOrigin = AllowedOrigin(urlString: pluginView.devURL)

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = userContentController
        configuration.setURLSchemeHandler(
            PluginAssetSchemeHandler(pluginDirectory: pluginView.pluginDirectory),
            forURLScheme: Self.schemeName
        )

        let bridgeScript = WKUserScript(
            source: Self.bridgeJavaScriptSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        userContentController.addUserScript(bridgeScript)

        self.webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)

        let proxy = WeakScriptMessageHandler(target: self)
        userContentController.add(proxy, name: Self.bridgeHandlerName)

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isInspectable = true
        webView.setValue(false, forKey: "drawsBackground")
        webView.translatesAutoresizingMaskIntoConstraints = false

        wantsLayer = true
        addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        applyBackgroundColor()
        loadInitialContent()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(workspaceRoot: URL?) {
        let normalized = workspaceRoot?.standardizedFileURL
        guard normalized != self.workspaceRoot else { return }
        self.workspaceRoot = normalized
        pushContextChanged()
    }

    func reload() {
        guard !isTornDown else { return }
        cancelInFlightWork()
        if webView.url != nil {
            webView.reload()
        } else {
            loadInitialContent()
        }
    }

    func tearDown() {
        guard !isTornDown else { return }
        isTornDown = true
        cancelInFlightWork()
        userContentController.removeScriptMessageHandler(forName: Self.bridgeHandlerName)
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.stopLoading()
    }

    private func cancelInFlightWork() {
        let tasks = Array(inFlightTasks.values)
        inFlightTasks.removeAll()
        for task in tasks {
            task.cancel()
        }
        processRunner.killAll()
    }

    func refreshTheme() {
        applyBackgroundColor()
        guard !isTornDown else { return }
        injectThemeVariables()
        pushThemeChanged()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let window,
              let responder = window.firstResponder as? NSView,
              responder.isDescendant(of: self) else {
            return super.performKeyEquivalent(with: event)
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "r" {
            reload()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func loadInitialContent() {
        guard !hasLoadedInitialURL else { return }
        hasLoadedInitialURL = true

        if let devURLString = pluginView.devURL,
           allowedDevOrigin != nil,
           let url = URL(string: devURLString) {
            webView.load(URLRequest(url: url))
            return
        }

        let host = Self.sanitizedHost(from: pluginView.pluginID)
        var entryPath = pluginView.entry.trimmingCharacters(in: .whitespacesAndNewlines)
        while entryPath.hasPrefix("./") {
            entryPath = String(entryPath.dropFirst(2))
        }
        while entryPath.hasPrefix("/") {
            entryPath.removeFirst()
        }

        var components = URLComponents()
        components.scheme = Self.schemeName
        components.host = host
        components.path = "/" + entryPath

        if let url = components.url {
            webView.load(URLRequest(url: url))
        }
    }

    private static func sanitizedHost(from pluginID: String) -> String {
        let lowercased = pluginID.lowercased()
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        let filtered = lowercased.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(filtered).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return collapsed.isEmpty ? "plugin" : collapsed
    }

    private func applyBackgroundColor() {
        layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: self)
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }

        if url.scheme?.lowercased() == Self.schemeName || url.absoluteString == "about:blank" {
            decisionHandler(.allow)
            return
        }

        if let allowedDevOrigin, allowedDevOrigin.matches(url) {
            decisionHandler(.allow)
            return
        }

        if navigationAction.navigationType == .linkActivated,
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" || scheme == "mailto" {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard !isTornDown, hasFinishedInitialNavigation else { return }
        cancelInFlightWork()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !isTornDown else { return }
        hasFinishedInitialNavigation = true
        injectThemeVariables()
        pushThemeChanged()
        pushContextChanged()
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" || scheme == "mailto" {
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    // MARK: - Bridge Message Handling

    fileprivate func handleScriptMessage(_ message: WKScriptMessage) {
        guard !isTornDown,
              let body = message.body as? [String: Any],
              let requestID = body["id"] as? String,
              let method = body["method"] as? String else {
            return
        }
        let params = body["params"] as? [String: Any] ?? [:]

        switch method {
        case "getContext":
            resolveBridgeRequest(id: requestID, value: currentContextPayload())

        case "openFile":
            guard let rawPath = params["path"] as? String,
                  !rawPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                rejectBridgeRequest(id: requestID, message: "Missing file path.")
                return
            }
            let fileURL = resolvePathURL(rawPath)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue else {
                rejectBridgeRequest(id: requestID, message: "File not found: \(fileURL.path)")
                return
            }
            let line = params["line"] as? Int
            let column = params["column"] as? Int
            onOpenFile?(fileURL, line, column)
            resolveBridgeRequest(id: requestID, value: NSNull())

        case "pasteToTerminal":
            guard let text = params["text"] as? String else {
                rejectBridgeRequest(id: requestID, message: "Missing text to paste.")
                return
            }
            let sendEnter = params["sendEnter"] as? Bool ?? false
            let pasted = onPasteToTerminal?(text, sendEnter) ?? false
            resolveBridgeRequest(id: requestID, value: pasted)

        case "exec":
            handleExecRequest(id: requestID, params: params)

        case "spawn":
            handleSpawnRequest(id: requestID, params: params)

        case "kill":
            guard let pid = params["pid"] as? String, !pid.isEmpty else {
                rejectBridgeRequest(id: requestID, message: "Missing process id.")
                return
            }
            processRunner.kill(processID: pid)
            resolveBridgeRequest(id: requestID, value: NSNull())

        default:
            rejectBridgeRequest(id: requestID, message: "Unknown bridge method: \(method)")
        }
    }

    private func handleExecRequest(id requestID: String, params: [String: Any]) {
        guard let command = params["command"] as? String,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            rejectBridgeRequest(id: requestID, message: "Missing command.")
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
                self?.resolveBridgeRequest(
                    id: requestID,
                    value: [
                        "exitCode": Int(result.exitCode),
                        "stdout": result.stdout,
                        "stderr": result.stderr,
                    ]
                )
            } catch {
                guard !Task.isCancelled else { return }
                self?.rejectBridgeRequest(id: requestID, message: error.localizedDescription)
            }
        }
    }

    private func handleSpawnRequest(id requestID: String, params: [String: Any]) {
        guard let command = params["command"] as? String,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            rejectBridgeRequest(id: requestID, message: "Missing command.")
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
                self?.resolveBridgeRequest(id: requestID, value: ["pid": pid])
            } catch {
                guard !Task.isCancelled else { return }
                self?.rejectBridgeRequest(id: requestID, message: error.localizedDescription)
            }
        }
    }

    private func resolvePathURL(_ rawPath: String) -> URL {
        let expanded = (rawPath as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded).standardizedFileURL
        }
        let base = workspaceRoot ?? pluginView.pluginDirectory
        return base.appendingPathComponent(expanded).standardizedFileURL
    }

    // MARK: - Theme & Context Payloads

    private func currentThemePayload() -> [String: Any] {
        let isDark: Bool
        if let palette = PhasmColors.activePalette {
            isDark = palette.appearance == .dark
        } else {
            isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) != .aqua
        }

        let colors: [String: String] = [
            "bg": cssColor(PhasmColors.mainBackground),
            "surface": cssColor(PhasmColors.elevatedSurface),
            "surfaceElevated": cssColor(PhasmColors.pillFill),
            "text": cssColor(PhasmColors.textPrimary),
            "textSecondary": cssColor(PhasmColors.textSecondary),
            "border": cssColor(PhasmColors.panelBorder),
            "accent": cssColor(PhasmColors.accentBlue),
            "danger": cssColor(PhasmColors.gitDeleted),
            "warning": cssColor(PhasmColors.bellAmber),
            "success": cssColor(PhasmColors.runningGreen),
        ]

        return [
            "appearance": isDark ? "dark" : "light",
            "colors": colors,
        ]
    }

    private func currentContextPayload() -> [String: Any] {
        [
            "workspaceRoot": workspaceRoot?.path ?? NSNull(),
            "pluginDir": pluginView.pluginDirectory.path,
            "pluginId": pluginView.pluginID,
            "viewId": pluginView.id,
            "theme": currentThemePayload(),
        ]
    }

    private func cssColor(_ color: NSColor) -> String {
        let resolved = color.resolvedColor(in: self)
        guard let srgb = resolved.usingColorSpace(.sRGB) else {
            return "#000000"
        }
        let r = Int(round(max(0, min(1, srgb.redComponent)) * 255))
        let g = Int(round(max(0, min(1, srgb.greenComponent)) * 255))
        let b = Int(round(max(0, min(1, srgb.blueComponent)) * 255))
        let a = max(0, min(1, srgb.alphaComponent))
        if a >= 0.999 {
            return String(format: "#%02x%02x%02x", r, g, b)
        }
        return String(format: "rgba(%d, %d, %d, %.3f)", r, g, b, a)
    }

    private func injectThemeVariables() {
        let theme = currentThemePayload()
        let appearance = (theme["appearance"] as? String) ?? "dark"
        let colors = (theme["colors"] as? [String: String]) ?? [:]

        let css = """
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

        guard let jsonCSS = encodeJSON(css) else { return }
        let script = """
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
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    // MARK: - JS Dispatch Helpers

    private func resolveBridgeRequest(id: String, value: Any) {
        guard !isTornDown,
              let idJSON = encodeJSON(id),
              let valJSON = encodeJSON(value) else {
            return
        }
        webView.evaluateJavaScript(
            "window.__phasmBridge && window.__phasmBridge._resolve(\(idJSON), \(valJSON));",
            completionHandler: nil
        )
    }

    private func rejectBridgeRequest(id: String, message: String) {
        guard !isTornDown,
              let idJSON = encodeJSON(id),
              let msgJSON = encodeJSON(message) else {
            return
        }
        webView.evaluateJavaScript(
            "window.__phasmBridge && window.__phasmBridge._reject(\(idJSON), \(msgJSON));",
            completionHandler: nil
        )
    }

    private func emitProcessOutput(pid: String, stream: PluginProcessStream, data: String) {
        guard !isTornDown, !pid.isEmpty,
              let pidJSON = encodeJSON(pid),
              let payloadJSON = encodeJSON(["stream": stream.rawValue, "data": data]) else {
            return
        }
        webView.evaluateJavaScript(
            "window.__phasmBridge && window.__phasmBridge._emitProcessOutput(\(pidJSON), \(payloadJSON));",
            completionHandler: nil
        )
    }

    private func emitProcessExit(pid: String, exitCode: Int32) {
        guard !isTornDown, !pid.isEmpty,
              let pidJSON = encodeJSON(pid),
              let payloadJSON = encodeJSON(["exitCode": Int(exitCode)]) else {
            return
        }
        webView.evaluateJavaScript(
            "window.__phasmBridge && window.__phasmBridge._emitProcessExit(\(pidJSON), \(payloadJSON));",
            completionHandler: nil
        )
    }

    private func pushThemeChanged() {
        guard !isTornDown,
              let payloadJSON = encodeJSON(currentThemePayload()) else {
            return
        }
        webView.evaluateJavaScript(
            "window.__phasmBridge && window.__phasmBridge._emitThemeChange(\(payloadJSON));",
            completionHandler: nil
        )
    }

    private func pushContextChanged() {
        guard !isTornDown,
              let payloadJSON = encodeJSON(currentContextPayload()) else {
            return
        }
        webView.evaluateJavaScript(
            "window.__phasmBridge && window.__phasmBridge._emitContextChange(\(payloadJSON));",
            completionHandler: nil
        )
    }

    private func encodeJSON(_ value: Any) -> String? {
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

    private static let bridgeJavaScriptSource: String = """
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
                window.webkit.messageHandlers.phasm.postMessage({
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

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: PluginWebViewTabView?

    init(target: PluginWebViewTabView) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            target?.handleScriptMessage(message)
        }
    }
}

private final class UncheckedSchemeTaskBox: @unchecked Sendable {
    let task: any WKURLSchemeTask

    init(_ task: any WKURLSchemeTask) {
        self.task = task
    }
}

private final class SchemeTaskTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var activeTaskIDs: Set<ObjectIdentifier> = []

    func register(_ taskID: ObjectIdentifier) {
        lock.lock()
        activeTaskIDs.insert(taskID)
        lock.unlock()
    }

    func cancel(_ taskID: ObjectIdentifier) {
        lock.lock()
        activeTaskIDs.remove(taskID)
        lock.unlock()
    }

    func isActive(_ taskID: ObjectIdentifier) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeTaskIDs.contains(taskID)
    }

    func finishIfActive(_ taskID: ObjectIdentifier) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeTaskIDs.remove(taskID) != nil
    }
}

private final class PluginAssetSchemeHandler: NSObject, WKURLSchemeHandler {
    private let pluginDirectory: URL
    private let ioQueue = DispatchQueue(label: "com.phasm.plugin-asset-loader", qos: .userInitiated)
    private let tracker = SchemeTaskTracker()

    init(pluginDirectory: URL) {
        self.pluginDirectory = pluginDirectory.standardizedFileURL
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }

        let taskID = ObjectIdentifier(urlSchemeTask as AnyObject)
        let tracker = self.tracker
        tracker.register(taskID)

        let taskBox = UncheckedSchemeTaskBox(urlSchemeTask)
        let pluginDirectory = self.pluginDirectory
        let requestPath = url.path

        ioQueue.async {
            guard tracker.isActive(taskID) else { return }

            let resolved: (asset: PluginViewAssetResolver.ResolvedAsset, data: Data)?
            if let asset = PluginViewAssetResolver.resolve(requestPath: requestPath, in: pluginDirectory),
               let data = try? Data(contentsOf: asset.url) {
                resolved = (asset, data)
            } else {
                resolved = nil
            }

            DispatchQueue.main.async {
                guard tracker.finishIfActive(taskID) else { return }
                let task = taskBox.task

                if let resolved {
                    guard let response = HTTPURLResponse(
                        url: url,
                        statusCode: 200,
                        httpVersion: "HTTP/1.1",
                        headerFields: [
                            "Content-Type": resolved.asset.mimeType,
                            "Content-Length": String(resolved.data.count),
                            "Cache-Control": "no-cache",
                        ]
                    ) else {
                        task.didFailWithError(URLError(.cannotLoadFromNetwork))
                        return
                    }
                    task.didReceive(response)
                    task.didReceive(resolved.data)
                    task.didFinish()
                } else {
                    guard let notFound = HTTPURLResponse(
                        url: url,
                        statusCode: 404,
                        httpVersion: "HTTP/1.1",
                        headerFields: ["Content-Type": "text/plain; charset=utf-8"]
                    ) else {
                        task.didFailWithError(URLError(.cannotLoadFromNetwork))
                        return
                    }
                    task.didReceive(notFound)
                    task.didReceive(Data("Not Found".utf8))
                    task.didFinish()
                }
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        tracker.cancel(ObjectIdentifier(urlSchemeTask as AnyObject))
    }
}

import AppKit
import PhasmCore
import WebKit

@MainActor
final class PluginWebViewTabView: NSView, WKNavigationDelegate, WKUIDelegate, PhasmThemeRefreshable {
    let tabID: UUID
    let pluginView: PluginView

    var onOpenFile: ((URL, Int?, Int?) -> Void)? {
        get { bridge.onOpenFile }
        set { bridge.onOpenFile = newValue }
    }

    var onPasteToTerminal: ((String, Bool) -> Bool)? {
        get { bridge.onPasteToTerminal }
        set { bridge.onPasteToTerminal = newValue }
    }

    private static let bridgeHandlerName = "phasm"

    private let bridge: PluginWebViewBridge
    private let userContentController = WKUserContentController()
    private let webView: WKWebView
    private let allowedDevOrigin: PluginAllowedOrigin?

    private var hasLoadedInitialURL = false
    private var hasFinishedInitialNavigation = false

    init(tabID: UUID, pluginView: PluginView, workspaceRoot: URL?) {
        self.tabID = tabID
        self.pluginView = pluginView
        self.bridge = PluginWebViewBridge(pluginView: pluginView, workspaceRoot: workspaceRoot)
        self.allowedDevOrigin = PluginAllowedOrigin(urlString: pluginView.devURL)

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = userContentController
        configuration.setURLSchemeHandler(
            PluginAssetSchemeHandler(pluginDirectory: pluginView.pluginDirectory),
            forURLScheme: PluginWebViewURLBuilder.schemeName
        )

        let bridgeScript = WKUserScript(
            source: PluginWebViewBridge.bridgeJavaScriptSource(),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        userContentController.addUserScript(bridgeScript)

        self.webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)

        let proxy = WeakScriptMessageHandler(target: self)
        userContentController.add(proxy, name: Self.bridgeHandlerName)

        bridge.evaluateJavaScript = { [weak self] script in
            self?.webView.evaluateJavaScript(script, completionHandler: nil)
        }
        bridge.themeProvider = { [weak self] in
            self?.currentThemePayload() ?? .defaultDark
        }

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
        bridge.updateWorkspaceRoot(workspaceRoot)
    }

    func reload() {
        guard !bridge.isTornDown else { return }
        bridge.cancelInFlightWork()
        if webView.url != nil {
            webView.reload()
        } else {
            loadInitialContent()
        }
    }

    func tearDown() {
        guard !bridge.isTornDown else { return }
        bridge.tearDown()
        userContentController.removeScriptMessageHandler(forName: Self.bridgeHandlerName)
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.stopLoading()
    }

    func refreshTheme() {
        applyBackgroundColor()
        guard !bridge.isTornDown else { return }
        bridge.injectThemeVariables()
        bridge.pushThemeChanged()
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

        if let url = PluginWebViewURLBuilder.entryURL(for: pluginView) {
            webView.load(URLRequest(url: url))
        }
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

        if url.scheme?.lowercased() == PluginWebViewURLBuilder.schemeName || url.absoluteString == "about:blank" {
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
        guard !bridge.isTornDown, hasFinishedInitialNavigation else { return }
        bridge.cancelInFlightWork()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !bridge.isTornDown else { return }
        hasFinishedInitialNavigation = true
        bridge.injectThemeVariables()
        bridge.pushThemeChanged()
        bridge.pushContextChanged()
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
        bridge.handleMessageBody(message.body)
    }

    private func currentThemePayload() -> PluginWebViewThemePayload {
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

        return PluginWebViewThemePayload(
            appearance: isDark ? "dark" : "light",
            colors: colors
        )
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

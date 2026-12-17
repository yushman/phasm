import AppKit
import PhasmCore
import WebKit

@MainActor
final class EditorMarkdownPreviewView: NSView, WKNavigationDelegate {
    @MainActor
    private final class MermaidCopyMessageHandler: NSObject, WKScriptMessageHandler {
        weak var owner: EditorMarkdownPreviewView?

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            owner?.handleMermaidCopyMessage(message.body)
        }
    }

    private static let mermaidWorld = WKContentWorld.world(name: "phasm.mermaid")
    private static let copyMessageName = "phasmMermaidCopy"

    private static let resourceBundle: Bundle = {
        if let bundledURL = Bundle.main.resourceURL?.appendingPathComponent("Phasm_PhasmApp.bundle"),
           let bundle = Bundle(url: bundledURL)
        {
            return bundle
        }
        return Bundle.module
    }()

    private static var cachedMermaidScript: String?

    private let webView: WKWebView
    private let pipeline = MarkdownPreviewPipeline()
    private var mermaidGeneration: UInt64 = 0
    nonisolated(unsafe) private var mermaidTask: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false

        let copyHandler = MermaidCopyMessageHandler()
        config.userContentController.add(copyHandler, contentWorld: Self.mermaidWorld, name: Self.copyMessageName)

        self.webView = WKWebView(frame: .zero, configuration: config)
        super.init(frame: frameRect)
        copyHandler.owner = self

        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")

        addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: topAnchor),
            webView.leadingAnchor.constraint(equalTo: leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        mermaidTask?.cancel()
    }

    func render(markdown: String, baseURL: URL?, isDark: Bool, palette: PhasmColorPalette?) {
        render(kind: .markdown, content: markdown, baseURL: baseURL, isDark: isDark, palette: palette)
    }

    func renderMermaid(source: String, baseURL: URL?, isDark: Bool, palette: PhasmColorPalette?) {
        render(kind: .mermaid, content: source, baseURL: baseURL, isDark: isDark, palette: palette)
    }

    private func render(
        kind: MarkdownPreviewPipeline.ContentKind,
        content: String,
        baseURL: URL?,
        isDark: Bool,
        palette: PhasmColorPalette?
    ) {
        let scheduled = pipeline.scheduleRender(
            kind: kind,
            content: content,
            baseURL: baseURL,
            isDark: isDark,
            palette: palette
        ) { [weak self] output in
            self?.webView.loadHTMLString(output.html, baseURL: output.baseURL)
        }
        if scheduled {
            mermaidTask?.cancel()
            mermaidTask = nil
        }
    }

    func refreshTheme() {
        layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: self)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard pipeline.currentHTMLHasMermaid else { return }
        renderMermaidDiagrams()
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        let policy = MarkdownPreviewPipeline.linkNavigationPolicy(
            isLinkActivated: navigationAction.navigationType == .linkActivated,
            url: navigationAction.request.url
        )
        switch policy {
        case .openExternal(let url):
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
        case .allowInPage:
            decisionHandler(.allow)
        case .ignore:
            decisionHandler(.cancel)
        }
    }

    private func handleMermaidCopyMessage(_ body: Any) {
        guard let text = MarkdownPreviewPipeline.extractCopyMessageText(from: body) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func renderMermaidDiagrams() {
        mermaidTask?.cancel()
        mermaidGeneration &+= 1
        let generation = mermaidGeneration
        let isDark = pipeline.currentIsDark
        let palette = pipeline.currentPalette
        let cachedScript = Self.cachedMermaidScript
        let bundle = Self.resourceBundle

        mermaidTask = Task { [weak self] in
            let mermaidScript: String?
            if let cachedScript {
                mermaidScript = cachedScript
            } else {
                mermaidScript = await Task.detached(priority: .userInitiated) {
                    guard let url = bundle.url(
                        forResource: "mermaid.min",
                        withExtension: "js",
                        subdirectory: "Resources/Mermaid"
                    ) else {
                        return nil
                    }
                    return try? String(contentsOf: url, encoding: .utf8)
                }.value
            }

            guard let self, !Task.isCancelled, self.mermaidGeneration == generation else { return }
            self.mermaidTask = nil

            guard let mermaidScript else { return }
            if Self.cachedMermaidScript == nil {
                Self.cachedMermaidScript = mermaidScript
            }

            do {
                _ = try await self.webView.evaluateJavaScript(
                    mermaidScript + "\n;undefined;",
                    in: nil,
                    contentWorld: Self.mermaidWorld
                )
                guard !Task.isCancelled, self.mermaidGeneration == generation else { return }
                let themeConfig = MarkdownPreviewPipeline.mermaidThemeConfig(isDark: isDark, palette: palette)
                _ = try await self.webView.callAsyncJavaScript(
                    MarkdownPreviewPipeline.mermaidControllerScript,
                    arguments: ["themeConfig": themeConfig],
                    in: nil,
                    contentWorld: Self.mermaidWorld
                )
            } catch {
                // Mermaid rendering failure leaves the raw escaped source block visible.
            }
        }
    }
}

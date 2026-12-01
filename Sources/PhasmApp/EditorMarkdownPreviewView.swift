import AppKit
import PhasmCore
import WebKit

@MainActor
final class EditorMarkdownPreviewView: NSView, WKNavigationDelegate {
    private struct RenderRequest: Equatable {
        let markdown: String
        let baseURL: URL?
        let isDark: Bool
        let palette: PhasmColorPalette?
    }

    private let webView: WKWebView
    private var lastRenderRequest: RenderRequest?
    private var lastRenderedHTML: String?
    private var lastBaseURL: URL?
    private var renderGeneration: UInt64 = 0
    private var renderTask: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        self.webView = WKWebView(frame: .zero, configuration: config)
        super.init(frame: frameRect)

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

    func render(markdown: String, baseURL: URL?, isDark: Bool, palette: PhasmColorPalette?) {
        let resolvedBase = baseURL?.deletingLastPathComponent()
        let request = RenderRequest(
            markdown: markdown,
            baseURL: resolvedBase,
            isDark: isDark,
            palette: palette
        )
        if request == lastRenderRequest {
            return
        }
        lastRenderRequest = request

        renderTask?.cancel()
        renderGeneration &+= 1
        let generation = renderGeneration

        renderTask = Task.detached(priority: .userInitiated) { [weak self] in
            let html = MarkdownRenderer.renderDocumentHTML(from: markdown, isDark: isDark, palette: palette)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.renderGeneration == generation else { return }
                self.renderTask = nil
                if html == self.lastRenderedHTML && resolvedBase == self.lastBaseURL {
                    return
                }
                self.lastRenderedHTML = html
                self.lastBaseURL = resolvedBase
                self.webView.loadHTMLString(html, baseURL: resolvedBase)
            }
        }
    }

    func refreshTheme() {
        layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: self)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
            if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" || scheme == "mailto" {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            if url.fragment != nil, url.isFileURL {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }
}

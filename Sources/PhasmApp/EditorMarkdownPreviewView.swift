import AppKit
import PhasmCore
import WebKit

@MainActor
final class EditorMarkdownPreviewView: NSView, WKNavigationDelegate {
    private let webView: WKWebView
    private var lastRenderedHTML: String?
    private var lastBaseURL: URL?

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
        let html = MarkdownRenderer.renderDocumentHTML(from: markdown, isDark: isDark, palette: palette)
        let resolvedBase = baseURL?.deletingLastPathComponent()
        if html == lastRenderedHTML && resolvedBase == lastBaseURL {
            return
        }
        lastRenderedHTML = html
        lastBaseURL = resolvedBase
        webView.loadHTMLString(html, baseURL: resolvedBase)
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

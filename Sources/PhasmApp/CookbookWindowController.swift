import AppKit
import PhasmCore
import WebKit

enum CookbookResourceLocator {
    static func resolveDirectoryURL() -> URL? {
        let fm = FileManager.default

        if let bundledURL = Bundle.main.resourceURL?.appendingPathComponent("Cookbook", isDirectory: true),
           containsMarkdownFiles(at: bundledURL, fileManager: fm)
        {
            return bundledURL
        }

        var searchBases: [URL] = []
        if let executableDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            searchBases.append(executableDir)
        }
        searchBases.append(Bundle.main.bundleURL)
        searchBases.append(URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true))

        var visited: Set<String> = []
        for base in searchBases {
            var current = base.standardizedFileURL
            for _ in 0..<7 {
                let candidate = current.appendingPathComponent("docs/cookbook", isDirectory: true)
                let key = candidate.path
                if visited.insert(key).inserted, containsMarkdownFiles(at: candidate, fileManager: fm) {
                    return candidate
                }
                let parent = current.deletingLastPathComponent()
                if parent.path == current.path {
                    break
                }
                current = parent
            }
        }

        return nil
    }

    static func loadBundledIndex() -> CookbookIndex {
        guard let dirURL = resolveDirectoryURL() else {
            return .empty
        }
        return CookbookIndex.load(from: dirURL)
    }

    private static func containsMarkdownFiles(at url: URL, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        guard let items = try? fileManager.contentsOfDirectory(atPath: url.path) else {
            return false
        }
        return items.contains { $0.lowercased().hasSuffix(".md") }
    }
}

@MainActor
final class CookbookWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, WKNavigationDelegate, PhasmThemeRefreshable {
    var onDismiss: (() -> Void)?

    private struct RenderSignature: Equatable {
        let pageID: String
        let isDark: Bool
        let palette: PhasmColorPalette?
    }

    private let cookbookWindow: CookbookWindow
    private let rootView = CookbookRootView()
    private let sidebarContainer = CookbookSidebarView()
    private let sidebarTitleLabel = NSTextField(labelWithString: "Phasm Cookbook")
    private let sidebarScrollView = NSScrollView()
    private let sidebarTableView = NSTableView()
    private let verticalDivider = PhasmHairlineView(orientation: .vertical)

    private let contentContainer = NSView()
    private let headerBar = NSView()
    private let pageTitleLabel = NSTextField(labelWithString: "Phasm Cookbook")
    private let headerDivider = PhasmHairlineView(orientation: .horizontal)
    private let webView: WKWebView

    private let index: CookbookIndex
    private var currentPageID: String?
    private var pendingAnchor: String?
    private var lastRenderSignature: RenderSignature?
    private var isUpdatingSelectionProgrammatically = false
    private var renderGeneration: UInt64 = 0
    private var renderTask: Task<Void, Never>?

    init(index: CookbookIndex) {
        self.index = index

        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        self.webView = WKWebView(frame: .zero, configuration: config)

        let window = CookbookWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1020, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Phasm Cookbook"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 720, height: 480)
        window.appearance = NSApp.appearance
        self.cookbookWindow = window

        super.init(window: window)
        window.delegate = self
        window.onEscape = { [weak self] in
            self?.close()
        }

        setupUI()
        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present(relativeTo parentWindow: NSWindow?, pageID: String? = nil, anchor: String? = nil) {
        refreshTheme()
        let targetPageID = pageID ?? currentPageID ?? index.pages.first?.id
        open(pageID: targetPageID, anchor: anchor)

        if !cookbookWindow.isVisible {
            PhasmFloatingPanelPositioner.position(cookbookWindow, relativeTo: parentWindow)
        }
        cookbookWindow.makeKeyAndOrderFront(nil)
    }

    func open(pageID: String?, anchor: String?) {
        guard !index.pages.isEmpty else {
            renderEmptyState()
            return
        }

        let targetPage = pageID.flatMap { index.page(withID: $0) } ?? index.pages[0]
        selectSidebarRow(for: targetPage.id)
        pageTitleLabel.stringValue = targetPage.title
        cookbookWindow.title = "\(targetPage.title) — Phasm Cookbook"

        let signature = currentRenderSignature(for: targetPage.id)
        if currentPageID == targetPage.id && lastRenderSignature == signature && renderTask == nil {
            if let anchor, !anchor.isEmpty {
                scrollToAnchor(anchor, smooth: true)
            } else {
                scrollToTop(smooth: true)
            }
            return
        }

        currentPageID = targetPage.id
        pendingAnchor = anchor
        renderPage(targetPage, signature: signature)
    }

    func refreshTheme() {
        cookbookWindow.appearance = NSApp.appearance
        let resolvedBg = PhasmColors.mainBackground.resolvedColor(for: cookbookWindow.effectiveAppearance)
        cookbookWindow.backgroundColor = resolvedBg
        sidebarTitleLabel.textColor = PhasmColors.textSecondary
        pageTitleLabel.textColor = PhasmColors.textPrimary
        verticalDivider.setColor(PhasmColors.hairline)
        headerDivider.setColor(PhasmColors.hairline)
        refreshPhasmThemeHierarchy(in: cookbookWindow.contentView)

        let selected = sidebarTableView.selectedRowIndexes
        sidebarTableView.reloadData()
        if !selected.isEmpty {
            isUpdatingSelectionProgrammatically = true
            sidebarTableView.selectRowIndexes(selected, byExtendingSelection: false)
            isUpdatingSelectionProgrammatically = false
        }

        if let currentPageID, let page = index.page(withID: currentPageID) {
            let signature = currentRenderSignature(for: page.id)
            if signature != lastRenderSignature {
                renderPage(page, signature: signature)
            }
        } else if index.pages.isEmpty {
            renderEmptyState()
        }
    }

    func windowWillClose(_ notification: Notification) {
        renderTask?.cancel()
        renderTask = nil
        onDismiss?()
    }

    // MARK: - NSTableViewDataSource & NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        index.pages.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PhasmRoundedSelectionRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard index.pages.indices.contains(row) else { return nil }
        let page = index.pages[row]
        let id = NSUserInterfaceItemIdentifier("CookbookSidebarCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? CookbookSidebarCellView)
            ?? CookbookSidebarCellView(identifier: id)
        cell.configure(title: page.sidebarTitle, isOverview: row == 0)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdatingSelectionProgrammatically else { return }
        let row = sidebarTableView.selectedRow
        guard index.pages.indices.contains(row) else { return }
        let page = index.pages[row]
        if page.id != currentPageID {
            open(pageID: page.id, anchor: nil)
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let anchor = pendingAnchor {
            pendingAnchor = nil
            if !anchor.isEmpty {
                scrollToAnchor(anchor, smooth: false)
            }
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        guard navigationAction.navigationType == .linkActivated,
              let url = navigationAction.request.url
        else {
            decisionHandler(.allow)
            return
        }

        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" || scheme == "mailto" {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }

        if let currentPageID {
            let href: String
            if url.isFileURL {
                let fileName = url.lastPathComponent
                let matchesCurrentBase = index.directoryURL.map {
                    url.deletingFragment().standardizedFileURL == $0.standardizedFileURL
                } ?? false
                if matchesCurrentBase || fileName.isEmpty || !fileName.lowercased().hasSuffix(".md") {
                    href = url.fragment.map { "#\($0)" } ?? ""
                } else {
                    href = url.fragment.map { "\(fileName)#\($0)" } ?? fileName
                }
            } else {
                href = url.absoluteString
            }

            if !href.isEmpty, let target = index.resolveLink(href, fromPageID: currentPageID) {
                open(pageID: target.pageID, anchor: target.anchor)
                decisionHandler(.cancel)
                return
            }
        }

        decisionHandler(.cancel)
    }

    // MARK: - Private

    private func setupUI() {
        rootView.translatesAutoresizingMaskIntoConstraints = false
        cookbookWindow.contentView = rootView

        sidebarContainer.translatesAutoresizingMaskIntoConstraints = false
        verticalDivider.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.translatesAutoresizingMaskIntoConstraints = false

        sidebarTitleLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        sidebarTitleLabel.textColor = PhasmColors.textSecondary
        sidebarTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("CookbookPageColumn"))
        column.resizingMask = .autoresizingMask
        sidebarTableView.addTableColumn(column)
        sidebarTableView.headerView = nil
        sidebarTableView.rowHeight = 30
        sidebarTableView.intercellSpacing = NSSize(width: 0, height: 2)
        sidebarTableView.backgroundColor = .clear
        sidebarTableView.style = .plain
        sidebarTableView.selectionHighlightStyle = .regular
        sidebarTableView.dataSource = self
        sidebarTableView.delegate = self

        sidebarScrollView.documentView = sidebarTableView
        sidebarScrollView.hasVerticalScroller = true
        sidebarScrollView.drawsBackground = false
        sidebarScrollView.borderType = .noBorder
        sidebarScrollView.translatesAutoresizingMaskIntoConstraints = false

        sidebarContainer.addSubview(sidebarTitleLabel)
        sidebarContainer.addSubview(sidebarScrollView)

        headerBar.translatesAutoresizingMaskIntoConstraints = false
        pageTitleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        pageTitleLabel.textColor = PhasmColors.textPrimary
        pageTitleLabel.lineBreakMode = .byTruncatingTail
        pageTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(pageTitleLabel)

        headerDivider.translatesAutoresizingMaskIntoConstraints = false

        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")

        contentContainer.addSubview(headerBar)
        contentContainer.addSubview(headerDivider)
        contentContainer.addSubview(webView)

        rootView.addSubview(sidebarContainer)
        rootView.addSubview(verticalDivider)
        rootView.addSubview(contentContainer)

        NSLayoutConstraint.activate([
            sidebarContainer.topAnchor.constraint(equalTo: rootView.topAnchor),
            sidebarContainer.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            sidebarContainer.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            sidebarContainer.widthAnchor.constraint(equalToConstant: 236),

            sidebarTitleLabel.topAnchor.constraint(equalTo: sidebarContainer.topAnchor, constant: 38),
            sidebarTitleLabel.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor, constant: 16),
            sidebarTitleLabel.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor, constant: -12),

            sidebarScrollView.topAnchor.constraint(equalTo: sidebarTitleLabel.bottomAnchor, constant: 8),
            sidebarScrollView.leadingAnchor.constraint(equalTo: sidebarContainer.leadingAnchor, constant: 6),
            sidebarScrollView.trailingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor, constant: -6),
            sidebarScrollView.bottomAnchor.constraint(equalTo: sidebarContainer.bottomAnchor, constant: -10),

            verticalDivider.topAnchor.constraint(equalTo: rootView.topAnchor),
            verticalDivider.leadingAnchor.constraint(equalTo: sidebarContainer.trailingAnchor),
            verticalDivider.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            contentContainer.topAnchor.constraint(equalTo: rootView.topAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: verticalDivider.trailingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            headerBar.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 40),

            pageTitleLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor, constant: 1),
            pageTitleLabel.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 18),
            pageTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: headerBar.trailingAnchor, constant: -18),

            headerDivider.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerDivider.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),

            webView.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
        ])
    }

    private func selectSidebarRow(for pageID: String) {
        guard let idx = index.pages.firstIndex(where: { $0.id == pageID }) else { return }
        guard sidebarTableView.selectedRow != idx else { return }
        isUpdatingSelectionProgrammatically = true
        sidebarTableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
        sidebarTableView.scrollRowToVisible(idx)
        isUpdatingSelectionProgrammatically = false
    }

    private func currentRenderSignature(for pageID: String) -> RenderSignature {
        let palette = PhasmColors.activePalette
        let isDark: Bool
        if let palette {
            isDark = palette.appearance == .dark
        } else {
            isDark = PhasmIcons.isDark(for: cookbookWindow.contentView)
        }
        return RenderSignature(pageID: pageID, isDark: isDark, palette: palette)
    }

    private func renderPage(_ page: CookbookPage, signature: RenderSignature) {
        renderTask?.cancel()
        renderGeneration &+= 1
        let generation = renderGeneration
        let markdown = page.markdown
        let isDark = signature.isDark
        let palette = signature.palette
        let baseURL = index.directoryURL

        renderTask = Task { [weak self] in
            let html = await Task.detached(priority: .userInitiated) {
                MarkdownRenderer.renderDocumentHTML(from: markdown, isDark: isDark, palette: palette)
            }.value
            guard let self, !Task.isCancelled, self.renderGeneration == generation else { return }
            self.renderTask = nil
            self.lastRenderSignature = signature
            self.webView.loadHTMLString(html, baseURL: baseURL)
        }
    }

    private func renderEmptyState() {
        let palette = PhasmColors.activePalette
        let isDark = palette.map { $0.appearance == .dark } ?? PhasmIcons.isDark(for: cookbookWindow.contentView)
        let markdown = """
        # Phasm Cookbook

        The bundled cookbook documentation could not be found in this build.
        """
        let html = MarkdownRenderer.renderDocumentHTML(from: markdown, isDark: isDark, palette: palette)
        webView.loadHTMLString(html, baseURL: nil)
    }

    private func scrollToAnchor(_ anchor: String, smooth: Bool) {
        guard let encoded = try? JSONEncoder().encode(anchor),
              let literal = String(data: encoded, encoding: .utf8)
        else {
            return
        }
        let behavior = smooth ? "smooth" : "auto"
        let script = """
        (function() {
            var id = \(literal);
            var el = document.getElementById(id);
            if (el) {
                el.scrollIntoView({ behavior: '\(behavior)', block: 'start' });
            }
        })();
        """
        webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { _ in }
    }

    private func scrollToTop(smooth: Bool) {
        let behavior = smooth ? "smooth" : "auto"
        let script = "window.scrollTo({ top: 0, behavior: '\(behavior)' });"
        webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { _ in }
    }
}

private extension URL {
    func deletingFragment() -> URL {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: true) else {
            return self
        }
        components.fragment = nil
        return components.url ?? self
    }
}

private final class CookbookWindow: NSWindow {
    var onEscape: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

@MainActor
private final class CookbookRootView: NSView, PhasmThemeRefreshable {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func refreshTheme() {
        layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: self)
    }
}

@MainActor
private final class CookbookSidebarView: NSView, PhasmThemeRefreshable {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func refreshTheme() {
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
    }
}

@MainActor
private final class CookbookSidebarCellView: NSTableCellView, PhasmThemeRefreshable {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, isOverview: Bool) {
        titleLabel.stringValue = title
        let iconName = isOverview ? "book-open" : "file-text"
        let fallback = isOverview ? "book" : "doc.text"
        iconView.image = PhasmIcons.lucide(iconName, size: 13, fallbackSymbol: fallback)
        refreshTheme()
    }

    func refreshTheme() {
        titleLabel.textColor = PhasmColors.textPrimary
        iconView.contentTintColor = PhasmColors.textSecondary
    }

    private func setupUI() {
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        titleLabel.textColor = PhasmColors.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(titleLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 14),
            iconView.heightAnchor.constraint(equalToConstant: 14),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
}

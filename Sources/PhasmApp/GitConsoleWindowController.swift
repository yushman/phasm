import AppKit
import PhasmCore

@MainActor
final class GitConsoleWindowController: NSWindowController, NSWindowDelegate, PhasmThemeRefreshable {
    var onClear: (() -> Void)?
    var onDismiss: (() -> Void)?

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private let consoleWindow: GitConsoleWindow
    private let rootView = PhasmSurfaceView { PhasmColors.mainBackground }
    private let headerView = NSView()
    private let titleLabel = NSTextField(labelWithString: "Git Console")
    private let copyButton = PhasmPillButton(
        title: "Copy",
        symbolName: "doc.on.doc",
        lucideName: "copy",
        iconSize: 12,
        fontSize: 11.5,
        weight: .medium,
        horizontalPadding: 10,
        verticalPadding: 4,
        toolTip: "Copy Git console log"
    )
    private let clearButton = PhasmPillButton(
        title: "Clear",
        symbolName: "trash",
        lucideName: "trash-2",
        iconSize: 12,
        fontSize: 11.5,
        weight: .medium,
        horizontalPadding: 10,
        verticalPadding: 4,
        toolTip: "Clear Git console log"
    )
    private let divider = PhasmHairlineView(orientation: .horizontal)
    private let scrollView = NSScrollView()
    private let textView = NSTextView()

    private var entries: [GitCommandLogEntry]

    init(entries: [GitCommandLogEntry] = []) {
        self.entries = entries
        let window = GitConsoleWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 460),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Git Console"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 300)
        window.appearance = NSApp.appearance
        self.consoleWindow = window

        super.init(window: window)
        window.delegate = self
        window.onEscape = { [weak self] in
            self?.close()
        }

        setupUI()
        renderEntries(scrollToBottom: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present(relativeTo parentWindow: NSWindow?) {
        refreshTheme()
        if !consoleWindow.isVisible {
            PhasmFloatingPanelPositioner.position(consoleWindow, relativeTo: parentWindow)
        }
        consoleWindow.makeKeyAndOrderFront(nil)
        scrollToBottom()
    }

    func update(entries: [GitCommandLogEntry]) {
        self.entries = entries
        renderEntries(scrollToBottom: true)
    }

    func refreshTheme() {
        consoleWindow.appearance = NSApp.appearance
        consoleWindow.backgroundColor = PhasmColors.mainBackground.resolvedColor(for: consoleWindow.effectiveAppearance)
        titleLabel.textColor = PhasmColors.textPrimary
        divider.setColor(PhasmColors.hairline)
        refreshPhasmThemeHierarchy(in: consoleWindow.contentView)
        renderEntries(scrollToBottom: false)
    }

    func windowWillClose(_ notification: Notification) {
        onDismiss?()
    }

    private func setupUI() {
        rootView.translatesAutoresizingMaskIntoConstraints = false
        consoleWindow.contentView = rootView
        consoleWindow.backgroundColor = PhasmColors.mainBackground.resolvedColor(for: consoleWindow.effectiveAppearance)

        headerView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = PhasmColors.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        copyButton.target = self
        copyButton.action = #selector(copyTapped)

        clearButton.target = self
        clearButton.action = #selector(clearTapped)

        headerView.addSubview(titleLabel)
        headerView.addSubview(copyButton)
        headerView.addSubview(clearButton)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = false
        textView.usesFindBar = true
        textView.textContainerInset = NSSize(width: 16, height: 14)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        scrollView.documentView = textView

        rootView.addSubview(headerView)
        rootView.addSubview(divider)
        rootView.addSubview(scrollView)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: rootView.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: PhasmDesign.titlebarHeight),

            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 78),
            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            clearButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -12),
            clearButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            copyButton.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -8),
            copyButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            divider.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
        ])
    }

    private func renderEntries(scrollToBottom shouldScroll: Bool) {
        let hasEntries = !entries.isEmpty
        copyButton.isEnabled = hasEntries
        clearButton.isEnabled = hasEntries

        let attributed = NSMutableAttributedString()
        let monoRegular = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let monoMedium = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
        let monoSmall = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3

        let appearance = consoleWindow.effectiveAppearance
        let primaryColor = PhasmColors.textPrimary.resolvedColor(for: appearance)
        let secondaryColor = PhasmColors.textSecondary.resolvedColor(for: appearance)
        let tertiaryColor = PhasmColors.textTertiary.resolvedColor(for: appearance)
        let successColor = PhasmColors.gitAdded.resolvedColor(for: appearance)
        let errorColor = PhasmColors.gitDeleted.resolvedColor(for: appearance)
        let hintColor = PhasmColors.bellAmber.resolvedColor(for: appearance)

        if entries.isEmpty {
            let emptyAttrs: [NSAttributedString.Key: Any] = [
                .font: monoRegular,
                .foregroundColor: secondaryColor,
                .paragraphStyle: paragraph,
            ]
            attributed.append(NSAttributedString(string: "No Git commands recorded yet.", attributes: emptyAttrs))
        } else {
            let metaAttrs: [NSAttributedString.Key: Any] = [
                .font: monoSmall,
                .foregroundColor: tertiaryColor,
                .paragraphStyle: paragraph,
            ]
            let commandAttrs: [NSAttributedString.Key: Any] = [
                .font: monoMedium,
                .foregroundColor: primaryColor,
                .paragraphStyle: paragraph,
            ]
            let exitSuccessAttrs: [NSAttributedString.Key: Any] = [
                .font: monoSmall,
                .foregroundColor: successColor,
                .paragraphStyle: paragraph,
            ]
            let exitErrorAttrs: [NSAttributedString.Key: Any] = [
                .font: monoSmall,
                .foregroundColor: errorColor,
                .paragraphStyle: paragraph,
            ]
            let stdoutAttrs: [NSAttributedString.Key: Any] = [
                .font: monoRegular,
                .foregroundColor: secondaryColor,
                .paragraphStyle: paragraph,
            ]
            let stderrAttrs: [NSAttributedString.Key: Any] = [
                .font: monoRegular,
                .foregroundColor: errorColor,
                .paragraphStyle: paragraph,
            ]
            let hintAttrs: [NSAttributedString.Key: Any] = [
                .font: monoMedium,
                .foregroundColor: hintColor,
                .paragraphStyle: paragraph,
            ]
            let separatorAttrs: [NSAttributedString.Key: Any] = [
                .font: monoSmall,
                .foregroundColor: tertiaryColor,
                .paragraphStyle: paragraph,
            ]

            for (index, entry) in entries.enumerated() {
                if index > 0 {
                    attributed.append(NSAttributedString(
                        string: "\n────────────────────────────────────────────────────────────\n\n",
                        attributes: separatorAttrs
                    ))
                }

                let time = Self.timeFormatter.string(from: entry.timestamp)
                let cwd = (entry.workingDirectory.path as NSString).abbreviatingWithTildeInPath
                attributed.append(NSAttributedString(string: "[\(time)] \(cwd)\n", attributes: metaAttrs))

                attributed.append(NSAttributedString(string: "$ \(entry.commandLine)  ", attributes: commandAttrs))
                let statusAttrs = entry.exitCode == 0 ? exitSuccessAttrs : exitErrorAttrs
                attributed.append(NSAttributedString(string: "(exit \(entry.exitCode))\n", attributes: statusAttrs))

                let trimmedStdout = entry.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedStdout.isEmpty {
                    attributed.append(NSAttributedString(string: "\(trimmedStdout)\n", attributes: stdoutAttrs))
                }

                let trimmedStderr = entry.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedStderr.isEmpty {
                    attributed.append(NSAttributedString(string: "\(trimmedStderr)\n", attributes: stderrAttrs))
                }

                if let hint = entry.hint, !hint.isEmpty {
                    attributed.append(NSAttributedString(string: "Hint: \(hint)\n", attributes: hintAttrs))
                }
            }
        }

        textView.textStorage?.setAttributedString(attributed)
        if shouldScroll {
            scrollToBottom()
        }
    }

    private func scrollToBottom() {
        let length = (textView.string as NSString).length
        textView.scrollRangeToVisible(NSRange(location: length, length: 0))
    }

    @objc private func copyTapped() {
        guard !entries.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(textView.string, forType: .string)
    }

    @objc private func clearTapped() {
        onClear?()
    }
}

@MainActor
private final class GitConsoleWindow: NSWindow {
    var onEscape: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

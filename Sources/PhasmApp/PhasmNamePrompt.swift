import AppKit

@MainActor
enum PhasmNamePrompt {
    static func run(
        title: String,
        subtitle: String? = nil,
        placeholder: String,
        confirmTitle: String = "Create",
        initialValue: String = "",
        allowEmpty: Bool = false,
        relativeTo parentWindow: NSWindow?
    ) -> String? {
        let controller = NamePromptController(
            title: title,
            subtitle: subtitle,
            placeholder: placeholder,
            confirmTitle: confirmTitle,
            initialValue: initialValue,
            allowEmpty: allowEmpty
        )
        return controller.runModal(relativeTo: parentWindow)
    }
}

@MainActor
private final class NamePromptController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let panel: NamePromptPanel
    private let textField = NSTextField()
    private let confirmButton: PhasmPillButton
    private let cancelButton: PhasmPillButton
    private let allowEmpty: Bool

    init(
        title: String,
        subtitle: String?,
        placeholder: String,
        confirmTitle: String,
        initialValue: String,
        allowEmpty: Bool
    ) {
        self.allowEmpty = allowEmpty
        let trimmedSubtitle = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSubtitle = trimmedSubtitle.map { !$0.isEmpty } ?? false
        let panelHeight: CGFloat = hasSubtitle ? 132 : 114

        self.panel = NamePromptPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: panelHeight),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        self.confirmButton = PhasmPillButton(
            title: confirmTitle,
            fontSize: 12,
            weight: .semibold,
            horizontalPadding: 14,
            verticalPadding: 4
        )
        self.cancelButton = PhasmPillButton(
            title: "Cancel",
            fontSize: 12,
            weight: .medium,
            horizontalPadding: 12,
            verticalPadding: 4
        )
        super.init()

        configurePanel()
        setupUI(
            title: title,
            subtitle: hasSubtitle ? trimmedSubtitle : nil,
            placeholder: placeholder,
            initialValue: initialValue
        )
        updateConfirmEnabled()
    }

    func runModal(relativeTo parentWindow: NSWindow?) -> String? {
        panel.layoutIfNeeded()
        positionPanel(relativeTo: parentWindow)
        panel.initialFirstResponder = textField
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(textField)
        RunLoop.main.perform(inModes: [.modalPanel, .common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, NSApp.modalWindow === self.panel else { return }
                self.panel.makeKeyAndOrderFront(nil)
                self.panel.makeFirstResponder(self.textField)
                self.textField.selectText(nil)
            }
        }

        let response = NSApp.runModal(for: panel)
        panel.delegate = nil
        panel.orderOut(nil)
        parentWindow?.makeKeyAndOrderFront(nil)

        guard response == .OK else { return nil }
        let trimmed = trimmedValue
        if !allowEmpty && trimmed.isEmpty {
            return nil
        }
        return trimmed
    }

    func windowWillClose(_ notification: Notification) {
        if NSApp.modalWindow === panel {
            NSApp.stopModal(withCode: .cancel)
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        updateConfirmEnabled()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            confirmTapped()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            cancelTapped()
            return true
        default:
            return false
        }
    }

    private var trimmedValue: String {
        textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func updateConfirmEnabled() {
        confirmButton.isEnabled = allowEmpty || !trimmedValue.isEmpty
    }

    @objc private func confirmTapped() {
        guard allowEmpty || !trimmedValue.isEmpty else { return }
        NSApp.stopModal(withCode: .OK)
    }

    @objc private func cancelTapped() {
        NSApp.stopModal(withCode: .cancel)
    }

    private func configurePanel() {
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = .modalPanel
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.delegate = self
        panel.onCancel = { [weak self] in
            self?.cancelTapped()
        }
    }

    private func setupUI(
        title: String,
        subtitle: String?,
        placeholder: String,
        initialValue: String
    ) {
        let container = PhasmHudPanelContainerView()
        panel.contentView = container

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = PhasmColors.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let inputContainer = PromptInputContainerView()

        textField.font = .systemFont(ofSize: 13)
        textField.textColor = PhasmColors.textPrimary
        textField.placeholderString = placeholder
        textField.stringValue = initialValue
        textField.focusRingType = .none
        textField.isBezeled = false
        textField.drawsBackground = false
        textField.lineBreakMode = .byTruncatingHead
        textField.delegate = self
        textField.translatesAutoresizingMaskIntoConstraints = false
        inputContainer.addSubview(textField)

        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)
        cancelButton.keyEquivalent = "\u{1b}"

        confirmButton.target = self
        confirmButton.action = #selector(confirmTapped)
        confirmButton.keyEquivalent = "\r"

        container.addSubview(titleLabel)
        container.addSubview(inputContainer)
        container.addSubview(cancelButton)
        container.addSubview(confirmButton)

        var constraints: [NSLayoutConstraint] = [
            titleLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            inputContainer.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            inputContainer.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            inputContainer.heightAnchor.constraint(equalToConstant: 28),

            textField.leadingAnchor.constraint(equalTo: inputContainer.leadingAnchor, constant: PhasmSpacing.s),
            textField.trailingAnchor.constraint(equalTo: inputContainer.trailingAnchor, constant: -PhasmSpacing.s),
            textField.centerYAnchor.constraint(equalTo: inputContainer.centerYAnchor),

            confirmButton.topAnchor.constraint(equalTo: inputContainer.bottomAnchor, constant: 12),
            confirmButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            confirmButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),

            cancelButton.centerYAnchor.constraint(equalTo: confirmButton.centerYAnchor),
            cancelButton.trailingAnchor.constraint(equalTo: confirmButton.leadingAnchor, constant: -PhasmSpacing.s),
        ]

        if let subtitle {
            let subtitleLabel = NSTextField(labelWithString: subtitle)
            subtitleLabel.font = .systemFont(ofSize: 11.5)
            subtitleLabel.textColor = PhasmColors.textSecondary
            subtitleLabel.lineBreakMode = .byTruncatingMiddle
            subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(subtitleLabel)

            constraints.append(contentsOf: [
                subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: PhasmSpacing.xxs),
                subtitleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
                subtitleLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
                inputContainer.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 10),
            ])
        } else {
            constraints.append(
                inputContainer.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 10)
            )
        }

        NSLayoutConstraint.activate(constraints)
    }

    private func positionPanel(relativeTo parentWindow: NSWindow?) {
        if let parentFrame = parentWindow?.frame {
            let x = parentFrame.midX - (panel.frame.width / 2)
            let y = parentFrame.midY - (panel.frame.height / 2)
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            panel.center()
        }
    }
}

@MainActor
private final class NamePromptPanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

@MainActor
private final class PromptInputContainerView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.rowHover.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.focusBorder.resolvedCGColor(in: self)
    }
}

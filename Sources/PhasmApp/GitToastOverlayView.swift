import AppKit

enum GitToastStyle {
    case success
    case error
}

@MainActor
final class GitToastOverlayView: NSView, PhasmThemeRefreshable {
    private let stackView = NSStackView()
    private var items: [GitToastItemView] = []
    private let maxVisibleToasts = 3
    private let maxToastWidth: CGFloat = 340
    private let successAutoDismissDelay: UInt64 = 3_500_000_000

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        stackView.orientation = .vertical
        stackView.alignment = .trailing
        stackView.spacing = PhasmSpacing.s
        stackView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stackView)

        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(lessThanOrEqualToConstant: maxToastWidth),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return (hit === self || hit === stackView) ? nil : hit
    }

    func showSuccess(title: String, subtitle: String? = nil) {
        show(
            style: .success,
            title: title,
            message: subtitle,
            actionTitle: nil,
            onAction: nil
        )
    }

    func showError(
        title: String,
        message: String,
        onOpenGitConsole: @escaping () -> Void
    ) {
        show(
            style: .error,
            title: title,
            message: message,
            actionTitle: "Git Console",
            onAction: onOpenGitConsole
        )
    }

    func refreshTheme() {
        for item in items {
            item.refreshTheme()
        }
    }

    private func show(
        style: GitToastStyle,
        title: String,
        message: String?,
        actionTitle: String?,
        onAction: (() -> Void)?
    ) {
        while items.count >= maxVisibleToasts, let oldest = items.first {
            removeItemImmediately(oldest)
        }

        let itemView = GitToastItemView(
            style: style,
            title: title,
            message: message,
            actionTitle: actionTitle,
            maxWidth: maxToastWidth
        )
        itemView.onDismiss = { [weak self, weak itemView] in
            guard let self, let itemView else { return }
            self.dismiss(itemView)
        }
        itemView.onAction = { [weak self, weak itemView] in
            guard let self, let itemView else { return }
            onAction?()
            self.dismiss(itemView)
        }

        itemView.alphaValue = 0
        items.append(itemView)
        stackView.addArrangedSubview(itemView)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            itemView.animator().alphaValue = 1
        }

        if style == .success {
            let delay = successAutoDismissDelay
            let task = Task { [weak self, weak itemView] in
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled, let self, let itemView else { return }
                self.dismiss(itemView)
            }
            itemView.autoDismissTask = task
        }
    }

    private func dismiss(_ itemView: GitToastItemView) {
        guard !itemView.isDismissing else { return }
        itemView.isDismissing = true
        itemView.cancelAutoDismiss()

        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                itemView.animator().alphaValue = 0
            },
            completionHandler: { [weak self, weak itemView] in
                Task { @MainActor in
                    guard let self, let itemView else { return }
                    self.removeItemImmediately(itemView)
                }
            }
        )
    }

    private func removeItemImmediately(_ itemView: GitToastItemView) {
        itemView.cancelAutoDismiss()
        items.removeAll { $0 === itemView }
        stackView.removeArrangedSubview(itemView)
        itemView.removeFromSuperview()
    }
}

@MainActor
private final class GitToastItemView: NSView, PhasmThemeRefreshable {
    var onDismiss: (() -> Void)?
    var onAction: (() -> Void)?
    var autoDismissTask: Task<Void, Never>?
    var isDismissing = false

    private let style: GitToastStyle
    private let iconView = NSImageView()
    private let titleLabel: NSTextField
    private let messageLabel: NSTextField?
    private let actionButton: PhasmPillButton?
    private let closeButton = PhasmHoverButton(
        symbolName: "xmark",
        lucideName: "x",
        iconSize: 11,
        pointSize: 11,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Dismiss"
    )

    init(
        style: GitToastStyle,
        title: String,
        message: String?,
        actionTitle: String?,
        maxWidth: CGFloat
    ) {
        self.style = style
        self.titleLabel = NSTextField(labelWithString: title)

        let trimmedMessage = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedMessage, !trimmedMessage.isEmpty {
            let label: NSTextField
            if style == .error {
                label = NSTextField(wrappingLabelWithString: trimmedMessage)
                label.maximumNumberOfLines = 4
                label.lineBreakMode = .byTruncatingTail
                label.cell?.truncatesLastVisibleLine = true
                label.preferredMaxLayoutWidth = maxWidth - 76
            } else {
                label = NSTextField(labelWithString: trimmedMessage)
                label.maximumNumberOfLines = 1
                label.lineBreakMode = .byTruncatingMiddle
            }
            self.messageLabel = label
        } else {
            self.messageLabel = nil
        }

        if let actionTitle {
            self.actionButton = PhasmPillButton(
                title: actionTitle,
                symbolName: "terminal",
                lucideName: "terminal",
                iconSize: 11,
                symbolPointSize: 11,
                fontSize: 11,
                weight: .medium,
                cornerRadius: PhasmRadius.xs,
                horizontalPadding: 8,
                verticalPadding: 3
            )
        } else {
            self.actionButton = nil
        }

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1

        setupContent(maxWidth: maxWidth)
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

    func cancelAutoDismiss() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
    }

    func refreshTheme() {
        applyAppearance()
        closeButton.refreshTheme()
        actionButton?.refreshTheme()
    }

    private func setupContent(maxWidth: CGFloat) {
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        switch style {
        case .success:
            iconView.image = PhasmIcons.lucide("check", size: 14, fallbackSymbol: "checkmark.circle.fill")
        case .error:
            let image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Error")
            image?.isTemplate = true
            iconView.image = image
            iconView.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        }

        titleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        closeButton.target = self
        closeButton.action = #selector(closeTapped)

        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = PhasmSpacing.xxs
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.addArrangedSubview(titleLabel)

        if let messageLabel {
            messageLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
            messageLabel.translatesAutoresizingMaskIntoConstraints = false
            messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            textStack.addArrangedSubview(messageLabel)
        }

        if let actionButton {
            actionButton.target = self
            actionButton.action = #selector(actionTapped)
            textStack.setCustomSpacing(PhasmSpacing.s, after: textStack.arrangedSubviews.last ?? titleLabel)
            textStack.addArrangedSubview(actionButton)
        }

        addSubview(iconView)
        addSubview(textStack)
        addSubview(closeButton)

        let minWidth: CGFloat = style == .error ? 280 : 180

        NSLayoutConstraint.activate([
            widthAnchor.constraint(greaterThanOrEqualToConstant: minWidth),
            widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PhasmSpacing.sm),
            iconView.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            iconView.widthAnchor.constraint(equalToConstant: 15),
            iconView.heightAnchor.constraint(equalToConstant: 15),

            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PhasmSpacing.s),
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: PhasmSpacing.s),
            closeButton.widthAnchor.constraint(equalToConstant: 20),
            closeButton.heightAnchor.constraint(equalToConstant: 20),

            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: PhasmSpacing.s),
            textStack.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -PhasmSpacing.s),
            textStack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    private func applyAppearance() {
        let baseSurface = PhasmColors.elevatedSurface.resolvedColor(in: self)
        let accent: NSColor
        let tintFraction: CGFloat
        let borderAlpha: CGFloat

        switch style {
        case .success:
            accent = PhasmColors.runningGreen
            tintFraction = 0.06
            borderAlpha = 0.35
        case .error:
            accent = PhasmColors.gitDeleted
            tintFraction = 0.08
            borderAlpha = 0.45
        }

        let tintedSurface = baseSurface.blended(withFraction: tintFraction, of: accent) ?? baseSurface
        layer?.backgroundColor = tintedSurface.resolvedCGColor(in: self)
        layer?.borderColor = accent.withAlphaComponent(borderAlpha).resolvedCGColor(in: self)

        let isDark = PhasmIcons.isDark(for: self)
        layer?.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.42 : 0.16).cgColor
        layer?.shadowOpacity = 1
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -4)

        iconView.contentTintColor = accent
        titleLabel.textColor = PhasmColors.textPrimary
        messageLabel?.textColor = PhasmColors.textSecondary
    }

    @objc private func closeTapped() {
        onDismiss?()
    }

    @objc private func actionTapped() {
        onAction?()
    }
}

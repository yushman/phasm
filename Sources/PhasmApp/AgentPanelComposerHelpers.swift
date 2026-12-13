import AppKit
import PhasmCore
import UniformTypeIdentifiers

@MainActor
final class PromptImageAttachmentChipView: NSView, PhasmThemeRefreshable {
    var onRemove: ((UUID) -> Void)?

    private let attachmentID: UUID
    private let thumbView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let removeButton = PhasmHoverButton(
        symbolName: "xmark",
        pointSize: 9,
        weight: .bold,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Remove image"
    )

    init(attachment: PromptImageAttachment) {
        self.attachmentID = attachment.id
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1
        layer?.masksToBounds = true
        toolTip = attachment.path

        thumbView.translatesAutoresizingMaskIntoConstraints = false
        thumbView.wantsLayer = true
        thumbView.layer?.cornerRadius = PhasmRadius.xs
        thumbView.layer?.masksToBounds = true
        thumbView.imageScaling = .scaleProportionallyUpOrDown
        if let image = NSImage(contentsOf: attachment.fileURL) {
            thumbView.image = image
        } else {
            let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            thumbView.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
            thumbView.imageScaling = .scaleProportionallyDown
        }

        nameLabel.stringValue = attachment.displayName
        nameLabel.font = .systemFont(ofSize: 11, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.usesSingleLineMode = true
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        removeButton.target = self
        removeButton.action = #selector(removeTapped)
        removeButton.setAccessibilityLabel("Remove \(attachment.displayName)")

        addSubview(thumbView)
        addSubview(nameLabel)
        addSubview(removeButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 42),
            widthAnchor.constraint(lessThanOrEqualToConstant: 170),

            thumbView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            thumbView.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbView.widthAnchor.constraint(equalToConstant: 36),
            thumbView.heightAnchor.constraint(equalToConstant: 36),

            nameLabel.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 6),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            removeButton.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: 4),
            removeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            removeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            removeButton.widthAnchor.constraint(equalToConstant: 18),
            removeButton.heightAnchor.constraint(equalToConstant: 18),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
        nameLabel.textColor = PhasmColors.textPrimary
        removeButton.applyAppearance()
    }

    @objc private func removeTapped() {
        onRemove?(attachmentID)
    }
}

@MainActor
final class PromptPlaceholderLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

@MainActor
final class PromptComposerTextView: NSTextView {
    enum NavigationKey {
        case up
        case down
        case confirm
    }

    private static let directImagePasteboardTypes: [NSPasteboard.PasteboardType] = [
        .png,
        .tiff,
        NSPasteboard.PasteboardType("public.jpeg"),
        NSPasteboard.PasteboardType("public.heic"),
        NSPasteboard.PasteboardType("org.webmproject.webp"),
    ]

    var onSubmit: (() -> Void)?
    var onPasteWithoutSending: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onHandleNavigationKey: ((NavigationKey) -> Bool)?
    var onPasteImages: (([PromptImageAttachment]) -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSText.paste(_:))
            || item.action == #selector(NSTextView.pasteAsPlainText(_:))
        {
            if canPasteImage(from: .general) {
                return true
            }
        }
        return super.validateUserInterfaceItem(item)
    }

    override func paste(_ sender: Any?) {
        if handleImagePaste(from: .general) {
            return
        }
        super.paste(sender)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        if handleImagePaste(from: .general) {
            return
        }
        super.pasteAsPlainText(sender)
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let isReturn = event.keyCode == 36 || event.keyCode == 76

        if isReturn && mods == .command {
            onSubmit?()
            return
        }
        if isReturn && mods == [.command, .shift] {
            onPasteWithoutSending?()
            return
        }
        if mods.isEmpty {
            switch event.keyCode {
            case 53:
                onDismiss?()
                return
            case 126:
                if onHandleNavigationKey?(.up) == true { return }
            case 125:
                if onHandleNavigationKey?(.down) == true { return }
            case 36, 76, 48:
                if onHandleNavigationKey?(.confirm) == true { return }
            default:
                break
            }
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown else {
            return super.performKeyEquivalent(with: event)
        }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let isReturn = event.keyCode == 36 || event.keyCode == 76

        if event.keyCode == 53 && mods.isEmpty {
            onDismiss?()
            return true
        }
        if isReturn && mods == .command {
            onSubmit?()
            return true
        }
        if isReturn && mods == [.command, .shift] {
            onPasteWithoutSending?()
            return true
        }
        if mods == .command,
            event.charactersIgnoringModifiers?.lowercased() == "v" || event.keyCode == 9,
            canPasteImage(from: .general)
        {
            paste(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func canPasteImage(from pasteboard: NSPasteboard) -> Bool {
        if let urls = imageFileURLs(from: pasteboard), !urls.isEmpty {
            return true
        }

        let types = pasteboard.types ?? []
        if Self.directImagePasteboardTypes.contains(where: { types.contains($0) }) {
            return true
        }

        let hasPlainText = (pasteboard.string(forType: .string)?.isEmpty == false)
        if !hasPlainText, pasteboard.canReadObject(forClasses: [NSImage.self], options: nil) {
            return true
        }

        return false
    }

    private func handleImagePaste(from pasteboard: NSPasteboard) -> Bool {
        if let imageURLs = imageFileURLs(from: pasteboard), !imageURLs.isEmpty {
            var saved: [PromptImageAttachment] = []
            for url in imageURLs {
                if let pngURL = saveImageFileAsTempPNG(url) {
                    saved.append(PromptImageAttachment(fileURL: pngURL, displayName: url.lastPathComponent))
                } else {
                    saved.append(PromptImageAttachment(fileURL: url))
                }
            }
            if !saved.isEmpty {
                onPasteImages?(saved)
                return true
            }
        }

        if let pngData = pasteboard.data(forType: .png),
            let savedURL = writeTempPNGData(pngData)
        {
            onPasteImages?([PromptImageAttachment(fileURL: savedURL, displayName: "Pasted Image.png")])
            return true
        }

        for type in Self.directImagePasteboardTypes where type != .png {
            if let data = pasteboard.data(forType: type),
                let pngData = convertImageDataToPNG(data),
                let savedURL = writeTempPNGData(pngData)
            {
                onPasteImages?([PromptImageAttachment(fileURL: savedURL, displayName: "Pasted Image.png")])
                return true
            }
        }

        let hasPlainText = (pasteboard.string(forType: .string)?.isEmpty == false)
        guard !hasPlainText else { return false }

        if let image = NSImage(pasteboard: pasteboard),
            let tiffData = image.tiffRepresentation,
            let rep = NSBitmapImageRep(data: tiffData),
            let pngData = rep.representation(using: .png, properties: [:]),
            let savedURL = writeTempPNGData(pngData)
        {
            onPasteImages?([PromptImageAttachment(fileURL: savedURL, displayName: "Pasted Image.png")])
            return true
        }

        return false
    }

    private func imageFileURLs(from pasteboard: NSPasteboard) -> [URL]? {
        guard
            let urls = pasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]
            ) as? [URL], !urls.isEmpty
        else {
            return nil
        }
        let imageURLs = urls.filter { url in
            guard url.isFileURL,
                let utType = UTType(filenameExtension: url.pathExtension)
            else { return false }
            return utType.conforms(to: .image)
        }
        return imageURLs.count == urls.count ? imageURLs : nil
    }

    private func convertImageDataToPNG(_ data: Data) -> Data? {
        if let rep = NSBitmapImageRep(data: data),
            let pngData = rep.representation(using: .png, properties: [:])
        {
            return pngData
        }
        if let image = NSImage(data: data),
            let tiffData = image.tiffRepresentation,
            let rep = NSBitmapImageRep(data: tiffData),
            let pngData = rep.representation(using: .png, properties: [:])
        {
            return pngData
        }
        return nil
    }

    private func saveImageFileAsTempPNG(_ sourceURL: URL) -> URL? {
        guard let image = NSImage(contentsOf: sourceURL),
            let tiffData = image.tiffRepresentation,
            let rep = NSBitmapImageRep(data: tiffData),
            let pngData = rep.representation(using: .png, properties: [:])
        else { return nil }
        return writeTempPNGData(pngData)
    }

    private func writeTempPNGData(_ data: Data) -> URL? {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-prompt-images", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let fileURL = dir.appendingPathComponent("\(UUID().uuidString).png")
            try data.write(to: fileURL, options: .atomic)
            return fileURL
        } catch {
            return nil
        }
    }
}

@MainActor
final class PromptActionButton: NSView, PhasmThemeRefreshable {
    enum Style {
        case primary
        case secondary
    }

    enum IconPosition {
        case leading
        case trailing
    }

    var onTap: (() -> Void)?

    var isEnabled: Bool = false {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled {
                isHovered = false
            }
            window?.invalidateCursorRects(for: self)
            applyAppearance()
        }
    }

    private let style: Style
    private let titleLabel = NSTextField(labelWithString: "")
    private let iconView: NSImageView?
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(
        title: String,
        symbolName: String?,
        iconPosition: IconPosition = .leading,
        style: Style,
        toolTip: String
    ) {
        self.style = style
        if let symbolName {
            let view = NSImageView()
            let config = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
            let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?
                .withSymbolConfiguration(config)
            img?.isTemplate = true
            view.image = img
            view.imageScaling = .scaleProportionallyDown
            view.translatesAutoresizingMaskIntoConstraints = false
            self.iconView = view
        } else {
            self.iconView = nil
        }

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = style == .secondary ? 1 : 0
        self.toolTip = toolTip

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.usesSingleLineMode = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        var arrangedViews: [NSView] = []
        switch iconPosition {
        case .leading:
            if let iconView {
                arrangedViews.append(iconView)
            }
            arrangedViews.append(titleLabel)
        case .trailing:
            arrangedViews.append(titleLabel)
            if let iconView {
                arrangedViews.append(iconView)
            }
        }

        let stack = NSStackView(views: arrangedViews)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -9),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area

        if let window, isEnabled {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = bounds.contains(point)
            if isHovered != inside {
                isHovered = inside
                applyAppearance()
            }
        } else if isHovered {
            isHovered = false
            applyAppearance()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard isEnabled else { return }
        isHovered = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyAppearance()
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onTap?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onTap?()
        return true
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        switch style {
        case .primary:
            let accent = PhasmColors.accentBlue.resolvedColor(in: self)
            if isEnabled {
                let hoverAccent = accent.blended(withFraction: 0.12, of: .white) ?? accent
                layer?.backgroundColor = (isHovered ? hoverAccent : accent).resolvedCGColor(in: self)
                titleLabel.textColor = .white
                iconView?.contentTintColor = .white
            } else {
                layer?.backgroundColor = accent.withAlphaComponent(0.32).resolvedCGColor(in: self)
                let muted = NSColor.white.withAlphaComponent(0.55)
                titleLabel.textColor = muted
                iconView?.contentTintColor = muted
            }
            alphaValue = 1.0
        case .secondary:
            let bg = (isHovered && isEnabled) ? PhasmColors.pillHover : PhasmColors.pillFill
            layer?.backgroundColor = bg.resolvedCGColor(in: self)
            layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
            let fg = isEnabled ? PhasmColors.textPrimary : PhasmColors.textTertiary
            titleLabel.textColor = fg
            iconView?.contentTintColor = fg
            alphaValue = isEnabled ? 1.0 : 0.55
        }
    }
}

// MARK: - Inline @-Mention Cell

@MainActor
final class PromptMentionCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentHuggingPriority(.required, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        pathLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(nameLabel)
        addSubview(pathLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: PhasmSpacing.s),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            pathLabel.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: PhasmSpacing.s),
            pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            pathLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(entry: ProjectFileEntry) {
        iconView.image = PhasmIcons.fileIcon(
            for: entry.url,
            isDirectory: false,
            isDark: PhasmIcons.isDark(for: self),
            size: 16
        )
        iconView.contentTintColor = nil
        nameLabel.stringValue = entry.fileName
        nameLabel.textColor = PhasmColors.textPrimary
        let parent = (entry.relativePath as NSString).deletingLastPathComponent
        pathLabel.stringValue = parent.isEmpty ? "" : parent
        pathLabel.textColor = PhasmColors.textSecondary
    }
}

// MARK: - Sessions Tab Row & Placeholders

@MainActor
final class PromptBadgePillView: NSView, PhasmThemeRefreshable {
    enum Tone {
        case neutral
        case accent
    }

    private let label = NSTextField(labelWithString: "")
    private let tone: Tone

    init(text: String, tone: Tone) {
        self.tone = tone
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.xs
        layer?.masksToBounds = true

        label.stringValue = text
        label.font = .systemFont(ofSize: 10, weight: .medium)
        label.usesSingleLineMode = true
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(label)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        switch tone {
        case .neutral:
            layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: self)
            label.textColor = PhasmColors.textSecondary
        case .accent:
            let accent = PhasmColors.accentBlue.resolvedColor(in: self)
            layer?.backgroundColor = accent.withAlphaComponent(0.16).resolvedCGColor(in: self)
            label.textColor = accent
        }
    }
}

// MARK: - Tools / Capabilities Tab Views

extension AgentCapabilityScope {
    var displayLabel: String {
        switch self {
        case .project:
            return "Project"
        case .global:
            return "Global"
        case .plugin:
            return "Plugin"
        case .session:
            return "Session"
        }
    }

    var badgeTone: PromptBadgePillView.Tone {
        switch self {
        case .project, .session:
            return .accent
        case .global, .plugin:
            return .neutral
        }
    }
}

@MainActor
final class CapabilitiesSectionHeaderView: NSView, PhasmThemeRefreshable {
    private let titleLabel = NSTextField(labelWithString: "")

    init(title: String, count: Int, topInset: CGFloat) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = "\(title.uppercased()) (\(count))"
        titleLabel.font = .systemFont(ofSize: 10, weight: .semibold)
        titleLabel.usesSingleLineMode = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleLabel)
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: topInset),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        titleLabel.textColor = PhasmColors.textTertiary
    }
}

@MainActor
final class CapabilitySkillRowView: NSView, PhasmThemeRefreshable, AgentPanelHoverSyncable {
    var onInsert: ((AgentSkillItem) -> Void)?
    var onOpenFile: ((URL) -> Void)?

    private let skill: AgentSkillItem
    private let nameLabel = NSTextField(labelWithString: "")
    private let scopeBadge: PromptBadgePillView
    private let descriptionLabel: NSTextField?
    private let openFileButton = PhasmHoverButton(
        symbolName: "doc.text",
        pointSize: 11.5,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Open file"
    )
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    init(skill: AgentSkillItem) {
        self.skill = skill
        self.scopeBadge = PromptBadgePillView(text: skill.scope.displayLabel, tone: skill.scope.badgeTone)

        if let desc = skill.description, !desc.isEmpty {
            let label = NSTextField(wrappingLabelWithString: desc)
            label.font = .systemFont(ofSize: 11.5, weight: .regular)
            label.maximumNumberOfLines = 2
            label.lineBreakMode = .byTruncatingTail
            label.usesSingleLineMode = false
            label.cell?.wraps = true
            label.cell?.truncatesLastVisibleLine = true
            label.isEditable = false
            label.isSelectable = false
            label.drawsBackground = false
            label.isBezeled = false
            label.translatesAutoresizingMaskIntoConstraints = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            self.descriptionLabel = label
        } else {
            self.descriptionLabel = nil
        }

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.masksToBounds = true
        toolTip = "Click to insert /\(skill.name) into Compose"

        nameLabel.stringValue = "/\(skill.name)"
        nameLabel.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.usesSingleLineMode = true
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let titleRow = NSStackView(views: [nameLabel, scopeBadge])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 6
        titleRow.translatesAutoresizingMaskIntoConstraints = false

        openFileButton.target = self
        openFileButton.action = #selector(openFileTapped)
        openFileButton.setAccessibilityLabel("Open \(skill.name) file")

        addSubview(titleRow)
        addSubview(openFileButton)

        var constraints: [NSLayoutConstraint] = [
            titleRow.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            titleRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            titleRow.trailingAnchor.constraint(lessThanOrEqualTo: openFileButton.leadingAnchor, constant: -8),

            openFileButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            openFileButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            openFileButton.widthAnchor.constraint(equalToConstant: 24),
            openFileButton.heightAnchor.constraint(equalToConstant: 24),
        ]

        if let descriptionLabel {
            addSubview(descriptionLabel)
            constraints.append(contentsOf: [
                descriptionLabel.topAnchor.constraint(equalTo: titleRow.bottomAnchor, constant: 3),
                descriptionLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                descriptionLabel.trailingAnchor.constraint(lessThanOrEqualTo: openFileButton.leadingAnchor, constant: -8),
                descriptionLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            ])
        } else {
            constraints.append(
                titleRow.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
            )
        }

        NSLayoutConstraint.activate(constraints)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Insert skill /\(skill.name)")
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        if let descriptionLabel {
            let availableWidth = max(80, bounds.width - 8 - 8 - 24 - 6)
            if abs(descriptionLabel.preferredMaxLayoutWidth - availableWidth) > 0.5 {
                descriptionLabel.preferredMaxLayoutWidth = availableWidth
            }
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
        syncHoverWithCursor(in: enclosingScrollView?.contentView)
    }

    func syncHoverWithCursor(in visibleClipView: NSClipView?) {
        setHovered(isCursorInsideBounds(in: visibleClipView))
    }

    private func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        applyAppearance()
    }

    override func mouseEntered(with event: NSEvent) {
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if openFileButton.frame.contains(point) {
            super.mouseDown(with: event)
            return
        }
        isPressed = bounds.contains(point)
        applyAppearance()
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(point) && !openFileButton.frame.contains(point)
        if isPressed != inside {
            isPressed = inside
            applyAppearance()
        }
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        applyAppearance()
        guard wasPressed else { return }
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) && !openFileButton.frame.contains(point) {
            onInsert?(skill)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    override func accessibilityPerformPress() -> Bool {
        onInsert?(skill)
        return true
    }

    @objc private func openFileTapped() {
        onOpenFile?(skill.sourcePath)
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        nameLabel.textColor = PhasmColors.textPrimary
        descriptionLabel?.textColor = PhasmColors.textSecondary
        scopeBadge.refreshTheme()
        openFileButton.applyAppearance()
        if isPressed {
            layer?.backgroundColor = PhasmColors.selectedRow.resolvedCGColor(in: self)
        } else if isHovered {
            layer?.backgroundColor = PhasmColors.rowHover.resolvedCGColor(in: self)
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}

@MainActor
final class CapabilityMCPRowView: NSView, PhasmThemeRefreshable, AgentPanelHoverSyncable {
    var onOpenFile: ((URL) -> Void)?

    private let server: AgentMCPServerItem
    private let nameLabel = NSTextField(labelWithString: "")
    private let scopeBadge: PromptBadgePillView
    private let toolCountBadge: PromptBadgePillView?
    private let detailLabel: NSTextField?
    private let openConfigButton: PhasmHoverButton?
    private var trackingArea: NSTrackingArea?
    private var isHovered = false

    init(server: AgentMCPServerItem) {
        self.server = server
        self.scopeBadge = PromptBadgePillView(text: server.scope.displayLabel, tone: server.scope.badgeTone)

        if let toolCount = server.toolCount {
            let text = toolCount == 1 ? "1 tool" : "\(toolCount) tools"
            self.toolCountBadge = PromptBadgePillView(text: text, tone: .neutral)
        } else {
            self.toolCountBadge = nil
        }

        if let detail = server.detail, !detail.isEmpty {
            let label = NSTextField(labelWithString: detail)
            label.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
            label.lineBreakMode = .byTruncatingTail
            label.usesSingleLineMode = true
            label.translatesAutoresizingMaskIntoConstraints = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            self.detailLabel = label
        } else {
            self.detailLabel = nil
        }

        var isDir: ObjCBool = false
        let canOpenFile =
            FileManager.default.fileExists(atPath: server.sourcePath.path, isDirectory: &isDir)
            && !isDir.boolValue
        if canOpenFile {
            let button = PhasmHoverButton(
                symbolName: "doc.text",
                pointSize: 11.5,
                weight: .regular,
                cornerRadius: PhasmRadius.s,
                toolTip: "Open config"
            )
            self.openConfigButton = button
        } else {
            self.openConfigButton = nil
        }

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.masksToBounds = true
        toolTip = server.sourcePath.path

        nameLabel.stringValue = server.name
        nameLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.usesSingleLineMode = true
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        var headerViews: [NSView] = [nameLabel, scopeBadge]
        if let toolCountBadge {
            headerViews.append(toolCountBadge)
        }
        let headerRow = NSStackView(views: headerViews)
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 6
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        addSubview(headerRow)

        var constraints: [NSLayoutConstraint] = [
            headerRow.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            headerRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
        ]

        if let openConfigButton {
            openConfigButton.target = self
            openConfigButton.action = #selector(openConfigTapped)
            openConfigButton.setAccessibilityLabel("Open \(server.name) config")
            addSubview(openConfigButton)
            constraints.append(contentsOf: [
                headerRow.trailingAnchor.constraint(lessThanOrEqualTo: openConfigButton.leadingAnchor, constant: -8),
                openConfigButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                openConfigButton.centerYAnchor.constraint(equalTo: centerYAnchor),
                openConfigButton.widthAnchor.constraint(equalToConstant: 24),
                openConfigButton.heightAnchor.constraint(equalToConstant: 24),
            ])
        } else {
            constraints.append(
                headerRow.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8)
            )
        }

        if let detailLabel {
            addSubview(detailLabel)
            constraints.append(contentsOf: [
                detailLabel.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 3),
                detailLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                detailLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            ])
            if let openConfigButton {
                constraints.append(
                    detailLabel.trailingAnchor.constraint(lessThanOrEqualTo: openConfigButton.leadingAnchor, constant: -8)
                )
            } else {
                constraints.append(
                    detailLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8)
                )
            }
        } else {
            constraints.append(
                headerRow.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
            )
        }

        NSLayoutConstraint.activate(constraints)
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
        syncHoverWithCursor(in: enclosingScrollView?.contentView)
    }

    func syncHoverWithCursor(in visibleClipView: NSClipView?) {
        setHovered(isCursorInsideBounds(in: visibleClipView))
    }

    private func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        applyAppearance()
    }

    override func mouseEntered(with event: NSEvent) {
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    @objc private func openConfigTapped() {
        onOpenFile?(server.sourcePath)
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        nameLabel.textColor = PhasmColors.textPrimary
        detailLabel?.textColor = PhasmColors.textSecondary
        scopeBadge.refreshTheme()
        toolCountBadge?.refreshTheme()
        openConfigButton?.applyAppearance()
        layer?.backgroundColor =
            isHovered
            ? PhasmColors.rowHover.resolvedCGColor(in: self)
            : NSColor.clear.cgColor
    }
}

import AppKit
import ImageIO
import UniformTypeIdentifiers

@MainActor
private func defaultOpenButtonTitle(for url: URL) -> String {
    if let appURL = NSWorkspace.shared.urlForApplication(toOpen: url) {
        let name = appURL.deletingPathExtension().lastPathComponent
        if !name.isEmpty {
            return "Open in \(name)"
        }
    }
    return "Open in Default App"
}

private func formattedFileSize(for url: URL) -> String? {
    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
        return nil
    }
    return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
}

private func imagePixelDimensions(for url: URL, image: NSImage) -> (width: Int, height: Int)? {
    if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
       let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
       let width = props[kCGImagePropertyPixelWidth] as? Int,
       let height = props[kCGImagePropertyPixelHeight] as? Int,
       width > 0, height > 0 {
        return (width, height)
    }
    if let largestRep = image.representations
        .compactMap({ $0 as? NSBitmapImageRep })
        .max(by: { ($0.pixelsWide * $0.pixelsHigh) < ($1.pixelsWide * $1.pixelsHigh) }),
       largestRep.pixelsWide > 0, largestRep.pixelsHigh > 0 {
        return (largestRep.pixelsWide, largestRep.pixelsHigh)
    }
    let width = Int(round(image.size.width))
    let height = Int(round(image.size.height))
    return (width > 0 && height > 0) ? (width, height) : nil
}

// MARK: - Image Preview

@MainActor
final class EditorImagePreviewView: NSView, PhasmThemeRefreshable {
    static let toolbarHeight: CGFloat = 36

    private enum ZoomMode: Equatable {
        case fit
        case scale(CGFloat)
    }

    private static let zoomSteps: [CGFloat] = [0.1, 0.25, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0, 8.0]
    private static let canvasPadding: CGFloat = 24

    private let scrollView = NSScrollView()
    private let clipView = CenteredImageClipView()
    private let canvasDocumentView = NSView()
    private let checkerboardView = ImageCheckerboardView()
    private let imageView = NSImageView()

    private let toolbarView = NSView()
    private let toolbarSeparator = PhasmHairlineView(orientation: .horizontal)
    private let metadataLabel = NSTextField(labelWithString: "")
    private let controlsStack = NSStackView()
    private let zoomOutButton = PhasmPillButton(
        title: "−",
        fontSize: 12,
        cornerRadius: PhasmRadius.xs,
        horizontalPadding: 7,
        verticalPadding: 2,
        toolTip: "Zoom Out"
    )
    private let zoomPercentButton = PhasmPillButton(
        title: "100%",
        fontSize: 11,
        cornerRadius: PhasmRadius.xs,
        horizontalPadding: 7,
        verticalPadding: 2,
        toolTip: "Actual Size (100%)"
    )
    private let zoomInButton = PhasmPillButton(
        title: "+",
        fontSize: 12,
        cornerRadius: PhasmRadius.xs,
        horizontalPadding: 7,
        verticalPadding: 2,
        toolTip: "Zoom In"
    )
    private let fitButton = PhasmPillButton(
        title: "Fit",
        fontSize: 11,
        cornerRadius: PhasmRadius.xs,
        horizontalPadding: 8,
        verticalPadding: 2,
        toolTip: "Fit to Window"
    )
    private let actionDivider = PhasmHairlineView(orientation: .vertical)
    private let openDefaultButton = PhasmPillButton(
        title: "Open in Default App",
        symbolName: "arrow.up.forward.app",
        lucideName: "external-link",
        iconSize: 11,
        fontSize: 11,
        cornerRadius: PhasmRadius.xs,
        horizontalPadding: 8,
        verticalPadding: 2
    )
    private let revealFinderButton = PhasmPillButton(
        title: "Reveal in Finder",
        symbolName: "folder",
        lucideName: "folder",
        iconSize: 11,
        fontSize: 11,
        cornerRadius: PhasmRadius.xs,
        horizontalPadding: 8,
        verticalPadding: 2
    )

    private var fileURL: URL?
    private var currentImage: NSImage?
    private var baseDisplaySize: NSSize = .zero
    private var zoomMode: ZoomMode = .fit
    private var isUpdatingImageLayout = false
    private var lastFittedViewportSize: NSSize = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        setupViews()
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(url: URL, image: NSImage, resetZoom: Bool = true) {
        fileURL = url
        currentImage = image
        imageView.image = image

        let pixelDims = imagePixelDimensions(for: url, image: image)
        if image.size.width > 0, image.size.height > 0 {
            baseDisplaySize = image.size
        } else if let pixelDims {
            baseDisplaySize = NSSize(width: pixelDims.width, height: pixelDims.height)
        } else {
            baseDisplaySize = NSSize(width: 128, height: 128)
        }

        if resetZoom {
            zoomMode = .fit
        }

        var parts: [String] = []
        if let pixelDims {
            parts.append("\(pixelDims.width) × \(pixelDims.height) px")
        }
        if let sizeString = formattedFileSize(for: url) {
            parts.append(sizeString)
        }
        let ext = url.pathExtension.uppercased()
        if !ext.isEmpty {
            parts.append(ext)
        }
        metadataLabel.stringValue = parts.joined(separator: " · ")

        openDefaultButton.title = defaultOpenButtonTitle(for: url)
        openDefaultButton.invalidateIntrinsicContentSize()
        lastFittedViewportSize = .zero
        applyAppearance()
        updateImageLayout()
    }

    override func layout() {
        super.layout()
        guard zoomMode == .fit, !isUpdatingImageLayout else { return }
        let viewport = scrollView.contentSize
        guard viewport != lastFittedViewportSize else { return }
        updateImageLayout()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func setupViews() {
        clipView.drawsBackground = false
        scrollView.contentView = clipView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        canvasDocumentView.wantsLayer = true
        checkerboardView.wantsLayer = true
        checkerboardView.layer?.borderWidth = 1
        checkerboardView.layer?.cornerRadius = 2
        checkerboardView.layer?.masksToBounds = true

        imageView.imageScaling = .scaleAxesIndependently
        imageView.imageAlignment = .alignCenter
        imageView.animates = true

        checkerboardView.addSubview(imageView)
        canvasDocumentView.addSubview(checkerboardView)
        scrollView.documentView = canvasDocumentView

        toolbarView.wantsLayer = true
        toolbarView.translatesAutoresizingMaskIntoConstraints = false

        metadataLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        metadataLabel.lineBreakMode = .byTruncatingTail
        metadataLabel.translatesAutoresizingMaskIntoConstraints = false
        metadataLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        zoomOutButton.target = self
        zoomOutButton.action = #selector(zoomOutTapped)
        zoomPercentButton.target = self
        zoomPercentButton.action = #selector(actualSizeTapped)
        zoomInButton.target = self
        zoomInButton.action = #selector(zoomInTapped)
        fitButton.target = self
        fitButton.action = #selector(fitTapped)
        openDefaultButton.target = self
        openDefaultButton.action = #selector(openInDefaultAppTapped)
        revealFinderButton.target = self
        revealFinderButton.action = #selector(revealInFinderTapped)

        controlsStack.orientation = .horizontal
        controlsStack.alignment = .centerY
        controlsStack.spacing = PhasmSpacing.xs
        controlsStack.translatesAutoresizingMaskIntoConstraints = false
        controlsStack.setContentHuggingPriority(.required, for: .horizontal)
        controlsStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        controlsStack.addArrangedSubview(zoomOutButton)
        controlsStack.addArrangedSubview(zoomPercentButton)
        controlsStack.addArrangedSubview(zoomInButton)
        controlsStack.addArrangedSubview(fitButton)
        controlsStack.addArrangedSubview(actionDivider)
        controlsStack.addArrangedSubview(openDefaultButton)
        controlsStack.addArrangedSubview(revealFinderButton)
        controlsStack.setCustomSpacing(PhasmSpacing.s, after: fitButton)
        controlsStack.setCustomSpacing(PhasmSpacing.s, after: actionDivider)

        toolbarView.addSubview(toolbarSeparator)
        toolbarView.addSubview(metadataLabel)
        toolbarView.addSubview(controlsStack)

        addSubview(scrollView)
        addSubview(toolbarView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: toolbarView.topAnchor),

            toolbarView.leadingAnchor.constraint(equalTo: leadingAnchor),
            toolbarView.trailingAnchor.constraint(equalTo: trailingAnchor),
            toolbarView.bottomAnchor.constraint(equalTo: bottomAnchor),
            toolbarView.heightAnchor.constraint(equalToConstant: Self.toolbarHeight),

            toolbarSeparator.topAnchor.constraint(equalTo: toolbarView.topAnchor),
            toolbarSeparator.leadingAnchor.constraint(equalTo: toolbarView.leadingAnchor),
            toolbarSeparator.trailingAnchor.constraint(equalTo: toolbarView.trailingAnchor),

            metadataLabel.leadingAnchor.constraint(equalTo: toolbarView.leadingAnchor, constant: PhasmSpacing.sm),
            metadataLabel.trailingAnchor.constraint(lessThanOrEqualTo: controlsStack.leadingAnchor, constant: -PhasmSpacing.sm),
            metadataLabel.centerYAnchor.constraint(equalTo: toolbarView.centerYAnchor),

            actionDivider.heightAnchor.constraint(equalToConstant: 16),

            controlsStack.trailingAnchor.constraint(equalTo: toolbarView.trailingAnchor, constant: -PhasmSpacing.sm),
            controlsStack.centerYAnchor.constraint(equalTo: toolbarView.centerYAnchor),
        ])
    }

    private func currentEffectiveScale() -> CGFloat {
        switch zoomMode {
        case .scale(let scale):
            return scale
        case .fit:
            guard baseDisplaySize.width > 0, baseDisplaySize.height > 0 else { return 1.0 }
            let viewport = scrollView.contentSize
            let availWidth = max(32, viewport.width - Self.canvasPadding * 2)
            let availHeight = max(32, viewport.height - Self.canvasPadding * 2)
            let fitScale = min(availWidth / baseDisplaySize.width, availHeight / baseDisplaySize.height)
            return min(1.0, max(0.05, fitScale))
        }
    }

    private func updateImageLayout() {
        guard !isUpdatingImageLayout, baseDisplaySize.width > 0, baseDisplaySize.height > 0 else { return }
        isUpdatingImageLayout = true
        defer { isUpdatingImageLayout = false }

        if zoomMode == .fit {
            lastFittedViewportSize = scrollView.contentSize
        } else {
            lastFittedViewportSize = .zero
        }
        let scale = currentEffectiveScale()
        let scaledWidth = max(1, round(baseDisplaySize.width * scale))
        let scaledHeight = max(1, round(baseDisplaySize.height * scale))
        let padding = Self.canvasPadding

        let docWidth = scaledWidth + padding * 2
        let docHeight = scaledHeight + padding * 2
        canvasDocumentView.frame = NSRect(x: 0, y: 0, width: docWidth, height: docHeight)
        checkerboardView.frame = NSRect(x: padding, y: padding, width: scaledWidth, height: scaledHeight)
        imageView.frame = checkerboardView.bounds

        let percent = max(1, Int(round(scale * 100)))
        zoomPercentButton.title = "\(percent)%"
        zoomPercentButton.invalidateIntrinsicContentSize()
        zoomPercentButton.refreshTheme()
        fitButton.isEnabled = (zoomMode != .fit)

        clipView.needsLayout = true
        clipView.layoutSubtreeIfNeeded()
        scrollView.reflectScrolledClipView(clipView)
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: self)
        toolbarView.layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: toolbarView)
        metadataLabel.textColor = PhasmColors.textSecondary
        checkerboardView.layer?.borderColor = PhasmColors.panelBorder.resolvedCGColor(in: checkerboardView)
        checkerboardView.needsDisplay = true
        toolbarSeparator.refreshTheme()
        actionDivider.refreshTheme()
        for button in [zoomOutButton, zoomPercentButton, zoomInButton, fitButton, openDefaultButton, revealFinderButton] {
            button.refreshTheme()
        }
    }

    @objc private func zoomOutTapped() {
        let current = currentEffectiveScale()
        let next = Self.zoomSteps.last(where: { $0 < current - 0.01 }) ?? Self.zoomSteps.first ?? 0.1
        zoomMode = .scale(next)
        updateImageLayout()
    }

    @objc private func zoomInTapped() {
        let current = currentEffectiveScale()
        let next = Self.zoomSteps.first(where: { $0 > current + 0.01 }) ?? Self.zoomSteps.last ?? 8.0
        zoomMode = .scale(next)
        updateImageLayout()
    }

    @objc private func actualSizeTapped() {
        zoomMode = .scale(1.0)
        updateImageLayout()
    }

    @objc private func fitTapped() {
        zoomMode = .fit
        updateImageLayout()
    }

    @objc private func openInDefaultAppTapped() {
        guard let fileURL else { return }
        NSWorkspace.shared.open(fileURL)
    }

    @objc private func revealInFinderTapped() {
        guard let fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }
}

@MainActor
private final class CenteredImageClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let documentView else { return rect }
        let docFrame = documentView.frame
        if docFrame.width < rect.width {
            rect.origin.x = round((docFrame.width - rect.width) / 2.0)
        }
        if docFrame.height < rect.height {
            rect.origin.y = round((docFrame.height - rect.height) / 2.0)
        }
        return rect
    }
}

@MainActor
private final class ImageCheckerboardView: NSView {
    private static let tileSize: CGFloat = 8
    private static let darkPatternColor: NSColor = makePatternColor(isDark: true)
    private static let lightPatternColor: NSColor = makePatternColor(isDark: false)

    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let patternColor = isDark ? Self.darkPatternColor : Self.lightPatternColor
        NSGraphicsContext.current?.patternPhase = .zero
        patternColor.setFill()
        dirtyRect.fill()
    }

    private static func makePatternColor(isDark: Bool) -> NSColor {
        let size = tileSize * 2
        let lightSquare = isDark
            ? NSColor(srgbRed: 0.19, green: 0.19, blue: 0.21, alpha: 1)
            : NSColor(srgbRed: 0.94, green: 0.94, blue: 0.96, alpha: 1)
        let darkSquare = isDark
            ? NSColor(srgbRed: 0.13, green: 0.13, blue: 0.15, alpha: 1)
            : NSColor(srgbRed: 0.85, green: 0.85, blue: 0.88, alpha: 1)

        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            lightSquare.setFill()
            rect.fill()
            darkSquare.setFill()
            NSRect(x: tileSize, y: 0, width: tileSize, height: tileSize).fill()
            NSRect(x: 0, y: tileSize, width: tileSize, height: tileSize).fill()
            return true
        }
        return NSColor(patternImage: image)
    }
}

// MARK: - Binary / Unsupported Fallback

@MainActor
final class EditorBinaryFallbackView: NSView, PhasmThemeRefreshable {
    private let cardView = NSView()
    private let stack = NSStackView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let captionLabel = NSTextField(labelWithString: "This file cannot be displayed in the text editor.")
    private let buttonStack = NSStackView()
    private let openDefaultButton = PhasmPillButton(
        title: "Open in Default App",
        symbolName: "arrow.up.forward.app",
        lucideName: "external-link",
        iconSize: 12,
        fontSize: 12,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 12,
        verticalPadding: 5
    )
    private let revealFinderButton = PhasmPillButton(
        title: "Reveal in Finder",
        symbolName: "folder",
        lucideName: "folder",
        iconSize: 12,
        fontSize: 12,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 12,
        verticalPadding: 5
    )

    private var fileURL: URL?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        setupViews()
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(url: URL) {
        fileURL = url

        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 64, height: 64)
        iconView.image = icon

        titleLabel.stringValue = url.lastPathComponent

        var subtitleParts: [String] = []
        let ext = url.pathExtension
        if !ext.isEmpty, let utType = UTType(filenameExtension: ext), let desc = utType.localizedDescription, !desc.isEmpty {
            subtitleParts.append(desc)
        } else if !ext.isEmpty {
            subtitleParts.append("\(ext.uppercased()) File")
        } else {
            subtitleParts.append("Binary File")
        }
        if let sizeString = formattedFileSize(for: url) {
            subtitleParts.append(sizeString)
        }
        subtitleLabel.stringValue = subtitleParts.joined(separator: " · ")

        openDefaultButton.title = defaultOpenButtonTitle(for: url)
        openDefaultButton.invalidateIntrinsicContentSize()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func setupViews() {
        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = PhasmRadius.l
        cardView.layer?.borderWidth = 1
        cardView.translatesAutoresizingMaskIntoConstraints = false

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.alignment = .center
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        captionLabel.font = .systemFont(ofSize: 12, weight: .regular)
        captionLabel.alignment = .center
        captionLabel.lineBreakMode = .byWordWrapping
        captionLabel.maximumNumberOfLines = 2
        captionLabel.translatesAutoresizingMaskIntoConstraints = false

        openDefaultButton.target = self
        openDefaultButton.action = #selector(openInDefaultAppTapped)

        revealFinderButton.target = self
        revealFinderButton.action = #selector(revealInFinderTapped)

        buttonStack.orientation = .horizontal
        buttonStack.alignment = .centerY
        buttonStack.spacing = PhasmSpacing.s
        buttonStack.translatesAutoresizingMaskIntoConstraints = false
        buttonStack.addArrangedSubview(openDefaultButton)
        buttonStack.addArrangedSubview(revealFinderButton)

        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = PhasmSpacing.xs
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(iconView)
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(subtitleLabel)
        stack.addArrangedSubview(captionLabel)
        stack.addArrangedSubview(buttonStack)

        stack.setCustomSpacing(PhasmSpacing.sm, after: iconView)
        stack.setCustomSpacing(PhasmSpacing.s, after: subtitleLabel)
        stack.setCustomSpacing(PhasmSpacing.m, after: captionLabel)

        cardView.addSubview(stack)
        addSubview(cardView)

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 64),
            iconView.heightAnchor.constraint(equalToConstant: 64),

            stack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: PhasmSpacing.l),
            stack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -PhasmSpacing.l),
            stack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: PhasmSpacing.xl),
            stack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -PhasmSpacing.xl),

            cardView.centerXAnchor.constraint(equalTo: centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: centerYAnchor),
            cardView.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
            cardView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: PhasmSpacing.l),
            cardView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -PhasmSpacing.l),
        ])
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: self)
        cardView.layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: cardView)
        cardView.layer?.borderColor = PhasmColors.panelBorder.resolvedCGColor(in: cardView)
        titleLabel.textColor = PhasmColors.textPrimary
        subtitleLabel.textColor = PhasmColors.textSecondary
        captionLabel.textColor = PhasmColors.textTertiary
        openDefaultButton.refreshTheme()
        revealFinderButton.refreshTheme()
    }

    @objc private func openInDefaultAppTapped() {
        guard let fileURL else { return }
        NSWorkspace.shared.open(fileURL)
    }

    @objc private func revealInFinderTapped() {
        guard let fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }
}

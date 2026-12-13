import AppKit
import PhasmCore
import QuartzCore

@MainActor
protocol PhasmThemeRefreshable: AnyObject {
    func refreshTheme()
}

@MainActor
func refreshPhasmThemeHierarchy(in rootView: NSView?) {
    guard let rootView else { return }
    if let refreshable = rootView as? PhasmThemeRefreshable {
        refreshable.refreshTheme()
    }
    rootView.needsDisplay = true
    for subview in rootView.subviews {
        refreshPhasmThemeHierarchy(in: subview)
    }
}

@MainActor
enum PhasmFloatingPanelPositioner {
    static func clampedOrigin(
        desiredOrigin: NSPoint,
        panelSize: NSSize,
        screen: NSScreen?,
        margin: CGFloat = 16
    ) -> NSPoint {
        guard let visibleFrame = (screen ?? NSScreen.main)?.visibleFrame else {
            return desiredOrigin
        }
        let minX = visibleFrame.minX + margin
        let maxX = max(minX, visibleFrame.maxX - panelSize.width - margin)
        let minY = visibleFrame.minY + margin
        let maxY = max(minY, visibleFrame.maxY - panelSize.height - margin)
        return NSPoint(
            x: min(max(desiredOrigin.x, minX), maxX),
            y: min(max(desiredOrigin.y, minY), maxY)
        )
    }

    static func position(
        _ panel: NSWindow,
        relativeTo parentWindow: NSWindow?,
        topOffset: CGFloat? = nil,
        margin: CGFloat = 16
    ) {
        guard let parentWindow else {
            panel.center()
            return
        }
        let parentFrame = parentWindow.frame
        let panelSize = panel.frame.size
        let desiredX = parentFrame.midX - (panelSize.width / 2)
        let desiredY: CGFloat
        if let topOffset {
            desiredY = parentFrame.maxY - panelSize.height - topOffset
        } else {
            desiredY = parentFrame.midY - (panelSize.height / 2)
        }
        let targetScreen = parentWindow.screen ?? panel.screen ?? NSScreen.main
        let origin = clampedOrigin(
            desiredOrigin: NSPoint(x: desiredX, y: desiredY),
            panelSize: panelSize,
            screen: targetScreen,
            margin: margin
        )
        panel.setFrameOrigin(origin)
    }
}

enum PhasmSpacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let sm: CGFloat = 12
    static let m: CGFloat = 16
    static let l: CGFloat = 24
    static let xl: CGFloat = 32
}

enum PhasmRadius {
    static let xs: CGFloat = 4
    static let s: CGFloat = 6
    static let m: CGFloat = 8
    static let l: CGFloat = 12
}

enum PhasmDesign {
    static let titlebarHeight: CGFloat = 40
    static let toolRailWidth: CGFloat = 44
    static let defaultSidebarWidth: CGFloat = 260
    static let pathBarHeight: CGFloat = 30
    static let tabPillHeight: CGFloat = 26
    static let collapsedTabsLeadingInset: CGFloat = 36
}

@MainActor
enum PhasmColors {
    static var activePalette: PhasmColorPalette?

    static var mainBackground: NSColor {
        if let hex = activePalette?.background, let color = NSColor.phasmHex(hex) {
            return color
        }
        return dynamic(
            dark: NSColor(srgbRed: 0.0784, green: 0.0784, blue: 0.0863, alpha: 1),
            light: NSColor(srgbRed: 0.9804, green: 0.9804, blue: 0.9804, alpha: 1)
        )
    }

    static var elevatedSurface: NSColor {
        if let hex = activePalette?.elevatedBackground, let color = NSColor.phasmHex(hex) {
            return color
        }
        return dynamic(
            dark: NSColor(srgbRed: 0.1020, green: 0.1020, blue: 0.1137, alpha: 1),
            light: NSColor(srgbRed: 0.9529, green: 0.9529, blue: 0.9608, alpha: 1)
        )
    }

    static var sidebarOverlay: NSColor {
        if let hex = activePalette?.elevatedBackground, let color = NSColor.phasmHex(hex) {
            return color.withAlphaComponent(0.75)
        }
        return dynamic(
            dark: NSColor(srgbRed: 0.14, green: 0.15, blue: 0.17, alpha: 0.38),
            light: NSColor(srgbRed: 0.95, green: 0.95, blue: 0.97, alpha: 0.28)
        )
    }

    static var pillFill: NSColor {
        dynamic(
            dark: NSColor.white.withAlphaComponent(0.08),
            light: NSColor.black.withAlphaComponent(0.06)
        )
    }

    static var pillHover: NSColor {
        dynamic(
            dark: NSColor.white.withAlphaComponent(0.11),
            light: NSColor.black.withAlphaComponent(0.09)
        )
    }

    static var rowHover: NSColor {
        dynamic(
            dark: NSColor.white.withAlphaComponent(0.06),
            light: NSColor.black.withAlphaComponent(0.04)
        )
    }

    static var selectedRow: NSColor {
        dynamic(
            dark: NSColor.white.withAlphaComponent(0.10),
            light: NSColor.black.withAlphaComponent(0.08)
        )
    }

    static var tabActive: NSColor {
        dynamic(
            dark: NSColor.white.withAlphaComponent(0.09),
            light: NSColor.black.withAlphaComponent(0.08)
        )
    }

    static var tabHover: NSColor {
        dynamic(
            dark: NSColor.white.withAlphaComponent(0.05),
            light: NSColor.black.withAlphaComponent(0.04)
        )
    }

    static var pillBorder: NSColor {
        dynamic(
            dark: NSColor.white.withAlphaComponent(0.09),
            light: NSColor.black.withAlphaComponent(0.09)
        )
    }

    static var panelBorder: NSColor {
        dynamic(
            dark: NSColor.white.withAlphaComponent(0.10),
            light: NSColor.black.withAlphaComponent(0.10)
        )
    }

    static var hairline: NSColor {
        dynamic(
            dark: NSColor.white.withAlphaComponent(0.08),
            light: NSColor.black.withAlphaComponent(0.08)
        )
    }

    static var focusBorder: NSColor {
        dynamic(
            dark: NSColor.white.withAlphaComponent(0.18),
            light: NSColor.black.withAlphaComponent(0.20)
        )
    }

    static var selectedLineHighlight: NSColor {
        if let hex = activePalette?.selectionBackground, let color = NSColor.phasmHex(hex) {
            return color.withAlphaComponent(0.30)
        }
        return dynamic(
            dark: NSColor.white.withAlphaComponent(0.04),
            light: NSColor.black.withAlphaComponent(0.04)
        )
    }

    static var bracketMatchHighlight: NSColor {
        if let hex = activePalette?.accent, let color = NSColor.phasmHex(hex) {
            return color.withAlphaComponent(0.28)
        }
        return dynamic(
            dark: NSColor.white.withAlphaComponent(0.16),
            light: NSColor.black.withAlphaComponent(0.12)
        )
    }

    static var findMatchHighlight: NSColor {
        dynamic(
            dark: NSColor(srgbRed: 0.9843, green: 0.7490, blue: 0.1412, alpha: 0.22),
            light: NSColor(srgbRed: 0.9451, green: 0.6745, blue: 0.0588, alpha: 0.26)
        )
    }

    static var findActiveMatchHighlight: NSColor {
        dynamic(
            dark: NSColor(srgbRed: 0.9843, green: 0.5725, blue: 0.0863, alpha: 0.50),
            light: NSColor(srgbRed: 0.9451, green: 0.5333, blue: 0.0471, alpha: 0.48)
        )
    }

    static var textPrimary: NSColor {
        if let hex = activePalette?.foreground, let color = NSColor.phasmHex(hex) {
            return color
        }
        return dynamic(
            dark: NSColor(srgbRed: 0.9490, green: 0.9490, blue: 0.9608, alpha: 1),
            light: NSColor(srgbRed: 0.1020, green: 0.1020, blue: 0.1137, alpha: 1)
        )
    }

    static var textSecondary: NSColor {
        if let hex = activePalette?.secondaryForeground, let color = NSColor.phasmHex(hex) {
            return color
        }
        return dynamic(
            dark: NSColor(srgbRed: 0.5569, green: 0.5647, blue: 0.5961, alpha: 1),
            light: NSColor(srgbRed: 0.4196, green: 0.4275, blue: 0.4588, alpha: 1)
        )
    }

    static var textTertiary: NSColor {
        if let hex = activePalette?.tertiaryForeground, let color = NSColor.phasmHex(hex) {
            return color
        }
        return dynamic(
            dark: NSColor(srgbRed: 0.3686, green: 0.3765, blue: 0.4078, alpha: 1),
            light: NSColor(srgbRed: 0.5961, green: 0.6039, blue: 0.6353, alpha: 1)
        )
    }

    static var runningGreen: NSColor {
        NSColor(srgbRed: 0.2902, green: 0.8706, blue: 0.5020, alpha: 1) // #4ADE80
    }

    static var bellAmber: NSColor {
        NSColor(srgbRed: 0.9843, green: 0.7490, blue: 0.1412, alpha: 1) // #FBBF24
    }

    static var gitModified: NSColor {
        NSColor(srgbRed: 0.8980, green: 0.6627, blue: 0.2353, alpha: 1) // #E5A93C
    }

    static var gitAdded: NSColor {
        NSColor(srgbRed: 0.2902, green: 0.8706, blue: 0.5020, alpha: 1) // #4ADE80
    }

    static var gitDeleted: NSColor {
        NSColor(srgbRed: 0.9725, green: 0.4431, blue: 0.4431, alpha: 1) // #F87171
    }

    static var accentBlue: NSColor {
        if let hex = activePalette?.accent, let color = NSColor.phasmHex(hex) {
            return color
        }
        return NSColor(srgbRed: 0.3059, green: 0.5569, blue: 0.9686, alpha: 1) // #4E8EF7
    }

    static var folderNeutral: NSColor {
        dynamic(
            dark: NSColor(srgbRed: 0.6118, green: 0.6392, blue: 0.6863, alpha: 1), // #9CA3AF
            light: NSColor(srgbRed: 0.4196, green: 0.4275, blue: 0.4588, alpha: 1)
        )
    }

    static func agentStatusColor(for status: AgentSessionStatus) -> NSColor {
        switch status {
        case .working:
            return runningGreen
        case .needsInput:
            return bellAmber
        case .done:
            return accentBlue
        case .error:
            return gitDeleted
        case .idle:
            return textTertiary
        }
    }

    static func agentBrandColor(for kind: AgentResumeKind) -> NSColor {
        switch kind {
        case .claude:
            return NSColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 1.0)
        case .codex:
            return NSColor(srgbRed: 0.063, green: 0.639, blue: 0.498, alpha: 1.0)
        case .agy:
            return NSColor(srgbRed: 0.306, green: 0.549, blue: 1.0, alpha: 1.0)
        case .opencode:
            return NSColor(srgbRed: 0.631, green: 0.631, blue: 0.667, alpha: 1.0)
        }
    }

    private static func dynamic(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .aqua ? light : dark
        }
    }
}

extension NSColor {
    static func phasmHex(_ hex: String) -> NSColor? {
        guard let (r, g, b) = PhasmColorPalette.rgbComponents(fromHex: hex) else {
            return nil
        }
        return NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1)
    }

    @MainActor
    func resolvedColor(for appearance: NSAppearance) -> NSColor {
        var resolved = self
        appearance.performAsCurrentDrawingAppearance {
            resolved = NSColor(cgColor: self.cgColor) ?? self
        }
        return resolved
    }

    @MainActor
    func resolvedColor(in view: NSView) -> NSColor {
        resolvedColor(for: view.effectiveAppearance)
    }

    @MainActor
    func resolvedCGColor(in view: NSView) -> CGColor {
        var resolved: CGColor = cgColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            resolved = self.cgColor
        }
        return resolved
    }
}

extension NSAlert {
    @MainActor
    func hideAppIcon() {
        icon = NSImage(size: .zero)
        layout()

        guard let contentView = window.contentView else { return }
        let imageViews = collectAlertImageViews(in: contentView)
        guard !imageViews.isEmpty else { return }

        for imageView in imageViews {
            imageView.isHidden = true
            imageView.image = nil

            for constraint in imageView.constraints where constraint.firstAttribute == .width || constraint.firstAttribute == .height {
                constraint.constant = 0
            }
        }

        if contentView.constraints.isEmpty {
            guard let topImageView = imageViews.first(where: { $0.superview === contentView }) else { return }
            let topInset = max(0, contentView.frame.height - topImageView.frame.maxY)
            let maxRemainingY = contentView.subviews
                .filter { !$0.isHidden }
                .map(\.frame.maxY)
                .max() ?? 0
            let targetHeight = maxRemainingY + topInset
            guard targetHeight > 0, targetHeight < contentView.frame.height else { return }

            let savedMasks = contentView.subviews.map { ($0, $0.autoresizingMask) }
            for subview in contentView.subviews {
                subview.autoresizingMask.remove(.minYMargin)
            }
            window.setContentSize(NSSize(width: contentView.frame.width, height: targetHeight))
            for (subview, mask) in savedMasks {
                subview.autoresizingMask = mask
            }
        } else {
            let verticalAttributes: Set<NSLayoutConstraint.Attribute> = [.top, .bottom, .firstBaseline, .lastBaseline]
            for constraint in contentView.constraints {
                let referencesImageView = imageViews.contains {
                    constraint.firstItem === $0 || constraint.secondItem === $0
                }
                guard referencesImageView else { continue }
                if verticalAttributes.contains(constraint.firstAttribute) || verticalAttributes.contains(constraint.secondAttribute) {
                    constraint.constant = 0
                }
            }
        }
    }

    @MainActor
    private func collectAlertImageViews(in root: NSView) -> [NSImageView] {
        var result: [NSImageView] = []
        for subview in root.subviews where subview !== accessoryView {
            if let imageView = subview as? NSImageView {
                result.append(imageView)
            } else {
                result.append(contentsOf: collectAlertImageViews(in: subview))
            }
        }
        return result
    }
}

@MainActor
final class PhasmHairlineView: NSView {
    enum Orientation {
        case horizontal
        case vertical
    }

    private let orientation: Orientation
    private var color: NSColor

    init(orientation: Orientation = .horizontal, color: NSColor = PhasmColors.hairline) {
        self.orientation = orientation
        self.color = color
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        applyColor()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        switch orientation {
        case .horizontal:
            return NSSize(width: NSView.noIntrinsicMetric, height: 1)
        case .vertical:
            return NSSize(width: 1, height: NSView.noIntrinsicMetric)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyColor()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    func setColor(_ newColor: NSColor) {
        color = newColor
        applyColor()
    }

    private func applyColor() {
        layer?.backgroundColor = color.resolvedCGColor(in: self)
    }
}

@MainActor
final class PhasmFrostedView: NSVisualEffectView {
    private let tintOverlay = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .sidebar
        blendingMode = .behindWindow
        state = .followsWindowActiveState

        tintOverlay.wantsLayer = true
        tintOverlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tintOverlay)

        NSLayoutConstraint.activate([
            tintOverlay.topAnchor.constraint(equalTo: topAnchor),
            tintOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            tintOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            tintOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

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
        tintOverlay.layer?.backgroundColor = PhasmColors.sidebarOverlay.resolvedCGColor(in: self)
    }
}

extension PhasmFrostedView: PhasmThemeRefreshable {
    func refreshTheme() {
        applyAppearance()
    }
}

@MainActor
class PhasmSplitView: NSSplitView {
    override var dividerThickness: CGFloat { 1 }
    override var dividerColor: NSColor { PhasmColors.hairline }
}

@MainActor
final class PhasmRoundedSelectionRowView: NSTableRowView {
    private let horizontalInset: CGFloat
    private let verticalInset: CGFloat
    private let topInset: CGFloat
    private let radius: CGFloat
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    init(
        horizontalInset: CGFloat = 6,
        verticalInset: CGFloat = 1,
        topInset: CGFloat = 0,
        cornerRadius: CGFloat = PhasmRadius.s
    ) {
        self.horizontalInset = horizontalInset
        self.verticalInset = verticalInset
        self.topInset = topInset
        self.radius = cornerRadius
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle {
        .normal
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let trackRect = contentBounds
        let options: NSTrackingArea.Options = topInset > 0
            ? [.mouseEnteredAndExited, .activeInActiveApp]
            : [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect]
        let area = NSTrackingArea(
            rect: trackRect,
            options: options,
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area

        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = trackRect.contains(point)
            if isHovered != inside {
                isHovered = inside
                needsDisplay = true
            }
        } else if isHovered {
            isHovered = false
            needsDisplay = true
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func drawBackground(in dirtyRect: NSRect) {
        guard !isSelected, isHovered else { return }
        drawPill(color: PhasmColors.rowHover)
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        drawPill(color: PhasmColors.selectedRow)
    }

    private var contentBounds: NSRect {
        guard topInset > 0 else { return bounds }
        var rect = bounds
        if isFlipped {
            rect.origin.y += topInset
        }
        rect.size.height = max(0, rect.size.height - topInset)
        return rect
    }

    private func drawPill(color: NSColor) {
        let rect = contentBounds.insetBy(dx: horizontalInset, dy: verticalInset)
        guard rect.width > 0, rect.height > 0 else { return }
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        color.setFill()
        path.fill()
    }
}

@MainActor
final class PhasmHoverButton: NSButton {
    var isActiveState = false {
        didSet {
            guard isActiveState != oldValue else { return }
            applyAppearance()
        }
    }

    var activeBackgroundColor: NSColor? {
        didSet { applyAppearance() }
    }

    var hoverBackgroundColor: NSColor? {
        didSet { applyAppearance() }
    }

    var normalTintColor: NSColor? {
        didSet { applyAppearance() }
    }

    var activeTintColor: NSColor? {
        didSet { applyAppearance() }
    }

    var showsLeftAccentBar = false {
        didSet {
            guard showsLeftAccentBar != oldValue else { return }
            applyAppearance()
        }
    }

    var accentBarColor: NSColor? {
        didSet { applyAppearance() }
    }

    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?
    private let leftAccentBarLayer = CALayer()

    init(
        symbolName: String? = nil,
        lucideName: String? = nil,
        iconSize: CGFloat = 14,
        pointSize: CGFloat = 13,
        weight: NSFont.Weight = .regular,
        title: String = "",
        cornerRadius: CGFloat = PhasmRadius.s,
        toolTip: String? = nil
    ) {
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        translatesAutoresizingMaskIntoConstraints = false
        self.toolTip = toolTip

        if let lucideName, let icon = PhasmIcons.lucide(lucideName, size: iconSize, fallbackSymbol: symbolName) {
            image = icon
            imageScaling = .scaleProportionallyDown
            imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            setAccessibilityLabel(toolTip ?? title)
        } else if let symbolName {
            image = NSImage(systemSymbolName: symbolName, accessibilityDescription: toolTip ?? title)
            symbolConfiguration = .init(pointSize: pointSize, weight: weight)
            imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        } else {
            imagePosition = .noImage
        }

        leftAccentBarLayer.isHidden = true
        layer?.addSublayer(leftAccentBarLayer)

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var isEnabled: Bool {
        didSet { applyAppearance() }
    }

    override func layout() {
        super.layout()
        let barWidth: CGFloat = 2
        let barHeight = min(16, max(10, bounds.height - 12))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        leftAccentBarLayer.frame = CGRect(
            x: 0,
            y: round((bounds.height - barHeight) / 2),
            width: barWidth,
            height: barHeight
        )
        leftAccentBarLayer.cornerRadius = barWidth / 2
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area

        if let window {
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
        isHovered = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyAppearance()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func applyAppearance() {
        let tint: NSColor
        if !isEnabled {
            tint = PhasmColors.textTertiary
        } else if isActiveState || isHovered {
            tint = activeTintColor ?? PhasmColors.textPrimary
        } else {
            tint = normalTintColor ?? PhasmColors.textSecondary
        }
        contentTintColor = tint

        let bg: NSColor
        if isActiveState {
            bg = activeBackgroundColor ?? PhasmColors.selectedRow
        } else if isHovered && isEnabled {
            bg = hoverBackgroundColor ?? PhasmColors.rowHover
        } else {
            bg = .clear
        }
        layer?.backgroundColor = bg.resolvedCGColor(in: self)

        let showBar = showsLeftAccentBar && isActiveState
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if showBar && leftAccentBarLayer.superlayer == nil {
            layer?.addSublayer(leftAccentBarLayer)
        }
        leftAccentBarLayer.isHidden = !showBar
        if showBar {
            leftAccentBarLayer.backgroundColor = (accentBarColor ?? PhasmColors.accentBlue).resolvedCGColor(in: self)
        }
        CATransaction.commit()
    }
}

@MainActor
final class PhasmPillButton: NSButton {
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?
    private let horizontalPadding: CGFloat
    private let verticalPadding: CGFloat

    init(
        title: String,
        symbolName: String? = nil,
        lucideName: String? = nil,
        iconSize: CGFloat = 13,
        symbolPointSize: CGFloat = 12,
        fontSize: CGFloat = 12,
        weight: NSFont.Weight = .medium,
        cornerRadius: CGFloat = PhasmRadius.m,
        horizontalPadding: CGFloat = 10,
        verticalPadding: CGFloat = 5,
        toolTip: String? = nil
    ) {
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        super.init(frame: .zero)
        self.title = title
        self.font = .systemFont(ofSize: fontSize, weight: weight)
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        self.toolTip = toolTip

        if let lucideName, let icon = PhasmIcons.lucide(lucideName, size: iconSize, fallbackSymbol: symbolName) {
            image = icon
            imageScaling = .scaleProportionallyDown
            imagePosition = .imageLeading
            imageHugsTitle = true
            setAccessibilityLabel(toolTip ?? title)
        } else if let symbolName {
            image = NSImage(systemSymbolName: symbolName, accessibilityDescription: toolTip ?? title)
            symbolConfiguration = .init(pointSize: symbolPointSize, weight: weight)
            imagePosition = .imageLeading
            imageHugsTitle = true
        } else {
            imagePosition = .noImage
        }

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(
            width: base.width + horizontalPadding * 2,
            height: max(22, base.height + verticalPadding * 2)
        )
    }

    override var isEnabled: Bool {
        didSet { applyAppearance() }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area

        if let window {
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
        isHovered = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyAppearance()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    fileprivate func applyAppearance() {
        let bg = (isHovered && isEnabled) ? PhasmColors.pillHover : PhasmColors.pillFill
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
        contentTintColor = isEnabled ? PhasmColors.textPrimary : PhasmColors.textTertiary

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: font ?? NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: isEnabled ? PhasmColors.textPrimary : PhasmColors.textTertiary,
                .paragraphStyle: paragraph,
            ]
        )
    }
}

@MainActor
final class PhasmHudPanelContainerView: NSVisualEffectView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        state = .active
        blendingMode = .behindWindow
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.l
        layer?.masksToBounds = true
        layer?.borderWidth = 1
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

    fileprivate func applyAppearance() {
        layer?.borderColor = PhasmColors.panelBorder.resolvedCGColor(in: self)
    }
}

@MainActor
class PhasmTitlebarDragView: NSView {
    var onSingleClick: (() -> Void)?
    var backgroundColor: NSColor? {
        didSet {
            if backgroundColor != nil {
                wantsLayer = true
            }
            applyBackgroundColor()
        }
    }
    var backgroundColorProvider: (@MainActor () -> NSColor?)? {
        didSet {
            if backgroundColorProvider != nil {
                wantsLayer = true
            }
            applyBackgroundColor()
        }
    }

    override var mouseDownCanMoveWindow: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyBackgroundColor()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            window?.performZoom(nil)
            return
        }
        onSingleClick?()
        window?.performDrag(with: event)
    }

    fileprivate func applyBackgroundColor() {
        let resolved = backgroundColorProvider?() ?? backgroundColor
        if let resolved {
            wantsLayer = true
            layer?.backgroundColor = resolved.resolvedCGColor(in: self)
        } else {
            layer?.backgroundColor = nil
        }
    }
}

@MainActor
final class PhasmWorkspaceStatusPillView: NSView {
    private let stack = NSStackView()
    private let workspaceLabel = NSTextField(labelWithString: "")
    private let branchIcon = NSImageView()
    private let branchLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)

        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

        workspaceLabel.font = font
        workspaceLabel.textColor = PhasmColors.textSecondary
        workspaceLabel.lineBreakMode = .byTruncatingTail
        workspaceLabel.setContentHuggingPriority(.required, for: .horizontal)

        branchIcon.image = PhasmIcons.lucide("git-branch", size: 10, fallbackSymbol: "arrow.triangle.branch")
        branchIcon.imageScaling = .scaleProportionallyDown
        branchIcon.contentTintColor = PhasmColors.textSecondary
        branchIcon.translatesAutoresizingMaskIntoConstraints = false

        branchLabel.font = font
        branchLabel.textColor = PhasmColors.textSecondary
        branchLabel.lineBreakMode = .byTruncatingTail
        branchLabel.setContentHuggingPriority(.required, for: .horizontal)

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 3
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(workspaceLabel)
        stack.addArrangedSubview(branchIcon)
        stack.addArrangedSubview(branchLabel)
        stack.setCustomSpacing(6, after: workspaceLabel)

        addSubview(stack)
        NSLayoutConstraint.activate([
            branchIcon.widthAnchor.constraint(equalToConstant: 10),
            branchIcon.heightAnchor.constraint(equalToConstant: 10),

            stack.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func update(workspaceName: String?, branchName: String?) {
        workspaceLabel.stringValue = workspaceName ?? ""

        if let branchName, !branchName.isEmpty {
            branchLabel.stringValue = branchName
            branchIcon.isHidden = false
            branchLabel.isHidden = false
        } else {
            branchLabel.stringValue = ""
            branchIcon.isHidden = true
            branchLabel.isHidden = true
        }
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.panelBorder.resolvedCGColor(in: self)
        workspaceLabel.textColor = PhasmColors.textSecondary
        branchLabel.textColor = PhasmColors.textSecondary
        branchIcon.contentTintColor = PhasmColors.textSecondary
    }
}

@MainActor
final class PhasmSelectablePathLabel: NSTextField, PhasmThemeRefreshable {
    var onRefreshTheme: (() -> Void)?
    private var preservedAttributedString: NSAttributedString?

    convenience init() {
        self.init(frame: .zero)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureDefaults()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureDefaults()
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override var stringValue: String {
        get { super.stringValue }
        set {
            preservedAttributedString = nil
            super.stringValue = newValue
        }
    }

    override var attributedStringValue: NSAttributedString {
        get { super.attributedStringValue }
        set {
            preservedAttributedString = newValue
            super.attributedStringValue = newValue
        }
    }

    func setAttributedPath(_ attributed: NSAttributedString, fallbackTextColor: NSColor) {
        preservedAttributedString = attributed
        textColor = fallbackTextColor
        if currentEditor() == nil || super.stringValue != attributed.string {
            super.attributedStringValue = attributed
        }
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        if let preservedAttributedString, super.stringValue == preservedAttributedString.string {
            super.attributedStringValue = preservedAttributedString
        }
    }

    func refreshTheme() {
        onRefreshTheme?()
    }

    private func configureDefaults() {
        isBezeled = false
        isBordered = false
        drawsBackground = false
        isEditable = false
        isSelectable = true
        allowsEditingTextAttributes = false
        focusRingType = .none
        alignment = .natural
        lineBreakMode = .byTruncatingMiddle
        cell?.wraps = false
        cell?.isScrollable = false
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
}

extension PhasmWorkspaceStatusPillView: PhasmThemeRefreshable {
    func refreshTheme() {
        applyAppearance()
    }
}

extension PhasmHairlineView: PhasmThemeRefreshable {
    func refreshTheme() {
        setColor(PhasmColors.hairline)
    }
}

extension PhasmHoverButton: PhasmThemeRefreshable {
    func refreshTheme() {
        applyAppearance()
    }
}

extension PhasmPillButton: PhasmThemeRefreshable {
    func refreshTheme() {
        applyAppearance()
    }
}

extension PhasmHudPanelContainerView: PhasmThemeRefreshable {
    func refreshTheme() {
        applyAppearance()
    }
}

extension PhasmTitlebarDragView: PhasmThemeRefreshable {
    func refreshTheme() {
        applyBackgroundColor()
    }
}

@MainActor
final class PhasmSurfaceView: NSView, PhasmThemeRefreshable {
    private let backgroundColorProvider: @MainActor () -> NSColor

    init(
        frame frameRect: NSRect = .zero,
        translatesAutoresizingMaskIntoConstraints: Bool = true,
        backgroundColor: @escaping @MainActor () -> NSColor
    ) {
        self.backgroundColorProvider = backgroundColor
        super.init(frame: frameRect)
        self.translatesAutoresizingMaskIntoConstraints = translatesAutoresizingMaskIntoConstraints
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
        layer?.backgroundColor = backgroundColorProvider().resolvedCGColor(in: self)
    }
}

@MainActor
final class PhasmFlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class PhasmThemedLabel: NSTextField, PhasmThemeRefreshable {
    enum Role {
        case primary
        case secondary
        case tertiary
    }

    private let role: Role

    init(
        text: String,
        size: CGFloat,
        weight: NSFont.Weight,
        role: Role,
        alignment: NSTextAlignment = .left,
        wraps: Bool = true,
        monospace: Bool = false
    ) {
        self.role = role
        super.init(frame: .zero)
        stringValue = text
        isEditable = false
        isSelectable = false
        isBezeled = false
        drawsBackground = false
        font = monospace
            ? .monospacedSystemFont(ofSize: size, weight: weight)
            : .systemFont(ofSize: size, weight: weight)
        self.alignment = alignment
        lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        maximumNumberOfLines = wraps ? 0 : 1
        translatesAutoresizingMaskIntoConstraints = false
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
        switch role {
        case .primary:
            textColor = PhasmColors.textPrimary
        case .secondary:
            textColor = PhasmColors.textSecondary
        case .tertiary:
            textColor = PhasmColors.textTertiary
        }
    }
}

@MainActor
final class AgentStatusIconView: NSView, PhasmThemeRefreshable {
    private static let pulseAnimationKey = "agentStatusPulse"

    private let imageView = NSImageView()
    private let pulseDotLayer = CALayer()
    private var status: AgentSessionStatus = .idle

    override var isHidden: Bool {
        didSet {
            updatePulseAnimation()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        imageView.imageScaling = .scaleProportionallyDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.isHidden = true
        addSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        pulseDotLayer.bounds = CGRect(x: 0, y: 0, width: 7, height: 7)
        pulseDotLayer.cornerRadius = 3.5
        pulseDotLayer.isHidden = true
        layer?.addSublayer(pulseDotLayer)

        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pulseDotLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updatePulseAnimation()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updatePulseAnimation()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updatePulseAnimation()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func configure(status: AgentSessionStatus, toolTip: String?) {
        self.status = status
        self.toolTip = toolTip

        switch status {
        case .idle:
            imageView.image = nil
            imageView.isHidden = true
            pulseDotLayer.isHidden = true
            isHidden = true
        case .working:
            imageView.image = nil
            imageView.isHidden = true
            pulseDotLayer.isHidden = false
            isHidden = false
        case .needsInput:
            pulseDotLayer.isHidden = true
            imageView.image = Self.symbolImage(named: "pause.circle.fill", description: "Needs Input")
            imageView.isHidden = false
            isHidden = false
        case .done:
            pulseDotLayer.isHidden = true
            imageView.image = Self.symbolImage(named: "checkmark.circle.fill", description: "Done")
            imageView.isHidden = false
            isHidden = false
        case .error:
            pulseDotLayer.isHidden = true
            imageView.image = Self.symbolImage(named: "exclamationmark.circle.fill", description: "Error")
            imageView.isHidden = false
            isHidden = false
        }

        refreshTheme()
        updatePulseAnimation()
    }

    func refreshTheme() {
        let color = PhasmColors.agentStatusColor(for: status)
        pulseDotLayer.backgroundColor = color.resolvedCGColor(in: self)
        imageView.contentTintColor = color
    }

    private func updatePulseAnimation() {
        let shouldAnimate = (status == .working) && (window != nil) && !isHidden && !isHiddenOrHasHiddenAncestor
        if shouldAnimate {
            guard pulseDotLayer.animation(forKey: Self.pulseAnimationKey) == nil else {
                return
            }
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 1.0
            pulse.toValue = 0.35
            pulse.duration = 1.0
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pulse.isRemovedOnCompletion = false
            pulseDotLayer.add(pulse, forKey: Self.pulseAnimationKey)
        } else {
            pulseDotLayer.removeAnimation(forKey: Self.pulseAnimationKey)
        }
    }

    private static func symbolImage(named name: String, description: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
        return NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(config)
    }
}

@MainActor
final class PhasmKeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PhasmCancelablePanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

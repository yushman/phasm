import AppKit
import QuartzCore

@MainActor
final class AgentPromptFABView: NSView, PhasmThemeRefreshable {
    static let buttonSize: CGFloat = 36

    private static let borderWidth: CGFloat = 1.5
    private static let borderSweepAnimationKey = "borderSweepRotation"

    var onTap: (() -> Void)?
    var isOpen: Bool = false {
        didSet {
            guard oldValue != isOpen else { return }
            updateOpenState()
        }
    }

    private let clipContainer = NSView()
    private let visualEffectView = NSVisualEffectView()
    private let tintView = NSView()
    private let iconView = NSImageView()
    private let borderContainerLayer = CALayer()
    private let borderGradientLayer = CAGradientLayer()
    private let borderMaskLayer = CAShapeLayer()
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.cornerRadius = Self.buttonSize / 2
        setAccessibilityElement(true)
        setAccessibilityRole(.button)

        setupViews()
        setupBorderSweepLayer()
        updateOpenState()
        applyAppearance(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.buttonSize, height: Self.buttonSize)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override var isHidden: Bool {
        didSet {
            updateBorderSweepAnimation()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBorderSweepAnimation()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateBorderSweepAnimation()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateBorderSweepAnimation()
    }

    override func layout() {
        super.layout()
        let radius = bounds.height > 0 ? bounds.height / 2 : Self.buttonSize / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = radius
        clipContainer.layer?.cornerRadius = radius
        if bounds.width > 0, bounds.height > 0 {
            layer?.shadowPath = CGPath(
                roundedRect: bounds,
                cornerWidth: radius,
                cornerHeight: radius,
                transform: nil
            )
            borderContainerLayer.frame = bounds
            let gradientSide = ceil(max(bounds.width, bounds.height) * 1.42)
            borderGradientLayer.bounds = CGRect(x: 0, y: 0, width: gradientSide, height: gradientSide)
            borderGradientLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            borderMaskLayer.frame = bounds
            let inset = Self.borderWidth / 2
            borderMaskLayer.path = CGPath(
                ellipseIn: bounds.insetBy(dx: inset, dy: inset),
                transform: nil
            )
        }
        CATransaction.commit()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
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

        if let window, !isHidden, alphaValue > 0.01 {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = bounds.contains(point)
            if isHovered != inside {
                isHovered = inside
                applyAppearance(animated: false)
            }
        } else if isHovered {
            isHovered = false
            applyAppearance(animated: false)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isHovered else { return }
        isHovered = true
        applyAppearance(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        guard isHovered else { return }
        isHovered = false
        applyAppearance(animated: true)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(point)
        if isPressed != inside {
            isPressed = inside
            applyAppearance(animated: true)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(point)
        if isPressed != inside {
            isPressed = inside
            applyAppearance(animated: true)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        if isPressed {
            isPressed = false
            applyAppearance(animated: true)
        }
        guard wasPressed else { return }
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) {
            onTap?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseUp(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance(animated: false)
    }

    override func accessibilityPerformPress() -> Bool {
        onTap?()
        return true
    }

    func refreshTheme() {
        applyAppearance(animated: false)
    }

    private func setupViews() {
        clipContainer.translatesAutoresizingMaskIntoConstraints = false
        clipContainer.wantsLayer = true
        clipContainer.layer?.cornerRadius = Self.buttonSize / 2
        clipContainer.layer?.masksToBounds = true

        visualEffectView.material = .hudWindow
        visualEffectView.blendingMode = .withinWindow
        visualEffectView.state = .active
        visualEffectView.translatesAutoresizingMaskIntoConstraints = false

        tintView.translatesAutoresizingMaskIntoConstraints = false
        tintView.wantsLayer = true

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown

        clipContainer.addSubview(visualEffectView)
        clipContainer.addSubview(tintView)
        clipContainer.addSubview(iconView)
        addSubview(clipContainer)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.buttonSize),
            heightAnchor.constraint(equalToConstant: Self.buttonSize),

            clipContainer.topAnchor.constraint(equalTo: topAnchor),
            clipContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            clipContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            clipContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            visualEffectView.topAnchor.constraint(equalTo: clipContainer.topAnchor),
            visualEffectView.leadingAnchor.constraint(equalTo: clipContainer.leadingAnchor),
            visualEffectView.trailingAnchor.constraint(equalTo: clipContainer.trailingAnchor),
            visualEffectView.bottomAnchor.constraint(equalTo: clipContainer.bottomAnchor),

            tintView.topAnchor.constraint(equalTo: clipContainer.topAnchor),
            tintView.leadingAnchor.constraint(equalTo: clipContainer.leadingAnchor),
            tintView.trailingAnchor.constraint(equalTo: clipContainer.trailingAnchor),
            tintView.bottomAnchor.constraint(equalTo: clipContainer.bottomAnchor),

            iconView.centerXAnchor.constraint(equalTo: clipContainer.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: clipContainer.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),
        ])
    }

    private func updateOpenState() {
        let symbolName = isOpen ? "xmark" : "sparkles"
        let weight: NSFont.Weight = isOpen ? .semibold : .medium
        let label = isOpen ? "Close Prompt Editor" : "Prompt Editor"
        let tip = isOpen ? "Close Prompt Editor (⌘⇧E)" : "Prompt Editor (⌘⇧E)"

        toolTip = tip
        setAccessibilityLabel(label)
        setAccessibilityHelp(tip)

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 14, weight: weight)
        let image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: label
        )?.withSymbolConfiguration(symbolConfig)
        image?.isTemplate = true
        iconView.image = image
    }

    private func setupBorderSweepLayer() {
        borderMaskLayer.fillColor = nil
        borderMaskLayer.strokeColor = NSColor.white.cgColor
        borderMaskLayer.lineWidth = Self.borderWidth

        borderGradientLayer.type = .conic
        borderGradientLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        borderGradientLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        borderGradientLayer.locations = [0.0, 0.64, 0.78, 0.86, 0.94, 1.0]

        borderContainerLayer.zPosition = 1
        borderContainerLayer.mask = borderMaskLayer
        borderContainerLayer.addSublayer(borderGradientLayer)
        layer?.addSublayer(borderContainerLayer)
    }

    private func updateBorderSweepAnimation() {
        let shouldAnimate = (window != nil) && !isHidden && !isHiddenOrHasHiddenAncestor
        if shouldAnimate {
            guard borderGradientLayer.animation(forKey: Self.borderSweepAnimationKey) == nil else {
                return
            }
            let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
            rotation.fromValue = 0
            rotation.toValue = -CGFloat.pi * 2
            rotation.duration = 5.0
            rotation.repeatCount = .infinity
            rotation.timingFunction = CAMediaTimingFunction(name: .linear)
            rotation.isRemovedOnCompletion = false
            borderGradientLayer.add(rotation, forKey: Self.borderSweepAnimationKey)
        } else {
            borderGradientLayer.removeAnimation(forKey: Self.borderSweepAnimationKey)
        }
    }

    private func applyAppearance(animated: Bool) {
        let isDark = PhasmIcons.isDark(for: self)
        let baseSurface = PhasmColors.elevatedSurface.resolvedColor(in: self)
        let accent = PhasmColors.accentBlue.resolvedColor(in: self)

        let surfaceColor: NSColor
        if isPressed {
            surfaceColor = baseSurface.blended(withFraction: isDark ? 0.20 : 0.16, of: accent) ?? baseSurface
        } else if isHovered {
            let liftTarget = isDark ? NSColor.white : NSColor.black
            surfaceColor = baseSurface.blended(withFraction: isDark ? 0.10 : 0.06, of: liftTarget) ?? baseSurface
        } else {
            surfaceColor = baseSurface
        }

        let tintAlpha: CGFloat = isDark ? 0.62 : 0.72

        let baseBorderColor: NSColor
        if isPressed {
            baseBorderColor = accent.withAlphaComponent(isDark ? 0.45 : 0.40)
        } else if isHovered {
            baseBorderColor = PhasmColors.focusBorder.resolvedColor(in: self)
        } else {
            baseBorderColor = PhasmColors.panelBorder.resolvedColor(in: self)
        }

        let sweepAccentAlpha: CGFloat = isDark
            ? (isHovered || isPressed ? 0.80 : 0.62)
            : (isHovered || isPressed ? 0.70 : 0.52)
        let sweepAccent = accent.withAlphaComponent(sweepAccentAlpha)
        let sweepHighlightBase = accent.blended(
            withFraction: isDark ? 0.58 : 0.38,
            of: .white
        ) ?? accent
        let sweepHighlight = sweepHighlightBase.withAlphaComponent(
            isDark ? (isHovered || isPressed ? 0.98 : 0.88) : (isHovered || isPressed ? 0.92 : 0.80)
        )

        let baseCG = baseBorderColor.resolvedCGColor(in: self)
        let accentCG = sweepAccent.resolvedCGColor(in: self)
        let highlightCG = sweepHighlight.resolvedCGColor(in: self)

        let shadowAlpha: CGFloat
        if isDark {
            shadowAlpha = isPressed ? 0.30 : (isHovered ? 0.52 : 0.40)
        } else {
            shadowAlpha = isPressed ? 0.12 : (isHovered ? 0.22 : 0.15)
        }
        let shadowRadius: CGFloat = isPressed ? 5 : (isHovered ? 12 : 9)
        let shadowOffsetY: CGFloat = isPressed ? -1.5 : (isHovered ? -4 : -3)

        let iconTint: NSColor = (isHovered || isPressed)
            ? PhasmColors.textPrimary
            : PhasmColors.textSecondary

        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.14)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        tintView.layer?.backgroundColor = surfaceColor.withAlphaComponent(tintAlpha).resolvedCGColor(in: self)
        borderGradientLayer.colors = [
            baseCG,
            baseCG,
            accentCG,
            highlightCG,
            accentCG,
            baseCG,
        ]
        layer?.shadowColor = NSColor.black.withAlphaComponent(shadowAlpha).cgColor
        layer?.shadowOpacity = 1
        layer?.shadowRadius = shadowRadius
        layer?.shadowOffset = CGSize(width: 0, height: shadowOffsetY)
        CATransaction.commit()

        iconView.contentTintColor = iconTint
    }
}

import AppKit
import PhasmCore

@MainActor
final class NotificationCenterOverlayView: NSView, PhasmThemeRefreshable {
    static let overlayWidth: CGFloat = 320
    static let closeButtonOverhang: CGFloat = 6
    private static let maxScrollHeight: CGFloat = 420
    private static let cardSpacing: CGFloat = 2
    private static let scrollShadowHorizontalInset: CGFloat = 14
    private static let scrollShadowTopInset: CGFloat = 4
    private static let scrollShadowBottomInset: CGFloat = 16

    var onActivateNotification: ((AppNotification) -> Void)?
    var onDismissNotification: ((UUID) -> Void)?
    var onClearAll: (() -> Void)?
    var onExpandedChanged: ((Bool) -> Void)?

    private(set) var isExpanded = false
    private(set) var isNotificationsEnabled = true
    private(set) var notifications: [AppNotification] = []

    private let floatingContainer = NSView()
    private let expandedContainer = NSView()

    private let scrollView = NSScrollView()
    private let scrollDocumentView = NotificationFlippedView()
    private let cardsStackView = NSStackView()

    private var floatingBottomConstraint: NSLayoutConstraint!
    private var expandedBottomConstraint: NSLayoutConstraint!
    private var collapsedHeightConstraint: NSLayoutConstraint!
    private var scrollHeightConstraint: NSLayoutConstraint!

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        setupViews()
        rebuildPresentation()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseUp(with event: NSEvent) {}

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        guard isNotificationsEnabled, !notifications.isEmpty else { return nil }
        let hit = super.hitTest(point)
        if hit === self
            || hit === floatingContainer
            || hit === expandedContainer
            || hit === scrollView
            || hit === scrollView.contentView
            || hit === scrollDocumentView
            || hit === cardsStackView
        {
            return nil
        }
        return hit
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    override func layout() {
        super.layout()
        if isExpanded, !expandedContainer.isHidden {
            updateScrollHeight()
        }
    }

    func update(from store: AppNotificationStore) {
        update(notifications: store.notifications, isEnabled: store.isEnabled)
    }

    func update(notifications newNotifications: [AppNotification], isEnabled: Bool) {
        let changed = notifications != newNotifications || isNotificationsEnabled != isEnabled
        notifications = newNotifications
        isNotificationsEnabled = isEnabled

        let shouldCollapse = !isEnabled || notifications.count <= 1
        var expandedDidChange = false
        if shouldCollapse, isExpanded {
            isExpanded = false
            expandedDidChange = true
        }

        if changed || expandedDidChange {
            rebuildPresentation()
        }
        if expandedDidChange {
            onExpandedChanged?(false)
        }
    }

    func setExpanded(_ expanded: Bool, animated: Bool = true) {
        let targetExpanded = expanded && isNotificationsEnabled && notifications.count > 1
        guard isExpanded != targetExpanded else { return }
        isExpanded = targetExpanded
        rebuildPresentation(animated: animated)
        onExpandedChanged?(isExpanded)
    }

    func collapse(animated: Bool = true) {
        setExpanded(false, animated: animated)
    }

    func containsWindowPoint(_ pointInWindow: NSPoint) -> Bool {
        guard !isHidden, alphaValue > 0.01 else { return false }
        let pointInSuperview = superview?.convert(pointInWindow, from: nil) ?? convert(pointInWindow, from: nil)
        return hitTest(pointInSuperview) != nil
    }

    func refreshTheme() {
        refreshPhasmThemeHierarchy(in: floatingContainer)
        refreshPhasmThemeHierarchy(in: expandedContainer)
    }

    private func setupViews() {
        floatingContainer.translatesAutoresizingMaskIntoConstraints = false
        floatingContainer.isHidden = true

        expandedContainer.translatesAutoresizingMaskIntoConstraints = false
        expandedContainer.isHidden = true

        addSubview(floatingContainer)
        addSubview(expandedContainer)

        setupExpandedContents()

        floatingBottomConstraint = floatingContainer.bottomAnchor.constraint(equalTo: bottomAnchor)
        expandedBottomConstraint = expandedContainer.bottomAnchor.constraint(equalTo: bottomAnchor)
        collapsedHeightConstraint = heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.overlayWidth + Self.closeButtonOverhang),

            floatingContainer.topAnchor.constraint(equalTo: topAnchor),
            floatingContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            floatingContainer.trailingAnchor.constraint(equalTo: trailingAnchor),

            expandedContainer.topAnchor.constraint(equalTo: topAnchor),
            expandedContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            expandedContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    private func setupExpandedContents() {
        cardsStackView.orientation = .vertical
        cardsStackView.alignment = .leading
        cardsStackView.spacing = Self.cardSpacing
        cardsStackView.translatesAutoresizingMaskIntoConstraints = false

        scrollDocumentView.translatesAutoresizingMaskIntoConstraints = false
        scrollDocumentView.addSubview(cardsStackView)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.contentView.drawsBackground = false
        scrollView.documentView = scrollDocumentView

        expandedContainer.addSubview(scrollView)

        scrollHeightConstraint = scrollView.heightAnchor.constraint(equalToConstant: 0)
        scrollHeightConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(
                equalTo: expandedContainer.topAnchor,
                constant: -Self.scrollShadowTopInset
            ),
            scrollView.leadingAnchor.constraint(
                equalTo: expandedContainer.leadingAnchor,
                constant: -Self.scrollShadowHorizontalInset
            ),
            scrollView.trailingAnchor.constraint(
                equalTo: expandedContainer.trailingAnchor,
                constant: Self.scrollShadowHorizontalInset
            ),
            scrollView.bottomAnchor.constraint(
                equalTo: expandedContainer.bottomAnchor,
                constant: Self.scrollShadowBottomInset
            ),
            scrollHeightConstraint,

            scrollDocumentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            cardsStackView.topAnchor.constraint(
                equalTo: scrollDocumentView.topAnchor,
                constant: Self.scrollShadowTopInset
            ),
            cardsStackView.leadingAnchor.constraint(
                equalTo: scrollDocumentView.leadingAnchor,
                constant: Self.scrollShadowHorizontalInset
            ),
            cardsStackView.trailingAnchor.constraint(
                equalTo: scrollDocumentView.trailingAnchor,
                constant: -Self.scrollShadowHorizontalInset
            ),
            cardsStackView.bottomAnchor.constraint(
                equalTo: scrollDocumentView.bottomAnchor,
                constant: -Self.scrollShadowBottomInset
            ),
        ])
    }

    private func rebuildPresentation(animated: Bool = false) {
        clearSubviews(in: floatingContainer)
        for view in cardsStackView.arrangedSubviews {
            cardsStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        floatingBottomConstraint.isActive = false
        expandedBottomConstraint.isActive = false
        collapsedHeightConstraint.isActive = false

        guard isNotificationsEnabled, !notifications.isEmpty else {
            floatingContainer.isHidden = true
            expandedContainer.isHidden = true
            scrollHeightConstraint.constant = 0
            collapsedHeightConstraint.isActive = true
            needsLayout = true
            layoutSubtreeIfNeeded()
            return
        }

        if isExpanded, notifications.count > 1 {
            floatingContainer.isHidden = true
            expandedContainer.isHidden = false
            expandedBottomConstraint.isActive = true
            rebuildExpandedCards()
            if animated {
                animateFadeIn(expandedContainer)
            }
        } else {
            expandedContainer.isHidden = true
            scrollHeightConstraint.constant = 0
            floatingContainer.isHidden = false
            floatingBottomConstraint.isActive = true
            rebuildFloatingCards()
            if animated {
                animateFadeIn(floatingContainer)
            }
        }

        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func rebuildFloatingCards() {
        guard let first = notifications.first else { return }

        if notifications.count == 1 {
            let card = makeCardView(for: first)
            floatingContainer.addSubview(card)
            NSLayoutConstraint.activate([
                card.topAnchor.constraint(equalTo: floatingContainer.topAnchor),
                card.leadingAnchor.constraint(equalTo: floatingContainer.leadingAnchor),
                card.trailingAnchor.constraint(equalTo: floatingContainer.trailingAnchor),
                card.bottomAnchor.constraint(equalTo: floatingContainer.bottomAnchor),
            ])
            return
        }

        let deck = NotificationStackedDeckView(
            topNotification: first,
            totalCount: notifications.count
        )
        deck.onExpand = { [weak self] in
            self?.setExpanded(true, animated: true)
        }
        deck.onClearAll = { [weak self] in
            self?.clearAllTapped()
        }
        floatingContainer.addSubview(deck)
        NSLayoutConstraint.activate([
            deck.topAnchor.constraint(equalTo: floatingContainer.topAnchor),
            deck.leadingAnchor.constraint(equalTo: floatingContainer.leadingAnchor),
            deck.trailingAnchor.constraint(equalTo: floatingContainer.trailingAnchor),
            deck.bottomAnchor.constraint(equalTo: floatingContainer.bottomAnchor),
        ])
    }

    private func rebuildExpandedCards() {
        for notification in notifications {
            let card = makeCardView(for: notification)
            cardsStackView.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: cardsStackView.widthAnchor).isActive = true
        }
        updateScrollHeight()
        scrollView.documentView?.scroll(.zero)
    }

    private func updateScrollHeight() {
        let targetWidth = Self.overlayWidth + Self.closeButtonOverhang + Self.scrollShadowHorizontalInset * 2
        if abs(scrollDocumentView.frame.width - targetWidth) > 0.5 {
            scrollDocumentView.frame.size.width = targetWidth
        }
        cardsStackView.layoutSubtreeIfNeeded()
        let contentHeight = cardsStackView.fittingSize.height
            + Self.scrollShadowTopInset
            + Self.scrollShadowBottomInset
        let maxHeight = Self.maxScrollHeight + Self.scrollShadowTopInset + Self.scrollShadowBottomInset
        let clampedHeight = min(max(0, contentHeight), maxHeight)
        if abs(scrollHeightConstraint.constant - clampedHeight) > 0.5 {
            scrollHeightConstraint.constant = clampedHeight
        }
    }

    private func makeCardView(for notification: AppNotification) -> NotificationCardView {
        let card = NotificationCardView(notification: notification)
        card.onActivate = { [weak self] in
            self?.onActivateNotification?(notification)
        }
        card.onDismiss = { [weak self] in
            self?.onDismissNotification?(notification.id)
        }
        return card
    }

    private func clearSubviews(in container: NSView) {
        for subview in container.subviews {
            subview.removeFromSuperview()
        }
    }

    private func animateFadeIn(_ view: NSView) {
        view.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            view.animator().alphaValue = 1
        }
    }

    private func clearAllTapped() {
        onClearAll?()
    }
}

@MainActor
private final class NotificationFlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private class NotificationFloatingSurfaceView: NSView, PhasmThemeRefreshable {
    let clipContainer = NSView()
    private let visualEffectView = NSVisualEffectView()
    private let tintView = NSView()
    private let surfaceCornerRadius: CGFloat
    private let darkTintAlpha: CGFloat
    private let lightTintAlpha: CGFloat

    var isHoveredSurface = false {
        didSet {
            if oldValue != isHoveredSurface {
                applySurfaceAppearance()
            }
        }
    }

    init(
        cornerRadius: CGFloat,
        darkTintAlpha: CGFloat = 0.90,
        lightTintAlpha: CGFloat = 0.94
    ) {
        self.surfaceCornerRadius = cornerRadius
        self.darkTintAlpha = darkTintAlpha
        self.lightTintAlpha = lightTintAlpha
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.borderWidth = 1
        layer?.masksToBounds = false

        clipContainer.translatesAutoresizingMaskIntoConstraints = false
        clipContainer.wantsLayer = true
        clipContainer.layer?.cornerRadius = cornerRadius
        clipContainer.layer?.masksToBounds = true

        visualEffectView.material = .popover
        visualEffectView.blendingMode = .withinWindow
        visualEffectView.state = .active
        visualEffectView.translatesAutoresizingMaskIntoConstraints = false

        tintView.translatesAutoresizingMaskIntoConstraints = false
        tintView.wantsLayer = true

        clipContainer.addSubview(visualEffectView)
        clipContainer.addSubview(tintView)
        addSubview(clipContainer)

        NSLayoutConstraint.activate([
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
        ])

        applySurfaceAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applySurfaceAppearance()
    }

    func refreshTheme() {
        applySurfaceAppearance()
    }

    func applySurfaceAppearance() {
        let isDark = PhasmIcons.isDark(for: self)
        let surface = PhasmColors.elevatedSurface.resolvedColor(in: self)
        let tintAlpha = isDark ? darkTintAlpha : lightTintAlpha
        tintView.layer?.backgroundColor = surface.withAlphaComponent(tintAlpha).resolvedCGColor(in: self)

        let borderColor: NSColor
        if isDark {
            borderColor = NSColor.white.withAlphaComponent(isHoveredSurface ? 0.26 : 0.14)
        } else {
            borderColor = NSColor.black.withAlphaComponent(isHoveredSurface ? 0.22 : 0.12)
        }
        layer?.borderColor = borderColor.resolvedCGColor(in: self)
        layer?.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.46 : 0.16).cgColor
        layer?.shadowOpacity = 1
        layer?.shadowRadius = 14
        layer?.shadowOffset = CGSize(width: 0, height: -5)
    }
}

@MainActor
private final class NotificationStackedDeckView: NSView, PhasmThemeRefreshable {
    var onExpand: (() -> Void)?
    var onClearAll: (() -> Void)?

    private let totalCount: Int
    private let backCard2 = NotificationPeekingCardView(depth: 2)
    private let backCard1 = NotificationPeekingCardView(depth: 1)
    private let topCard: NotificationCardView
    private var isBack1Hovered = false
    private var isBack2Hovered = false

    init(topNotification: AppNotification, totalCount: Int) {
        self.totalCount = max(2, totalCount)
        self.topCard = NotificationCardView(
            notification: topNotification,
            stackedRemainingCount: self.totalCount - 1,
            closeButtonStyle: .stackClearAll
        )
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    func refreshTheme() {
        backCard2.refreshTheme()
        backCard1.refreshTheme()
        topCard.refreshTheme()
    }

    private func setup() {
        topCard.onActivate = { [weak self] in
            self?.onExpand?()
        }
        topCard.onDismiss = { [weak self] in
            self?.onClearAll?()
        }

        backCard1.onClick = { [weak self] in
            self?.onExpand?()
        }
        backCard1.onHoverChanged = { [weak self] hovered in
            guard let self else { return }
            self.isBack1Hovered = hovered
            self.topCard.isExternallyHovered = self.isBack1Hovered || self.isBack2Hovered
        }

        backCard2.onClick = { [weak self] in
            self?.onExpand?()
        }
        backCard2.onHoverChanged = { [weak self] hovered in
            guard let self else { return }
            self.isBack2Hovered = hovered
            self.topCard.isExternallyHovered = self.isBack1Hovered || self.isBack2Hovered
        }

        let showSecondPeek = totalCount >= 3
        backCard2.isHidden = !showSecondPeek

        addSubview(backCard2)
        addSubview(backCard1)
        addSubview(topCard)

        let surface = topCard.cardSurface
        let peekBottomAnchor = showSecondPeek ? backCard2.bottomAnchor : backCard1.bottomAnchor

        NSLayoutConstraint.activate([
            topCard.topAnchor.constraint(equalTo: topAnchor),
            topCard.leadingAnchor.constraint(equalTo: leadingAnchor),
            topCard.trailingAnchor.constraint(equalTo: trailingAnchor),

            backCard1.topAnchor.constraint(equalTo: surface.topAnchor, constant: 8),
            backCard1.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 6),
            backCard1.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -6),
            backCard1.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: 8),

            backCard2.topAnchor.constraint(equalTo: surface.topAnchor, constant: 15),
            backCard2.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 12),
            backCard2.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -12),
            backCard2.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: 15),

            peekBottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
}

@MainActor
private final class NotificationPeekingCardView: NotificationFloatingSurfaceView {
    var onClick: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?

    private let depth: Int
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    init(depth: Int) {
        self.depth = depth
        super.init(cornerRadius: PhasmRadius.l, darkTintAlpha: 0.88, lightTintAlpha: 0.92)
        alphaValue = depth == 1 ? 0.78 : 0.50
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        isPressed = bounds.contains(point)
    }

    override func mouseDragged(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        guard wasPressed else { return }
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) {
            onClick?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseUp(with event: NSEvent) {}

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
        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = bounds.contains(point)
            if isHovered != inside {
                isHovered = inside
                onHoverChanged?(inside)
            }
        } else if isHovered {
            isHovered = false
            onHoverChanged?(false)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isHovered else { return }
        isHovered = true
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        guard isHovered else { return }
        isHovered = false
        onHoverChanged?(false)
    }

    override func applySurfaceAppearance() {
        super.applySurfaceAppearance()
        let isDark = PhasmIcons.isDark(for: self)
        let borderColor: NSColor
        if isDark {
            borderColor = NSColor.white.withAlphaComponent(depth == 1 ? 0.12 : 0.08)
        } else {
            borderColor = NSColor.black.withAlphaComponent(depth == 1 ? 0.10 : 0.07)
        }
        layer?.borderColor = borderColor.resolvedCGColor(in: self)
        layer?.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.24 : 0.09).cgColor
        layer?.shadowRadius = depth == 1 ? 8 : 5
        layer?.shadowOffset = CGSize(width: 0, height: depth == 1 ? -2.5 : -1.5)
    }
}

@MainActor
private final class NotificationFloatingCloseButton: NSView, PhasmThemeRefreshable {
    enum Style {
        case singleDismiss
        case stackClearAll
    }

    var onClick: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?

    private static let buttonSize: CGFloat = 20
    private static let buttonCornerRadius: CGFloat = buttonSize / 2

    private let style: Style
    private let contentStack = NSStackView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Close all")
    private var trackingArea: NSTrackingArea?
    private var isPressed = false

    private(set) var isRevealed = false
    private(set) var isHovered = false

    init(style: Style) {
        self.style = style
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = Self.buttonCornerRadius
        layer?.borderWidth = 1
        layer?.masksToBounds = false
        alphaValue = 0
        toolTip = style == .stackClearAll ? "Close all" : "Dismiss"

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        let config = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)
        let image = NSImage(
            systemSymbolName: "xmark",
            accessibilityDescription: style == .stackClearAll ? "Close all" : "Dismiss"
        )?.withSymbolConfiguration(config)
        image?.isTemplate = true
        iconView.image = image

        titleLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        titleLabel.usesSingleLineMode = true
        titleLabel.lineBreakMode = .byClipping
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.setContentHuggingPriority(.required, for: .vertical)
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        contentStack.orientation = .horizontal
        contentStack.alignment = .centerY
        contentStack.spacing = 4
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(iconView)
        if style == .stackClearAll {
            contentStack.addArrangedSubview(titleLabel)
        }
        addSubview(contentStack)

        var constraints: [NSLayoutConstraint] = [
            heightAnchor.constraint(equalToConstant: Self.buttonSize),
            widthAnchor.constraint(greaterThanOrEqualToConstant: Self.buttonSize),

            iconView.widthAnchor.constraint(equalToConstant: 9),
            iconView.heightAnchor.constraint(equalToConstant: 9),

            contentStack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ]

        if style == .stackClearAll {
            constraints.append(contentsOf: [
                contentStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
                contentStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            ])
        } else {
            constraints.append(contentsOf: [
                widthAnchor.constraint(equalToConstant: Self.buttonSize),
                contentStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            ])
        }

        NSLayoutConstraint.activate(constraints)

        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
        applyAppearance()
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height > 0 ? bounds.height / 2 : Self.buttonCornerRadius
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, isRevealed else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard isRevealed else { return }
        let point = convert(event.locationInWindow, from: nil)
        isPressed = bounds.contains(point)
    }

    override func mouseDragged(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        guard isRevealed, wasPressed else { return }
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) {
            onClick?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseUp(with event: NSEvent) {}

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
        if isRevealed, let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = bounds.contains(point)
            if isHovered != inside {
                setHovered(inside)
                onHoverChanged?(inside)
            }
        } else if isHovered {
            setHovered(false)
            onHoverChanged?(false)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard isRevealed else { return }
        if !isHovered {
            setHovered(true)
            onHoverChanged?(true)
        }
    }

    override func mouseExited(with event: NSEvent) {
        if isHovered {
            setHovered(false)
            onHoverChanged?(false)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func setRevealed(_ revealed: Bool, animated: Bool) {
        guard isRevealed != revealed else { return }
        isRevealed = revealed

        if revealed, let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = bounds.contains(point)
            if isHovered != inside {
                setHovered(inside)
                onHoverChanged?(inside)
            }
        } else if !revealed, isHovered {
            setHovered(false)
        }

        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = revealed ? 1 : 0
            }
        } else {
            alphaValue = revealed ? 1 : 0
        }
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func setHovered(_ hovered: Bool) {
        isHovered = hovered
        applyAppearance()
    }

    private func applyAppearance() {
        let isDark = PhasmIcons.isDark(for: self)
        let baseSurface = PhasmColors.elevatedSurface.resolvedColor(in: self)
        let bg: NSColor
        if isHovered {
            let overlay = isDark ? NSColor.white : NSColor.black
            bg = baseSurface.blended(withFraction: isDark ? 0.10 : 0.06, of: overlay) ?? baseSurface
        } else {
            bg = baseSurface
        }
        layer?.backgroundColor = bg.withAlphaComponent(0.98).resolvedCGColor(in: self)

        let borderColor: NSColor
        if isDark {
            borderColor = NSColor.white.withAlphaComponent(isHovered ? 0.30 : 0.20)
        } else {
            borderColor = NSColor.black.withAlphaComponent(isHovered ? 0.22 : 0.14)
        }
        layer?.borderColor = borderColor.resolvedCGColor(in: self)
        layer?.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.45 : 0.18).cgColor
        layer?.shadowOpacity = 1
        layer?.shadowRadius = 4
        layer?.shadowOffset = CGSize(width: 0, height: -1.5)

        let fg = (isHovered ? PhasmColors.textPrimary : PhasmColors.textSecondary).resolvedColor(in: self)
        iconView.contentTintColor = fg
        titleLabel.textColor = fg
    }
}

@MainActor
private final class NotificationCardView: NSView, PhasmThemeRefreshable {
    var onActivate: (() -> Void)?
    var onDismiss: (() -> Void)?

    var isExternallyHovered = false {
        didSet {
            if oldValue != isExternallyHovered {
                updateHoverState()
            }
        }
    }

    let cardSurface = NotificationFloatingSurfaceView(
        cornerRadius: PhasmRadius.l,
        darkTintAlpha: 0.92,
        lightTintAlpha: 0.96
    )

    private let notification: AppNotification
    private let stackedRemainingCount: Int
    private let closeButton: NotificationFloatingCloseButton
    private var surfaceTrackingArea: NSTrackingArea?
    private var isCardSurfaceHovered = false
    private var isCloseButtonHovered = false
    private var isPressed = false

    private let metaAccentBar = NSView()
    private let sourceLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private let titleLabel: NSTextField
    private let bodyLabel: NSTextField?
    private let stackIndicatorLabel: NSTextField?

    init(
        notification: AppNotification,
        stackedRemainingCount: Int = 0,
        closeButtonStyle: NotificationFloatingCloseButton.Style = .singleDismiss
    ) {
        self.notification = notification
        self.stackedRemainingCount = max(0, stackedRemainingCount)
        self.closeButton = NotificationFloatingCloseButton(style: closeButtonStyle)

        let contentMaxWidth = NotificationCenterOverlayView.overlayWidth - 24

        let title = NSTextField(labelWithString: notification.title)
        title.maximumNumberOfLines = 1
        title.usesSingleLineMode = true
        title.lineBreakMode = .byTruncatingTail
        self.titleLabel = title

        let trimmedBody = notification.body?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedBody, !trimmedBody.isEmpty {
            let body = NSTextField(wrappingLabelWithString: trimmedBody)
            body.maximumNumberOfLines = 2
            body.lineBreakMode = .byTruncatingTail
            body.cell?.truncatesLastVisibleLine = true
            body.preferredMaxLayoutWidth = contentMaxWidth
            self.bodyLabel = body
        } else {
            self.bodyLabel = nil
        }

        if self.stackedRemainingCount > 0 {
            let indicator = NSTextField(labelWithString: "+\(self.stackedRemainingCount) more")
            indicator.font = .systemFont(ofSize: 10.5, weight: .semibold)
            indicator.alignment = .right
            indicator.usesSingleLineMode = true
            indicator.lineBreakMode = .byClipping
            indicator.translatesAutoresizingMaskIntoConstraints = false
            self.stackIndicatorLabel = indicator
        } else {
            self.stackIndicatorLabel = nil
        }

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setupContent()
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01 else { return nil }
        let local = convert(point, from: superview)
        if closeButton.isRevealed {
            if let hit = closeButton.hitTest(local) {
                return hit
            }
        }
        if cardSurface.frame.contains(local) {
            return self
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard cardSurface.frame.contains(point) else {
            isPressed = false
            return
        }
        if closeButton.isRevealed, closeButton.frame.contains(point) {
            isPressed = false
            return
        }
        isPressed = true
    }

    override func mouseDragged(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        guard wasPressed else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard cardSurface.frame.contains(point) else { return }
        if closeButton.isRevealed, closeButton.frame.contains(point) {
            return
        }
        onActivate?()
    }

    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseUp(with event: NSEvent) {}

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let surfaceTrackingArea {
            removeTrackingArea(surfaceTrackingArea)
        }
        let area = NSTrackingArea(
            rect: cardSurface.frame,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        surfaceTrackingArea = area
        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = cardSurface.frame.contains(point)
            if isCardSurfaceHovered != inside {
                isCardSurfaceHovered = inside
                updateHoverState(animated: false)
            }
        } else if isCardSurfaceHovered {
            isCardSurfaceHovered = false
            updateHoverState(animated: false)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isCardSurfaceHovered = true
        updateHoverState()
    }

    override func mouseExited(with event: NSEvent) {
        isCardSurfaceHovered = false
        updateHoverState()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func updateHoverState(animated: Bool = true) {
        let hovered = isCardSurfaceHovered || isCloseButtonHovered || isExternallyHovered
        cardSurface.isHoveredSurface = hovered
        closeButton.setRevealed(hovered, animated: animated)
    }

    private func applyAppearance() {
        cardSurface.refreshTheme()
        let accent = severityAccentColor()
        metaAccentBar.layer?.backgroundColor = accent.resolvedCGColor(in: self)

        sourceLabel.textColor = PhasmColors.textSecondary
        timeLabel.textColor = PhasmColors.textTertiary
        titleLabel.textColor = PhasmColors.textPrimary
        bodyLabel?.textColor = PhasmColors.textSecondary
        stackIndicatorLabel?.textColor = PhasmColors.textTertiary
        closeButton.refreshTheme()
    }

    private func setupContent() {
        let overhang = NotificationCenterOverlayView.closeButtonOverhang

        addSubview(cardSurface)
        addSubview(closeButton)

        closeButton.onClick = { [weak self] in
            self?.onDismiss?()
        }
        closeButton.onHoverChanged = { [weak self] hovered in
            guard let self else { return }
            self.isCloseButtonHovered = hovered
            self.updateHoverState()
        }

        let clip = cardSurface.clipContainer

        let resolvedSource = notification.sourceLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        sourceLabel.stringValue = (resolvedSource?.isEmpty == false ? resolvedSource : nil)
            ?? notification.source.rawValue.capitalized
        sourceLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        sourceLabel.lineBreakMode = .byTruncatingTail
        sourceLabel.usesSingleLineMode = true
        sourceLabel.translatesAutoresizingMaskIntoConstraints = false
        sourceLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        timeLabel.stringValue = Self.relativeTimeString(from: notification.createdAt)
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        timeLabel.lineBreakMode = .byClipping
        timeLabel.usesSingleLineMode = true
        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        metaAccentBar.translatesAutoresizingMaskIntoConstraints = false
        metaAccentBar.wantsLayer = true
        metaAccentBar.layer?.cornerRadius = 1.5
        metaAccentBar.setContentHuggingPriority(.required, for: .horizontal)
        metaAccentBar.setContentCompressionResistancePriority(.required, for: .horizontal)

        let metaLeftStack = NSStackView(views: [metaAccentBar, sourceLabel])
        metaLeftStack.orientation = .horizontal
        metaLeftStack.alignment = .centerY
        metaLeftStack.spacing = 6
        metaLeftStack.translatesAutoresizingMaskIntoConstraints = false
        metaLeftStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let metaRow = NSView()
        metaRow.translatesAutoresizingMaskIntoConstraints = false
        metaRow.addSubview(metaLeftStack)
        metaRow.addSubview(timeLabel)

        titleLabel.font = .systemFont(ofSize: 12.5, weight: .bold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let contentStack = NSStackView()
        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 3
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(metaRow)
        contentStack.setCustomSpacing(4, after: metaRow)
        contentStack.addArrangedSubview(titleLabel)
        if let bodyLabel {
            bodyLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
            bodyLabel.translatesAutoresizingMaskIntoConstraints = false
            bodyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            contentStack.addArrangedSubview(bodyLabel)
        }
        if let stackIndicatorLabel {
            contentStack.setCustomSpacing(4, after: bodyLabel ?? titleLabel)
            contentStack.addArrangedSubview(stackIndicatorLabel)
        }

        clip.addSubview(contentStack)

        var constraints: [NSLayoutConstraint] = [
            cardSurface.topAnchor.constraint(equalTo: topAnchor, constant: overhang),
            cardSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            cardSurface.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -overhang),
            cardSurface.bottomAnchor.constraint(equalTo: bottomAnchor),

            closeButton.topAnchor.constraint(equalTo: topAnchor),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor),

            metaAccentBar.widthAnchor.constraint(equalToConstant: 3),
            metaAccentBar.heightAnchor.constraint(equalToConstant: 14),

            metaLeftStack.leadingAnchor.constraint(equalTo: metaRow.leadingAnchor),
            metaLeftStack.topAnchor.constraint(equalTo: metaRow.topAnchor),
            metaLeftStack.bottomAnchor.constraint(equalTo: metaRow.bottomAnchor),
            metaLeftStack.trailingAnchor.constraint(lessThanOrEqualTo: timeLabel.leadingAnchor, constant: -8),

            timeLabel.trailingAnchor.constraint(equalTo: metaRow.trailingAnchor),
            timeLabel.centerYAnchor.constraint(equalTo: sourceLabel.centerYAnchor),

            metaRow.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            titleLabel.widthAnchor.constraint(equalTo: contentStack.widthAnchor),

            contentStack.topAnchor.constraint(equalTo: clip.topAnchor, constant: 10),
            contentStack.leadingAnchor.constraint(equalTo: clip.leadingAnchor, constant: 12),
            contentStack.trailingAnchor.constraint(equalTo: clip.trailingAnchor, constant: -12),
            contentStack.bottomAnchor.constraint(equalTo: clip.bottomAnchor, constant: -10),
        ]

        if let stackIndicatorLabel {
            constraints.append(stackIndicatorLabel.widthAnchor.constraint(equalTo: contentStack.widthAnchor))
        }

        NSLayoutConstraint.activate(constraints)
    }

    private func severityAccentColor() -> NSColor {
        switch notification.severity {
        case .error:
            return PhasmColors.gitDeleted
        case .warning:
            return PhasmColors.bellAmber
        case .success:
            return PhasmColors.runningGreen
        case .info:
            return PhasmColors.accentBlue
        }
    }

    private static func relativeTimeString(from date: Date, now: Date = Date()) -> String {
        let elapsed = max(0, Int(now.timeIntervalSince(date)))
        if elapsed < 60 {
            return "just now"
        }
        let minutes = elapsed / 60
        if minutes < 60 {
            return "\(minutes)m ago"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours)h ago"
        }
        let days = hours / 24
        return "\(days)d ago"
    }
}

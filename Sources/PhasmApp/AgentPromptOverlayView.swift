import AppKit
import PhasmCore
import UniformTypeIdentifiers

@MainActor
final class AgentPromptPanelController: NSWindowController, PhasmThemeRefreshable {
    let overlayView = AgentPromptOverlayView()

    var onToggleShortcut: (() -> Void)?
    var onPreferredSizeChanged: (() -> Void)?

    private static let gapAboveFAB: CGFloat = 10
    private static let customPlacementDefaultsKey = "phasm.ui.promptPanelCustomPlacement"
    private static let relativeXKey = "relativeX"
    private static let relativeYKey = "relativeY"
    private static let customWidthKey = "customWidth"
    private static let customHeightKey = "customHeight"

    private weak var attachedParentWindow: NSWindow?
    private weak var anchorView: NSView?
    private var lastSizing: PromptOverlaySizing?
    private var lastAppliedRelativeOrigin: NSPoint?
    private var lastAppliedSize: NSSize?
    private var isRepositioning = false

    init() {
        let panel = AgentPromptPanel(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: PromptOverlaySizing.preferredMaxWidth,
                height: PromptOverlaySizing.preferredMinHeight
            ),
            styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .normal
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.hidesOnDeactivate = false
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.minSize = NSSize(
            width: CGFloat(PromptPanelCustomPlacement.minSize.width),
            height: CGFloat(PromptPanelCustomPlacement.minSize.height)
        )
        panel.maxSize = NSSize(
            width: CGFloat(PromptPanelCustomPlacement.maxSize.width),
            height: CGFloat(PromptPanelCustomPlacement.maxSize.height)
        )
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        super.init(window: panel)
        panel.onToggleShortcut = { [weak self] in
            self?.onToggleShortcut?()
        }
        panel.onEscape = { [weak self] in
            self?.overlayView.handleEscape()
        }
        overlayView.onPreferredHeightChanged = { [weak self] in
            guard let self, !self.isRepositioning, !Self.loadCustomPlacement().hasCustomSize else { return }
            self.onPreferredSizeChanged?()
        }
        overlayView.onResetPlacement = { [weak self] in
            self?.resetCustomPlacement()
        }

        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(handlePanelDidMove(_:)),
            name: NSWindow.didMoveNotification,
            object: panel
        )
        center.addObserver(
            self,
            selector: #selector(handlePanelDidResize(_:)),
            name: NSWindow.didResizeNotification,
            object: panel
        )

        let container = PhasmHudPanelContainerView()
        container.addSubview(overlayView)
        NSLayoutConstraint.activate([
            overlayView.topAnchor.constraint(equalTo: container.topAnchor),
            overlayView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            overlayView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            overlayView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        panel.contentView = container
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(relativeTo anchorView: NSView, sizing: PromptOverlaySizing) {
        guard let parentWindow = anchorView.window, let panel = window else { return }
        refreshTheme()
        reposition(relativeTo: anchorView, sizing: sizing)

        if attachedParentWindow !== parentWindow {
            if let previousParent = attachedParentWindow {
                previousParent.removeChildWindow(panel)
            }
            parentWindow.addChildWindow(panel, ordered: .above)
            attachedParentWindow = parentWindow
        }

        panel.makeKeyAndOrderFront(nil)
        overlayView.focusEditor()
    }

    func reposition(relativeTo anchorView: NSView, sizing: PromptOverlaySizing) {
        guard !isRepositioning else { return }
        isRepositioning = true
        defer { isRepositioning = false }

        self.anchorView = anchorView
        self.lastSizing = sizing

        guard let parentWindow = anchorView.window, let panel = window else {
            overlayView.applySizing(sizing)
            return
        }

        let placement = Self.loadCustomPlacement()
        let horizontalMargin = CGFloat(sizing.horizontalMargin)
        let verticalMargin = CGFloat(sizing.verticalMargin)
        let fabBottomOffset = CGFloat(PromptOverlaySizing.defaultMargin)
            + AgentPromptFABView.buttonSize
            + Self.gapAboveFAB

        let rectInWindow = anchorView.convert(anchorView.bounds, to: nil)
        let rectInScreen = parentWindow.convertToScreen(rectInWindow)
        let anchorRect = PromptPanelRect(
            x: Double(rectInScreen.minX),
            y: Double(rectInScreen.minY),
            width: Double(rectInScreen.width),
            height: Double(rectInScreen.height)
        )

        let targetScreen = parentWindow.screen ?? panel.screen ?? NSScreen.main
        let visibleRect: PromptPanelRect? = targetScreen.map { screen in
            let frame = screen.visibleFrame
            return PromptPanelRect(
                x: Double(frame.minX),
                y: Double(frame.minY),
                width: Double(frame.width),
                height: Double(frame.height)
            )
        }

        let panelSize: PromptPanelSize
        if let customSize = placement.resolvedCustomSize(visibleFrame: visibleRect) {
            panelSize = customSize
            overlayView.applySizing(
                sizing,
                fixedSize: NSSize(width: CGFloat(customSize.width), height: CGFloat(customSize.height))
            )
        } else {
            let width = max(1, CGFloat(sizing.cardWidth))
            let desiredY = rectInScreen.minY + fabBottomOffset
            let anchorAvailableHeight = max(1, rectInScreen.maxY - desiredY - verticalMargin)
            let effectiveOriginY: CGFloat
            let screenAvailableHeight: CGFloat
            if let visibleFrame = targetScreen?.visibleFrame {
                effectiveOriginY = max(desiredY, visibleFrame.minY)
                screenAvailableHeight = max(1, visibleFrame.maxY - effectiveOriginY)
            } else {
                effectiveOriginY = desiredY
                screenAvailableHeight = CGFloat.greatestFiniteMagnitude
            }

            let effectiveMaxHeight = max(
                1,
                min(
                    CGFloat(sizing.maxHeight),
                    min(anchorAvailableHeight, screenAvailableHeight)
                )
            )

            overlayView.applySizing(sizing, maxHeightOverride: effectiveMaxHeight, fixedSize: nil)
            let height = min(effectiveMaxHeight, max(1, overlayView.preferredCardHeight))
            panelSize = PromptPanelSize(width: Double(width), height: Double(height))
        }

        let defaultOriginX = Double(rectInScreen.maxX - horizontalMargin) - panelSize.width
        let defaultOriginY = Double(rectInScreen.minY + fabBottomOffset)
        let resolved = placement.resolvedFrame(
            defaultOriginX: defaultOriginX,
            defaultOriginY: defaultOriginY,
            panelSize: panelSize,
            anchorRect: anchorRect,
            visibleFrame: visibleRect
        )

        let targetFrame = NSRect(
            x: CGFloat(resolved.x),
            y: CGFloat(resolved.y),
            width: CGFloat(resolved.width),
            height: CGFloat(resolved.height)
        )
        lastAppliedRelativeOrigin = NSPoint(
            x: targetFrame.minX - rectInScreen.minX,
            y: targetFrame.minY - rectInScreen.minY
        )
        lastAppliedSize = targetFrame.size

        if abs(panel.frame.origin.x - targetFrame.origin.x) > 0.5
            || abs(panel.frame.origin.y - targetFrame.origin.y) > 0.5
            || abs(panel.frame.width - targetFrame.width) > 0.5
            || abs(panel.frame.height - targetFrame.height) > 0.5
        {
            panel.setFrame(targetFrame, display: true)
        }
    }

    func dismiss(restoreParentKey: Bool) {
        overlayView.dismissTransientPopovers()
        let parent = attachedParentWindow
        if let panel = window {
            if let parent {
                parent.removeChildWindow(panel)
            }
            panel.orderOut(nil)
        }
        attachedParentWindow = nil
        anchorView = nil
        lastAppliedRelativeOrigin = nil
        lastAppliedSize = nil

        if restoreParentKey, NSApp.isActive, let parent, parent.isVisible {
            parent.makeKeyAndOrderFront(nil)
        }
    }

    func refreshTheme() {
        window?.appearance = NSApp.appearance
        refreshPhasmThemeHierarchy(in: window?.contentView)
    }

    @objc private func handlePanelDidMove(_ notification: Notification) {
        guard !isRepositioning,
              let panel = window,
              panel.isVisible,
              let parentWindow = attachedParentWindow,
              let anchorView,
              anchorView.window === parentWindow
        else { return }

        let anchorRectInScreen = parentWindow.convertToScreen(anchorView.convert(anchorView.bounds, to: nil))
        let relativeOrigin = NSPoint(
            x: panel.frame.minX - anchorRectInScreen.minX,
            y: panel.frame.minY - anchorRectInScreen.minY
        )
        if let lastAppliedRelativeOrigin,
           abs(relativeOrigin.x - lastAppliedRelativeOrigin.x) <= 0.5,
           abs(relativeOrigin.y - lastAppliedRelativeOrigin.y) <= 0.5
        {
            return
        }

        lastAppliedRelativeOrigin = relativeOrigin
        var placement = Self.loadCustomPlacement()
        placement.capturePosition(
            panelFrame: PromptPanelRect(
                x: Double(panel.frame.minX),
                y: Double(panel.frame.minY),
                width: Double(panel.frame.width),
                height: Double(panel.frame.height)
            ),
            anchorRect: PromptPanelRect(
                x: Double(anchorRectInScreen.minX),
                y: Double(anchorRectInScreen.minY),
                width: Double(anchorRectInScreen.width),
                height: Double(anchorRectInScreen.height)
            )
        )
        Self.saveCustomPlacement(placement)
    }

    @objc private func handlePanelDidResize(_ notification: Notification) {
        guard !isRepositioning,
              let panel = window,
              panel.isVisible,
              let parentWindow = attachedParentWindow,
              let anchorView,
              anchorView.window === parentWindow
        else { return }

        let newSize = panel.frame.size
        if let lastAppliedSize,
           abs(newSize.width - lastAppliedSize.width) <= 0.5,
           abs(newSize.height - lastAppliedSize.height) <= 0.5
        {
            return
        }

        lastAppliedSize = newSize
        var placement = Self.loadCustomPlacement()
        placement.captureSize(
            panelSize: PromptPanelSize(width: Double(newSize.width), height: Double(newSize.height))
        )

        let anchorRectInScreen = parentWindow.convertToScreen(anchorView.convert(anchorView.bounds, to: nil))
        let relativeOrigin = NSPoint(
            x: panel.frame.minX - anchorRectInScreen.minX,
            y: panel.frame.minY - anchorRectInScreen.minY
        )
        if let lastAppliedRelativeOrigin,
           abs(relativeOrigin.x - lastAppliedRelativeOrigin.x) > 0.5
           || abs(relativeOrigin.y - lastAppliedRelativeOrigin.y) > 0.5
        {
            self.lastAppliedRelativeOrigin = relativeOrigin
            placement.capturePosition(
                panelFrame: PromptPanelRect(
                    x: Double(panel.frame.minX),
                    y: Double(panel.frame.minY),
                    width: Double(panel.frame.width),
                    height: Double(panel.frame.height)
                ),
                anchorRect: PromptPanelRect(
                    x: Double(anchorRectInScreen.minX),
                    y: Double(anchorRectInScreen.minY),
                    width: Double(anchorRectInScreen.width),
                    height: Double(anchorRectInScreen.height)
                )
            )
        }

        Self.saveCustomPlacement(placement)

        isRepositioning = true
        defer { isRepositioning = false }
        overlayView.applyCustomSize(newSize)
    }

    private func resetCustomPlacement() {
        Self.clearCustomPlacement()
        guard let anchorView, let lastSizing else { return }
        reposition(relativeTo: anchorView, sizing: lastSizing)
    }

    private static func loadCustomPlacement() -> PromptPanelCustomPlacement {
        guard let raw = UserDefaults.standard.dictionary(forKey: customPlacementDefaultsKey) else {
            return PromptPanelCustomPlacement()
        }
        return PromptPanelCustomPlacement(
            relativeX: raw[relativeXKey] as? Double,
            relativeY: raw[relativeYKey] as? Double,
            customWidth: raw[customWidthKey] as? Double,
            customHeight: raw[customHeightKey] as? Double
        )
    }

    private static func saveCustomPlacement(_ placement: PromptPanelCustomPlacement) {
        if placement.isEmpty {
            clearCustomPlacement()
            return
        }
        var dict: [String: Double] = [:]
        if let relativeX = placement.relativeX, let relativeY = placement.relativeY {
            dict[relativeXKey] = relativeX
            dict[relativeYKey] = relativeY
        }
        if let customWidth = placement.customWidth, let customHeight = placement.customHeight {
            dict[customWidthKey] = customWidth
            dict[customHeightKey] = customHeight
        }
        UserDefaults.standard.set(dict, forKey: customPlacementDefaultsKey)
    }

    private static func clearCustomPlacement() {
        UserDefaults.standard.removeObject(forKey: customPlacementDefaultsKey)
    }
}

@MainActor
private final class AgentPromptPanel: NSPanel {
    var onToggleShortcut: (() -> Void)?
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if mods == [.command, .shift],
               event.charactersIgnoringModifiers?.lowercased() == "e" || event.keyCode == 14
            {
                onToggleShortcut?()
                return true
            }
            if mods.isEmpty, event.keyCode == 53 {
                onEscape?()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
private final class PromptPanelHeaderView: NSView {
    var onDoubleClick: (() -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, frame.contains(point) else { return nil }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            onDoubleClick?()
            return
        }
        window?.performDrag(with: event)
    }
}

@MainActor
final class AgentPromptOverlayView: NSView, PhasmThemeRefreshable, NSTextViewDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var onDismiss: (() -> Void)?
    var onDraftChanged: ((String) -> Void)?
    var onAttachmentsChanged: (([PromptImageAttachment]) -> Void)?
    var onSubmit: ((String) -> Void)?
    var onPasteWithoutSending: ((String) -> Void)?
    var onPreferredHeightChanged: (() -> Void)?
    var onResetPlacement: (() -> Void)?

    var repositoryRoot: URL? {
        didSet {
            let normalized = repositoryRoot?.standardizedFileURL
            if cachedFilesRoot != normalized {
                cachedFilesRoot = nil
                cachedFiles = []
                fileIndexTask?.cancel()
                fileIndexTask = nil
            }
        }
    }

    private static let headerHeight: CGFloat = 38
    private static let historyHorizontalPadding: CGFloat = 6
    private static let historyVerticalPadding: CGFloat = 6
    private static let mentionRowHeight: CGFloat = 32
    private static let mentionVerticalPadding: CGFloat = 6
    private static let minMentionHeight: CGFloat = 120
    private static let maxMentionHeight: CGFloat = 240
    private static let composerTopInset: CGFloat = 6
    private static let composerFooterHeight: CGFloat = 26
    private static let composerFooterTopGap: CGFloat = 4
    private static let composerBottomInset: CGFloat = 10
    private static let editorHorizontalInset: CGFloat = 10
    private static let attachmentsRowHeight: CGFloat = 44
    private static let attachmentsBottomGap: CGFloat = 6
    private static let minEditorHeight: CGFloat = 68
    private static let minHistoryHeight: CGFloat = 40
    private static let defaultMaxHeight: CGFloat = 400

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private let bodyStack = NSStackView()

    private let headerView = PromptPanelHeaderView()
    private let agentIconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Prompt")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let statusPillView = PromptStatusPillView()
    private let headerDivider = PhasmHairlineView(orientation: .horizontal)

    private let upperContainer = NSView()
    private let historyScrollView = NSScrollView()
    private let historyDocumentView = PhasmFlippedView()
    private let historyStackView = NSStackView()
    private let mentionScrollView = NSScrollView()
    private let mentionTableView = NSTableView()
    private let mentionEmptyLabel = NSTextField(labelWithString: "No matching files")
    private let upperDivider = PhasmHairlineView(orientation: .horizontal)
    private var upperHeightConstraint: NSLayoutConstraint!

    private let composerContainer = NSView()
    private let attachmentsScrollView = NSScrollView()
    private let attachmentsStackView = NSStackView()
    private var attachmentsHeightConstraint: NSLayoutConstraint!
    private var editorTopConstraint: NSLayoutConstraint!
    private let editorScrollView = NSScrollView()
    private let textView = PromptComposerTextView()
    private let placeholderLabel = PromptPlaceholderLabel(labelWithString: "Write a prompt… (@ to mention files)")
    private let footerRow = NSView()
    private let attachMenuButton = PhasmHoverButton(
        symbolName: "plus",
        pointSize: 12,
        weight: .semibold,
        cornerRadius: PhasmRadius.s,
        toolTip: "Add files or images"
    )
    private let shortcutHintLabel = NSTextField(labelWithString: "⌘↩ Send")
    private let pasteButton = PromptActionButton(
        title: "Paste",
        symbolName: nil,
        style: .secondary,
        toolTip: "Paste without sending (⇧⌘↩)"
    )
    private let sendButton = PromptActionButton(
        title: "Send",
        symbolName: "return",
        iconPosition: .trailing,
        style: .primary,
        toolTip: "Send prompt (⌘↩)"
    )
    private var editorHeightConstraint: NSLayoutConstraint!

    private var isMentionActive = false
    private var isMentionLoading = false
    private var mentionEntries: [ProjectFileEntry] = []
    private var activeMentionRange: NSRange?
    private var cachedFiles: [ProjectFileEntry] = []
    private var cachedFilesRoot: URL?
    private var fileIndexTask: Task<Void, Never>?

    private var currentContext: AgentPromptContext?
    private var currentHistory: [PromptHistoryEntry] = []
    private var attachments: [PromptImageAttachment] = []
    private var currentSizing = PromptOverlaySizing(containerWidth: 1040, containerHeight: 720)
    private var maxHeightOverride: CGFloat?
    private var fixedCardSize: NSSize?
    private var isCompactLayout = false
    private var isUpdatingTextProgrammatically = false
    private var computedPreferredHeight = CGFloat(PromptOverlaySizing.preferredMinHeight)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        setupViews()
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
        updateScrollableHeights()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    var currentText: String {
        textView.string
    }

    var currentAttachments: [PromptImageAttachment] {
        attachments
    }

    var preferredCardHeight: CGFloat {
        computedPreferredHeight
    }

    func handleEscape() {
        if isMentionActive {
            dismissMentionList()
        } else {
            onDismiss?()
        }
    }

    func dismissTransientPopovers() {
        dismissMentionList()
    }

    func refreshTheme() {
        applyAppearance()
    }

    func update(
        context: AgentPromptContext,
        history: [PromptHistoryEntry]
    ) {
        currentContext = context
        applyContext(context)

        let cappedHistory = Array(history.suffix(PromptHistoryBuffer.defaultCapacity))
        if currentHistory != cappedHistory {
            currentHistory = cappedHistory
            rebuildHistoryRows()
        }
        updateScrollableHeights()
    }

    func setDraftText(_ text: String) {
        guard textView.string != text else {
            syncComposerState()
            return
        }
        isUpdatingTextProgrammatically = true
        textView.string = text
        isUpdatingTextProgrammatically = false
        dismissMentionList()
        syncComposerState()
        updateScrollableHeights()
    }

    func setAttachments(_ newAttachments: [PromptImageAttachment]) {
        guard attachments != newAttachments else {
            syncComposerState()
            return
        }
        attachments = newAttachments
        rebuildAttachmentChips()
        syncComposerState()
        updateScrollableHeights()
    }

    func focusEditor() {
        window?.makeFirstResponder(textView)
        let end = (textView.string as NSString).length
        textView.setSelectedRange(NSRange(location: end, length: 0))
        textView.scrollRangeToVisible(NSRange(location: end, length: 0))
    }

    func applySizing(
        _ sizing: PromptOverlaySizing,
        maxHeightOverride: CGFloat? = nil,
        fixedSize: NSSize? = nil
    ) {
        currentSizing = sizing
        self.maxHeightOverride = maxHeightOverride
        self.fixedCardSize = fixedSize
        let effectiveWidth = fixedSize?.width ?? CGFloat(sizing.cardWidth)
        syncCompactLayout(forCardWidth: effectiveWidth)
        updateScrollableHeights()
    }

    func applyCustomSize(_ size: NSSize) {
        fixedCardSize = size
        syncCompactLayout(forCardWidth: size.width)
        updateScrollableHeights()
    }

    private func syncCompactLayout(forCardWidth cardWidth: CGFloat) {
        let shouldBeCompact = cardWidth < CGFloat(PromptOverlaySizing.compactWidthThreshold)
        guard isCompactLayout != shouldBeCompact else { return }
        isCompactLayout = shouldBeCompact
        if let currentContext {
            applyContext(currentContext)
        }
        placeholderLabel.stringValue = isCompactLayout
            ? "Write a prompt…"
            : "Write a prompt… (@ to mention files)"
        shortcutHintLabel.isHidden = isCompactLayout
    }

    func textDidChange(_ notification: Notification) {
        guard !isUpdatingTextProgrammatically else { return }
        syncComposerState()
        updateScrollableHeights()
        updateMentionAutocomplete()
        onDraftChanged?(textView.string)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard !isUpdatingTextProgrammatically, isMentionActive else { return }
        updateMentionAutocomplete()
    }

    private func setupViews() {
        bodyStack.orientation = .vertical
        bodyStack.alignment = .leading
        bodyStack.spacing = 0
        bodyStack.translatesAutoresizingMaskIntoConstraints = false

        setupHeader()
        setupUpperSection()
        setupComposer()

        bodyStack.addArrangedSubview(headerView)
        bodyStack.addArrangedSubview(headerDivider)
        bodyStack.addArrangedSubview(upperContainer)
        bodyStack.addArrangedSubview(upperDivider)
        bodyStack.addArrangedSubview(composerContainer)

        addSubview(bodyStack)

        NSLayoutConstraint.activate([
            bodyStack.topAnchor.constraint(equalTo: topAnchor),
            bodyStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            bodyStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            bodyStack.bottomAnchor.constraint(equalTo: bottomAnchor),

            headerView.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            headerDivider.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            upperContainer.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            upperDivider.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            composerContainer.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
        ])
    }

    private func setupHeader() {
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.onDoubleClick = { [weak self] in
            self?.onResetPlacement?()
        }

        agentIconView.translatesAutoresizingMaskIntoConstraints = false
        agentIconView.imageScaling = .scaleProportionallyDown

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.usesSingleLineMode = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        subtitleLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.usesSingleLineMode = true
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        subtitleLabel.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
        subtitleLabel.isHidden = true

        statusPillView.isHidden = true

        let leadingStack = NSStackView(views: [agentIconView, titleLabel, subtitleLabel, statusPillView])
        leadingStack.orientation = .horizontal
        leadingStack.alignment = .centerY
        leadingStack.spacing = 6
        leadingStack.translatesAutoresizingMaskIntoConstraints = false
        leadingStack.setHuggingPriority(.defaultLow, for: .horizontal)
        leadingStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        headerView.addSubview(leadingStack)

        let headerHeightConstraint = headerView.heightAnchor.constraint(equalToConstant: Self.headerHeight)
        headerHeightConstraint.priority = NSLayoutConstraint.Priority(999)

        let leadingTrailingConstraint = leadingStack.trailingAnchor.constraint(
            lessThanOrEqualTo: headerView.trailingAnchor,
            constant: -14
        )
        leadingTrailingConstraint.priority = NSLayoutConstraint.Priority(999)

        NSLayoutConstraint.activate([
            headerHeightConstraint,

            agentIconView.widthAnchor.constraint(equalToConstant: 15),
            agentIconView.heightAnchor.constraint(equalToConstant: 15),

            leadingStack.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 14),
            leadingStack.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            leadingTrailingConstraint,
        ])
    }

    private func setupUpperSection() {
        upperContainer.translatesAutoresizingMaskIntoConstraints = false
        upperContainer.isHidden = true
        upperDivider.isHidden = true

        historyStackView.orientation = .vertical
        historyStackView.alignment = .leading
        historyStackView.spacing = 2
        historyStackView.translatesAutoresizingMaskIntoConstraints = false

        historyDocumentView.translatesAutoresizingMaskIntoConstraints = false
        historyDocumentView.addSubview(historyStackView)

        historyScrollView.translatesAutoresizingMaskIntoConstraints = false
        historyScrollView.drawsBackground = false
        historyScrollView.borderType = .noBorder
        historyScrollView.hasVerticalScroller = true
        historyScrollView.hasHorizontalScroller = false
        historyScrollView.autohidesScrollers = true
        historyScrollView.contentView.drawsBackground = false
        historyScrollView.documentView = historyDocumentView
        historyScrollView.isHidden = true

        let mentionColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("PromptMentionFileColumn"))
        mentionColumn.resizingMask = .autoresizingMask
        mentionTableView.addTableColumn(mentionColumn)
        mentionTableView.headerView = nil
        mentionTableView.rowHeight = Self.mentionRowHeight
        mentionTableView.intercellSpacing = NSSize(width: 0, height: 0)
        mentionTableView.backgroundColor = .clear
        mentionTableView.style = .plain
        mentionTableView.selectionHighlightStyle = .regular
        mentionTableView.dataSource = self
        mentionTableView.delegate = self
        mentionTableView.target = self
        mentionTableView.action = #selector(mentionRowClicked)

        mentionScrollView.translatesAutoresizingMaskIntoConstraints = false
        mentionScrollView.drawsBackground = false
        mentionScrollView.borderType = .noBorder
        mentionScrollView.hasVerticalScroller = true
        mentionScrollView.hasHorizontalScroller = false
        mentionScrollView.autohidesScrollers = true
        mentionScrollView.contentView.drawsBackground = false
        mentionScrollView.documentView = mentionTableView
        mentionScrollView.isHidden = true

        mentionEmptyLabel.font = .systemFont(ofSize: 12)
        mentionEmptyLabel.alignment = .center
        mentionEmptyLabel.translatesAutoresizingMaskIntoConstraints = false
        mentionEmptyLabel.isHidden = true

        upperContainer.addSubview(historyScrollView)
        upperContainer.addSubview(mentionScrollView)
        upperContainer.addSubview(mentionEmptyLabel)

        upperHeightConstraint = upperContainer.heightAnchor.constraint(equalToConstant: 0)
        upperHeightConstraint.priority = NSLayoutConstraint.Priority(485)

        NSLayoutConstraint.activate([
            upperHeightConstraint,

            historyScrollView.topAnchor.constraint(equalTo: upperContainer.topAnchor),
            historyScrollView.leadingAnchor.constraint(equalTo: upperContainer.leadingAnchor),
            historyScrollView.trailingAnchor.constraint(equalTo: upperContainer.trailingAnchor),
            historyScrollView.bottomAnchor.constraint(equalTo: upperContainer.bottomAnchor),

            historyDocumentView.widthAnchor.constraint(equalTo: historyScrollView.contentView.widthAnchor),

            historyStackView.topAnchor.constraint(
                equalTo: historyDocumentView.topAnchor,
                constant: Self.historyVerticalPadding
            ),
            historyStackView.leadingAnchor.constraint(
                equalTo: historyDocumentView.leadingAnchor,
                constant: Self.historyHorizontalPadding
            ),
            historyStackView.trailingAnchor.constraint(
                equalTo: historyDocumentView.trailingAnchor,
                constant: -Self.historyHorizontalPadding
            ),
            historyStackView.bottomAnchor.constraint(
                equalTo: historyDocumentView.bottomAnchor,
                constant: -Self.historyVerticalPadding
            ),

            mentionScrollView.topAnchor.constraint(
                equalTo: upperContainer.topAnchor,
                constant: Self.mentionVerticalPadding
            ),
            mentionScrollView.leadingAnchor.constraint(equalTo: upperContainer.leadingAnchor, constant: 6),
            mentionScrollView.trailingAnchor.constraint(equalTo: upperContainer.trailingAnchor, constant: -6),
            mentionScrollView.bottomAnchor.constraint(
                equalTo: upperContainer.bottomAnchor,
                constant: -Self.mentionVerticalPadding
            ),

            mentionEmptyLabel.centerXAnchor.constraint(equalTo: upperContainer.centerXAnchor),
            mentionEmptyLabel.centerYAnchor.constraint(equalTo: upperContainer.centerYAnchor),
        ])
    }

    private func setupComposer() {
        composerContainer.translatesAutoresizingMaskIntoConstraints = false

        attachmentsStackView.orientation = .horizontal
        attachmentsStackView.alignment = .centerY
        attachmentsStackView.spacing = 6
        attachmentsStackView.translatesAutoresizingMaskIntoConstraints = false

        attachmentsScrollView.translatesAutoresizingMaskIntoConstraints = false
        attachmentsScrollView.drawsBackground = false
        attachmentsScrollView.borderType = .noBorder
        attachmentsScrollView.hasVerticalScroller = false
        attachmentsScrollView.hasHorizontalScroller = true
        attachmentsScrollView.autohidesScrollers = true
        attachmentsScrollView.contentView.drawsBackground = false
        attachmentsScrollView.documentView = attachmentsStackView
        attachmentsScrollView.isHidden = true

        textView.delegate = self
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.font = .systemFont(ofSize: 13, weight: .regular)
        textView.textContainerInset = NSSize(width: 0, height: 8)
        textView.textContainer?.lineFragmentPadding = 4
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.minSize = NSSize(width: 0, height: Self.minEditorHeight)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.onSubmit = { [weak self] in
            self?.triggerSubmit()
        }
        textView.onPasteWithoutSending = { [weak self] in
            self?.triggerPasteWithoutSending()
        }
        textView.onDismiss = { [weak self] in
            self?.handleEscape()
        }
        textView.onHandleNavigationKey = { [weak self] key in
            guard let self, self.isMentionActive else { return false }
            switch key {
            case .up:
                self.moveMentionSelection(delta: -1)
                return true
            case .down:
                self.moveMentionSelection(delta: 1)
                return true
            case .confirm:
                return self.confirmMentionSelection()
            }
        }
        textView.onPasteImages = { [weak self] newAttachments in
            self?.appendAttachments(newAttachments)
        }

        editorScrollView.translatesAutoresizingMaskIntoConstraints = false
        editorScrollView.drawsBackground = false
        editorScrollView.borderType = .noBorder
        editorScrollView.hasVerticalScroller = true
        editorScrollView.hasHorizontalScroller = false
        editorScrollView.autohidesScrollers = true
        editorScrollView.contentView.drawsBackground = false
        editorScrollView.documentView = textView

        placeholderLabel.font = .systemFont(ofSize: 13, weight: .regular)
        placeholderLabel.lineBreakMode = .byTruncatingTail
        placeholderLabel.usesSingleLineMode = true
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false

        footerRow.translatesAutoresizingMaskIntoConstraints = false

        attachMenuButton.target = self
        attachMenuButton.action = #selector(attachMenuTapped)
        attachMenuButton.setAccessibilityLabel("Add files or images")

        shortcutHintLabel.font = .systemFont(ofSize: 10.5, weight: .regular)
        shortcutHintLabel.usesSingleLineMode = true
        shortcutHintLabel.lineBreakMode = .byTruncatingTail
        shortcutHintLabel.translatesAutoresizingMaskIntoConstraints = false
        shortcutHintLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        shortcutHintLabel.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
        shortcutHintLabel.isHidden = isCompactLayout

        pasteButton.onTap = { [weak self] in
            self?.triggerPasteWithoutSending()
        }
        sendButton.onTap = { [weak self] in
            self?.triggerSubmit()
        }

        footerRow.addSubview(attachMenuButton)
        footerRow.addSubview(shortcutHintLabel)
        footerRow.addSubview(pasteButton)
        footerRow.addSubview(sendButton)

        composerContainer.addSubview(attachmentsScrollView)
        composerContainer.addSubview(editorScrollView)
        composerContainer.addSubview(placeholderLabel)
        composerContainer.addSubview(footerRow)

        attachmentsHeightConstraint = attachmentsScrollView.heightAnchor.constraint(equalToConstant: 0)
        attachmentsHeightConstraint.priority = NSLayoutConstraint.Priority(999)

        editorTopConstraint = editorScrollView.topAnchor.constraint(
            equalTo: attachmentsScrollView.bottomAnchor,
            constant: 0
        )

        editorHeightConstraint = editorScrollView.heightAnchor.constraint(equalToConstant: Self.minEditorHeight)
        editorHeightConstraint.priority = NSLayoutConstraint.Priority(480)

        let footerHeightConstraint = footerRow.heightAnchor.constraint(equalToConstant: Self.composerFooterHeight)
        footerHeightConstraint.priority = NSLayoutConstraint.Priority(999)

        let footerBottomConstraint = footerRow.bottomAnchor.constraint(
            equalTo: composerContainer.bottomAnchor,
            constant: -Self.composerBottomInset
        )
        footerBottomConstraint.priority = NSLayoutConstraint.Priority(999)

        let hintTrailingConstraint = shortcutHintLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: pasteButton.leadingAnchor,
            constant: -6
        )
        hintTrailingConstraint.priority = NSLayoutConstraint.Priority(999)

        NSLayoutConstraint.activate([
            attachmentsScrollView.topAnchor.constraint(
                equalTo: composerContainer.topAnchor,
                constant: Self.composerTopInset
            ),
            attachmentsScrollView.leadingAnchor.constraint(equalTo: composerContainer.leadingAnchor, constant: 14),
            attachmentsScrollView.trailingAnchor.constraint(equalTo: composerContainer.trailingAnchor, constant: -14),
            attachmentsHeightConstraint,

            attachmentsStackView.topAnchor.constraint(equalTo: attachmentsScrollView.contentView.topAnchor),
            attachmentsStackView.bottomAnchor.constraint(equalTo: attachmentsScrollView.contentView.bottomAnchor),
            attachmentsStackView.leadingAnchor.constraint(equalTo: attachmentsScrollView.contentView.leadingAnchor),

            editorTopConstraint,
            editorScrollView.leadingAnchor.constraint(
                equalTo: composerContainer.leadingAnchor,
                constant: Self.editorHorizontalInset
            ),
            editorScrollView.trailingAnchor.constraint(
                equalTo: composerContainer.trailingAnchor,
                constant: -Self.editorHorizontalInset
            ),
            editorHeightConstraint,

            placeholderLabel.topAnchor.constraint(equalTo: editorScrollView.topAnchor, constant: 8),
            placeholderLabel.leadingAnchor.constraint(equalTo: editorScrollView.leadingAnchor, constant: 4),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: editorScrollView.trailingAnchor, constant: -4),

            footerRow.topAnchor.constraint(
                equalTo: editorScrollView.bottomAnchor,
                constant: Self.composerFooterTopGap
            ),
            footerRow.leadingAnchor.constraint(equalTo: composerContainer.leadingAnchor, constant: 10),
            footerRow.trailingAnchor.constraint(equalTo: composerContainer.trailingAnchor, constant: -12),
            footerBottomConstraint,
            footerHeightConstraint,

            attachMenuButton.leadingAnchor.constraint(equalTo: footerRow.leadingAnchor),
            attachMenuButton.centerYAnchor.constraint(equalTo: footerRow.centerYAnchor),
            attachMenuButton.widthAnchor.constraint(equalToConstant: 24),
            attachMenuButton.heightAnchor.constraint(equalToConstant: 24),

            shortcutHintLabel.leadingAnchor.constraint(equalTo: attachMenuButton.trailingAnchor, constant: 6),
            shortcutHintLabel.centerYAnchor.constraint(equalTo: footerRow.centerYAnchor),
            hintTrailingConstraint,

            sendButton.trailingAnchor.constraint(equalTo: footerRow.trailingAnchor),
            sendButton.centerYAnchor.constraint(equalTo: footerRow.centerYAnchor),

            pasteButton.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -6),
            pasteButton.centerYAnchor.constraint(equalTo: footerRow.centerYAnchor),
        ])

        syncComposerState()
    }

    private func applyContext(_ context: AgentPromptContext) {
        let trimmedTitle = context.title.trimmingCharacters(in: .whitespacesAndNewlines)
        titleLabel.stringValue = trimmedTitle.isEmpty ? "Prompt" : trimmedTitle

        if let kind = context.agentKind, let icon = PhasmIcons.agentIcon(kind, size: 15) {
            agentIconView.image = icon
            agentIconView.contentTintColor = PhasmColors.textPrimary
        } else {
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            let sparkles = NSImage(
                systemSymbolName: "sparkles",
                accessibilityDescription: "Agent"
            )?.withSymbolConfiguration(symbolConfig)
            sparkles?.isTemplate = true
            agentIconView.image = sparkles
            agentIconView.contentTintColor = PhasmColors.accentBlue
        }

        let trimmedSubtitle = context.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let showSubtitle = !isCompactLayout && !trimmedSubtitle.isEmpty
        subtitleLabel.stringValue = showSubtitle ? "· \(trimmedSubtitle)" : ""
        subtitleLabel.isHidden = !showSubtitle

        if let badge = context.statusBadgeText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !badge.isEmpty
        {
            statusPillView.configure(text: badge, status: context.status)
            statusPillView.isHidden = false
        } else {
            statusPillView.isHidden = true
        }
    }

    private func rebuildHistoryRows() {
        for view in historyStackView.arrangedSubviews {
            historyStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        for entry in currentHistory {
            let timeText = Self.timeFormatter.string(from: entry.timestamp)
            let row = PromptHistoryRowView(text: entry.text, timestampText: timeText)
            row.onSelect = { [weak self] selectedText in
                guard let self else { return }
                self.setDraftText(selectedText)
                self.focusEditor()
                self.onDraftChanged?(selectedText)
            }
            historyStackView.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: historyStackView.widthAnchor).isActive = true
        }

        syncUpperSectionVisibility()
        updateScrollableHeights()
        if !isMentionActive && !currentHistory.isEmpty {
            scrollHistoryToBottom()
        }
    }

    private func syncUpperSectionVisibility() {
        if isMentionActive {
            upperContainer.isHidden = false
            upperDivider.isHidden = false
            historyScrollView.isHidden = true
            mentionScrollView.isHidden = false
            mentionEmptyLabel.stringValue = isMentionLoading ? "Indexing project files…" : "No matching files"
            mentionEmptyLabel.isHidden = !mentionEntries.isEmpty
        } else {
            mentionScrollView.isHidden = true
            mentionEmptyLabel.isHidden = true
            let hasHistory = !currentHistory.isEmpty
            upperContainer.isHidden = !hasHistory
            upperDivider.isHidden = !hasHistory
            historyScrollView.isHidden = !hasHistory
        }
    }

    private func rebuildAttachmentChips() {
        for view in attachmentsStackView.arrangedSubviews {
            attachmentsStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let isEmpty = attachments.isEmpty
        attachmentsScrollView.isHidden = isEmpty
        attachmentsHeightConstraint.constant = isEmpty ? 0 : Self.attachmentsRowHeight
        editorTopConstraint.constant = isEmpty ? 0 : Self.attachmentsBottomGap

        for attachment in attachments {
            let chip = PromptImageAttachmentChipView(attachment: attachment)
            chip.onRemove = { [weak self] id in
                self?.removeAttachment(id: id)
            }
            attachmentsStackView.addArrangedSubview(chip)
        }
    }

    private func appendAttachments(_ newAttachments: [PromptImageAttachment]) {
        guard !newAttachments.isEmpty else { return }
        attachments.append(contentsOf: newAttachments)
        rebuildAttachmentChips()
        syncComposerState()
        updateScrollableHeights()
        onAttachmentsChanged?(attachments)
    }

    private func removeAttachment(id: UUID) {
        attachments.removeAll { $0.id == id }
        rebuildAttachmentChips()
        syncComposerState()
        updateScrollableHeights()
        onAttachmentsChanged?(attachments)
    }

    private func updateScrollableHeights() {
        let sizingMaxHeight = currentSizing.maxHeight > 0 ? CGFloat(currentSizing.maxHeight) : Self.defaultMaxHeight
        let maxCardHeight = fixedCardSize?.height
            ?? (maxHeightOverride.map { min(sizingMaxHeight, $0) } ?? sizingMaxHeight)
        let hasHistory = !currentHistory.isEmpty
        let hasUpperSection = isMentionActive || hasHistory
        let attachmentsExtra: CGFloat = attachments.isEmpty ? 0 : (Self.attachmentsRowHeight + Self.attachmentsBottomGap)
        let fixedChromeHeight = Self.headerHeight
            + 1 // headerDivider
            + (hasUpperSection ? 1 : 0) // upperDivider
            + Self.composerTopInset
            + attachmentsExtra
            + Self.composerFooterTopGap
            + Self.composerFooterHeight
            + Self.composerBottomInset

        let remainingBudget = max(0, maxCardHeight - fixedChromeHeight)
        let isFixedHeight = fixedCardSize != nil
        let desiredEditorHeight = isFixedHeight ? remainingBudget : measureDesiredEditorHeight()

        if isMentionActive {
            let editorFloor = min(Self.minEditorHeight, remainingBudget)
            let desiredMentionHeight = min(
                Self.maxMentionHeight,
                max(
                    Self.minMentionHeight,
                    CGFloat(max(1, mentionEntries.count)) * Self.mentionRowHeight + Self.mentionVerticalPadding * 2
                )
            )
            let actualMentionHeight: CGFloat
            let clampedEditor: CGFloat
            if isFixedHeight {
                actualMentionHeight = min(desiredMentionHeight, max(0, remainingBudget - editorFloor))
                clampedEditor = max(0, remainingBudget - actualMentionHeight)
            } else {
                clampedEditor = min(
                    max(editorFloor, desiredEditorHeight),
                    max(editorFloor, remainingBudget - min(desiredMentionHeight, max(0, remainingBudget - editorFloor)))
                )
                let availableForMention = max(0, remainingBudget - clampedEditor)
                actualMentionHeight = min(desiredMentionHeight, availableForMention)
            }

            if abs(upperHeightConstraint.constant - actualMentionHeight) > 0.5 {
                upperHeightConstraint.constant = actualMentionHeight
            }
            if abs(editorHeightConstraint.constant - clampedEditor) > 0.5 {
                editorHeightConstraint.constant = clampedEditor
            }
        } else if !hasHistory {
            let clampedEditor: CGFloat
            if isFixedHeight {
                clampedEditor = remainingBudget
            } else {
                let floorHeight = min(Self.minEditorHeight, remainingBudget)
                clampedEditor = min(max(floorHeight, desiredEditorHeight), remainingBudget)
            }
            if abs(upperHeightConstraint.constant) > 0.5 {
                upperHeightConstraint.constant = 0
            }
            if abs(editorHeightConstraint.constant - clampedEditor) > 0.5 {
                editorHeightConstraint.constant = clampedEditor
            }
        } else {
            let cardWidth = fixedCardSize?.width
                ?? (currentSizing.cardWidth > 1 ? CGFloat(currentSizing.cardWidth) : bounds.width)
            let targetWidth = max(120, cardWidth)
            if abs(historyDocumentView.frame.width - targetWidth) > 0.5 {
                historyDocumentView.frame.size.width = targetWidth
            }

            historyStackView.layoutSubtreeIfNeeded()
            let historyContentHeight = historyStackView.fittingSize.height + Self.historyVerticalPadding * 2

            let editorFloor = min(Self.minEditorHeight, floor(remainingBudget * 0.45))
            let maxHistoryAllowed = max(0, remainingBudget - editorFloor)
            let preferredHistoryCap = max(Self.minHistoryHeight, floor(remainingBudget * 0.55))
            let actualHistoryHeight: CGFloat
            let actualEditorHeight: CGFloat
            if isFixedHeight {
                actualHistoryHeight = min(historyContentHeight, min(maxHistoryAllowed, preferredHistoryCap))
                actualEditorHeight = max(0, remainingBudget - actualHistoryHeight)
            } else {
                let desiredEditorWithinBudget = min(
                    desiredEditorHeight,
                    max(editorFloor, remainingBudget - min(historyContentHeight, preferredHistoryCap))
                )
                actualHistoryHeight = min(
                    historyContentHeight,
                    max(0, min(maxHistoryAllowed, remainingBudget - desiredEditorWithinBudget))
                )
                actualEditorHeight = min(
                    max(editorFloor, desiredEditorHeight),
                    max(editorFloor, remainingBudget - actualHistoryHeight)
                )
            }

            if abs(upperHeightConstraint.constant - actualHistoryHeight) > 0.5 {
                upperHeightConstraint.constant = actualHistoryHeight
            }
            if abs(editorHeightConstraint.constant - actualEditorHeight) > 0.5 {
                editorHeightConstraint.constant = actualEditorHeight
            }
        }

        if let fixedHeight = fixedCardSize?.height {
            computedPreferredHeight = max(1, ceil(fixedHeight))
            return
        }

        let totalHeight = min(
            maxCardHeight,
            max(1, ceil(fixedChromeHeight + upperHeightConstraint.constant + editorHeightConstraint.constant))
        )
        let heightChanged = abs(computedPreferredHeight - totalHeight) > 0.5
        computedPreferredHeight = totalHeight
        if heightChanged {
            onPreferredHeightChanged?()
        }
    }

    private func measureDesiredEditorHeight() -> CGFloat {
        guard let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer
        else {
            return Self.minEditorHeight
        }

        let targetCardWidth = fixedCardSize?.width
            ?? (currentSizing.cardWidth > 1 ? CGFloat(currentSizing.cardWidth) : bounds.width)
        let fallbackWidth = max(100, targetCardWidth - Self.editorHorizontalInset * 2)
        let viewportWidth = abs(bounds.width - targetCardWidth) <= 0.5 && editorScrollView.contentView.bounds.width > 1
            ? editorScrollView.contentView.bounds.width
            : fallbackWidth
        let containerWidth = max(60, viewportWidth - textView.textContainerInset.width * 2)
        if abs(textContainer.containerSize.width - containerWidth) > 0.5 {
            textContainer.containerSize = NSSize(width: containerWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        layoutManager.ensureLayout(for: textContainer)
        let usedHeight = layoutManager.usedRect(for: textContainer).height
        let lineHeight = layoutManager.defaultLineHeight(for: textView.font ?? .systemFont(ofSize: 13))
        let threeLineFloor = max(Self.minEditorHeight, ceil(lineHeight * 3) + textView.textContainerInset.height * 2)
        let contentHeight = max(lineHeight, usedHeight) + textView.textContainerInset.height * 2
        return ceil(max(threeLineFloor, contentHeight))
    }

    private func scrollHistoryToBottom() {
        historyDocumentView.layoutSubtreeIfNeeded()
        let maxY = max(0, historyDocumentView.frame.height - historyScrollView.contentView.bounds.height)
        historyScrollView.contentView.scroll(to: NSPoint(x: 0, y: maxY))
        historyScrollView.reflectScrolledClipView(historyScrollView.contentView)
    }

    private func syncComposerState() {
        let raw = textView.string
        placeholderLabel.isHidden = !raw.isEmpty
        let canSend = PromptComposer.compose(text: raw, attachments: attachments) != nil
        pasteButton.isEnabled = canSend
        sendButton.isEnabled = canSend
    }

    private func triggerSubmit() {
        guard let composed = PromptComposer.compose(text: textView.string, attachments: attachments) else { return }
        dismissMentionList()
        onSubmit?(composed)
    }

    private func triggerPasteWithoutSending() {
        guard let composed = PromptComposer.compose(text: textView.string, attachments: attachments) else { return }
        dismissMentionList()
        onPasteWithoutSending?(composed)
    }

    // MARK: - + Menu Actions

    @objc private func attachMenuTapped() {
        let menu = NSMenu()

        let mentionItem = NSMenuItem(
            title: "Mention Project File (@)",
            action: #selector(menuMentionProjectFile),
            keyEquivalent: ""
        )
        mentionItem.target = self
        mentionItem.image = NSImage(systemSymbolName: "at", accessibilityDescription: nil)
        menu.addItem(mentionItem)

        let attachImageItem = NSMenuItem(
            title: "Attach Image…",
            action: #selector(menuAttachImage),
            keyEquivalent: ""
        )
        attachImageItem.target = self
        attachImageItem.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        menu.addItem(attachImageItem)

        let attachFileItem = NSMenuItem(
            title: "Attach File from Disk…",
            action: #selector(menuAttachFileFromDisk),
            keyEquivalent: ""
        )
        attachFileItem.target = self
        attachFileItem.image = NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
        menu.addItem(attachFileItem)

        menu.update()
        let menuHeight = menu.size.height
        let anchorY: CGFloat = attachMenuButton.isFlipped
            ? -(menuHeight + 4)
            : (attachMenuButton.bounds.maxY + menuHeight + 4)
        let anchor = NSPoint(x: 0, y: anchorY)

        attachMenuButton.isActiveState = true
        defer { attachMenuButton.isActiveState = false }
        menu.popUp(positioning: nil, at: anchor, in: attachMenuButton)
    }

    @objc private func menuMentionProjectFile() {
        triggerMentionFromButton()
    }

    @objc private func menuAttachImage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.prompt = "Attach"
        if let root = repositoryRoot {
            panel.directoryURL = root
        }

        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            if response == .OK, !panel.urls.isEmpty {
                let newAttachments = panel.urls.map { PromptImageAttachment(fileURL: $0) }
                self.appendAttachments(newAttachments)
            }
            self.window?.makeKeyAndOrderFront(nil)
            self.window?.makeFirstResponder(self.textView)
        }

        if let hostWindow = window?.parent ?? window {
            panel.beginSheetModal(for: hostWindow) { response in
                finish(response)
            }
        } else {
            let response = panel.runModal()
            finish(response)
        }
    }

    @objc private func menuAttachFileFromDisk() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        if let root = repositoryRoot {
            panel.directoryURL = root
        }

        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            if response == .OK, !panel.urls.isEmpty {
                self.insertFileReferences(panel.urls)
            }
            self.window?.makeKeyAndOrderFront(nil)
            self.window?.makeFirstResponder(self.textView)
        }

        if let hostWindow = window?.parent ?? window {
            panel.beginSheetModal(for: hostWindow) { response in
                finish(response)
            }
        } else {
            let response = panel.runModal()
            finish(response)
        }
    }

    private func insertFileReferences(_ urls: [URL]) {
        let tokens = urls.map { formattedFileReference(for: $0) }
        guard !tokens.isEmpty else { return }
        let selected = textView.selectedRange()
        let nsText = textView.string as NSString
        var prefix = ""
        if selected.location > 0 && selected.location <= nsText.length {
            let prevChar = nsText.substring(with: NSRange(location: selected.location - 1, length: 1))
            if prevChar.rangeOfCharacter(from: .whitespacesAndNewlines) == nil {
                prefix = " "
            }
        }
        let snippet = prefix + tokens.joined(separator: " ") + " "
        insertSnippetAtSelection(snippet)
    }

    private func formattedFileReference(for fileURL: URL) -> String {
        let standardizedFile = fileURL.standardizedFileURL
        if let root = repositoryRoot?.standardizedFileURL {
            let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
            if standardizedFile.path.hasPrefix(rootPath) {
                let rel = String(standardizedFile.path.dropFirst(rootPath.count))
                if !rel.isEmpty {
                    return "@\(rel)"
                }
            }
        }
        return standardizedFile.path
    }

    private func insertSnippetAtSelection(_ snippet: String) {
        let selected = textView.selectedRange()
        if textView.shouldChangeText(in: selected, replacementString: snippet) {
            textView.replaceCharacters(in: selected, with: snippet)
            textView.didChangeText()
        }
    }

    // MARK: - Inline @-Mention Autocomplete

    private func triggerMentionFromButton() {
        window?.makeFirstResponder(textView)
        if let token = currentMentionToken() {
            showMentionList(for: token)
            return
        }
        let selected = textView.selectedRange()
        let nsText = textView.string as NSString
        var prefix = "@"
        if selected.location > 0 && selected.location <= nsText.length {
            let prevChar = nsText.substring(with: NSRange(location: selected.location - 1, length: 1))
            if prevChar.rangeOfCharacter(from: .whitespacesAndNewlines) == nil {
                prefix = " @"
            }
        }
        insertSnippetAtSelection(prefix)
    }

    private func updateMentionAutocomplete() {
        guard let token = currentMentionToken() else {
            dismissMentionList()
            return
        }
        showMentionList(for: token)
    }

    private func showMentionList(for token: (range: NSRange, query: String)) {
        activeMentionRange = token.range
        isMentionActive = true
        preloadProjectFilesIfNeeded()
        mentionEntries = FuzzyMatcher.filterAndRank(query: token.query, entries: cachedFiles, limit: 30)
        isMentionLoading = cachedFilesRoot == nil && repositoryRoot != nil
        mentionTableView.reloadData()
        if !mentionEntries.isEmpty {
            mentionTableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            mentionTableView.scrollRowToVisible(0)
        }
        syncUpperSectionVisibility()
        updateScrollableHeights()
    }

    private func dismissMentionList() {
        let wasActive = isMentionActive
        activeMentionRange = nil
        isMentionActive = false
        isMentionLoading = false
        mentionEntries = []
        guard wasActive else { return }
        mentionTableView.reloadData()
        syncUpperSectionVisibility()
        updateScrollableHeights()
        if !currentHistory.isEmpty {
            scrollHistoryToBottom()
        }
    }

    private func moveMentionSelection(delta: Int) {
        guard !mentionEntries.isEmpty else { return }
        let current = mentionTableView.selectedRow
        let next = current < 0 ? 0 : max(0, min(mentionEntries.count - 1, current + delta))
        mentionTableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        mentionTableView.scrollRowToVisible(next)
    }

    @discardableResult
    private func confirmMentionSelection() -> Bool {
        guard !mentionEntries.isEmpty else { return false }
        let row = mentionTableView.selectedRow >= 0 ? mentionTableView.selectedRow : 0
        guard mentionEntries.indices.contains(row) else { return false }
        applyMentionSelection(mentionEntries[row])
        return true
    }

    @objc private func mentionRowClicked() {
        let row = mentionTableView.clickedRow
        guard mentionEntries.indices.contains(row) else { return }
        applyMentionSelection(mentionEntries[row])
    }

    private func applyMentionSelection(_ entry: ProjectFileEntry) {
        let replacement = "@\(entry.relativePath) "
        let targetRange = activeMentionRange ?? textView.selectedRange()
        dismissMentionList()
        if textView.shouldChangeText(in: targetRange, replacementString: replacement) {
            textView.replaceCharacters(in: targetRange, with: replacement)
            textView.didChangeText()
        }
        window?.makeFirstResponder(textView)
    }

    private func currentMentionToken() -> (range: NSRange, query: String)? {
        let sel = textView.selectedRange()
        guard sel.length == 0 else { return nil }
        let nsText = textView.string as NSString
        guard sel.location <= nsText.length else { return nil }

        var scan = sel.location
        while scan > 0 {
            let prevRange = nsText.rangeOfComposedCharacterSequence(at: scan - 1)
            let ch = nsText.substring(with: prevRange)
            if ch.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
                return nil
            }
            if ch == "@" {
                let isBoundary: Bool
                if prevRange.location == 0 {
                    isBoundary = true
                } else {
                    let beforeAt = nsText.rangeOfComposedCharacterSequence(at: prevRange.location - 1)
                    let beforeStr = nsText.substring(with: beforeAt)
                    isBoundary = beforeStr.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
                }
                guard isBoundary else { return nil }
                let tokenRange = NSRange(location: prevRange.location, length: sel.location - prevRange.location)
                let queryRange = NSRange(
                    location: prevRange.location + prevRange.length,
                    length: sel.location - (prevRange.location + prevRange.length)
                )
                let query = nsText.substring(with: queryRange)
                return (tokenRange, query)
            }
            scan = prevRange.location
        }
        return nil
    }

    private func preloadProjectFilesIfNeeded() {
        guard let root = repositoryRoot?.standardizedFileURL else { return }
        if cachedFilesRoot == root, !cachedFiles.isEmpty {
            return
        }
        fileIndexTask?.cancel()
        fileIndexTask = Task { [weak self] in
            let entries = await Task.detached(priority: .userInitiated) {
                ProjectFileIndex.collectFiles(in: root)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.cachedFilesRoot = root
            self.cachedFiles = entries
            if self.isMentionActive, let token = self.currentMentionToken() {
                self.mentionEntries = FuzzyMatcher.filterAndRank(query: token.query, entries: entries, limit: 30)
                self.isMentionLoading = false
                self.mentionTableView.reloadData()
                if !self.mentionEntries.isEmpty {
                    self.mentionTableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                    self.mentionTableView.scrollRowToVisible(0)
                }
                self.syncUpperSectionVisibility()
                self.updateScrollableHeights()
            }
        }
    }

    // MARK: - NSTableViewDataSource & NSTableViewDelegate (Inline Mentions)

    func numberOfRows(in tableView: NSTableView) -> Int {
        mentionEntries.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PhasmRoundedSelectionRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard mentionEntries.indices.contains(row) else { return nil }
        let entry = mentionEntries[row]
        let id = NSUserInterfaceItemIdentifier("PromptMentionCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? PromptMentionCellView)
            ?? PromptMentionCellView(identifier: id)
        cell.configure(entry: entry)
        return cell
    }

    // MARK: - Appearance

    private func applyAppearance() {
        titleLabel.textColor = PhasmColors.textPrimary
        subtitleLabel.textColor = PhasmColors.textSecondary
        if currentContext?.agentKind != nil {
            agentIconView.contentTintColor = PhasmColors.textPrimary
        } else {
            agentIconView.contentTintColor = PhasmColors.accentBlue
        }
        attachMenuButton.applyAppearance()
        statusPillView.refreshTheme()
        headerDivider.setColor(PhasmColors.hairline)
        upperDivider.setColor(PhasmColors.hairline)
        mentionEmptyLabel.textColor = PhasmColors.textSecondary
        if isMentionActive, !mentionEntries.isEmpty {
            let sel = mentionTableView.selectedRowIndexes
            mentionTableView.reloadData()
            if !sel.isEmpty {
                mentionTableView.selectRowIndexes(sel, byExtendingSelection: false)
            }
        }

        textView.textColor = PhasmColors.textPrimary
        textView.insertionPointColor = PhasmColors.textPrimary
        textView.typingAttributes = [
            .font: NSFont.systemFont(ofSize: 13, weight: .regular),
            .foregroundColor: PhasmColors.textPrimary,
        ]
        placeholderLabel.textColor = PhasmColors.textTertiary
        shortcutHintLabel.textColor = PhasmColors.textTertiary
        pasteButton.refreshTheme()
        sendButton.refreshTheme()
    }
}

@MainActor
private final class PromptStatusPillView: NSView, PhasmThemeRefreshable {
    private let dotView = NSView()
    private let label = NSTextField(labelWithString: "")
    private var status: AgentSessionStatus = .idle

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.xs
        layer?.masksToBounds = true

        dotView.translatesAutoresizingMaskIntoConstraints = false
        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 3

        label.font = .systemFont(ofSize: 10.5, weight: .medium)
        label.usesSingleLineMode = true
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(dotView)
        addSubview(label)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 18),

            dotView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            dotView.centerYAnchor.constraint(equalTo: centerYAnchor),
            dotView.widthAnchor.constraint(equalToConstant: 6),
            dotView.heightAnchor.constraint(equalToConstant: 6),

            label.leadingAnchor.constraint(equalTo: dotView.trailingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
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

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func configure(text: String, status: AgentSessionStatus) {
        label.stringValue = text
        self.status = status
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: self)
        label.textColor = PhasmColors.textSecondary
        let dotColor: NSColor
        switch status {
        case .working, .done:
            dotColor = PhasmColors.runningGreen
        case .needsInput:
            dotColor = PhasmColors.bellAmber
        case .error:
            dotColor = PhasmColors.gitDeleted
        case .idle:
            dotColor = PhasmColors.textTertiary
        }
        dotView.layer?.backgroundColor = dotColor.resolvedCGColor(in: self)
    }
}

@MainActor
private final class PromptHistoryRowView: NSView, PhasmThemeRefreshable {
    var onSelect: ((String) -> Void)?

    private let fullText: String
    private let bodyLabel = NSTextField(wrappingLabelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    init(text: String, timestampText: String) {
        self.fullText = text
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.masksToBounds = true
        toolTip = "Click to edit prompt"

        bodyLabel.stringValue = text
        bodyLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        bodyLabel.maximumNumberOfLines = 3
        bodyLabel.lineBreakMode = .byTruncatingTail
        bodyLabel.usesSingleLineMode = false
        bodyLabel.cell?.wraps = true
        bodyLabel.cell?.truncatesLastVisibleLine = true
        bodyLabel.isEditable = false
        bodyLabel.isSelectable = false
        bodyLabel.drawsBackground = false
        bodyLabel.isBezeled = false
        bodyLabel.translatesAutoresizingMaskIntoConstraints = false
        bodyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        timeLabel.stringValue = timestampText
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        timeLabel.usesSingleLineMode = true
        timeLabel.alignment = .right
        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(bodyLabel)
        addSubview(timeLabel)

        NSLayoutConstraint.activate([
            bodyLabel.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            bodyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            bodyLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),

            timeLabel.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            timeLabel.leadingAnchor.constraint(equalTo: bodyLabel.trailingAnchor, constant: 8),
            timeLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        ])

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(text)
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
        let availableBodyWidth = max(60, bounds.width - 8 - 8 - 8 - timeLabel.fittingSize.width)
        if abs(bodyLabel.preferredMaxLayoutWidth - availableBodyWidth) > 0.5 {
            bodyLabel.preferredMaxLayoutWidth = availableBodyWidth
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
        guard !isHovered else { return }
        isHovered = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        guard isHovered else { return }
        isHovered = false
        applyAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        isPressed = bounds.contains(point)
        applyAppearance()
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(point)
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
        if bounds.contains(point) {
            onSelect?(fullText)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?(fullText)
        return true
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        bodyLabel.textColor = PhasmColors.textPrimary
        timeLabel.textColor = PhasmColors.textTertiary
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
private final class PromptImageAttachmentChipView: NSView, PhasmThemeRefreshable {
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
private final class PromptPlaceholderLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

@MainActor
private final class PromptComposerTextView: NSTextView {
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
        guard let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty else {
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
private final class PromptActionButton: NSView, PhasmThemeRefreshable {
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
private final class PromptMentionCellView: NSTableCellView {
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

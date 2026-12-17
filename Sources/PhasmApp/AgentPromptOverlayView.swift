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
        panel.onSelectTab = { [weak self] tab in
            self?.overlayView.selectTab(tab)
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
        let fabBottomOffset =
            CGFloat(PromptOverlaySizing.defaultMargin)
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
    var onSelectTab: ((AgentPanelTab) -> Void)?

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
            if mods == .command {
                let chars = event.charactersIgnoringModifiers
                if chars == "1" || event.keyCode == 18 {
                    onSelectTab?(.compose)
                    return true
                }
                if chars == "2" || event.keyCode == 19 {
                    onSelectTab?(.sessions)
                    return true
                }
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
        if let hit = super.hitTest(point), hit is NSControl {
            return hit
        }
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
    var onTabSelected: ((AgentPanelTab) -> Void)?
    var onRequestSessions: ((Bool) -> Void)?
    var onResumeSession: ((AgentDiscoveredSession) -> Void)?
    var onRequestSessionDetail: ((AgentDiscoveredSession) -> Void)?
    var onRequestActiveThread: (() -> Void)?
    var onRequestCapabilities: (() -> Void)?
    var onOpenFile: ((URL) -> Void)?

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

    var currentWorkingDirectory: String?

    private enum ComposeUpperMode {
        case journal
        case files
        case skills
    }

    private static let headerHeight: CGFloat = 40
    private static let tabsBarHeight: CGFloat = 38
    private static let mentionRowHeight: CGFloat = 32
    private static let mentionVerticalPadding: CGFloat = 6
    private static let composerBoxPadding: CGFloat = 10
    private static let composerFooterHeight: CGFloat = 26
    private static let composerFooterTopGap: CGFloat = 6
    private static let attachmentsRowHeight: CGFloat = 44
    private static let attachmentsBottomGap: CGFloat = 6
    private static let minEditorHeight: CGFloat = 46
    private static let maxEditorHeight: CGFloat = 112
    private static let defaultMaxHeight: CGFloat = 560
    private static let preferredUpperHeight: CGFloat = 300
    private static let preferredSessionsContentHeight: CGFloat = 420

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter
    }()

    private let bodyStack = NSStackView()

    // Header (no traffic lights, no Active badge)
    private let headerView = PromptPanelHeaderView()
    private let agentIconBadge = NSView()
    private let agentIconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Agent")
    private let collapseButton = PhasmHoverButton(
        symbolName: "chevron.down",
        pointSize: 12,
        weight: .medium,
        cornerRadius: PhasmRadius.s,
        toolTip: "Collapse panel"
    )
    private let headerDivider = PhasmHairlineView(orientation: .horizontal)

    // 2-Tab Segmented Bar
    private let tabsBar = AgentPanelTabBar()
    private let tabsDivider = PhasmHairlineView(orientation: .horizontal)

    // Tab 1: Compose — Upper Container (swaps Journal / Files / Skills)
    private let upperContainer = NSView()
    private var upperHeightConstraint: NSLayoutConstraint!

    // Upper Mode 1: Journal
    private let composeJournalContainer = NSView()
    private let composeJournalStack = NSStackView()
    private let composeJournalToolbar = NSView()
    private let composeJournalSearchField = AgentPanelSearchBar(placeholder: "Search journal…")
    private let composeJournalToolbarDivider = PhasmHairlineView(orientation: .horizontal)
    private let composeSessionSubbar = NSView()
    private let composeSessionSubbarMeta = AgentMetaLineView()
    private let composeSessionSubbarDivider = PhasmHairlineView(orientation: .horizontal)
    private let composeTimelineView = AgentTimelineJournalView(allowInsert: true)

    // Upper Mode 2: Files (@ mentions)
    private let mentionContainer = NSView()
    private let mentionScrollView = NSScrollView()
    private let mentionTableView = NSTableView()
    private let mentionEmptyLabel = NSTextField(labelWithString: "No matching files")

    // Upper Mode 3: Skills & MCP (/ Skills)
    private let skillsContainer = NSView()
    private let skillsToolbar = NSView()
    private let skillsSearchField = AgentPanelSearchBar(placeholder: "Filter skills & MCP…")
    private let refreshSkillsButton = PhasmHoverButton(
        symbolName: "arrow.clockwise",
        pointSize: 11.5,
        weight: .medium,
        cornerRadius: PhasmRadius.s,
        toolTip: "Refresh skills & MCP"
    )
    private let skillsToolbarDivider = PhasmHairlineView(orientation: .horizontal)
    private let skillsScrollView = NSScrollView()
    private let skillsDocumentView = PhasmFlippedView()
    private let skillsStackView = NSStackView()
    private let skillsStateLabel = NSTextField(wrappingLabelWithString: "")

    private let upperDivider = PhasmHairlineView(orientation: .horizontal)

    // Tab 1: Compose Dock
    private let composerContainer = NSView()
    private let composeBox = NSView()
    private let attachmentsScrollView = NSScrollView()
    private let attachmentsStackView = NSStackView()
    private var attachmentsHeightConstraint: NSLayoutConstraint!
    private var editorTopConstraint: NSLayoutConstraint!
    private let editorScrollView = NSScrollView()
    private let textView = PromptComposerTextView()
    private let placeholderLabel = PromptPlaceholderLabel(labelWithString: "Write a prompt… (@ files, / skills)")
    private let footerRow = NSView()
    private let skillsChipButton = ComposeChipButton(title: "/ Skills", toolTip: "Browse skills & MCP")
    private let filesChipButton = ComposeChipButton(title: "@ File", toolTip: "Mention project file")
    private let attachImageButton = ComposeChipButton(title: nil, symbolName: "photo", toolTip: "Attach image")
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

    // Tab 2: Sessions (Subview A: Flat List, Subview B: In-Tab Detail)
    private let sessionsContainer = NSView()
    private var sessionsHeightConstraint: NSLayoutConstraint!

    // Subview A: Sessions List
    private let sessionsListView = NSView()
    private let sessionsToolbar = NSView()
    private let sessionsSearchField = AgentPanelSearchBar(placeholder: "Search sessions…")
    private let allProjectsButton = ComposeChipButton(title: "All projects", toolTip: "Show sessions across all projects")
    private let refreshSessionsButton = PhasmHoverButton(
        symbolName: "arrow.clockwise",
        pointSize: 11.5,
        weight: .medium,
        cornerRadius: PhasmRadius.s,
        toolTip: "Refresh sessions"
    )
    private let sessionsToolbarDivider = PhasmHairlineView(orientation: .horizontal)
    private let sessionsScrollView = NSScrollView()
    private let sessionsDocumentView = PhasmFlippedView()
    private let sessionsStackView = NSStackView()
    private let sessionsStateStack = NSStackView()
    private let sessionsStateLabel = NSTextField(labelWithString: "")
    private let showAllProjectsButton = PromptActionButton(
        title: "Show all projects",
        symbolName: nil,
        style: .secondary,
        toolTip: "List sessions across all projects"
    )

    // Subview B: Selected Session Journal (in-tab drill-down)
    private let sessionsDetailView = NSView()
    private let detailHeaderBar = NSView()
    private let detailBackButton = PhasmHoverButton(
        symbolName: "chevron.left",
        pointSize: 13,
        weight: .semibold,
        cornerRadius: PhasmRadius.s,
        toolTip: "Back to sessions"
    )
    private let detailTitleLabel = NSTextField(labelWithString: "")
    private let detailSubtitleMeta = AgentMetaLineView()
    private let detailHeaderDivider = PhasmHairlineView(orientation: .horizontal)
    private let detailToolbar = NSView()
    private let detailSearchField = AgentPanelSearchBar(placeholder: "Search journal…")
    private let detailToolbarDivider = PhasmHairlineView(orientation: .horizontal)
    private let detailTimelineView = AgentTimelineJournalView(allowInsert: false)
    private let detailFooterDivider = PhasmHairlineView(orientation: .horizontal)
    private let detailFooterBar = NSView()
    private let detailFooterHintLabel = NSTextField(labelWithString: "Viewing past session")
    private let detailResumeButton = PromptActionButton(
        title: "Resume in TUI",
        symbolName: "arrow.up.right",
        iconPosition: .trailing,
        style: .primary,
        toolTip: "Resume this session in a new terminal tab"
    )

    // State
    private(set) var activeTab: AgentPanelTab = .compose
    private var upperMode: ComposeUpperMode = .journal
    private var allSessions: [AgentDiscoveredSession] = []
    private var isSessionsLoading = false
    private(set) var includeAllProjects = false
    private(set) var selectedDetailSession: AgentDiscoveredSession?

    private var activeThreadMessages: [AgentThreadMessage] = []
    private var activeThreadSessionID: String?
    private var isActiveThreadLoading = false
    private var detailThreadMessages: [AgentThreadMessage] = []
    private var isDetailThreadLoading = false

    private var capabilitiesSnapshot = AgentCapabilitiesSnapshot.empty
    private var isCapabilitiesLoading = false
    private var hasLoadedCapabilities = false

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

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        updateScrollableHeights()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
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
        if activeTab == .compose {
            if upperMode == .files {
                dismissMentionList()
                return
            }
            if upperMode == .skills {
                setUpperMode(.journal)
                focusEditor()
                return
            }
        } else if activeTab == .sessions, selectedDetailSession != nil {
            exitSessionDetail()
            return
        }
        onDismiss?()
    }

    func dismissTransientPopovers() {
        dismissMentionList()
        if upperMode == .skills {
            setUpperMode(.journal)
        }
    }

    func resetForPresent() {
        selectedDetailSession = nil
        composeJournalSearchField.stringValue = ""
        composeTimelineView.setSearchQuery("")
        skillsSearchField.stringValue = ""
        detailSearchField.stringValue = ""
        detailTimelineView.setSearchQuery("")
        dismissMentionList()
        setUpperMode(.journal)
        syncSessionsSubviewVisibility()
    }

    func refreshTheme() {
        applyAppearance()
    }

    func selectTab(_ tab: AgentPanelTab, notify: Bool = true) {
        let changed = activeTab != tab
        activeTab = tab
        tabsBar.select(tab, notify: false)
        if tab != .compose {
            dismissMentionList()
            if upperMode == .skills {
                setUpperMode(.journal)
            }
        }
        syncActiveTabVisibility()
        updateScrollableHeights()
        if tab == .compose {
            focusEditor()
        }
        if notify && changed {
            onTabSelected?(tab)
        }
    }

    // MARK: - Data Setters

    var hasActiveThreadMessages: Bool {
        !activeThreadMessages.isEmpty
    }

    func setActiveThreadLoading(_ loading: Bool) {
        isActiveThreadLoading = loading
        if loading {
            composeTimelineView.setLoading(true, message: "Loading journal…")
            updateComposeSessionSubbar()
        } else {
            refreshComposeTimeline(scrollToBottom: false)
        }
    }

    func setActiveThreadMessages(_ messages: [AgentThreadMessage], sessionID: String? = nil) {
        if let sessionID,
           sessionID == activeThreadSessionID,
           messages.isEmpty,
           !activeThreadMessages.isEmpty
        {
            isActiveThreadLoading = false
            refreshComposeTimeline(scrollToBottom: false)
            return
        }
        isActiveThreadLoading = false
        activeThreadSessionID = sessionID
        activeThreadMessages = messages
        let hasQuery = !composeJournalSearchField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
        refreshComposeTimeline(scrollToBottom: !hasQuery)
    }

    func setSessionsLoading(_ loading: Bool) {
        isSessionsLoading = loading
        rebuildSessionRows()
    }

    func setSessions(_ sessions: [AgentDiscoveredSession]) {
        isSessionsLoading = false
        allSessions = sessions
        tabsBar.setSessionsCount(sessions.isEmpty ? nil : sessions.count)
        rebuildSessionRows()
        updateComposeSessionSubbar()
    }

    func setDetailThreadLoading(_ loading: Bool, session: AgentDiscoveredSession) {
        selectedDetailSession = session
        isDetailThreadLoading = loading
        syncDetailHeader(for: session)
        syncSessionsSubviewVisibility()
        detailTimelineView.setLoading(loading, message: "Loading session journal…")
    }

    func setDetailThreadMessages(_ messages: [AgentThreadMessage], session: AgentDiscoveredSession) {
        selectedDetailSession = session
        isDetailThreadLoading = false
        detailThreadMessages = messages
        syncDetailHeader(for: session)
        syncSessionsSubviewVisibility()
        let entries = AgentTimelineEntry.build(
            from: messages,
            agentKind: session.agentKind,
            assistantName: Self.assistantDisplayName(for: session.agentKind)
        )
        let hasQuery = !detailSearchField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
        detailTimelineView.setEntries(
            entries,
            sessionKey: "detail-\(session.id)",
            emptyHint: "No messages in this session",
            scrollToBottom: !hasQuery
        )
    }

    func setCapabilitiesLoading(_ loading: Bool) {
        isCapabilitiesLoading = loading
        rebuildSkillsRows()
    }

    func setCapabilities(_ snapshot: AgentCapabilitiesSnapshot) {
        isCapabilitiesLoading = false
        hasLoadedCapabilities = true
        capabilitiesSnapshot = snapshot
        rebuildSkillsRows()
    }

    func update(
        context: AgentPromptContext,
        history: [PromptHistoryEntry]
    ) {
        let externalIDChanged = currentContext?.externalSessionID != context.externalSessionID
        currentContext = context
        if context.externalSessionID == nil {
            activeThreadSessionID = nil
        }
        applyContext(context)

        let cappedHistory = Array(history.suffix(PromptHistoryBuffer.defaultCapacity))
        let historyChanged = currentHistory != cappedHistory
        if historyChanged {
            currentHistory = cappedHistory
        }
        if externalIDChanged || (historyChanged && context.externalSessionID == nil) {
            refreshComposeTimeline(scrollToBottom: true)
        }
        if externalIDChanged && activeTab == .sessions && selectedDetailSession == nil {
            rebuildSessionRows()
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
        placeholderLabel.stringValue =
            isCompactLayout
            ? "Write a prompt…"
            : "Write a prompt… (@ files, / skills)"
    }

    func textDidChange(_ notification: Notification) {
        guard !isUpdatingTextProgrammatically else { return }
        syncComposerState()
        updateScrollableHeights()
        updateMentionAutocomplete()
        onDraftChanged?(textView.string)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard !isUpdatingTextProgrammatically, upperMode == .files else { return }
        updateMentionAutocomplete()
    }

    // MARK: - Setup Views

    private func setupViews() {
        bodyStack.orientation = .vertical
        bodyStack.alignment = .leading
        bodyStack.spacing = 0
        bodyStack.translatesAutoresizingMaskIntoConstraints = false

        setupHeader()
        setupTabsBar()
        setupUpperSection()
        setupComposer()
        setupSessionsTab()

        bodyStack.addArrangedSubview(headerView)
        bodyStack.addArrangedSubview(headerDivider)
        bodyStack.addArrangedSubview(tabsBar)
        bodyStack.addArrangedSubview(tabsDivider)
        bodyStack.addArrangedSubview(upperContainer)
        bodyStack.addArrangedSubview(upperDivider)
        bodyStack.addArrangedSubview(composerContainer)
        bodyStack.addArrangedSubview(sessionsContainer)

        addSubview(bodyStack)

        NSLayoutConstraint.activate([
            bodyStack.topAnchor.constraint(equalTo: topAnchor),
            bodyStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            bodyStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            bodyStack.bottomAnchor.constraint(equalTo: bottomAnchor),

            headerView.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            headerDivider.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            tabsBar.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            tabsDivider.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            upperContainer.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            upperDivider.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            composerContainer.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
            sessionsContainer.widthAnchor.constraint(equalTo: bodyStack.widthAnchor),
        ])

        syncActiveTabVisibility()
    }

    private func setupHeader() {
        headerView.translatesAutoresizingMaskIntoConstraints = false
        headerView.onDoubleClick = { [weak self] in
            self?.onResetPlacement?()
        }

        agentIconBadge.wantsLayer = true
        agentIconBadge.layer?.cornerRadius = PhasmRadius.s
        agentIconBadge.translatesAutoresizingMaskIntoConstraints = false

        agentIconView.translatesAutoresizingMaskIntoConstraints = false
        agentIconView.imageScaling = .scaleProportionallyDown
        agentIconBadge.addSubview(agentIconView)

        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.usesSingleLineMode = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        collapseButton.target = self
        collapseButton.action = #selector(collapseButtonTapped)
        collapseButton.setAccessibilityLabel("Collapse panel")

        headerView.addSubview(agentIconBadge)
        headerView.addSubview(titleLabel)
        headerView.addSubview(collapseButton)

        let headerHeightConstraint = headerView.heightAnchor.constraint(equalToConstant: Self.headerHeight)
        headerHeightConstraint.priority = NSLayoutConstraint.Priority(999)

        NSLayoutConstraint.activate([
            headerHeightConstraint,

            agentIconBadge.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 14),
            agentIconBadge.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            agentIconBadge.widthAnchor.constraint(equalToConstant: 22),
            agentIconBadge.heightAnchor.constraint(equalToConstant: 22),

            agentIconView.centerXAnchor.constraint(equalTo: agentIconBadge.centerXAnchor),
            agentIconView.centerYAnchor.constraint(equalTo: agentIconBadge.centerYAnchor),
            agentIconView.widthAnchor.constraint(equalToConstant: 14),
            agentIconView.heightAnchor.constraint(equalToConstant: 14),

            titleLabel.leadingAnchor.constraint(equalTo: agentIconBadge.trailingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: collapseButton.leadingAnchor, constant: -8),

            collapseButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -10),
            collapseButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            collapseButton.widthAnchor.constraint(equalToConstant: 26),
            collapseButton.heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    private func setupTabsBar() {
        tabsBar.onSelectTab = { [weak self] tab in
            self?.selectTab(tab)
        }
        let heightConstraint = tabsBar.heightAnchor.constraint(equalToConstant: Self.tabsBarHeight)
        heightConstraint.priority = NSLayoutConstraint.Priority(999)
        heightConstraint.isActive = true
    }

    private func setupUpperSection() {
        upperContainer.translatesAutoresizingMaskIntoConstraints = false

        setupComposeJournalMode()
        setupMentionMode()
        setupSkillsMode()

        upperContainer.addSubview(composeJournalContainer)
        upperContainer.addSubview(mentionContainer)
        upperContainer.addSubview(skillsContainer)

        upperHeightConstraint = upperContainer.heightAnchor.constraint(equalToConstant: Self.preferredUpperHeight)
        upperHeightConstraint.priority = NSLayoutConstraint.Priority(485)

        NSLayoutConstraint.activate([
            upperHeightConstraint,

            composeJournalContainer.topAnchor.constraint(equalTo: upperContainer.topAnchor),
            composeJournalContainer.leadingAnchor.constraint(equalTo: upperContainer.leadingAnchor),
            composeJournalContainer.trailingAnchor.constraint(equalTo: upperContainer.trailingAnchor),
            composeJournalContainer.bottomAnchor.constraint(equalTo: upperContainer.bottomAnchor),

            mentionContainer.topAnchor.constraint(equalTo: upperContainer.topAnchor),
            mentionContainer.leadingAnchor.constraint(equalTo: upperContainer.leadingAnchor),
            mentionContainer.trailingAnchor.constraint(equalTo: upperContainer.trailingAnchor),
            mentionContainer.bottomAnchor.constraint(equalTo: upperContainer.bottomAnchor),

            skillsContainer.topAnchor.constraint(equalTo: upperContainer.topAnchor),
            skillsContainer.leadingAnchor.constraint(equalTo: upperContainer.leadingAnchor),
            skillsContainer.trailingAnchor.constraint(equalTo: upperContainer.trailingAnchor),
            skillsContainer.bottomAnchor.constraint(equalTo: upperContainer.bottomAnchor),
        ])

        syncUpperModeVisibility()
    }

    private func setupComposeJournalMode() {
        composeJournalContainer.translatesAutoresizingMaskIntoConstraints = false

        composeJournalStack.orientation = .vertical
        composeJournalStack.alignment = .leading
        composeJournalStack.spacing = 0
        composeJournalStack.translatesAutoresizingMaskIntoConstraints = false

        composeJournalToolbar.translatesAutoresizingMaskIntoConstraints = false
        composeJournalSearchField.onTextChanged = { [weak self] query in
            self?.composeTimelineView.setSearchQuery(query)
        }
        composeJournalToolbar.addSubview(composeJournalSearchField)

        composeSessionSubbar.translatesAutoresizingMaskIntoConstraints = false
        composeSessionSubbar.isHidden = true
        composeSessionSubbarDivider.isHidden = true

        composeSessionSubbar.addSubview(composeSessionSubbarMeta)

        composeTimelineView.onInsertIntoCompose = { [weak self] text in
            guard let self else { return }
            self.setDraftText(text)
            self.onDraftChanged?(text)
            self.focusEditor()
        }

        composeJournalStack.addArrangedSubview(composeJournalToolbar)
        composeJournalStack.addArrangedSubview(composeJournalToolbarDivider)
        composeJournalStack.addArrangedSubview(composeSessionSubbar)
        composeJournalStack.addArrangedSubview(composeSessionSubbarDivider)
        composeJournalStack.addArrangedSubview(composeTimelineView)
        composeJournalContainer.addSubview(composeJournalStack)

        let toolbarHeight = composeJournalToolbar.heightAnchor.constraint(equalToConstant: 46)
        toolbarHeight.priority = NSLayoutConstraint.Priority(999)
        let subbarHeight = composeSessionSubbar.heightAnchor.constraint(equalToConstant: 26)
        subbarHeight.priority = NSLayoutConstraint.Priority(999)

        NSLayoutConstraint.activate([
            composeJournalStack.topAnchor.constraint(equalTo: composeJournalContainer.topAnchor),
            composeJournalStack.leadingAnchor.constraint(equalTo: composeJournalContainer.leadingAnchor),
            composeJournalStack.trailingAnchor.constraint(equalTo: composeJournalContainer.trailingAnchor),
            composeJournalStack.bottomAnchor.constraint(equalTo: composeJournalContainer.bottomAnchor),

            composeJournalToolbar.widthAnchor.constraint(equalTo: composeJournalStack.widthAnchor),
            toolbarHeight,
            composeJournalToolbarDivider.widthAnchor.constraint(equalTo: composeJournalStack.widthAnchor),

            composeJournalSearchField.leadingAnchor.constraint(equalTo: composeJournalToolbar.leadingAnchor, constant: 12),
            composeJournalSearchField.trailingAnchor.constraint(equalTo: composeJournalToolbar.trailingAnchor, constant: -12),
            composeJournalSearchField.centerYAnchor.constraint(equalTo: composeJournalToolbar.centerYAnchor),

            composeSessionSubbar.widthAnchor.constraint(equalTo: composeJournalStack.widthAnchor),
            subbarHeight,
            composeSessionSubbarDivider.widthAnchor.constraint(equalTo: composeJournalStack.widthAnchor),

            composeSessionSubbarMeta.leadingAnchor.constraint(equalTo: composeSessionSubbar.leadingAnchor, constant: 14),
            composeSessionSubbarMeta.trailingAnchor.constraint(equalTo: composeSessionSubbar.trailingAnchor, constant: -14),
            composeSessionSubbarMeta.centerYAnchor.constraint(equalTo: composeSessionSubbar.centerYAnchor),

            composeTimelineView.widthAnchor.constraint(equalTo: composeJournalStack.widthAnchor),
        ])
    }

    private func setupMentionMode() {
        mentionContainer.translatesAutoresizingMaskIntoConstraints = false
        mentionContainer.isHidden = true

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

        mentionEmptyLabel.font = .systemFont(ofSize: 12)
        mentionEmptyLabel.alignment = .center
        mentionEmptyLabel.translatesAutoresizingMaskIntoConstraints = false
        mentionEmptyLabel.isHidden = true

        mentionContainer.addSubview(mentionScrollView)
        mentionContainer.addSubview(mentionEmptyLabel)

        NSLayoutConstraint.activate([
            mentionScrollView.topAnchor.constraint(
                equalTo: mentionContainer.topAnchor,
                constant: Self.mentionVerticalPadding
            ),
            mentionScrollView.leadingAnchor.constraint(equalTo: mentionContainer.leadingAnchor, constant: 6),
            mentionScrollView.trailingAnchor.constraint(equalTo: mentionContainer.trailingAnchor, constant: -6),
            mentionScrollView.bottomAnchor.constraint(
                equalTo: mentionContainer.bottomAnchor,
                constant: -Self.mentionVerticalPadding
            ),

            mentionEmptyLabel.centerXAnchor.constraint(equalTo: mentionContainer.centerXAnchor),
            mentionEmptyLabel.centerYAnchor.constraint(equalTo: mentionContainer.centerYAnchor),
        ])
    }

    private func setupSkillsMode() {
        skillsContainer.translatesAutoresizingMaskIntoConstraints = false
        skillsContainer.isHidden = true

        skillsToolbar.translatesAutoresizingMaskIntoConstraints = false

        skillsSearchField.onTextChanged = { [weak self] _ in
            self?.rebuildSkillsRows()
        }

        refreshSkillsButton.target = self
        refreshSkillsButton.action = #selector(refreshSkillsTapped)
        refreshSkillsButton.setAccessibilityLabel("Refresh skills and MCP")

        skillsToolbar.addSubview(skillsSearchField)
        skillsToolbar.addSubview(refreshSkillsButton)

        skillsStackView.orientation = .vertical
        skillsStackView.alignment = .leading
        skillsStackView.spacing = 2
        skillsStackView.translatesAutoresizingMaskIntoConstraints = false

        skillsDocumentView.translatesAutoresizingMaskIntoConstraints = false
        skillsDocumentView.addSubview(skillsStackView)

        skillsScrollView.translatesAutoresizingMaskIntoConstraints = false
        skillsScrollView.drawsBackground = false
        skillsScrollView.borderType = .noBorder
        skillsScrollView.hasVerticalScroller = true
        skillsScrollView.hasHorizontalScroller = false
        skillsScrollView.autohidesScrollers = true
        skillsScrollView.contentView.drawsBackground = false
        skillsScrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipViewBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: skillsScrollView.contentView
        )
        skillsScrollView.documentView = skillsDocumentView

        skillsStateLabel.font = .systemFont(ofSize: 12, weight: .regular)
        skillsStateLabel.alignment = .center
        skillsStateLabel.maximumNumberOfLines = 3
        skillsStateLabel.preferredMaxLayoutWidth = 320
        skillsStateLabel.translatesAutoresizingMaskIntoConstraints = false
        skillsStateLabel.isHidden = true

        skillsContainer.addSubview(skillsToolbar)
        skillsContainer.addSubview(skillsToolbarDivider)
        skillsContainer.addSubview(skillsScrollView)
        skillsContainer.addSubview(skillsStateLabel)

        let toolbarHeight = skillsToolbar.heightAnchor.constraint(equalToConstant: 46)
        toolbarHeight.priority = NSLayoutConstraint.Priority(999)

        NSLayoutConstraint.activate([
            skillsToolbar.topAnchor.constraint(equalTo: skillsContainer.topAnchor),
            skillsToolbar.leadingAnchor.constraint(equalTo: skillsContainer.leadingAnchor),
            skillsToolbar.trailingAnchor.constraint(equalTo: skillsContainer.trailingAnchor),
            toolbarHeight,

            skillsSearchField.leadingAnchor.constraint(equalTo: skillsToolbar.leadingAnchor, constant: 12),
            skillsSearchField.centerYAnchor.constraint(equalTo: skillsToolbar.centerYAnchor),

            refreshSkillsButton.leadingAnchor.constraint(equalTo: skillsSearchField.trailingAnchor, constant: 6),
            refreshSkillsButton.trailingAnchor.constraint(equalTo: skillsToolbar.trailingAnchor, constant: -10),
            refreshSkillsButton.centerYAnchor.constraint(equalTo: skillsToolbar.centerYAnchor),
            refreshSkillsButton.widthAnchor.constraint(equalToConstant: 24),
            refreshSkillsButton.heightAnchor.constraint(equalToConstant: 24),

            skillsToolbarDivider.topAnchor.constraint(equalTo: skillsToolbar.bottomAnchor),
            skillsToolbarDivider.leadingAnchor.constraint(equalTo: skillsContainer.leadingAnchor),
            skillsToolbarDivider.trailingAnchor.constraint(equalTo: skillsContainer.trailingAnchor),

            skillsScrollView.topAnchor.constraint(equalTo: skillsToolbarDivider.bottomAnchor),
            skillsScrollView.leadingAnchor.constraint(equalTo: skillsContainer.leadingAnchor),
            skillsScrollView.trailingAnchor.constraint(equalTo: skillsContainer.trailingAnchor),
            skillsScrollView.bottomAnchor.constraint(equalTo: skillsContainer.bottomAnchor),

            skillsDocumentView.widthAnchor.constraint(equalTo: skillsScrollView.contentView.widthAnchor),

            skillsStackView.topAnchor.constraint(equalTo: skillsDocumentView.topAnchor, constant: 6),
            skillsStackView.leadingAnchor.constraint(equalTo: skillsDocumentView.leadingAnchor, constant: 6),
            skillsStackView.trailingAnchor.constraint(equalTo: skillsDocumentView.trailingAnchor, constant: -6),
            skillsStackView.bottomAnchor.constraint(equalTo: skillsDocumentView.bottomAnchor, constant: -6),

            skillsStateLabel.centerXAnchor.constraint(equalTo: skillsScrollView.centerXAnchor),
            skillsStateLabel.centerYAnchor.constraint(equalTo: skillsScrollView.centerYAnchor),
            skillsStateLabel.leadingAnchor.constraint(greaterThanOrEqualTo: skillsContainer.leadingAnchor, constant: 24),
            skillsStateLabel.trailingAnchor.constraint(lessThanOrEqualTo: skillsContainer.trailingAnchor, constant: -24),
        ])
    }

    private func setupComposer() {
        composerContainer.translatesAutoresizingMaskIntoConstraints = false
        composerContainer.wantsLayer = true

        composeBox.translatesAutoresizingMaskIntoConstraints = false
        composeBox.wantsLayer = true
        composeBox.layer?.cornerRadius = 10
        composeBox.layer?.borderWidth = 1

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
        textView.textContainerInset = NSSize(width: 0, height: 6)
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
            guard let self, self.upperMode == .files else { return false }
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

        skillsChipButton.onTap = { [weak self] in
            self?.toggleSkillsMode()
        }
        filesChipButton.onTap = { [weak self] in
            self?.triggerMentionFromButton()
        }
        attachImageButton.onTap = { [weak self] in
            self?.menuAttachImage()
        }
        pasteButton.onTap = { [weak self] in
            self?.triggerPasteWithoutSending()
        }
        sendButton.onTap = { [weak self] in
            self?.triggerSubmit()
        }

        let leftToolsStack = NSStackView(views: [skillsChipButton, filesChipButton, attachImageButton])
        leftToolsStack.orientation = .horizontal
        leftToolsStack.alignment = .centerY
        leftToolsStack.spacing = 4
        leftToolsStack.translatesAutoresizingMaskIntoConstraints = false

        footerRow.addSubview(leftToolsStack)
        footerRow.addSubview(pasteButton)
        footerRow.addSubview(sendButton)

        composeBox.addSubview(attachmentsScrollView)
        composeBox.addSubview(editorScrollView)
        composeBox.addSubview(placeholderLabel)
        composeBox.addSubview(footerRow)
        composerContainer.addSubview(composeBox)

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

        NSLayoutConstraint.activate([
            composeBox.topAnchor.constraint(equalTo: composerContainer.topAnchor, constant: Self.composerBoxPadding),
            composeBox.leadingAnchor.constraint(equalTo: composerContainer.leadingAnchor, constant: 12),
            composeBox.trailingAnchor.constraint(equalTo: composerContainer.trailingAnchor, constant: -12),
            composeBox.bottomAnchor.constraint(equalTo: composerContainer.bottomAnchor, constant: -Self.composerBoxPadding),

            attachmentsScrollView.topAnchor.constraint(equalTo: composeBox.topAnchor, constant: 6),
            attachmentsScrollView.leadingAnchor.constraint(equalTo: composeBox.leadingAnchor, constant: 8),
            attachmentsScrollView.trailingAnchor.constraint(equalTo: composeBox.trailingAnchor, constant: -8),
            attachmentsHeightConstraint,

            attachmentsStackView.topAnchor.constraint(equalTo: attachmentsScrollView.contentView.topAnchor),
            attachmentsStackView.bottomAnchor.constraint(equalTo: attachmentsScrollView.contentView.bottomAnchor),
            attachmentsStackView.leadingAnchor.constraint(equalTo: attachmentsScrollView.contentView.leadingAnchor),

            editorTopConstraint,
            editorScrollView.leadingAnchor.constraint(equalTo: composeBox.leadingAnchor, constant: 6),
            editorScrollView.trailingAnchor.constraint(equalTo: composeBox.trailingAnchor, constant: -6),
            editorHeightConstraint,

            placeholderLabel.topAnchor.constraint(equalTo: editorScrollView.topAnchor, constant: 6),
            placeholderLabel.leadingAnchor.constraint(equalTo: editorScrollView.leadingAnchor, constant: 4),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: editorScrollView.trailingAnchor, constant: -4),

            footerRow.topAnchor.constraint(equalTo: editorScrollView.bottomAnchor, constant: Self.composerFooterTopGap),
            footerRow.leadingAnchor.constraint(equalTo: composeBox.leadingAnchor, constant: 8),
            footerRow.trailingAnchor.constraint(equalTo: composeBox.trailingAnchor, constant: -8),
            footerRow.bottomAnchor.constraint(equalTo: composeBox.bottomAnchor, constant: -7),
            footerHeightConstraint,

            leftToolsStack.leadingAnchor.constraint(equalTo: footerRow.leadingAnchor),
            leftToolsStack.centerYAnchor.constraint(equalTo: footerRow.centerYAnchor),
            leftToolsStack.trailingAnchor.constraint(lessThanOrEqualTo: pasteButton.leadingAnchor, constant: -6),

            sendButton.trailingAnchor.constraint(equalTo: footerRow.trailingAnchor),
            sendButton.centerYAnchor.constraint(equalTo: footerRow.centerYAnchor),

            pasteButton.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -6),
            pasteButton.centerYAnchor.constraint(equalTo: footerRow.centerYAnchor),
        ])

        syncComposerState()
    }

    private func setupSessionsTab() {
        sessionsContainer.translatesAutoresizingMaskIntoConstraints = false
        sessionsContainer.isHidden = true

        setupSessionsListSubview()
        setupSessionsDetailSubview()

        sessionsContainer.addSubview(sessionsListView)
        sessionsContainer.addSubview(sessionsDetailView)

        sessionsHeightConstraint = sessionsContainer.heightAnchor.constraint(
            equalToConstant: Self.preferredSessionsContentHeight
        )
        sessionsHeightConstraint.priority = NSLayoutConstraint.Priority(485)

        NSLayoutConstraint.activate([
            sessionsHeightConstraint,

            sessionsListView.topAnchor.constraint(equalTo: sessionsContainer.topAnchor),
            sessionsListView.leadingAnchor.constraint(equalTo: sessionsContainer.leadingAnchor),
            sessionsListView.trailingAnchor.constraint(equalTo: sessionsContainer.trailingAnchor),
            sessionsListView.bottomAnchor.constraint(equalTo: sessionsContainer.bottomAnchor),

            sessionsDetailView.topAnchor.constraint(equalTo: sessionsContainer.topAnchor),
            sessionsDetailView.leadingAnchor.constraint(equalTo: sessionsContainer.leadingAnchor),
            sessionsDetailView.trailingAnchor.constraint(equalTo: sessionsContainer.trailingAnchor),
            sessionsDetailView.bottomAnchor.constraint(equalTo: sessionsContainer.bottomAnchor),
        ])

        syncSessionsSubviewVisibility()
    }

    private func setupSessionsListSubview() {
        sessionsListView.translatesAutoresizingMaskIntoConstraints = false

        sessionsToolbar.translatesAutoresizingMaskIntoConstraints = false

        sessionsSearchField.onTextChanged = { [weak self] _ in
            self?.rebuildSessionRows()
        }
        sessionsSearchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sessionsSearchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        allProjectsButton.isActive = includeAllProjects
        allProjectsButton.onTap = { [weak self] in
            self?.toggleAllProjects()
        }

        refreshSessionsButton.target = self
        refreshSessionsButton.action = #selector(refreshSessionsTapped)
        refreshSessionsButton.setAccessibilityLabel("Refresh sessions")

        sessionsToolbar.addSubview(sessionsSearchField)
        sessionsToolbar.addSubview(allProjectsButton)
        sessionsToolbar.addSubview(refreshSessionsButton)

        sessionsStackView.orientation = .vertical
        sessionsStackView.alignment = .leading
        sessionsStackView.spacing = 0
        sessionsStackView.translatesAutoresizingMaskIntoConstraints = false

        sessionsDocumentView.translatesAutoresizingMaskIntoConstraints = false
        sessionsDocumentView.addSubview(sessionsStackView)

        sessionsScrollView.translatesAutoresizingMaskIntoConstraints = false
        sessionsScrollView.drawsBackground = false
        sessionsScrollView.borderType = .noBorder
        sessionsScrollView.hasVerticalScroller = true
        sessionsScrollView.hasHorizontalScroller = false
        sessionsScrollView.autohidesScrollers = true
        sessionsScrollView.contentView.drawsBackground = false
        sessionsScrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipViewBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: sessionsScrollView.contentView
        )
        sessionsScrollView.documentView = sessionsDocumentView

        sessionsStateLabel.font = .systemFont(ofSize: 12, weight: .regular)
        sessionsStateLabel.alignment = .center
        sessionsStateLabel.translatesAutoresizingMaskIntoConstraints = false

        showAllProjectsButton.isEnabled = true
        showAllProjectsButton.isHidden = true
        showAllProjectsButton.onTap = { [weak self] in
            self?.enableAllProjectsFromEmptyState()
        }

        sessionsStateStack.orientation = .vertical
        sessionsStateStack.alignment = .centerX
        sessionsStateStack.spacing = 8
        sessionsStateStack.translatesAutoresizingMaskIntoConstraints = false
        sessionsStateStack.addArrangedSubview(sessionsStateLabel)
        sessionsStateStack.addArrangedSubview(showAllProjectsButton)
        sessionsStateStack.isHidden = true

        sessionsListView.addSubview(sessionsToolbar)
        sessionsListView.addSubview(sessionsToolbarDivider)
        sessionsListView.addSubview(sessionsScrollView)
        sessionsListView.addSubview(sessionsStateStack)

        let toolbarHeightConstraint = sessionsToolbar.heightAnchor.constraint(equalToConstant: 46)
        toolbarHeightConstraint.priority = NSLayoutConstraint.Priority(999)

        NSLayoutConstraint.activate([
            sessionsToolbar.topAnchor.constraint(equalTo: sessionsListView.topAnchor),
            sessionsToolbar.leadingAnchor.constraint(equalTo: sessionsListView.leadingAnchor),
            sessionsToolbar.trailingAnchor.constraint(equalTo: sessionsListView.trailingAnchor),
            toolbarHeightConstraint,

            sessionsSearchField.leadingAnchor.constraint(equalTo: sessionsToolbar.leadingAnchor, constant: 12),
            sessionsSearchField.centerYAnchor.constraint(equalTo: sessionsToolbar.centerYAnchor),

            allProjectsButton.leadingAnchor.constraint(equalTo: sessionsSearchField.trailingAnchor, constant: 8),
            allProjectsButton.centerYAnchor.constraint(equalTo: sessionsToolbar.centerYAnchor),

            refreshSessionsButton.leadingAnchor.constraint(equalTo: allProjectsButton.trailingAnchor, constant: 6),
            refreshSessionsButton.trailingAnchor.constraint(equalTo: sessionsToolbar.trailingAnchor, constant: -10),
            refreshSessionsButton.centerYAnchor.constraint(equalTo: sessionsToolbar.centerYAnchor),
            refreshSessionsButton.widthAnchor.constraint(equalToConstant: 24),
            refreshSessionsButton.heightAnchor.constraint(equalToConstant: 24),

            sessionsToolbarDivider.topAnchor.constraint(equalTo: sessionsToolbar.bottomAnchor),
            sessionsToolbarDivider.leadingAnchor.constraint(equalTo: sessionsListView.leadingAnchor),
            sessionsToolbarDivider.trailingAnchor.constraint(equalTo: sessionsListView.trailingAnchor),

            sessionsScrollView.topAnchor.constraint(equalTo: sessionsToolbarDivider.bottomAnchor),
            sessionsScrollView.leadingAnchor.constraint(equalTo: sessionsListView.leadingAnchor),
            sessionsScrollView.trailingAnchor.constraint(equalTo: sessionsListView.trailingAnchor),
            sessionsScrollView.bottomAnchor.constraint(equalTo: sessionsListView.bottomAnchor),

            sessionsDocumentView.widthAnchor.constraint(equalTo: sessionsScrollView.contentView.widthAnchor),

            sessionsStackView.topAnchor.constraint(equalTo: sessionsDocumentView.topAnchor, constant: 6),
            sessionsStackView.leadingAnchor.constraint(equalTo: sessionsDocumentView.leadingAnchor, constant: 8),
            sessionsStackView.trailingAnchor.constraint(equalTo: sessionsDocumentView.trailingAnchor, constant: -8),
            sessionsStackView.bottomAnchor.constraint(equalTo: sessionsDocumentView.bottomAnchor, constant: -10),

            sessionsStateStack.centerXAnchor.constraint(equalTo: sessionsScrollView.centerXAnchor),
            sessionsStateStack.centerYAnchor.constraint(equalTo: sessionsScrollView.centerYAnchor),
        ])
    }

    private func setupSessionsDetailSubview() {
        sessionsDetailView.translatesAutoresizingMaskIntoConstraints = false
        sessionsDetailView.isHidden = true

        detailHeaderBar.translatesAutoresizingMaskIntoConstraints = false

        detailBackButton.target = self
        detailBackButton.action = #selector(detailBackTapped)
        detailBackButton.setAccessibilityLabel("Back to sessions")

        detailTitleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        detailTitleLabel.lineBreakMode = .byTruncatingTail
        detailTitleLabel.usesSingleLineMode = true
        detailTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        detailTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        detailHeaderBar.addSubview(detailBackButton)
        detailHeaderBar.addSubview(detailTitleLabel)
        detailHeaderBar.addSubview(detailSubtitleMeta)

        detailToolbar.translatesAutoresizingMaskIntoConstraints = false
        detailSearchField.onTextChanged = { [weak self] query in
            self?.detailTimelineView.setSearchQuery(query)
        }
        detailToolbar.addSubview(detailSearchField)

        detailFooterBar.translatesAutoresizingMaskIntoConstraints = false
        detailFooterBar.wantsLayer = true

        detailFooterHintLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        detailFooterHintLabel.usesSingleLineMode = true
        detailFooterHintLabel.translatesAutoresizingMaskIntoConstraints = false

        detailResumeButton.isEnabled = true
        detailResumeButton.onTap = { [weak self] in
            guard let session = self?.selectedDetailSession else { return }
            self?.onResumeSession?(session)
        }

        detailFooterBar.addSubview(detailFooterHintLabel)
        detailFooterBar.addSubview(detailResumeButton)

        sessionsDetailView.addSubview(detailHeaderBar)
        sessionsDetailView.addSubview(detailHeaderDivider)
        sessionsDetailView.addSubview(detailToolbar)
        sessionsDetailView.addSubview(detailToolbarDivider)
        sessionsDetailView.addSubview(detailTimelineView)
        sessionsDetailView.addSubview(detailFooterDivider)
        sessionsDetailView.addSubview(detailFooterBar)

        let detailToolbarHeight = detailToolbar.heightAnchor.constraint(equalToConstant: 46)
        detailToolbarHeight.priority = NSLayoutConstraint.Priority(999)
        let detailFooterHeight = detailFooterBar.heightAnchor.constraint(equalToConstant: 44)
        detailFooterHeight.priority = NSLayoutConstraint.Priority(999)

        NSLayoutConstraint.activate([
            detailHeaderBar.topAnchor.constraint(equalTo: sessionsDetailView.topAnchor),
            detailHeaderBar.leadingAnchor.constraint(equalTo: sessionsDetailView.leadingAnchor),
            detailHeaderBar.trailingAnchor.constraint(equalTo: sessionsDetailView.trailingAnchor),

            detailBackButton.leadingAnchor.constraint(equalTo: detailHeaderBar.leadingAnchor, constant: 10),
            detailBackButton.topAnchor.constraint(equalTo: detailHeaderBar.topAnchor, constant: 8),
            detailBackButton.widthAnchor.constraint(equalToConstant: 24),
            detailBackButton.heightAnchor.constraint(equalToConstant: 24),

            detailTitleLabel.leadingAnchor.constraint(equalTo: detailBackButton.trailingAnchor, constant: 6),
            detailTitleLabel.trailingAnchor.constraint(equalTo: detailHeaderBar.trailingAnchor, constant: -14),
            detailTitleLabel.centerYAnchor.constraint(equalTo: detailBackButton.centerYAnchor),

            detailSubtitleMeta.topAnchor.constraint(equalTo: detailTitleLabel.bottomAnchor, constant: 2),
            detailSubtitleMeta.leadingAnchor.constraint(equalTo: detailTitleLabel.leadingAnchor),
            detailSubtitleMeta.trailingAnchor.constraint(equalTo: detailHeaderBar.trailingAnchor, constant: -14),
            detailSubtitleMeta.bottomAnchor.constraint(equalTo: detailHeaderBar.bottomAnchor, constant: -8),

            detailHeaderDivider.topAnchor.constraint(equalTo: detailHeaderBar.bottomAnchor),
            detailHeaderDivider.leadingAnchor.constraint(equalTo: sessionsDetailView.leadingAnchor),
            detailHeaderDivider.trailingAnchor.constraint(equalTo: sessionsDetailView.trailingAnchor),

            detailToolbar.topAnchor.constraint(equalTo: detailHeaderDivider.bottomAnchor),
            detailToolbar.leadingAnchor.constraint(equalTo: sessionsDetailView.leadingAnchor),
            detailToolbar.trailingAnchor.constraint(equalTo: sessionsDetailView.trailingAnchor),
            detailToolbarHeight,

            detailSearchField.leadingAnchor.constraint(equalTo: detailToolbar.leadingAnchor, constant: 12),
            detailSearchField.trailingAnchor.constraint(equalTo: detailToolbar.trailingAnchor, constant: -12),
            detailSearchField.centerYAnchor.constraint(equalTo: detailToolbar.centerYAnchor),

            detailToolbarDivider.topAnchor.constraint(equalTo: detailToolbar.bottomAnchor),
            detailToolbarDivider.leadingAnchor.constraint(equalTo: sessionsDetailView.leadingAnchor),
            detailToolbarDivider.trailingAnchor.constraint(equalTo: sessionsDetailView.trailingAnchor),

            detailTimelineView.topAnchor.constraint(equalTo: detailToolbarDivider.bottomAnchor),
            detailTimelineView.leadingAnchor.constraint(equalTo: sessionsDetailView.leadingAnchor),
            detailTimelineView.trailingAnchor.constraint(equalTo: sessionsDetailView.trailingAnchor),
            detailTimelineView.bottomAnchor.constraint(equalTo: detailFooterDivider.topAnchor),

            detailFooterDivider.leadingAnchor.constraint(equalTo: sessionsDetailView.leadingAnchor),
            detailFooterDivider.trailingAnchor.constraint(equalTo: sessionsDetailView.trailingAnchor),
            detailFooterDivider.bottomAnchor.constraint(equalTo: detailFooterBar.topAnchor),

            detailFooterBar.leadingAnchor.constraint(equalTo: sessionsDetailView.leadingAnchor),
            detailFooterBar.trailingAnchor.constraint(equalTo: sessionsDetailView.trailingAnchor),
            detailFooterBar.bottomAnchor.constraint(equalTo: sessionsDetailView.bottomAnchor),
            detailFooterHeight,

            detailFooterHintLabel.leadingAnchor.constraint(equalTo: detailFooterBar.leadingAnchor, constant: 14),
            detailFooterHintLabel.centerYAnchor.constraint(equalTo: detailFooterBar.centerYAnchor),
            detailFooterHintLabel.trailingAnchor.constraint(lessThanOrEqualTo: detailResumeButton.leadingAnchor, constant: -8),

            detailResumeButton.trailingAnchor.constraint(equalTo: detailFooterBar.trailingAnchor, constant: -12),
            detailResumeButton.centerYAnchor.constraint(equalTo: detailFooterBar.centerYAnchor),
        ])
    }

    // MARK: - Mode & Visibility Sync

    private func syncActiveTabVisibility() {
        let isCompose = activeTab == .compose
        upperContainer.isHidden = !isCompose
        upperDivider.isHidden = !isCompose
        composerContainer.isHidden = !isCompose
        sessionsContainer.isHidden = isCompose
        if isCompose {
            syncUpperModeVisibility()
        } else {
            syncSessionsSubviewVisibility()
        }
    }

    private func setUpperMode(_ mode: ComposeUpperMode) {
        upperMode = mode
        syncUpperModeVisibility()
        updateScrollableHeights()
    }

    private func syncUpperModeVisibility() {
        composeJournalContainer.isHidden = upperMode != .journal
        mentionContainer.isHidden = upperMode != .files
        skillsContainer.isHidden = upperMode != .skills
        skillsChipButton.isActive = (upperMode == .skills)
        filesChipButton.isActive = (upperMode == .files)
        if upperMode == .files {
            mentionEmptyLabel.stringValue = isMentionLoading ? "Indexing project files…" : "No matching files"
            mentionEmptyLabel.isHidden = !mentionEntries.isEmpty
        }
    }

    private func syncSessionsSubviewVisibility() {
        let isDetail = selectedDetailSession != nil
        sessionsListView.isHidden = isDetail
        sessionsDetailView.isHidden = !isDetail
    }

    // MARK: - Actions

    @objc private func collapseButtonTapped() {
        onDismiss?()
    }

    private func toggleSkillsMode() {
        if upperMode == .skills {
            setUpperMode(.journal)
            focusEditor()
            return
        }
        dismissMentionList(restoreJournal: false)
        setUpperMode(.skills)
        if !hasLoadedCapabilities && !isCapabilitiesLoading {
            onRequestCapabilities?()
        } else {
            rebuildSkillsRows()
        }
        skillsSearchField.focus()
    }

    @objc private func refreshSkillsTapped() {
        onRequestCapabilities?()
    }

    private func toggleAllProjects() {
        includeAllProjects.toggle()
        allProjectsButton.isActive = includeAllProjects
        onRequestSessions?(includeAllProjects)
    }

    @objc private func refreshSessionsTapped() {
        onRequestSessions?(includeAllProjects)
    }

    private func enableAllProjectsFromEmptyState() {
        includeAllProjects = true
        allProjectsButton.isActive = true
        onRequestSessions?(true)
    }

    @objc private func detailBackTapped() {
        exitSessionDetail()
    }

    private func exitSessionDetail() {
        selectedDetailSession = nil
        detailSearchField.stringValue = ""
        detailTimelineView.setSearchQuery("")
        syncSessionsSubviewVisibility()
        rebuildSessionRows()
    }

    // MARK: - Compose Journal

    private func refreshComposeTimeline(scrollToBottom: Bool) {
        let externalID = currentContext?.externalSessionID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasExternalSession = !(externalID?.isEmpty ?? true)

        if hasExternalSession {
            if isActiveThreadLoading {
                composeTimelineView.setLoading(true, message: "Loading journal…")
            } else {
                let entries = AgentTimelineEntry.build(
                    from: activeThreadMessages,
                    agentKind: currentContext?.agentKind,
                    assistantName: Self.assistantDisplayName(for: currentContext?.agentKind)
                )
                let effectiveSessionID = activeThreadSessionID ?? externalID ?? ""
                composeTimelineView.setEntries(
                    entries,
                    sessionKey: "active-\(effectiveSessionID)",
                    emptyHint: "No messages in this session yet",
                    scrollToBottom: scrollToBottom
                )
            }
        } else {
            let entries = AgentTimelineEntry.build(from: currentHistory)
            composeTimelineView.setEntries(
                entries,
                sessionKey: "memory",
                emptyHint: "Start a conversation below",
                scrollToBottom: scrollToBottom
            )
        }
        updateComposeSessionSubbar()
    }

    private func updateComposeSessionSubbar() {
        let externalID = currentContext?.externalSessionID
        let matchedSession = externalID.flatMap { id in allSessions.first { $0.id == id } }
        var trailingParts: [String] = []
        if !activeThreadMessages.isEmpty {
            let count = activeThreadMessages.count
            trailingParts.append(count == 1 ? "1 message" : "\(count) messages")
            if let lastDate = activeThreadMessages.last?.timestamp {
                trailingParts.append(Self.timeFormatter.string(from: lastDate))
            }
        } else if let count = matchedSession?.messageCount, count > 0 {
            trailingParts.append(count == 1 ? "1 message" : "\(count) messages")
        }

        composeSessionSubbarMeta.configure(branch: matchedSession?.gitBranch, trailingParts: trailingParts)
        let isEmpty = composeSessionSubbarMeta.isEmpty
        composeSessionSubbar.isHidden = isEmpty
        composeSessionSubbarDivider.isHidden = isEmpty
    }

    // MARK: - Skills & MCP Mode

    private func rebuildSkillsRows() {
        for view in skillsStackView.arrangedSubviews {
            skillsStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        if isCapabilitiesLoading {
            skillsScrollView.isHidden = true
            skillsStateLabel.stringValue = "Loading skills & MCP…"
            skillsStateLabel.isHidden = false
            return
        }

        let query = skillsSearchField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        let skills =
            query.isEmpty
            ? capabilitiesSnapshot.skills
            : capabilitiesSnapshot.skills.filter {
                $0.name.lowercased().contains(query)
                    || ($0.description?.lowercased().contains(query) ?? false)
            }
        let mcps =
            query.isEmpty
            ? capabilitiesSnapshot.mcpServers
            : capabilitiesSnapshot.mcpServers.filter {
                $0.name.lowercased().contains(query)
                    || ($0.detail?.lowercased().contains(query) ?? false)
            }

        if skills.isEmpty && mcps.isEmpty {
            skillsScrollView.isHidden = true
            skillsStateLabel.stringValue =
                query.isEmpty
                ? "No skills or MCP servers found"
                : "No matching skills or MCP servers"
            skillsStateLabel.isHidden = false
            return
        }

        skillsStateLabel.isHidden = true
        skillsScrollView.isHidden = false

        var addedSection = false
        if !skills.isEmpty {
            let header = CapabilitiesSectionHeaderView(
                title: "Skills",
                count: skills.count,
                topInset: 2
            )
            skillsStackView.addArrangedSubview(header)
            header.widthAnchor.constraint(equalTo: skillsStackView.widthAnchor).isActive = true

            for skill in skills {
                let row = CapabilitySkillRowView(skill: skill)
                row.onInsert = { [weak self] selected in
                    self?.insertSkillIntoCompose(selected)
                }
                row.onOpenFile = { [weak self] url in
                    self?.onOpenFile?(url)
                }
                skillsStackView.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: skillsStackView.widthAnchor).isActive = true
            }
            addedSection = true
        }

        if !mcps.isEmpty {
            let header = CapabilitiesSectionHeaderView(
                title: "MCP Servers",
                count: mcps.count,
                topInset: addedSection ? 8 : 2
            )
            skillsStackView.addArrangedSubview(header)
            header.widthAnchor.constraint(equalTo: skillsStackView.widthAnchor).isActive = true

            for server in mcps {
                let row = CapabilityMCPRowView(server: server)
                row.onOpenFile = { [weak self] url in
                    self?.onOpenFile?(url)
                }
                skillsStackView.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: skillsStackView.widthAnchor).isActive = true
            }
        }

        refreshPhasmThemeHierarchy(in: skillsStackView)
    }

    private func insertSkillIntoCompose(_ skill: AgentSkillItem) {
        let token = "/\(skill.name) "
        let existing = textView.string
        let updated: String
        if existing.isEmpty {
            updated = token
        } else if existing.last?.isWhitespace == true || existing.last?.isNewline == true {
            updated = existing + token
        } else {
            updated = existing + " " + token
        }
        setDraftText(updated)
        onDraftChanged?(updated)
        setUpperMode(.journal)
        focusEditor()
    }

    // MARK: - Sessions Tab

    private func filteredSessions() -> [AgentDiscoveredSession] {
        let query = sessionsSearchField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !query.isEmpty else { return allSessions }
        return allSessions.filter { session in
            if session.title.lowercased().contains(query) { return true }
            if session.id.lowercased().contains(query) { return true }
            if let preview = session.lastMessagePreview?.lowercased(), preview.contains(query) { return true }
            if let branch = session.gitBranch?.lowercased(), branch.contains(query) { return true }
            if let cwd = session.workingDirectory?.lowercased(), cwd.contains(query) { return true }
            return false
        }
    }

    private func rebuildSessionRows() {
        for view in sessionsStackView.arrangedSubviews {
            sessionsStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        if isSessionsLoading {
            sessionsScrollView.isHidden = true
            sessionsStateLabel.stringValue = "Loading sessions…"
            showAllProjectsButton.isHidden = true
            sessionsStateStack.isHidden = false
            return
        }

        let visibleSessions = filteredSessions()
        if visibleSessions.isEmpty {
            sessionsScrollView.isHidden = true
            let hasQuery = !sessionsSearchField.stringValue
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty
            sessionsStateLabel.stringValue = hasQuery ? "No matching sessions" : "No sessions found"
            showAllProjectsButton.isHidden = includeAllProjects || hasQuery
            sessionsStateStack.isHidden = false
            return
        }

        sessionsStateStack.isHidden = true
        sessionsScrollView.isHidden = false

        let currentExternalID = currentContext?.externalSessionID
        let now = Date()
        let calendar = Calendar.current

        var groups: [(label: String, sessions: [AgentDiscoveredSession])] = []
        for session in visibleSessions {
            let label = AgentTimelineJournalView.formatDateGroup(session.updatedAt, now: now, calendar: calendar)
            if let lastIndex = groups.indices.last, groups[lastIndex].label == label {
                groups[lastIndex].sessions.append(session)
            } else {
                groups.append((label: label, sessions: [session]))
            }
        }

        for (groupIdx, group) in groups.enumerated() {
            let header = SessionDateGroupHeaderView(title: group.label, isFirst: groupIdx == 0)
            sessionsStackView.addArrangedSubview(header)
            header.widthAnchor.constraint(equalTo: sessionsStackView.widthAnchor).isActive = true

            for (rowIdx, session) in group.sessions.enumerated() {
                let isCurrent = currentExternalID != nil && session.id == currentExternalID
                let projectName: String? =
                    if includeAllProjects, let dir = session.workingDirectory, !dir.isEmpty {
                        URL(fileURLWithPath: dir).lastPathComponent
                    } else {
                        nil
                    }
                let timestampText = Self.formatSessionTimeOnly(session.updatedAt)
                let showDivider = rowIdx < group.sessions.count - 1
                let row = FlatSessionRowView(
                    session: session,
                    timestampText: timestampText,
                    projectName: projectName,
                    isCurrent: isCurrent,
                    showDivider: showDivider
                )
                row.onSelect = { [weak self] selected in
                    self?.handleSessionRowSelected(selected)
                }
                sessionsStackView.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: sessionsStackView.widthAnchor).isActive = true
            }
        }

        refreshPhasmThemeHierarchy(in: sessionsStackView)
    }

    @objc private func clipViewBoundsDidChange(_ notification: Notification) {
        guard let clipView = notification.object as? NSClipView else { return }
        let stackView: NSStackView
        if clipView === skillsScrollView.contentView {
            stackView = skillsStackView
        } else if clipView === sessionsScrollView.contentView {
            stackView = sessionsStackView
        } else {
            return
        }
        for view in stackView.arrangedSubviews {
            (view as? AgentPanelHoverSyncable)?.syncHoverWithCursor(in: clipView)
        }
    }

    private func handleSessionRowSelected(_ session: AgentDiscoveredSession) {
        if let currentID = currentContext?.externalSessionID, session.id == currentID {
            selectedDetailSession = nil
            selectTab(.compose)
            return
        }
        selectedDetailSession = session
        detailSearchField.stringValue = ""
        detailTimelineView.setSearchQuery("")
        syncDetailHeader(for: session)
        syncSessionsSubviewVisibility()
        onRequestSessionDetail?(session)
    }

    private func syncDetailHeader(for session: AgentDiscoveredSession) {
        detailTitleLabel.stringValue = session.title
        detailTitleLabel.toolTip = session.title

        var trailingParts: [String] = []
        if let dir = session.workingDirectory, !dir.isEmpty {
            let folder = URL(fileURLWithPath: dir).lastPathComponent
            if !folder.isEmpty {
                trailingParts.append(folder)
            }
        }
        if let messages = session.messageCount, messages > 0 {
            trailingParts.append(messages == 1 ? "1 message" : "\(messages) messages")
        }
        let timeStr = Self.formatSessionRowTimestamp(session.updatedAt, now: Date(), calendar: Calendar.current)
        if !timeStr.isEmpty {
            trailingParts.append(timeStr)
        }
        detailSubtitleMeta.configure(branch: session.gitBranch, trailingParts: trailingParts)
    }

    private static func formatSessionTimeOnly(_ date: Date) -> String {
        guard date > .distantPast else { return "" }
        return timeFormatter.string(from: date)
    }

    private static func formatSessionRowTimestamp(_ date: Date, now: Date, calendar: Calendar) -> String {
        guard date > .distantPast else { return "" }
        if calendar.isDate(date, inSameDayAs: now) {
            return timeFormatter.string(from: date)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
            calendar.isDate(date, inSameDayAs: yesterday)
        {
            return "Yesterday"
        }
        return shortDateFormatter.string(from: date)
    }

    private static func assistantDisplayName(for kind: AgentResumeKind?) -> String {
        switch kind {
        case .claude:
            return "Claude"
        case .codex:
            return "Codex"
        case .agy:
            return "Agy"
        case .opencode:
            return "OpenCode"
        case nil:
            return "Assistant"
        }
    }

    // MARK: - Context & Attachments

    private func applyContext(_ context: AgentPromptContext) {
        let trimmedTitle = context.title.trimmingCharacters(in: .whitespacesAndNewlines)
        titleLabel.stringValue = trimmedTitle.isEmpty ? "Agent" : trimmedTitle

        let brandColor = AgentPanelPalette.brandColor(for: context.agentKind)
        agentIconBadge.layer?.backgroundColor = AgentPanelPalette.brandTint(for: context.agentKind).resolvedCGColor(in: self)

        if let kind = context.agentKind, let icon = PhasmIcons.agentIcon(kind, size: 14) {
            agentIconView.image = icon
            agentIconView.contentTintColor = brandColor
        } else {
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            let sparkles = NSImage(
                systemSymbolName: "sparkles",
                accessibilityDescription: "Agent"
            )?.withSymbolConfiguration(symbolConfig)
            sparkles?.isTemplate = true
            agentIconView.image = sparkles
            agentIconView.contentTintColor = brandColor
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

        refreshPhasmThemeHierarchy(in: attachmentsStackView)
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

    // MARK: - Height Layout

    private func updateScrollableHeights() {
        let sizingMaxHeight = currentSizing.maxHeight > 0 ? CGFloat(currentSizing.maxHeight) : Self.defaultMaxHeight
        let maxCardHeight =
            fixedCardSize?.height
            ?? (maxHeightOverride.map { min(sizingMaxHeight, $0) } ?? sizingMaxHeight)

        let topChromeHeight = Self.headerHeight + 1 + Self.tabsBarHeight + 1

        if activeTab == .sessions {
            let remainingBudget = max(0, maxCardHeight - topChromeHeight)
            let desiredContentHeight =
                fixedCardSize != nil
                ? remainingBudget
                : min(remainingBudget, Self.preferredSessionsContentHeight)

            if abs(sessionsHeightConstraint.constant - desiredContentHeight) > 0.5 {
                sessionsHeightConstraint.constant = desiredContentHeight
            }

            if let fixedHeight = fixedCardSize?.height {
                computedPreferredHeight = max(1, ceil(fixedHeight))
                return
            }

            let totalHeight = min(maxCardHeight, max(1, ceil(topChromeHeight + desiredContentHeight)))
            let heightChanged = abs(computedPreferredHeight - totalHeight) > 0.5
            computedPreferredHeight = totalHeight
            if heightChanged {
                onPreferredHeightChanged?()
            }
            return
        }

        let attachmentsExtra: CGFloat = attachments.isEmpty ? 0 : (Self.attachmentsRowHeight + Self.attachmentsBottomGap)
        let composerFixedChrome =
            1  // upperDivider
            + Self.composerBoxPadding * 2
            + 6  // attachments top inset
            + attachmentsExtra
            + Self.composerFooterTopGap
            + Self.composerFooterHeight
            + 7  // footer bottom inset

        let fixedChromeHeight = topChromeHeight + composerFixedChrome
        let remainingBudget = max(0, maxCardHeight - fixedChromeHeight)
        let isFixedHeight = fixedCardSize != nil

        let desiredEditorHeight = min(Self.maxEditorHeight, max(Self.minEditorHeight, measureDesiredEditorHeight()))
        let actualEditorHeight = min(desiredEditorHeight, max(Self.minEditorHeight, remainingBudget * 0.4))
        let availableForUpper = max(0, remainingBudget - actualEditorHeight)
        let actualUpperHeight =
            isFixedHeight
            ? availableForUpper
            : min(availableForUpper, Self.preferredUpperHeight)

        if abs(upperHeightConstraint.constant - actualUpperHeight) > 0.5 {
            upperHeightConstraint.constant = actualUpperHeight
        }
        if abs(editorHeightConstraint.constant - actualEditorHeight) > 0.5 {
            editorHeightConstraint.constant = actualEditorHeight
        }

        if let fixedHeight = fixedCardSize?.height {
            computedPreferredHeight = max(1, ceil(fixedHeight))
            return
        }

        let totalHeight = min(
            maxCardHeight,
            max(1, ceil(fixedChromeHeight + actualUpperHeight + actualEditorHeight))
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

        let targetCardWidth =
            fixedCardSize?.width
            ?? (currentSizing.cardWidth > 1 ? CGFloat(currentSizing.cardWidth) : bounds.width)
        let fallbackWidth = max(100, targetCardWidth - 36)
        let viewportWidth =
            abs(bounds.width - targetCardWidth) <= 0.5 && editorScrollView.contentView.bounds.width > 1
            ? editorScrollView.contentView.bounds.width
            : fallbackWidth
        let containerWidth = max(60, viewportWidth - textView.textContainerInset.width * 2)
        if abs(textContainer.containerSize.width - containerWidth) > 0.5 {
            textContainer.containerSize = NSSize(width: containerWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        layoutManager.ensureLayout(for: textContainer)
        let usedHeight = layoutManager.usedRect(for: textContainer).height
        let lineHeight = layoutManager.defaultLineHeight(for: textView.font ?? .systemFont(ofSize: 13))
        let contentHeight = max(lineHeight * 2, usedHeight) + textView.textContainerInset.height * 2
        return ceil(max(Self.minEditorHeight, contentHeight))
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

    // MARK: - Image Attachment Picker

    private func menuAttachImage() {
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
            if upperMode == .files {
                dismissMentionList()
            }
            return
        }
        showMentionList(for: token)
    }

    private func showMentionList(for token: (range: NSRange, query: String)) {
        activeMentionRange = token.range
        preloadProjectFilesIfNeeded()
        mentionEntries = FuzzyMatcher.filterAndRank(query: token.query, entries: cachedFiles, limit: 30)
        isMentionLoading = cachedFilesRoot == nil && repositoryRoot != nil
        mentionTableView.reloadData()
        if !mentionEntries.isEmpty {
            mentionTableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            mentionTableView.scrollRowToVisible(0)
        }
        setUpperMode(.files)
    }

    private func dismissMentionList(restoreJournal: Bool = true) {
        let wasFiles = upperMode == .files
        activeMentionRange = nil
        isMentionLoading = false
        mentionEntries = []
        guard wasFiles else { return }
        mentionTableView.reloadData()
        if restoreJournal {
            setUpperMode(.journal)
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
            if self.upperMode == .files, let token = self.currentMentionToken() {
                self.mentionEntries = FuzzyMatcher.filterAndRank(query: token.query, entries: entries, limit: 30)
                self.isMentionLoading = false
                self.mentionTableView.reloadData()
                if !self.mentionEntries.isEmpty {
                    self.mentionTableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                    self.mentionTableView.scrollRowToVisible(0)
                }
                self.syncUpperModeVisibility()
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
        let cell =
            (tableView.makeView(withIdentifier: id, owner: self) as? PromptMentionCellView)
            ?? PromptMentionCellView(identifier: id)
        cell.configure(entry: entry)
        return cell
    }

    // MARK: - Appearance

    private func applyAppearance() {
        let brandColor = AgentPanelPalette.brandColor(for: currentContext?.agentKind)
        agentIconBadge.layer?.backgroundColor = AgentPanelPalette.brandTint(for: currentContext?.agentKind).resolvedCGColor(in: self)
        agentIconView.contentTintColor = brandColor
        titleLabel.textColor = PhasmColors.textPrimary
        collapseButton.applyAppearance()
        headerDivider.setColor(PhasmColors.hairline)

        tabsBar.refreshTheme()
        tabsDivider.setColor(PhasmColors.hairline)

        composeJournalSearchField.refreshTheme()
        composeJournalToolbarDivider.setColor(PhasmColors.hairline)
        composeSessionSubbarMeta.refreshTheme()
        composeSessionSubbarDivider.setColor(PhasmColors.hairline)
        composeTimelineView.refreshTheme()

        mentionEmptyLabel.textColor = PhasmColors.textSecondary
        if upperMode == .files, !mentionEntries.isEmpty {
            let sel = mentionTableView.selectedRowIndexes
            mentionTableView.reloadData()
            if !sel.isEmpty {
                mentionTableView.selectRowIndexes(sel, byExtendingSelection: false)
            }
        }

        skillsSearchField.refreshTheme()
        refreshSkillsButton.applyAppearance()
        skillsToolbarDivider.setColor(PhasmColors.hairline)
        skillsStateLabel.textColor = PhasmColors.textSecondary
        for view in skillsStackView.arrangedSubviews {
            (view as? PhasmThemeRefreshable)?.refreshTheme()
        }

        upperDivider.setColor(PhasmColors.hairline)

        let isLight = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
        let dockTint =
            isLight
            ? NSColor.black.withAlphaComponent(0.025)
            : NSColor.black.withAlphaComponent(0.16)
        composerContainer.layer?.backgroundColor = dockTint.resolvedCGColor(in: self)
        composeBox.layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        composeBox.layer?.borderColor = PhasmColors.panelBorder.resolvedCGColor(in: self)

        textView.textColor = PhasmColors.textPrimary
        textView.insertionPointColor = PhasmColors.textPrimary
        textView.typingAttributes = [
            .font: NSFont.systemFont(ofSize: 13, weight: .regular),
            .foregroundColor: PhasmColors.textPrimary,
        ]
        placeholderLabel.textColor = PhasmColors.textTertiary
        for view in attachmentsStackView.arrangedSubviews {
            (view as? PhasmThemeRefreshable)?.refreshTheme()
        }
        skillsChipButton.refreshTheme()
        filesChipButton.refreshTheme()
        attachImageButton.refreshTheme()
        pasteButton.refreshTheme()
        sendButton.refreshTheme()

        sessionsSearchField.refreshTheme()
        allProjectsButton.refreshTheme()
        refreshSessionsButton.applyAppearance()
        sessionsToolbarDivider.setColor(PhasmColors.hairline)
        sessionsStateLabel.textColor = PhasmColors.textSecondary
        showAllProjectsButton.refreshTheme()
        for view in sessionsStackView.arrangedSubviews {
            (view as? PhasmThemeRefreshable)?.refreshTheme()
        }

        detailBackButton.applyAppearance()
        detailTitleLabel.textColor = PhasmColors.textPrimary
        detailSubtitleMeta.refreshTheme()
        detailHeaderDivider.setColor(PhasmColors.hairline)
        detailSearchField.refreshTheme()
        detailToolbarDivider.setColor(PhasmColors.hairline)
        detailTimelineView.refreshTheme()
        detailFooterDivider.setColor(PhasmColors.hairline)
        detailFooterBar.layer?.backgroundColor = dockTint.resolvedCGColor(in: self)
        detailFooterHintLabel.textColor = PhasmColors.textSecondary
        detailResumeButton.refreshTheme()
    }
}

import AppKit
import PhasmCore

enum OnboardingAgentHookProvider: CaseIterable {
    case claudeCode
    case codex
    case antigravity
    case openCode

    var displayName: String {
        switch self {
        case .claudeCode:
            return "Claude Code"
        case .codex:
            return "Codex"
        case .antigravity:
            return "Antigravity"
        case .openCode:
            return "OpenCode"
        }
    }

    @MainActor
    var isInstalled: Bool {
        switch self {
        case .claudeCode:
            return PhasmAppDelegate.areClaudeHooksInstalled()
        case .codex:
            return PhasmAppDelegate.areCodexHooksInstalled()
        case .antigravity:
            return PhasmAppDelegate.areAntigravityHooksInstalled()
        case .openCode:
            return PhasmAppDelegate.areOpenCodeHooksInstalled()
        }
    }
}

@MainActor
final class OnboardingSheetController: NSWindowController, NSWindowDelegate {
    private static let completedDefaultsKey = "phasm.hasCompletedOnboarding"

    static var hasCompletedOnboarding: Bool {
        UserDefaults.standard.bool(forKey: completedDefaultsKey)
    }

    static func markCompleted() {
        UserDefaults.standard.set(true, forKey: completedDefaultsKey)
    }

    var onSelectTheme: ((PhasmTheme) -> Void)?
    var onToggleAgentHook: ((OnboardingAgentHookProvider) -> Result<Bool, Error>)?
    var onOpenFolder: (() -> Void)?
    var onDismiss: (() -> Void)?

    private let panel: OnboardingPanel
    private let rootView = OnboardingRootView()
    private let contentContainer = NSView()
    private let footerDivider = PhasmHairlineView()
    private let footerView = OnboardingFooterView()
    private let stepDotsView = OnboardingStepDotsView(stepCount: 6)

    private let skipButton = PhasmHoverButton(title: "Skip", cornerRadius: PhasmRadius.m)
    private let backButton = PhasmPillButton(
        title: "Back",
        lucideName: "chevron-left",
        iconSize: 12,
        fontSize: 12,
        weight: .medium,
        horizontalPadding: 12,
        verticalPadding: 5
    )
    private let nextButton = OnboardingPrimaryButton(title: "Next", trailingLucideName: "chevron-right")
    private let doneSecondaryButton = PhasmPillButton(
        title: "Start Without Folder",
        fontSize: 12,
        weight: .medium,
        horizontalPadding: 12,
        verticalPadding: 5
    )
    private let openFolderButton = OnboardingPrimaryButton(
        title: "Open Folder...",
        leadingLucideName: "folder-open"
    )

    private var stepViews: [NSView] = []
    private var themeCards: [OnboardingThemeCardView] = []
    private var hookInstallerCard: OnboardingHookInstallerCard?
    private var currentStep = 0
    private var selectedTheme: PhasmTheme
    private let availablePalettes: [PhasmColorPalette]

    private weak var hostWindow: NSWindow?
    private var isPresentedAsSheet = false
    private var hasDismissed = false

    init(currentTheme: PhasmTheme, availablePalettes: [PhasmColorPalette]) {
        self.selectedTheme = currentTheme
        self.availablePalettes = availablePalettes

        let panel = OnboardingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.appearance = NSApp.appearance
        self.panel = panel

        super.init(window: panel)
        panel.delegate = self
        panel.onKeyAction = { [weak self] action in
            self?.handleKeyAction(action)
        }

        setupUI()
        updateStepUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present(relativeTo parentWindow: NSWindow?) {
        hasDismissed = false
        hookInstallerCard?.refreshStatuses()
        panel.appearance = NSApp.appearance
        refreshPhasmThemeHierarchy(in: panel.contentView)

        if let parentWindow {
            hostWindow = parentWindow
            isPresentedAsSheet = true
            parentWindow.beginSheet(panel) { [weak self] _ in
                self?.finishDismissal(openFolder: false)
            }
        } else {
            hostWindow = nil
            isPresentedAsSheet = false
            panel.center()
            panel.makeKeyAndOrderFront(nil)
        }
        panel.makeFirstResponder(panel)
    }

    func updateSelectedTheme(_ theme: PhasmTheme) {
        selectedTheme = theme
        for card in themeCards {
            card.isSelectedTheme = (card.theme == theme)
        }
        panel.appearance = NSApp.appearance
        panel.backgroundColor = PhasmColors.mainBackground.resolvedColor(for: panel.effectiveAppearance)
        refreshPhasmThemeHierarchy(in: panel.contentView)
    }

    func windowWillClose(_ notification: Notification) {
        finishDismissal(openFolder: false)
    }

    private func setupUI() {
        rootView.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = rootView
        panel.backgroundColor = PhasmColors.mainBackground.resolvedColor(for: panel.effectiveAppearance)

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        footerView.translatesAutoresizingMaskIntoConstraints = false

        rootView.addSubview(contentContainer)
        rootView.addSubview(footerDivider)
        rootView.addSubview(footerView)

        skipButton.font = .systemFont(ofSize: 12, weight: .medium)
        skipButton.target = self
        skipButton.action = #selector(skipTapped)

        backButton.target = self
        backButton.action = #selector(backTapped)

        nextButton.target = self
        nextButton.action = #selector(nextTapped)

        doneSecondaryButton.target = self
        doneSecondaryButton.action = #selector(doneWithoutFolderTapped)

        openFolderButton.target = self
        openFolderButton.action = #selector(openFolderTapped)

        stepDotsView.onSelectStep = { [weak self] index in
            self?.goToStep(index)
        }

        let leftButtonStack = NSStackView(views: [skipButton, doneSecondaryButton])
        leftButtonStack.orientation = .horizontal
        leftButtonStack.alignment = .centerY
        leftButtonStack.spacing = PhasmSpacing.s
        leftButtonStack.detachesHiddenViews = true
        leftButtonStack.translatesAutoresizingMaskIntoConstraints = false

        let rightButtonStack = NSStackView(views: [backButton, nextButton, openFolderButton])
        rightButtonStack.orientation = .horizontal
        rightButtonStack.alignment = .centerY
        rightButtonStack.spacing = PhasmSpacing.s
        rightButtonStack.detachesHiddenViews = true
        rightButtonStack.translatesAutoresizingMaskIntoConstraints = false

        footerView.addSubview(leftButtonStack)
        footerView.addSubview(stepDotsView)
        footerView.addSubview(rightButtonStack)

        NSLayoutConstraint.activate([
            contentContainer.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 20),
            contentContainer.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 24),
            contentContainer.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -24),
            contentContainer.bottomAnchor.constraint(equalTo: footerDivider.topAnchor, constant: -14),

            footerDivider.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: footerView.topAnchor),

            footerView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            footerView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            footerView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            footerView.heightAnchor.constraint(equalToConstant: 56),

            leftButtonStack.leadingAnchor.constraint(equalTo: footerView.leadingAnchor, constant: 20),
            leftButtonStack.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
            skipButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 48),
            skipButton.heightAnchor.constraint(equalToConstant: 26),

            stepDotsView.centerXAnchor.constraint(equalTo: footerView.centerXAnchor),
            stepDotsView.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),

            rightButtonStack.trailingAnchor.constraint(equalTo: footerView.trailingAnchor, constant: -20),
            rightButtonStack.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
        ])

        stepViews = [
            makeWelcomeStep(),
            makeWorkspacesTerminalWorksStep(),
            makeUnifiedTabSpaceStep(),
            makeAgentsHooksStep(),
            makeGitReviewStep(),
            makeConfigPluginsThemesStep(),
        ]

        for view in stepViews {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentContainer.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
                view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
                view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            ])
        }
    }

    private func makeWelcomeStep() -> NSView {
        let container = NSView()

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        if let appIcon = NSApp.applicationIconImage {
            iconView.image = appIcon
        } else {
            iconView.image = PhasmIcons.lucide("sparkles", size: 32, fallbackSymbol: "sparkles")
            iconView.contentTintColor = PhasmColors.accentBlue
        }

        let titleLabel = OnboardingLabel(text: "Welcome to Phasm", size: 22, weight: .semibold, role: .primary, alignment: .center)
        let taglineLabel = OnboardingLabel(
            text: "A native macOS Agentic IDE uniting Ghostty terminals, a Tree-sitter editor, Git review, and multi-workspace workflows.",
            size: 13,
            weight: .regular,
            role: .secondary,
            alignment: .center
        )

        let cardsStack = NSStackView(views: [
            OnboardingFeatureCard(
                lucideName: "panel-left",
                fallbackSymbol: "sidebar.left",
                title: "Workspaces & Terminals",
                detail: "Keep multiple repositories in one window and monitor live agent tasks with Working and Needs Input indicators."
            ),
            OnboardingFeatureCard(
                lucideName: "layers",
                fallbackSymbol: "rectangle.split.2x1",
                title: "Unified Tab Space",
                detail: "Project files, code editors, Git diffs, and terminals share one tab strip with flexible splits and drag-and-drop."
            ),
            OnboardingFeatureCard(
                lucideName: "bot",
                fallbackSymbol: "terminal",
                title: "AI Agents & Git Review",
                detail: "Run CLI agents with native hooks, stage hunks, and send inline diff review comments directly to terminals."
            ),
        ])
        cardsStack.orientation = .vertical
        cardsStack.alignment = .leading
        cardsStack.spacing = 12
        cardsStack.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(iconView)
        container.addSubview(titleLabel)
        container.addSubview(taglineLabel)
        container.addSubview(cardsStack)

        for card in cardsStack.arrangedSubviews {
            card.widthAnchor.constraint(equalTo: cardsStack.widthAnchor).isActive = true
        }

        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: container.topAnchor, constant: 18),
            iconView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 60),
            iconView.heightAnchor.constraint(equalToConstant: 60),

            titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            taglineLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            taglineLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 32),
            taglineLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -32),

            cardsStack.topAnchor.constraint(equalTo: taglineLabel.bottomAnchor, constant: 24),
            cardsStack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            cardsStack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])

        return container
    }

    private func makeWorkspacesTerminalWorksStep() -> NSView {
        let container = NSView()

        let header = OnboardingStepHeader(
            lucideName: "panel-left",
            fallbackSymbol: "sidebar.left",
            title: "Workspaces & Terminals",
            subtitle: "Manage multiple projects in one window and keep a live pulse on every running agent."
        )

        let screenshot = OnboardingScreenshotView(
            imageName: "workspaces-terminal-works",
            width: 236,
            fallbackAspectRatio: 1064.0 / 616.0
        )

        let workspacesCard = OnboardingFeatureCard(
            lucideName: "folder",
            fallbackSymbol: "folder",
            title: "Multi-Workspace Sidebar",
            detail: "Keep multiple repositories open side by side in a single window and switch projects instantly.",
            trailingKeys: ["⌘⇧F12"]
        )

        let terminalWorksCard = OnboardingFeatureCard(
            lucideName: "terminal",
            fallbackSymbol: "terminal",
            title: "Terminals in Workspaces",
            detail: "Running terminals and agent tasks appear nested directly under their workspace in the Workspaces sidebar with Working and Needs Input badges.",
            trailingKeys: ["⌘2", "⌥F12"]
        )

        let jumpCard = OnboardingFeatureCard(
            lucideName: "external-link",
            fallbackSymbol: "arrow.up.right.square",
            title: "Quick Jump & Promote to Tab",
            detail: "Jump directly to the next terminal needing attention, or promote any terminal into your active split.",
            trailingKeys: ["⌘J"]
        )

        let rightStack = NSStackView(views: [workspacesCard, terminalWorksCard, jumpCard])
        rightStack.orientation = .vertical
        rightStack.alignment = .leading
        rightStack.spacing = 10
        rightStack.translatesAutoresizingMaskIntoConstraints = false

        for card in rightStack.arrangedSubviews {
            card.widthAnchor.constraint(equalTo: rightStack.widthAnchor).isActive = true
        }

        let columnsContainer = NSView()
        columnsContainer.translatesAutoresizingMaskIntoConstraints = false
        columnsContainer.addSubview(screenshot)
        columnsContainer.addSubview(rightStack)

        container.addSubview(header)
        container.addSubview(columnsContainer)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: container.topAnchor),
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            columnsContainer.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 24),
            columnsContainer.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            columnsContainer.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            columnsContainer.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor),

            screenshot.leadingAnchor.constraint(equalTo: columnsContainer.leadingAnchor),
            screenshot.centerYAnchor.constraint(equalTo: rightStack.centerYAnchor),
            screenshot.topAnchor.constraint(greaterThanOrEqualTo: columnsContainer.topAnchor),
            screenshot.bottomAnchor.constraint(lessThanOrEqualTo: columnsContainer.bottomAnchor),

            rightStack.topAnchor.constraint(equalTo: columnsContainer.topAnchor),
            rightStack.leadingAnchor.constraint(equalTo: screenshot.trailingAnchor, constant: 16),
            rightStack.trailingAnchor.constraint(equalTo: columnsContainer.trailingAnchor),
            rightStack.bottomAnchor.constraint(equalTo: columnsContainer.bottomAnchor),
        ])

        return container
    }

    private func makeUnifiedTabSpaceStep() -> NSView {
        let header = OnboardingStepHeader(
            lucideName: "layers",
            fallbackSymbol: "rectangle.split.2x1",
            title: "Unified Tab Space",
            subtitle: "Project files, code editors, Git diffs, and terminals/agents all live in one unified tab bar."
        )

        let screenshot = OnboardingScreenshotView(
            imageName: "unified-tabs",
            fallbackAspectRatio: 230.0 / 2111.0
        )

        let unifiedCard = OnboardingFeatureCard(
            lucideName: "layers",
            fallbackSymbol: "rectangle.stack",
            title: "One Tab Bar for Every View",
            detail: "Files, code editors, Diff tabs, and Terminal / AI agent sessions share a single unified tab strip — no mode switching."
        )

        let splitsCard = OnboardingFeatureCard(
            lucideName: "columns-2",
            fallbackSymbol: "rectangle.split.2x1",
            title: "Splits, Drag-and-Drop & Smart Cleanup",
            detail: "Split panes freely, reorder or move tabs across splits with drag-and-drop, scroll tabs horizontally, and rely on automatic LRU cleanup of old unmodified tabs.",
            trailingKeys: ["⌘\\", "⌘⇧\\"]
        )

        let shortcuts = OnboardingShortcutGridCard(items: [
            (["⌘⇧O"], "Quick Open"),
            (["⌘⇧F"], "Find in Files"),
            (["⌘1"], "Project Files"),
            (["⌘E"], "Recent Files"),
        ], compact: false)

        return makeStandardStepContainer(header: header, bodyViews: [screenshot, unifiedCard, splitsCard, shortcuts], spacing: 12)
    }

    private func makeAgentsHooksStep() -> NSView {
        let header = OnboardingStepHeader(
            lucideName: "bot",
            fallbackSymbol: "terminal",
            title: "Terminals & Agent Hooks",
            subtitle: "Monitor live agent events across workspaces and install hooks for instant status updates."
        )

        let screenshot = OnboardingScreenshotView(
            imageName: "agent-hooks",
            width: 260,
            fallbackAspectRatio: 404.0 / 660.0
        )

        let legendCard = OnboardingAgentStatusLegendCard()

        let topRow = NSView()
        topRow.translatesAutoresizingMaskIntoConstraints = false
        topRow.addSubview(screenshot)
        topRow.addSubview(legendCard)

        NSLayoutConstraint.activate([
            screenshot.leadingAnchor.constraint(equalTo: topRow.leadingAnchor),
            screenshot.centerYAnchor.constraint(equalTo: legendCard.centerYAnchor),
            screenshot.topAnchor.constraint(greaterThanOrEqualTo: topRow.topAnchor),
            screenshot.bottomAnchor.constraint(lessThanOrEqualTo: topRow.bottomAnchor),

            legendCard.topAnchor.constraint(equalTo: topRow.topAnchor),
            legendCard.leadingAnchor.constraint(equalTo: screenshot.trailingAnchor, constant: 12),
            legendCard.trailingAnchor.constraint(equalTo: topRow.trailingAnchor),
            legendCard.bottomAnchor.constraint(equalTo: topRow.bottomAnchor),
        ])

        let contextNote = OnboardingConfigNoteView(
            lucideName: "sparkles",
            fallbackSymbol: "sparkles",
            text: "Right-click any editor selection, diff, file, or Git entry and choose \"Send to Terminal\" to insert @path:L10 or @path. Agent-edited files show live badges."
        )

        let installerCard = OnboardingHookInstallerCard()
        installerCard.onToggleProvider = { [weak self] provider in
            self?.handleToggleAgentHook(provider)
        }
        hookInstallerCard = installerCard

        return makeStandardStepContainer(header: header, bodyViews: [topRow, contextNote, installerCard], spacing: 12)
    }

    private func makeGitReviewStep() -> NSView {
        let header = OnboardingStepHeader(
            lucideName: "git-branch",
            fallbackSymbol: "arrow.triangle.branch",
            title: "Git & Inline Code Review",
            subtitle: "Inspect diffs, stage hunks, and send inline review comments straight to an agent terminal."
        )

        let screenshot = OnboardingScreenshotView(
            imageName: "git-inline-review",
            fallbackAspectRatio: 432.0 / 2070.0
        )

        let gitCard = OnboardingFeatureCard(
            lucideName: "git-commit-horizontal",
            fallbackSymbol: "arrow.triangle.pull",
            title: "Git Sidebar & Hunk Staging",
            detail: "Review working changes, run Stage Hunk or Revert Hunk directly in diffs, stash work, switch branches, and fetch/pull/push.",
            trailingKeys: ["⌘9"]
        )

        let reviewCard = OnboardingFeatureCard(
            lucideName: "bot",
            fallbackSymbol: "text.bubble",
            title: "Inline Review Comments to Agents",
            detail: "Click any diff line to write an inline review comment and send it straight to an active agent terminal with exact file and line context."
        )

        let shortcuts = OnboardingShortcutGridCard(items: [
            (["⌘9"], "Git Sidebar"),
            (["F7", "⇧F7"], "Navigate Changes"),
            (["⌘K"], "Commit"),
        ], compact: true)

        return makeStandardStepContainer(header: header, bodyViews: [screenshot, gitCard, reviewCard, shortcuts], spacing: 10)
    }

    private func makeConfigPluginsThemesStep() -> NSView {
        let container = NSView()

        let header = OnboardingStepHeader(
            lucideName: "sparkles",
            fallbackSymbol: "paintpalette",
            title: "Config, Plugins & Themes",
            subtitle: "Customize agents, formatters, declarative plugin actions, and pick your look live."
        )

        let configCard = OnboardingFeatureCard(
            lucideName: "file-text",
            fallbackSymbol: "doc.text",
            title: "Global & Project Configuration",
            detail: "Edit ~/.config/phasm/config.toml or per-project .phasm.toml to define custom agents, formatters on save, declarative plugin actions, and custom themes."
        )

        let themeTitle = OnboardingLabel(text: "Theme", size: 12, weight: .semibold, role: .primary, wraps: false)
        let themeHint = OnboardingLabel(
            text: "Applies live across the entire window",
            size: 11,
            weight: .regular,
            role: .tertiary,
            wraps: false
        )
        let themeHeaderRow = NSStackView(views: [themeTitle, themeHint])
        themeHeaderRow.orientation = .horizontal
        themeHeaderRow.alignment = .firstBaseline
        themeHeaderRow.spacing = 8
        themeHeaderRow.translatesAutoresizingMaskIntoConstraints = false
        themeTitle.setContentHuggingPriority(.required, for: .horizontal)

        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let gridDocument = OnboardingFlippedView()
        gridDocument.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = gridDocument

        let options = buildThemeOptions()
        themeCards = options.map { option in
            let card = OnboardingThemeCardView(option: option, isSelected: option.theme == selectedTheme)
            card.onSelect = { [weak self] theme in
                self?.selectTheme(theme)
            }
            return card
        }

        let columns = 4
        let rowStack = NSStackView()
        rowStack.orientation = .vertical
        rowStack.alignment = .leading
        rowStack.spacing = 8
        rowStack.translatesAutoresizingMaskIntoConstraints = false

        var index = 0
        while index < themeCards.count {
            let row = NSStackView()
            row.orientation = .horizontal
            row.distribution = .fillEqually
            row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false

            for col in 0..<columns {
                if index + col < themeCards.count {
                    row.addArrangedSubview(themeCards[index + col])
                } else {
                    let spacer = NSView()
                    spacer.translatesAutoresizingMaskIntoConstraints = false
                    row.addArrangedSubview(spacer)
                }
            }
            rowStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowStack.widthAnchor).isActive = true
            index += columns
        }

        gridDocument.addSubview(rowStack)

        container.addSubview(header)
        container.addSubview(configCard)
        container.addSubview(themeHeaderRow)
        container.addSubview(scrollView)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: container.topAnchor),
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            configCard.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 14),
            configCard.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            configCard.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            themeHeaderRow.topAnchor.constraint(equalTo: configCard.bottomAnchor, constant: 16),
            themeHeaderRow.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 2),
            themeHeaderRow.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: themeHeaderRow.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            gridDocument.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            rowStack.topAnchor.constraint(equalTo: gridDocument.topAnchor, constant: 2),
            rowStack.leadingAnchor.constraint(equalTo: gridDocument.leadingAnchor, constant: 2),
            rowStack.trailingAnchor.constraint(equalTo: gridDocument.trailingAnchor, constant: -2),
            rowStack.bottomAnchor.constraint(equalTo: gridDocument.bottomAnchor, constant: -2),
        ])

        return container
    }

    private func makeStandardStepContainer(header: NSView, bodyViews: [NSView], spacing: CGFloat = 10) -> NSView {
        let container = NSView()
        let stack = NSStackView(views: bodyViews)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(header)
        container.addSubview(stack)

        for view in bodyViews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: container.topAnchor),
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            stack.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])

        return container
    }

    private func handleToggleAgentHook(_ provider: OnboardingAgentHookProvider) {
        guard let onToggleAgentHook else { return }
        switch onToggleAgentHook(provider) {
        case let .success(isInstalled):
            hookInstallerCard?.setInstalled(isInstalled, for: provider)
            hookInstallerCard?.setErrorMessage(nil)
        case let .failure(error):
            hookInstallerCard?.refreshStatuses()
            hookInstallerCard?.setErrorMessage(error.localizedDescription)
        }
    }

    private func buildThemeOptions() -> [OnboardingThemeOption] {
        var options: [OnboardingThemeOption] = [
            OnboardingThemeOption(
                title: "System",
                theme: .system,
                previewStyle: .systemSplit
            ),
            OnboardingThemeOption(
                title: "Dark",
                theme: .dark,
                previewStyle: .solid(
                    background: NSColor(srgbRed: 0.0784, green: 0.0784, blue: 0.0863, alpha: 1),
                    elevated: NSColor(srgbRed: 0.125, green: 0.125, blue: 0.14, alpha: 1),
                    foreground: NSColor(srgbRed: 0.949, green: 0.949, blue: 0.961, alpha: 1),
                    accent: NSColor(srgbRed: 0.3059, green: 0.5569, blue: 0.9686, alpha: 1),
                    secondary: NSColor(srgbRed: 0.988, green: 0.369, blue: 0.639, alpha: 1)
                )
            ),
            OnboardingThemeOption(
                title: "Light",
                theme: .light,
                previewStyle: .solid(
                    background: NSColor(srgbRed: 0.9804, green: 0.9804, blue: 0.9804, alpha: 1),
                    elevated: NSColor(srgbRed: 0.925, green: 0.925, blue: 0.94, alpha: 1),
                    foreground: NSColor(srgbRed: 0.102, green: 0.102, blue: 0.114, alpha: 1),
                    accent: NSColor(srgbRed: 0.3059, green: 0.5569, blue: 0.9686, alpha: 1),
                    secondary: NSColor(srgbRed: 0.612, green: 0.141, blue: 0.580, alpha: 1)
                )
            ),
        ]

        for palette in availablePalettes {
            let isGhostty = palette.id.caseInsensitiveCompare("ghostty") == .orderedSame
            let theme: PhasmTheme = isGhostty ? .ghostty : .preset(palette.id)
            let bg = NSColor.phasmHex(palette.background) ?? PhasmColors.mainBackground
            let elevated = NSColor.phasmHex(palette.elevatedBackground) ?? PhasmColors.elevatedSurface
            let fg = NSColor.phasmHex(palette.foreground) ?? PhasmColors.textPrimary
            let accent = NSColor.phasmHex(palette.accent) ?? PhasmColors.accentBlue
            let secondary = NSColor.phasmHex(palette.keyword) ?? accent

            options.append(
                OnboardingThemeOption(
                    title: isGhostty ? "Ghostty" : palette.name,
                    theme: theme,
                    previewStyle: .solid(
                        background: bg,
                        elevated: elevated,
                        foreground: fg,
                        accent: accent,
                        secondary: secondary
                    )
                )
            )
        }

        return options
    }

    private func selectTheme(_ theme: PhasmTheme) {
        selectedTheme = theme
        for card in themeCards {
            card.isSelectedTheme = (card.theme == theme)
        }
        onSelectTheme?(theme)
        panel.appearance = NSApp.appearance
        panel.backgroundColor = PhasmColors.mainBackground.resolvedColor(for: panel.effectiveAppearance)
        refreshPhasmThemeHierarchy(in: panel.contentView)
    }

    private func goToStep(_ step: Int) {
        let clamped = max(0, min(stepViews.count - 1, step))
        guard clamped != currentStep else { return }
        currentStep = clamped
        if currentStep == 3 {
            hookInstallerCard?.refreshStatuses()
        }
        updateStepUI()
    }

    private func updateStepUI() {
        for (index, view) in stepViews.enumerated() {
            view.isHidden = (index != currentStep)
        }
        stepDotsView.currentStep = currentStep

        let isFirst = currentStep == 0
        let isLast = currentStep == stepViews.count - 1

        skipButton.isHidden = isLast
        backButton.isHidden = isFirst || isLast
        nextButton.isHidden = isLast
        doneSecondaryButton.isHidden = !isLast
        openFolderButton.isHidden = !isLast
    }

    private func handleKeyAction(_ action: OnboardingPanel.KeyAction) {
        switch action {
        case .previous:
            goToStep(currentStep - 1)
        case .next:
            goToStep(currentStep + 1)
        case .confirm:
            if currentStep < stepViews.count - 1 {
                goToStep(currentStep + 1)
            } else {
                dismiss(openFolder: false)
            }
        case .dismiss:
            dismiss(openFolder: false)
        }
    }

    private func dismiss(openFolder: Bool) {
        Self.markCompleted()
        if isPresentedAsSheet, let hostWindow {
            hostWindow.endSheet(panel)
            finishDismissal(openFolder: openFolder)
        } else {
            panel.orderOut(nil)
            finishDismissal(openFolder: openFolder)
        }
    }

    private func finishDismissal(openFolder: Bool) {
        guard !hasDismissed else { return }
        hasDismissed = true
        Self.markCompleted()
        let openAction = openFolder ? onOpenFolder : nil
        let dismissAction = onDismiss
        dismissAction?()
        if let openAction {
            DispatchQueue.main.async {
                openAction()
            }
        }
    }

    @objc private func skipTapped() {
        dismiss(openFolder: false)
    }

    @objc private func backTapped() {
        goToStep(currentStep - 1)
    }

    @objc private func nextTapped() {
        goToStep(currentStep + 1)
    }

    @objc private func doneWithoutFolderTapped() {
        dismiss(openFolder: false)
    }

    @objc private func openFolderTapped() {
        dismiss(openFolder: true)
    }
}

@MainActor
private enum OnboardingAssets {
    private static let resourceBundle: Bundle = {
        if let bundledURL = Bundle.main.resourceURL?.appendingPathComponent("Phasm_PhasmApp.bundle"),
           let bundle = Bundle(url: bundledURL)
        {
            return bundle
        }
        return Bundle.module
    }()

    static func screenshot(_ name: String) -> NSImage? {
        guard let url = resourceBundle.url(forResource: name, withExtension: "png", subdirectory: "Resources/Onboarding")
            ?? resourceBundle.url(forResource: name, withExtension: "png")
        else {
            return nil
        }
        return NSImage(contentsOf: url)
    }
}

@MainActor
private final class OnboardingScreenshotView: NSView, PhasmThemeRefreshable {
    private let imageView = NSImageView()

    init(imageName: String, width: CGFloat? = nil, fallbackAspectRatio: CGFloat = 0.5) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        clipsToBounds = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1
        layer?.masksToBounds = true

        let image = OnboardingAssets.screenshot(imageName)
        let aspectRatio = Self.aspectRatio(for: image, fallback: fallbackAspectRatio)

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        addSubview(imageView)

        var constraints = [
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalTo: widthAnchor, multiplier: aspectRatio),
        ]
        if let width {
            constraints.append(widthAnchor.constraint(equalToConstant: width))
        }
        NSLayoutConstraint.activate(constraints)

        applyAppearance()
    }

    private static func aspectRatio(for image: NSImage?, fallback: CGFloat) -> CGFloat {
        guard let image else { return fallback }
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return CGFloat(rep.pixelsHigh) / CGFloat(rep.pixelsWide)
        }
        if image.size.width > 0, image.size.height > 0 {
            return image.size.height / image.size.width
        }
        return fallback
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
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.hairline.resolvedCGColor(in: self)
    }
}

@MainActor
private final class OnboardingAgentStatusLegendCard: NSView, PhasmThemeRefreshable {
    private struct StatusRowItem {
        let title: String
        let detail: String
        let colorProvider: () -> NSColor
    }

    private static let items: [StatusRowItem] = [
        StatusRowItem(
            title: "Working",
            detail: "agent is actively running a task",
            colorProvider: { PhasmColors.runningGreen }
        ),
        StatusRowItem(
            title: "Needs Input",
            detail: "waiting for approval or reply (amber row; jump with ⌘J)",
            colorProvider: { PhasmColors.bellAmber }
        ),
        StatusRowItem(
            title: "Done",
            detail: "task finished",
            colorProvider: { PhasmColors.accentBlue }
        ),
        StatusRowItem(
            title: "Error",
            detail: "command or hook reported an error",
            colorProvider: { PhasmColors.gitDeleted }
        ),
        StatusRowItem(
            title: "Idle",
            detail: "ready for the next prompt",
            colorProvider: { PhasmColors.textTertiary }
        ),
    ]

    private var rowViews: [(dot: NSView, label: NSTextField, item: StatusRowItem)] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1

        let titleLabel = OnboardingLabel(text: "Agent Events & Statuses", size: 12, weight: .semibold, role: .primary, wraps: false)

        let listStack = NSStackView()
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 6
        listStack.translatesAutoresizingMaskIntoConstraints = false

        for item in Self.items {
            let row = NSView()
            row.translatesAutoresizingMaskIntoConstraints = false

            let dot = NSView()
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3.5

            let label = NSTextField(wrappingLabelWithString: "")
            label.isEditable = false
            label.isSelectable = false
            label.isBezeled = false
            label.drawsBackground = false
            label.translatesAutoresizingMaskIntoConstraints = false

            row.addSubview(dot)
            row.addSubview(label)

            NSLayoutConstraint.activate([
                dot.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                dot.topAnchor.constraint(equalTo: row.topAnchor, constant: 4),
                dot.widthAnchor.constraint(equalToConstant: 7),
                dot.heightAnchor.constraint(equalToConstant: 7),

                label.topAnchor.constraint(equalTo: row.topAnchor),
                label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
                label.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                label.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            ])

            listStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
            rowViews.append((dot: dot, label: label, item: item))
        }

        addSubview(titleLabel)
        addSubview(listStack)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            listStack.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            listStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            listStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            listStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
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
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.hairline.resolvedCGColor(in: self)

        let titleFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let detailFont = NSFont.systemFont(ofSize: 11, weight: .regular)
        let primaryColor = PhasmColors.textPrimary
        let secondaryColor = PhasmColors.textSecondary

        for entry in rowViews {
            entry.dot.layer?.backgroundColor = entry.item.colorProvider().resolvedCGColor(in: self)
            let text = NSMutableAttributedString(
                string: entry.item.title,
                attributes: [
                    .font: titleFont,
                    .foregroundColor: primaryColor,
                ]
            )
            text.append(
                NSAttributedString(
                    string: " — \(entry.item.detail)",
                    attributes: [
                        .font: detailFont,
                        .foregroundColor: secondaryColor,
                    ]
                )
            )
            entry.label.attributedStringValue = text
        }
    }
}

@MainActor
private final class OnboardingHookInstallerCard: NSView, PhasmThemeRefreshable {
    var onToggleProvider: ((OnboardingAgentHookProvider) -> Void)?

    private var buttons: [OnboardingAgentHookProvider: OnboardingHookButton] = [:]
    private let errorLabel = NSTextField(wrappingLabelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1

        let titleLabel = OnboardingLabel(text: "Install Agent Hooks", size: 12, weight: .semibold, role: .primary, wraps: false)
        let subtitleLabel = OnboardingLabel(
            text: "Enable live Working / Needs Input status and agent-touched file tracking.",
            size: 11,
            weight: .regular,
            role: .secondary,
            wraps: false
        )

        let headerRow = NSStackView(views: [titleLabel, subtitleLabel])
        headerRow.orientation = .horizontal
        headerRow.alignment = .firstBaseline
        headerRow.spacing = 8
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)

        let buttonsRow = NSStackView()
        buttonsRow.orientation = .horizontal
        buttonsRow.distribution = .fillEqually
        buttonsRow.spacing = 8
        buttonsRow.translatesAutoresizingMaskIntoConstraints = false

        for provider in OnboardingAgentHookProvider.allCases {
            let button = OnboardingHookButton(provider: provider, isInstalled: provider.isInstalled)
            button.onTap = { [weak self] in
                self?.onToggleProvider?(provider)
            }
            buttons[provider] = button
            buttonsRow.addArrangedSubview(button)
        }

        errorLabel.font = .systemFont(ofSize: 11, weight: .regular)
        errorLabel.textColor = PhasmColors.gitDeleted
        errorLabel.isHidden = true
        errorLabel.translatesAutoresizingMaskIntoConstraints = false

        let contentStack = NSStackView(views: [headerRow, buttonsRow, errorLabel])
        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 8
        contentStack.detachesHiddenViews = true
        contentStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(contentStack)

        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),

            headerRow.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            buttonsRow.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            errorLabel.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func refreshStatuses() {
        for (provider, button) in buttons {
            button.isInstalled = provider.isInstalled
        }
    }

    func setInstalled(_ isInstalled: Bool, for provider: OnboardingAgentHookProvider) {
        buttons[provider]?.isInstalled = isInstalled
    }

    func setErrorMessage(_ message: String?) {
        if let message, !message.isEmpty {
            errorLabel.stringValue = message
            errorLabel.isHidden = false
        } else {
            errorLabel.stringValue = ""
            errorLabel.isHidden = true
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.hairline.resolvedCGColor(in: self)
        errorLabel.textColor = PhasmColors.gitDeleted
    }
}

@MainActor
private final class OnboardingHookButton: NSView, PhasmThemeRefreshable {
    var onTap: (() -> Void)?

    var isInstalled: Bool {
        didSet {
            guard isInstalled != oldValue else { return }
            applyAppearance()
        }
    }

    private let nameLabel: OnboardingLabel
    private let statusLabel = NSTextField(labelWithString: "")
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    init(provider: OnboardingAgentHookProvider, isInstalled: Bool) {
        self.isInstalled = isInstalled
        self.nameLabel = OnboardingLabel(text: provider.displayName, size: 11.5, weight: .medium, role: .primary, wraps: false)
        super.init(frame: .zero)

        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1

        statusLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        statusLabel.alignment = .right
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(nameLabel)
        addSubview(statusLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),

            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: statusLabel.leadingAnchor, constant: -6),

            statusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            statusLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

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
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyAppearance()
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) {
            onTap?()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        if isInstalled {
            statusLabel.stringValue = "Installed ✓"
            statusLabel.textColor = PhasmColors.runningGreen
            let bg = PhasmColors.runningGreen.withAlphaComponent(isHovered ? 0.18 : 0.11)
            layer?.backgroundColor = bg.resolvedCGColor(in: self)
            layer?.borderColor = PhasmColors.runningGreen.withAlphaComponent(0.42).resolvedCGColor(in: self)
        } else {
            statusLabel.stringValue = "Install"
            statusLabel.textColor = PhasmColors.accentBlue
            let bg = isHovered ? PhasmColors.pillHover : PhasmColors.pillFill
            layer?.backgroundColor = bg.resolvedCGColor(in: self)
            let border = isHovered ? PhasmColors.focusBorder : PhasmColors.pillBorder
            layer?.borderColor = border.resolvedCGColor(in: self)
        }
    }
}

@MainActor
private final class OnboardingPanel: NSPanel {
    enum KeyAction {
        case previous
        case next
        case confirm
        case dismiss
    }

    var onKeyAction: ((KeyAction) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: // Left arrow
            onKeyAction?(.previous)
        case 124: // Right arrow
            onKeyAction?(.next)
        case 36, 76: // Return / Enter
            onKeyAction?(.confirm)
        case 53: // Escape
            onKeyAction?(.dismiss)
        default:
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onKeyAction?(.dismiss)
    }
}

@MainActor
private final class OnboardingRootView: NSView, PhasmThemeRefreshable {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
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
        layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: self)
    }
}

@MainActor
private final class OnboardingFooterView: NSView, PhasmThemeRefreshable {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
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
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
    }
}

@MainActor
private final class OnboardingFlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class OnboardingLabel: NSTextField, PhasmThemeRefreshable {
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
        wraps: Bool = true
    ) {
        self.role = role
        super.init(frame: .zero)
        stringValue = text
        isEditable = false
        isSelectable = false
        isBezeled = false
        drawsBackground = false
        font = .systemFont(ofSize: size, weight: weight)
        self.alignment = alignment
        lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
        maximumNumberOfLines = wraps ? 0 : 1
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

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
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
private final class OnboardingStepHeader: NSView, PhasmThemeRefreshable {
    private let iconBadge = NSView()
    private let iconView = NSImageView()

    init(lucideName: String, fallbackSymbol: String, title: String, subtitle: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = PhasmRadius.m
        iconBadge.layer?.borderWidth = 1
        iconBadge.translatesAutoresizingMaskIntoConstraints = false

        iconView.image = PhasmIcons.lucide(lucideName, size: 17, fallbackSymbol: fallbackSymbol)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(iconView)

        let titleLabel = OnboardingLabel(text: title, size: 17, weight: .semibold, role: .primary)
        let subtitleLabel = OnboardingLabel(text: subtitle, size: 12.5, weight: .regular, role: .secondary)

        addSubview(iconBadge)
        addSubview(titleLabel)
        addSubview(subtitleLabel)

        NSLayoutConstraint.activate([
            iconBadge.topAnchor.constraint(equalTo: topAnchor),
            iconBadge.leadingAnchor.constraint(equalTo: leadingAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 36),
            iconBadge.heightAnchor.constraint(equalToConstant: 36),

            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 17),
            iconView.heightAnchor.constraint(equalToConstant: 17),

            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: -1),
            titleLabel.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            subtitleLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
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
        iconBadge.layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        iconBadge.layer?.borderColor = PhasmColors.hairline.resolvedCGColor(in: self)
        iconView.contentTintColor = PhasmColors.accentBlue
    }
}

@MainActor
private final class OnboardingFeatureCard: NSView, PhasmThemeRefreshable {
    private let iconBadge = NSView()
    private let iconView = NSImageView()

    init(
        lucideName: String,
        fallbackSymbol: String,
        title: String,
        detail: String,
        trailingKeys: [String] = []
    ) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = PhasmRadius.s
        iconBadge.translatesAutoresizingMaskIntoConstraints = false

        iconView.image = PhasmIcons.lucide(lucideName, size: 14, fallbackSymbol: fallbackSymbol)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(iconView)

        let titleLabel = OnboardingLabel(text: title, size: 12.5, weight: .semibold, role: .primary, wraps: false)
        let detailLabel = OnboardingLabel(text: detail, size: 11.5, weight: .regular, role: .secondary)

        let titleRow = NSStackView(views: [titleLabel])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = 6
        titleRow.translatesAutoresizingMaskIntoConstraints = false

        if !trailingKeys.isEmpty {
            let spacer = NSView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            titleRow.addArrangedSubview(spacer)
            for key in trailingKeys {
                titleRow.addArrangedSubview(OnboardingKeycapView(text: key))
            }
        }

        addSubview(iconBadge)
        addSubview(titleRow)
        addSubview(detailLabel)

        NSLayoutConstraint.activate([
            iconBadge.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            iconBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconBadge.widthAnchor.constraint(equalToConstant: 26),
            iconBadge.heightAnchor.constraint(equalToConstant: 26),

            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 14),
            iconView.heightAnchor.constraint(equalToConstant: 14),

            titleRow.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            titleRow.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 10),
            titleRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            detailLabel.topAnchor.constraint(equalTo: titleRow.bottomAnchor, constant: 3),
            detailLabel.leadingAnchor.constraint(equalTo: titleRow.leadingAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            detailLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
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
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.hairline.resolvedCGColor(in: self)
        iconBadge.layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: self)
        iconView.contentTintColor = PhasmColors.accentBlue
    }
}

@MainActor
private final class OnboardingKeycapView: NSView, PhasmThemeRefreshable {
    private let label = NSTextField(labelWithString: "")

    init(text: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.xs
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        label.stringValue = text
        label.font = .monospacedSystemFont(ofSize: 10.5, weight: .medium)
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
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
        label.textColor = PhasmColors.textPrimary
    }
}

@MainActor
private final class OnboardingShortcutGridCard: NSView, PhasmThemeRefreshable {
    init(items: [(keys: [String], label: String)], compact: Bool = false) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        let rowsStack = NSStackView()
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = compact ? 6 : 8
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        var index = 0
        while index < items.count {
            let row = NSStackView()
            row.orientation = .horizontal
            row.distribution = .fillEqually
            row.spacing = 12
            row.translatesAutoresizingMaskIntoConstraints = false

            for col in 0..<2 {
                if index + col < items.count {
                    let item = items[index + col]
                    row.addArrangedSubview(makeShortcutCell(keys: item.keys, title: item.label))
                } else {
                    let spacer = NSView()
                    spacer.translatesAutoresizingMaskIntoConstraints = false
                    row.addArrangedSubview(spacer)
                }
            }
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
            index += 2
        }

        let verticalPad: CGFloat = compact ? 9 : 12
        addSubview(rowsStack)
        NSLayoutConstraint.activate([
            rowsStack.topAnchor.constraint(equalTo: topAnchor, constant: verticalPad),
            rowsStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            rowsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            rowsStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -verticalPad),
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

    private func makeShortcutCell(keys: [String], title: String) -> NSView {
        let cell = NSStackView()
        cell.orientation = .horizontal
        cell.alignment = .centerY
        cell.spacing = 6
        cell.translatesAutoresizingMaskIntoConstraints = false

        let keysStack = NSStackView(views: keys.map { OnboardingKeycapView(text: $0) })
        keysStack.orientation = .horizontal
        keysStack.alignment = .centerY
        keysStack.spacing = 4
        keysStack.setContentHuggingPriority(.required, for: .horizontal)

        let titleLabel = OnboardingLabel(text: title, size: 11.5, weight: .regular, role: .secondary, wraps: false)

        cell.addArrangedSubview(keysStack)
        cell.addArrangedSubview(titleLabel)
        return cell
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.hairline.resolvedCGColor(in: self)
    }
}

@MainActor
private final class OnboardingConfigNoteView: NSView, PhasmThemeRefreshable {
    private let iconView = NSImageView()

    init(
        lucideName: String = "file-text",
        fallbackSymbol: String = "doc.text",
        text: String
    ) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        iconView.image = PhasmIcons.lucide(lucideName, size: 12, fallbackSymbol: fallbackSymbol)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let label = OnboardingLabel(text: text, size: 11, weight: .regular, role: .secondary)

        addSubview(iconView)
        addSubview(label)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            iconView.widthAnchor.constraint(equalToConstant: 12),
            iconView.heightAnchor.constraint(equalToConstant: 12),

            label.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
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
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.hairline.resolvedCGColor(in: self)
        iconView.contentTintColor = PhasmColors.textSecondary
    }
}

private struct OnboardingThemeOption {
    enum PreviewStyle {
        case systemSplit
        case solid(background: NSColor, elevated: NSColor, foreground: NSColor, accent: NSColor, secondary: NSColor)
    }

    let title: String
    let theme: PhasmTheme
    let previewStyle: PreviewStyle
}

@MainActor
private final class OnboardingThemeCardView: NSView, PhasmThemeRefreshable {
    let theme: PhasmTheme
    var onSelect: ((PhasmTheme) -> Void)?

    var isSelectedTheme: Bool {
        didSet {
            guard isSelectedTheme != oldValue else { return }
            applyAppearance()
        }
    }

    private let previewView: OnboardingThemePreviewView
    private let titleLabel: OnboardingLabel
    private let checkIcon = NSImageView()
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    init(option: OnboardingThemeOption, isSelected: Bool) {
        self.theme = option.theme
        self.isSelectedTheme = isSelected
        self.previewView = OnboardingThemePreviewView(style: option.previewStyle)
        self.titleLabel = OnboardingLabel(text: option.title, size: 11, weight: .medium, role: .primary, wraps: false)
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        previewView.translatesAutoresizingMaskIntoConstraints = false

        checkIcon.image = PhasmIcons.lucide("check", size: 11, fallbackSymbol: "checkmark")
        checkIcon.imageScaling = .scaleProportionallyDown
        checkIcon.translatesAutoresizingMaskIntoConstraints = false

        addSubview(previewView)
        addSubview(titleLabel)
        addSubview(checkIcon)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 62),

            previewView.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            previewView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            previewView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            previewView.heightAnchor.constraint(equalToConstant: 32),

            titleLabel.topAnchor.constraint(equalTo: previewView.bottomAnchor, constant: 6),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: checkIcon.leadingAnchor, constant: -4),

            checkIcon.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            checkIcon.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            checkIcon.widthAnchor.constraint(equalToConstant: 11),
            checkIcon.heightAnchor.constraint(equalToConstant: 11),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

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
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyAppearance()
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) {
            onSelect?(theme)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        let bg = isHovered ? PhasmColors.rowHover : PhasmColors.elevatedSurface
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        layer?.borderWidth = isSelectedTheme ? 1.5 : 1
        let borderColor = isSelectedTheme ? PhasmColors.accentBlue : (isHovered ? PhasmColors.focusBorder : PhasmColors.hairline)
        layer?.borderColor = borderColor.resolvedCGColor(in: self)
        checkIcon.isHidden = !isSelectedTheme
        checkIcon.contentTintColor = PhasmColors.accentBlue
    }
}

@MainActor
private final class OnboardingThemePreviewView: NSView {
    private let style: OnboardingThemeOption.PreviewStyle

    init(style: OnboardingThemeOption.PreviewStyle) {
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.xs
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        switch style {
        case .systemSplit:
            let darkBg = NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1)
            let lightBg = NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1)
            let accent = NSColor(srgbRed: 0.3059, green: 0.5569, blue: 0.9686, alpha: 1)
            let midX = bounds.midX

            darkBg.setFill()
            NSRect(x: 0, y: 0, width: midX, height: bounds.height).fill()

            lightBg.setFill()
            NSRect(x: midX, y: 0, width: bounds.width - midX, height: bounds.height).fill()

            drawCodeBars(
                in: NSRect(x: 7, y: 6, width: midX - 12, height: bounds.height - 12),
                accent: accent,
                secondary: NSColor.white.withAlphaComponent(0.55)
            )
            drawCodeBars(
                in: NSRect(x: midX + 7, y: 6, width: bounds.width - midX - 12, height: bounds.height - 12),
                accent: accent,
                secondary: NSColor.black.withAlphaComponent(0.4)
            )

        case let .solid(background, elevated, foreground, accent, secondary):
            background.setFill()
            bounds.fill()

            let sidebarWidth = max(22, bounds.width * 0.28)
            elevated.setFill()
            NSRect(x: 0, y: 0, width: sidebarWidth, height: bounds.height).fill()

            foreground.withAlphaComponent(0.18).setFill()
            NSRect(x: sidebarWidth, y: 0, width: 1, height: bounds.height).fill()

            accent.setFill()
            NSBezierPath(roundedRect: NSRect(x: 5, y: bounds.height - 9, width: sidebarWidth - 10, height: 2.5), xRadius: 1.25, yRadius: 1.25).fill()
            foreground.withAlphaComponent(0.35).setFill()
            NSBezierPath(roundedRect: NSRect(x: 5, y: bounds.height - 15, width: (sidebarWidth - 10) * 0.75, height: 2.5), xRadius: 1.25, yRadius: 1.25).fill()

            let editorRect = NSRect(x: sidebarWidth + 7, y: 5, width: bounds.width - sidebarWidth - 14, height: bounds.height - 10)
            drawCodeBars(in: editorRect, accent: secondary, secondary: foreground.withAlphaComponent(0.45))
        }
    }

    private func drawCodeBars(in rect: NSRect, accent: NSColor, secondary: NSColor) {
        guard rect.width > 12, rect.height > 10 else { return }
        accent.setFill()
        NSBezierPath(roundedRect: NSRect(x: rect.minX, y: rect.maxY - 3, width: rect.width * 0.45, height: 2.5), xRadius: 1.25, yRadius: 1.25).fill()

        secondary.setFill()
        NSBezierPath(roundedRect: NSRect(x: rect.minX, y: rect.maxY - 9, width: rect.width * 0.8, height: 2.5), xRadius: 1.25, yRadius: 1.25).fill()
        NSBezierPath(roundedRect: NSRect(x: rect.minX + 5, y: rect.maxY - 15, width: rect.width * 0.55, height: 2.5), xRadius: 1.25, yRadius: 1.25).fill()
    }
}

@MainActor
private final class OnboardingStepDotsView: NSView, PhasmThemeRefreshable {
    var onSelectStep: ((Int) -> Void)?
    var currentStep = 0 {
        didSet { updateDots() }
    }

    private let stack = NSStackView()
    private var dotButtons: [NSButton] = []
    private var widthConstraints: [NSLayoutConstraint] = []

    init(stepCount: Int) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        for index in 0..<stepCount {
            let button = NSButton(frame: .zero)
            button.title = ""
            button.isBordered = false
            button.bezelStyle = .regularSquare
            button.focusRingType = .none
            button.wantsLayer = true
            button.layer?.cornerRadius = 3
            button.tag = index
            button.target = self
            button.action = #selector(dotClicked(_:))
            button.translatesAutoresizingMaskIntoConstraints = false

            let width = button.widthAnchor.constraint(equalToConstant: 6)
            width.isActive = true
            button.heightAnchor.constraint(equalToConstant: 6).isActive = true

            dotButtons.append(button)
            widthConstraints.append(width)
            stack.addArrangedSubview(button)
        }

        updateDots()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateDots()
    }

    func refreshTheme() {
        updateDots()
    }

    private func updateDots() {
        for (index, button) in dotButtons.enumerated() {
            let isActive = index == currentStep
            widthConstraints[index].constant = isActive ? 18 : 6
            let color = isActive ? PhasmColors.accentBlue : PhasmColors.textTertiary.withAlphaComponent(0.45)
            button.layer?.backgroundColor = color.resolvedCGColor(in: self)
        }
    }

    @objc private func dotClicked(_ sender: NSButton) {
        onSelectStep?(sender.tag)
    }
}

@MainActor
private final class OnboardingPrimaryButton: NSButton, PhasmThemeRefreshable {
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    init(
        title: String,
        leadingLucideName: String? = nil,
        trailingLucideName: String? = nil
    ) {
        super.init(frame: .zero)
        self.title = title
        self.font = .systemFont(ofSize: 12, weight: .semibold)
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        translatesAutoresizingMaskIntoConstraints = false

        if let leadingLucideName, let icon = PhasmIcons.lucide(leadingLucideName, size: 13) {
            image = icon
            imageScaling = .scaleProportionallyDown
            imagePosition = .imageLeading
            imageHugsTitle = true
        } else if let trailingLucideName, let icon = PhasmIcons.lucide(trailingLucideName, size: 12) {
            image = icon
            imageScaling = .scaleProportionallyDown
            imagePosition = .imageTrailing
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
        return NSSize(width: base.width + 24, height: max(28, base.height + 10))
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
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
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
        let base = PhasmColors.accentBlue
        let bg = isHovered ? base.blended(withFraction: 0.12, of: .white) ?? base : base
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        contentTintColor = .white

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: font ?? NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.white,
                .paragraphStyle: paragraph,
            ]
        )
    }
}

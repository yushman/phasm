import AppKit
import PhasmCore

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate, NSComboBoxDelegate, PhasmThemeRefreshable {
    struct State {
        var editableSettings: PhasmConfigWriter.EditableSettings
        var availablePalettes: [PhasmColorPalette]
        var agents: [AgentPreset]
        var favoriteAgentID: String?
        var pluginHookAgents: [AgentPreset]
        var isAgentControlEffective: Bool
        var activeProjectConfigURL: URL?
    }

    private enum Tab: Int {
        case general = 0
        case agentsAndHooks = 1
        case fileTypes = 2
    }

    private static let commonMonospaceFonts: [String] = [
        "SFMono-Regular",
        "Menlo-Regular",
        "Monaco",
        "JetBrainsMono-Regular",
        "FiraCode-Regular",
        "MesloLGS-NF-Regular",
    ]

    var onUpdateSettings: ((PhasmConfigWriter.EditableSettings) -> Void)?
    var onUpdateAgents: (([AgentPreset]) -> Void)?
    var onUpdateFavoriteAgent: ((String?) -> Void)?
    var onToggleClaudeHooks: (() -> Void)?
    var onToggleAntigravityHooks: (() -> Void)?
    var onToggleCodexHooks: (() -> Void)?
    var onToggleOpenCodeHooks: (() -> Void)?
    var onRunPluginAgentHooks: ((AgentPreset, Bool) -> Void)?
    var onOpenGlobalConfig: (() -> Void)?
    var onOpenProjectConfig: (() -> Void)?
    var onRequestCustomizeTheme: (() -> Void)?
    var onCheckForUpdates: (() -> Void)?
    var onDismiss: (() -> Void)?

    private var state: State
    private var currentTab: Tab = .general
    private var isSyncingControls = false

    private let settingsWindow: SettingsWindow
    private let rootView = PhasmSurfaceView { PhasmColors.mainBackground }
    private let tabSegment = NSSegmentedControl(
        labels: ["General & Editor", "Agents & Hooks", "File Types"],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let topDivider = PhasmHairlineView()
    private let scrollView = NSScrollView()
    private let documentView = PhasmFlippedView()
    private let contentStack = NSStackView()
    private let footerDivider = PhasmHairlineView()
    private let footerView = PhasmSurfaceView { PhasmColors.elevatedSurface }

    // General & Editor controls
    private let generalStack = NSStackView()
    private let themePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let fontComboBox = NSComboBox()
    private let fontSizeField = NSTextField()
    private let fontSizeStepper = NSStepper()
    private let tabWidthSegment = NSSegmentedControl(
        labels: ["2", "4", "8"],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private let tabLimitField = NSTextField()
    private let tabLimitStepper = NSStepper()
    private let tabLimitUnitLabel = PhasmThemedLabel(text: "tabs", size: 11.5, weight: .regular, role: .secondary, wraps: false)
    private let formatOnSaveCheckbox = NSButton(
        checkboxWithTitle: "Format documents automatically on save",
        target: nil,
        action: nil
    )
    private let restoreTerminalsCheckbox = NSButton(
        checkboxWithTitle: "Restore terminals on relaunch",
        target: nil,
        action: nil
    )
    private let checkForUpdatesCheckbox = NSButton(
        checkboxWithTitle: "Check for updates automatically",
        target: nil,
        action: nil
    )
    private let pinImportantNotificationsCheckbox = NSButton(
        checkboxWithTitle: "Pin Important Notifications",
        target: nil,
        action: nil
    )
    private let terminalFontComboBox = NSComboBox()
    private let terminalFontSizeField = NSTextField()
    private let terminalFontSizeStepper = NSStepper()
    private let gitStagingModePopup = NSPopUpButton(frame: .zero, pullsDown: false)

    // Agents & Hooks controls
    private let agentsStack = NSStackView()
    private let agentControlCheckbox = NSButton(
        checkboxWithTitle: "Enable Agent Control",
        target: nil,
        action: nil
    )
    private let showPromptButtonCheckbox = NSButton(
        checkboxWithTitle: "Show Prompt Button",
        target: nil,
        action: nil
    )
    private let hooksListStack = NSStackView()
    private let cliAgentsListStack = NSStackView()

    // File Types controls
    private let fileTypesStack = NSStackView()
    private let setAllDefaultButton = PhasmPillButton(
        title: "Set All as Default",
        fontSize: 11.5,
        weight: .medium,
        horizontalPadding: 10,
        verticalPadding: 4
    )
    private let bundleWarningBanner = SettingsWarningBannerView(
        text: "File associations require running the bundled Phasm.app."
    )
    private let fileTypesListStack = NSStackView()
    private let fileTypesFeedbackLabel = SettingsFeedbackLabel()
    private let customExtensionField = NSTextField()
    private let customExtensionButton = PhasmPillButton(
        title: "Set Default",
        fontSize: 11.5,
        weight: .medium,
        horizontalPadding: 10,
        verticalPadding: 4
    )
    private let customExtensionFeedbackLabel = SettingsFeedbackLabel()
    private var isUpdatingFileTypes = false

    // Footer controls
    private let globalConfigPathLabel = PhasmThemedLabel(
        text: "~/.config/phasm/config.toml",
        size: 11.5,
        weight: .regular,
        role: .tertiary,
        wraps: false,
        monospace: true
    )
    private let projectConfigButton = PhasmHoverButton(
        symbolName: "doc.text",
        lucideName: "file-code",
        iconSize: 12,
        title: " Project .phasm.toml active",
        cornerRadius: PhasmRadius.s,
        toolTip: "Open active project .phasm.toml"
    )
    private let openGlobalConfigButton = PhasmPillButton(
        title: "Open config.toml",
        symbolName: "doc.text",
        lucideName: "file-text",
        iconSize: 12,
        fontSize: 12,
        weight: .medium,
        horizontalPadding: 12,
        verticalPadding: 5
    )

    private var themeItems: [PhasmTheme] = []
    private var customThemePopupIndex: Int?

    init(state: State) {
        self.state = state
        let window = SettingsWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSApp.appearance
        self.settingsWindow = window

        super.init(window: window)
        window.delegate = self
        window.onEscape = { [weak self] in
            self?.close()
        }

        setupUI()
        applyState()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present(relativeTo parentWindow: NSWindow?) {
        refreshTheme()
        applyState()

        if !settingsWindow.isVisible {
            PhasmFloatingPanelPositioner.position(settingsWindow, relativeTo: parentWindow)
        }
        settingsWindow.makeKeyAndOrderFront(nil)
    }

    func update(state: State) {
        self.state = state
        applyState()
    }

    func refreshTheme() {
        settingsWindow.appearance = NSApp.appearance
        settingsWindow.backgroundColor = PhasmColors.mainBackground.resolvedColor(for: settingsWindow.effectiveAppearance)
        refreshPhasmThemeHierarchy(in: settingsWindow.contentView)
    }

    func windowWillClose(_ notification: Notification) {
        onDismiss?()
    }

    // MARK: - NSTextFieldDelegate / NSComboBoxDelegate

    func controlTextDidEndEditing(_ obj: Notification) {
        guard !isSyncingControls else { return }
        if let field = obj.object as? NSComboBox, field === fontComboBox {
            commitFontNameChange()
        } else if let field = obj.object as? NSComboBox, field === terminalFontComboBox {
            commitTerminalFontNameChange()
        } else if let field = obj.object as? NSTextField, field === fontSizeField {
            commitFontSizeText()
        } else if let field = obj.object as? NSTextField, field === terminalFontSizeField {
            commitTerminalFontSizeText()
        } else if let field = obj.object as? NSTextField, field === tabLimitField {
            commitTabLimitText()
        }
    }

    func comboBoxSelectionDidChange(_ notification: Notification) {
        guard !isSyncingControls else { return }
        if let box = notification.object as? NSComboBox, box === terminalFontComboBox {
            let idx = terminalFontComboBox.indexOfSelectedItem
            guard idx >= 0, let selected = terminalFontComboBox.itemObjectValue(at: idx) as? String else { return }
            terminalFontComboBox.stringValue = selected
            commitTerminalFontNameChange()
            return
        }
        let idx = fontComboBox.indexOfSelectedItem
        guard idx >= 0, let selected = fontComboBox.itemObjectValue(at: idx) as? String else { return }
        fontComboBox.stringValue = selected
        commitFontNameChange()
    }

    // MARK: - UI Setup

    private func setupUI() {
        rootView.translatesAutoresizingMaskIntoConstraints = false
        settingsWindow.contentView = rootView
        settingsWindow.backgroundColor = PhasmColors.mainBackground.resolvedColor(for: settingsWindow.effectiveAppearance)

        tabSegment.segmentStyle = .rounded
        tabSegment.selectedSegment = currentTab.rawValue
        tabSegment.target = self
        tabSegment.action = #selector(tabChanged)
        tabSegment.translatesAutoresizingMaskIntoConstraints = false

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 14
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(contentStack)

        setupGeneralTab()
        setupAgentsTab()
        setupFileTypesTab()
        setupFooter()

        contentStack.addArrangedSubview(generalStack)
        contentStack.addArrangedSubview(agentsStack)
        contentStack.addArrangedSubview(fileTypesStack)
        generalStack.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
        agentsStack.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
        fileTypesStack.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true

        rootView.addSubview(tabSegment)
        rootView.addSubview(topDivider)
        rootView.addSubview(scrollView)
        rootView.addSubview(footerDivider)
        rootView.addSubview(footerView)

        NSLayoutConstraint.activate([
            tabSegment.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 36),
            tabSegment.centerXAnchor.constraint(equalTo: rootView.centerXAnchor),

            topDivider.topAnchor.constraint(equalTo: tabSegment.bottomAnchor, constant: 12),
            topDivider.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor),

            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            contentStack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 18),
            contentStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 22),
            contentStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -22),
            contentStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -20),

            footerDivider.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: footerView.topAnchor),

            footerView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            footerView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            footerView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            footerView.heightAnchor.constraint(equalToConstant: 48),
        ])

        updateVisibleTab(refreshContent: false)
    }

    private func setupGeneralTab() {
        generalStack.orientation = .vertical
        generalStack.alignment = .leading
        generalStack.spacing = 14
        generalStack.translatesAutoresizingMaskIntoConstraints = false

        // Appearance Section
        let appearanceHeader = SettingsSectionHeader(title: "Appearance")
        let appearanceCard = SettingsCardView()

        themePopup.target = self
        themePopup.action = #selector(themeChanged)
        themePopup.translatesAutoresizingMaskIntoConstraints = false
        themePopup.widthAnchor.constraint(equalToConstant: 220).isActive = true

        let themeRow = makeSettingRow(
            title: "Theme",
            subtitle: "Color palette for window chrome, editor, and terminals",
            control: themePopup
        )
        appearanceCard.addRow(themeRow)

        generalStack.addArrangedSubview(appearanceHeader)
        generalStack.addArrangedSubview(appearanceCard)
        appearanceCard.widthAnchor.constraint(equalTo: generalStack.widthAnchor).isActive = true

        // Editor Section
        let editorHeader = SettingsSectionHeader(title: "Editor")
        let editorCard = SettingsCardView()

        fontComboBox.isEditable = true
        fontComboBox.completes = true
        fontComboBox.usesDataSource = false
        fontComboBox.numberOfVisibleItems = 8
        fontComboBox.font = .systemFont(ofSize: 12.5)
        fontComboBox.delegate = self
        fontComboBox.target = self
        fontComboBox.action = #selector(fontComboBoxSubmitted)
        fontComboBox.translatesAutoresizingMaskIntoConstraints = false
        fontComboBox.widthAnchor.constraint(equalToConstant: 220).isActive = true

        let fontRow = makeSettingRow(
            title: "Editor Font",
            subtitle: "PostScript or family name of a monospace font",
            control: fontComboBox
        )
        editorCard.addRow(fontRow)
        editorCard.addDivider()

        fontSizeField.alignment = .right
        fontSizeField.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        fontSizeField.delegate = self
        fontSizeField.target = self
        fontSizeField.action = #selector(fontSizeFieldSubmitted)
        fontSizeField.translatesAutoresizingMaskIntoConstraints = false
        fontSizeField.widthAnchor.constraint(equalToConstant: 54).isActive = true

        fontSizeStepper.minValue = 9
        fontSizeStepper.maxValue = 32
        fontSizeStepper.increment = 1
        fontSizeStepper.valueWraps = false
        fontSizeStepper.target = self
        fontSizeStepper.action = #selector(fontSizeStepperChanged)
        fontSizeStepper.translatesAutoresizingMaskIntoConstraints = false

        let ptLabel = PhasmThemedLabel(text: "pt", size: 11.5, weight: .regular, role: .secondary, wraps: false)
        let fontSizeControl = NSStackView(views: [fontSizeField, fontSizeStepper, ptLabel])
        fontSizeControl.orientation = .horizontal
        fontSizeControl.alignment = .centerY
        fontSizeControl.spacing = 6
        fontSizeControl.translatesAutoresizingMaskIntoConstraints = false

        let fontSizeRow = makeSettingRow(
            title: "Font Size",
            subtitle: "Between 9 and 32 pt",
            control: fontSizeControl
        )
        editorCard.addRow(fontSizeRow)
        editorCard.addDivider()

        tabWidthSegment.segmentStyle = .rounded
        tabWidthSegment.target = self
        tabWidthSegment.action = #selector(tabWidthChanged)
        tabWidthSegment.translatesAutoresizingMaskIntoConstraints = false
        for i in 0..<3 {
            tabWidthSegment.setWidth(44, forSegment: i)
        }

        let tabWidthRow = makeSettingRow(
            title: "Tab Width",
            subtitle: "Spaces per indentation level",
            control: tabWidthSegment
        )
        editorCard.addRow(tabWidthRow)
        editorCard.addDivider()

        tabLimitField.alignment = .right
        tabLimitField.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        tabLimitField.delegate = self
        tabLimitField.target = self
        tabLimitField.action = #selector(tabLimitFieldSubmitted)
        tabLimitField.translatesAutoresizingMaskIntoConstraints = false
        tabLimitField.widthAnchor.constraint(equalToConstant: 54).isActive = true

        tabLimitStepper.minValue = 0
        tabLimitStepper.maxValue = 100
        tabLimitStepper.increment = 1
        tabLimitStepper.valueWraps = false
        tabLimitStepper.target = self
        tabLimitStepper.action = #selector(tabLimitStepperChanged)
        tabLimitStepper.translatesAutoresizingMaskIntoConstraints = false

        tabLimitUnitLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 58).isActive = true

        let tabLimitControl = NSStackView(views: [tabLimitField, tabLimitStepper, tabLimitUnitLabel])
        tabLimitControl.orientation = .horizontal
        tabLimitControl.alignment = .centerY
        tabLimitControl.spacing = 6
        tabLimitControl.translatesAutoresizingMaskIntoConstraints = false

        let tabLimitRow = makeSettingRow(
            title: "Tab Limit (LRU)",
            subtitle: "0 = unlimited. Automatically closes oldest unmodified tabs when reached.",
            control: tabLimitControl
        )
        editorCard.addRow(tabLimitRow)
        editorCard.addDivider()

        formatOnSaveCheckbox.font = .systemFont(ofSize: 12.5, weight: .regular)
        formatOnSaveCheckbox.target = self
        formatOnSaveCheckbox.action = #selector(formatOnSaveToggled)
        formatOnSaveCheckbox.translatesAutoresizingMaskIntoConstraints = false
        editorCard.addRow(formatOnSaveCheckbox)

        generalStack.addArrangedSubview(editorHeader)
        generalStack.addArrangedSubview(editorCard)
        editorCard.widthAnchor.constraint(equalTo: generalStack.widthAnchor).isActive = true

        // Terminals Section
        let terminalsHeader = SettingsSectionHeader(title: "Terminals")
        let terminalsCard = SettingsCardView()

        terminalFontComboBox.isEditable = true
        terminalFontComboBox.completes = true
        terminalFontComboBox.usesDataSource = false
        terminalFontComboBox.numberOfVisibleItems = 8
        terminalFontComboBox.font = .systemFont(ofSize: 12.5)
        terminalFontComboBox.placeholderString = "Default (Ghostty)"
        terminalFontComboBox.delegate = self
        terminalFontComboBox.target = self
        terminalFontComboBox.action = #selector(terminalFontComboBoxSubmitted)
        terminalFontComboBox.translatesAutoresizingMaskIntoConstraints = false
        terminalFontComboBox.widthAnchor.constraint(equalToConstant: 220).isActive = true

        let terminalFontRow = makeSettingRow(
            title: "Terminal Font",
            subtitle: "Leave blank to inherit Ghostty default",
            control: terminalFontComboBox
        )
        terminalsCard.addRow(terminalFontRow)
        terminalsCard.addDivider()

        terminalFontSizeField.alignment = .right
        terminalFontSizeField.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
        terminalFontSizeField.placeholderString = "Auto"
        terminalFontSizeField.delegate = self
        terminalFontSizeField.target = self
        terminalFontSizeField.action = #selector(terminalFontSizeFieldSubmitted)
        terminalFontSizeField.translatesAutoresizingMaskIntoConstraints = false
        terminalFontSizeField.widthAnchor.constraint(equalToConstant: 54).isActive = true

        terminalFontSizeStepper.minValue = 9
        terminalFontSizeStepper.maxValue = 32
        terminalFontSizeStepper.increment = 1
        terminalFontSizeStepper.valueWraps = false
        terminalFontSizeStepper.target = self
        terminalFontSizeStepper.action = #selector(terminalFontSizeStepperChanged)
        terminalFontSizeStepper.translatesAutoresizingMaskIntoConstraints = false

        let terminalPtLabel = PhasmThemedLabel(text: "pt", size: 11.5, weight: .regular, role: .secondary, wraps: false)
        let terminalFontSizeControl = NSStackView(views: [terminalFontSizeField, terminalFontSizeStepper, terminalPtLabel])
        terminalFontSizeControl.orientation = .horizontal
        terminalFontSizeControl.alignment = .centerY
        terminalFontSizeControl.spacing = 6
        terminalFontSizeControl.translatesAutoresizingMaskIntoConstraints = false

        let terminalFontSizeRow = makeSettingRow(
            title: "Terminal Font Size",
            subtitle: "Between 9 and 32 pt, or blank for Auto",
            control: terminalFontSizeControl
        )
        terminalsCard.addRow(terminalFontSizeRow)
        terminalsCard.addDivider()

        restoreTerminalsCheckbox.font = .systemFont(ofSize: 12.5, weight: .medium)
        restoreTerminalsCheckbox.target = self
        restoreTerminalsCheckbox.action = #selector(restoreTerminalsToggled)
        restoreTerminalsCheckbox.translatesAutoresizingMaskIntoConstraints = false

        let restoreTerminalsHint = PhasmThemedLabel(
            text: "Re-launches open terminal tabs in their last directory using their original command.",
            size: 11.5,
            weight: .regular,
            role: .secondary
        )

        let restoreTerminalsStack = NSStackView(views: [restoreTerminalsCheckbox, restoreTerminalsHint])
        restoreTerminalsStack.orientation = .vertical
        restoreTerminalsStack.alignment = .leading
        restoreTerminalsStack.spacing = 4
        restoreTerminalsStack.translatesAutoresizingMaskIntoConstraints = false
        terminalsCard.addRow(restoreTerminalsStack)

        generalStack.addArrangedSubview(terminalsHeader)
        generalStack.addArrangedSubview(terminalsCard)
        terminalsCard.widthAnchor.constraint(equalTo: generalStack.widthAnchor).isActive = true

        // Git Section
        let gitHeader = SettingsSectionHeader(title: "Git")
        let gitCard = SettingsCardView()

        gitStagingModePopup.removeAllItems()
        gitStagingModePopup.addItems(withTitles: [
            "Multi-file (Checkboxes)",
            "Single-file (Staged & Changes)",
        ])
        gitStagingModePopup.target = self
        gitStagingModePopup.action = #selector(gitStagingModeChanged)
        gitStagingModePopup.translatesAutoresizingMaskIntoConstraints = false
        gitStagingModePopup.widthAnchor.constraint(equalToConstant: 220).isActive = true

        let gitStagingRow = makeSettingRow(
            title: "Git Staging",
            subtitle: "Choose checkbox staging or separate Staged & Changes lists",
            control: gitStagingModePopup
        )
        gitCard.addRow(gitStagingRow)

        generalStack.addArrangedSubview(gitHeader)
        generalStack.addArrangedSubview(gitCard)
        gitCard.widthAnchor.constraint(equalTo: generalStack.widthAnchor).isActive = true

        // Notifications Section
        let notificationsHeader = SettingsSectionHeader(title: "Notifications")
        let notificationsCard = SettingsCardView()

        pinImportantNotificationsCheckbox.font = .systemFont(ofSize: 12.5, weight: .medium)
        pinImportantNotificationsCheckbox.target = self
        pinImportantNotificationsCheckbox.action = #selector(pinImportantNotificationsToggled)
        pinImportantNotificationsCheckbox.translatesAutoresizingMaskIntoConstraints = false

        let notificationsHint = PhasmThemedLabel(
            text: "Keep important notifications (agent requests and errors) pinned until dismissed. When off, they auto-dismiss like common notifications.",
            size: 11.5,
            weight: .regular,
            role: .secondary
        )

        let notificationsStack = NSStackView(views: [pinImportantNotificationsCheckbox, notificationsHint])
        notificationsStack.orientation = .vertical
        notificationsStack.alignment = .leading
        notificationsStack.spacing = 4
        notificationsStack.translatesAutoresizingMaskIntoConstraints = false
        notificationsCard.addRow(notificationsStack)

        generalStack.addArrangedSubview(notificationsHeader)
        generalStack.addArrangedSubview(notificationsCard)
        notificationsCard.widthAnchor.constraint(equalTo: generalStack.widthAnchor).isActive = true

        // Updates Section
        let updatesHeader = SettingsSectionHeader(title: "Updates")
        let updatesCard = SettingsCardView()

        checkForUpdatesCheckbox.font = .systemFont(ofSize: 12.5, weight: .medium)
        checkForUpdatesCheckbox.target = self
        checkForUpdatesCheckbox.action = #selector(checkForUpdatesAutomaticallyToggled)
        checkForUpdatesCheckbox.translatesAutoresizingMaskIntoConstraints = false

        let updatesHint = PhasmThemedLabel(
            text: "Silently checks GitHub Releases on launch (at most once every 24 hours).",
            size: 11.5,
            weight: .regular,
            role: .secondary
        )

        let updatesTextStack = NSStackView(views: [checkForUpdatesCheckbox, updatesHint])
        updatesTextStack.orientation = .vertical
        updatesTextStack.alignment = .leading
        updatesTextStack.spacing = 4
        updatesTextStack.translatesAutoresizingMaskIntoConstraints = false

        let checkNowButton = PhasmPillButton(
            title: "Check Now",
            fontSize: 11.5,
            weight: .medium,
            horizontalPadding: 10,
            verticalPadding: 4
        )
        checkNowButton.target = self
        checkNowButton.action = #selector(checkNowTapped)

        let updatesSpacer = NSView()
        updatesSpacer.translatesAutoresizingMaskIntoConstraints = false
        updatesSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let updatesRow = NSStackView(views: [updatesTextStack, updatesSpacer, checkNowButton])
        updatesRow.orientation = .horizontal
        updatesRow.alignment = .centerY
        updatesRow.spacing = 12
        updatesRow.translatesAutoresizingMaskIntoConstraints = false
        updatesCard.addRow(updatesRow)

        generalStack.addArrangedSubview(updatesHeader)
        generalStack.addArrangedSubview(updatesCard)
        updatesCard.widthAnchor.constraint(equalTo: generalStack.widthAnchor).isActive = true
    }

    private func setupAgentsTab() {
        agentsStack.orientation = .vertical
        agentsStack.alignment = .leading
        agentsStack.spacing = 14
        agentsStack.translatesAutoresizingMaskIntoConstraints = false

        // Agent Control card
        let controlHeader = SettingsSectionHeader(title: "Agent Control")
        let controlCard = SettingsCardView()

        agentControlCheckbox.font = .systemFont(ofSize: 12.5, weight: .medium)
        agentControlCheckbox.target = self
        agentControlCheckbox.action = #selector(agentControlToggled)
        agentControlCheckbox.translatesAutoresizingMaskIntoConstraints = false

        let controlHint = PhasmThemedLabel(
            text: "Required for terminal hooks and subagent tracking. Programs supporting OSC 7501 report status automatically without enabling Agent Control.",
            size: 11.5,
            weight: .regular,
            role: .secondary
        )

        let controlStack = NSStackView(views: [agentControlCheckbox, controlHint])
        controlStack.orientation = .vertical
        controlStack.alignment = .leading
        controlStack.spacing = 4
        controlStack.translatesAutoresizingMaskIntoConstraints = false
        controlCard.addRow(controlStack)

        agentsStack.addArrangedSubview(controlHeader)
        agentsStack.addArrangedSubview(controlCard)
        controlCard.widthAnchor.constraint(equalTo: agentsStack.widthAnchor).isActive = true

        // Prompt Editor card
        let promptHeader = SettingsSectionHeader(title: "Prompt Editor")
        let promptCard = SettingsCardView()

        showPromptButtonCheckbox.font = .systemFont(ofSize: 12.5, weight: .medium)
        showPromptButtonCheckbox.target = self
        showPromptButtonCheckbox.action = #selector(showPromptButtonToggled)
        showPromptButtonCheckbox.translatesAutoresizingMaskIntoConstraints = false

        let promptHint = PhasmThemedLabel(
            text: "Show floating prompt editor button in agent terminals (⌘⇧E).",
            size: 11.5,
            weight: .regular,
            role: .secondary
        )

        let promptStack = NSStackView(views: [showPromptButtonCheckbox, promptHint])
        promptStack.orientation = .vertical
        promptStack.alignment = .leading
        promptStack.spacing = 4
        promptStack.translatesAutoresizingMaskIntoConstraints = false
        promptCard.addRow(promptStack)

        agentsStack.addArrangedSubview(promptHeader)
        agentsStack.addArrangedSubview(promptCard)
        promptCard.widthAnchor.constraint(equalTo: agentsStack.widthAnchor).isActive = true

        // Agent Hooks card
        let hooksHeader = SettingsSectionHeader(title: "Agent Hooks")
        let hooksCard = SettingsCardView()

        hooksListStack.orientation = .vertical
        hooksListStack.alignment = .leading
        hooksListStack.spacing = 0
        hooksListStack.translatesAutoresizingMaskIntoConstraints = false
        hooksCard.addRow(hooksListStack)
        hooksListStack.widthAnchor.constraint(equalTo: hooksCard.contentWidthAnchor).isActive = true

        agentsStack.addArrangedSubview(hooksHeader)
        agentsStack.addArrangedSubview(hooksCard)
        hooksCard.widthAnchor.constraint(equalTo: agentsStack.widthAnchor).isActive = true

        // CLI Agents card
        let cliHeaderRow = NSStackView()
        cliHeaderRow.orientation = .horizontal
        cliHeaderRow.alignment = .centerY
        cliHeaderRow.spacing = 8
        cliHeaderRow.translatesAutoresizingMaskIntoConstraints = false

        let cliTitle = SettingsSectionHeader(title: "CLI Agents")
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let resetButton = PhasmPillButton(
            title: "Reset Defaults",
            fontSize: 11.5,
            weight: .medium,
            horizontalPadding: 10,
            verticalPadding: 4
        )
        resetButton.target = self
        resetButton.action = #selector(resetAgentsTapped)

        let addButton = PhasmPillButton(
            title: "Add Agent",
            symbolName: "plus",
            lucideName: "plus",
            iconSize: 11,
            fontSize: 11.5,
            weight: .medium,
            horizontalPadding: 10,
            verticalPadding: 4
        )
        addButton.target = self
        addButton.action = #selector(addAgentTapped)

        cliHeaderRow.addArrangedSubview(cliTitle)
        cliHeaderRow.addArrangedSubview(spacer)
        cliHeaderRow.addArrangedSubview(resetButton)
        cliHeaderRow.addArrangedSubview(addButton)

        let cliCard = SettingsCardView()
        cliAgentsListStack.orientation = .vertical
        cliAgentsListStack.alignment = .leading
        cliAgentsListStack.spacing = 0
        cliAgentsListStack.translatesAutoresizingMaskIntoConstraints = false
        cliCard.addRow(cliAgentsListStack)
        cliAgentsListStack.widthAnchor.constraint(equalTo: cliCard.contentWidthAnchor).isActive = true

        agentsStack.addArrangedSubview(cliHeaderRow)
        agentsStack.addArrangedSubview(cliCard)
        cliHeaderRow.widthAnchor.constraint(equalTo: agentsStack.widthAnchor).isActive = true
        cliCard.widthAnchor.constraint(equalTo: agentsStack.widthAnchor).isActive = true
    }

    private func setupFileTypesTab() {
        fileTypesStack.orientation = .vertical
        fileTypesStack.alignment = .leading
        fileTypesStack.spacing = 14
        fileTypesStack.translatesAutoresizingMaskIntoConstraints = false

        // Header row with title, subtitle, and Set All button
        let headerRow = NSView()
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let headerTitle = SettingsSectionHeader(title: "Default File Associations")
        let headerSubtitle = PhasmThemedLabel(
            text: "Open selected code and text files in Phasm when double-clicked in Finder.",
            size: 11.5,
            weight: .regular,
            role: .secondary
        )

        let headerTextStack = NSStackView(views: [headerTitle, headerSubtitle])
        headerTextStack.orientation = .vertical
        headerTextStack.alignment = .leading
        headerTextStack.spacing = 4
        headerTextStack.translatesAutoresizingMaskIntoConstraints = false

        setAllDefaultButton.target = self
        setAllDefaultButton.action = #selector(setAllFileTypesTapped)
        setAllDefaultButton.setContentHuggingPriority(.required, for: .horizontal)
        setAllDefaultButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        headerRow.addSubview(headerTextStack)
        headerRow.addSubview(setAllDefaultButton)

        NSLayoutConstraint.activate([
            headerTextStack.topAnchor.constraint(equalTo: headerRow.topAnchor),
            headerTextStack.bottomAnchor.constraint(equalTo: headerRow.bottomAnchor),
            headerTextStack.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            headerTextStack.trailingAnchor.constraint(lessThanOrEqualTo: setAllDefaultButton.leadingAnchor, constant: -12),

            setAllDefaultButton.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            setAllDefaultButton.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
        ])

        fileTypesStack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: fileTypesStack.widthAnchor).isActive = true

        // Bundle warning banner (shown only when not running from .app bundle)
        fileTypesStack.addArrangedSubview(bundleWarningBanner)
        bundleWarningBanner.widthAnchor.constraint(equalTo: fileTypesStack.widthAnchor).isActive = true

        // Curated file type groups card
        let groupsCard = SettingsCardView()
        fileTypesListStack.orientation = .vertical
        fileTypesListStack.alignment = .leading
        fileTypesListStack.spacing = 0
        fileTypesListStack.translatesAutoresizingMaskIntoConstraints = false
        groupsCard.addRow(fileTypesListStack)
        fileTypesListStack.widthAnchor.constraint(equalTo: groupsCard.contentWidthAnchor).isActive = true

        fileTypesStack.addArrangedSubview(groupsCard)
        groupsCard.widthAnchor.constraint(equalTo: fileTypesStack.widthAnchor).isActive = true

        fileTypesFeedbackLabel.isHidden = true
        fileTypesStack.addArrangedSubview(fileTypesFeedbackLabel)
        fileTypesFeedbackLabel.widthAnchor.constraint(equalTo: fileTypesStack.widthAnchor).isActive = true

        // Custom Extension section
        let customHeader = SettingsSectionHeader(title: "Custom Extension")
        let customCard = SettingsCardView()

        customExtensionField.placeholderString = ".sql"
        customExtensionField.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        customExtensionField.target = self
        customExtensionField.action = #selector(setCustomExtensionTapped)
        customExtensionField.translatesAutoresizingMaskIntoConstraints = false

        customExtensionButton.target = self
        customExtensionButton.action = #selector(setCustomExtensionTapped)
        customExtensionButton.setContentHuggingPriority(.required, for: .horizontal)
        customExtensionButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let customRow = NSStackView(views: [customExtensionField, customExtensionButton])
        customRow.orientation = .horizontal
        customRow.alignment = .centerY
        customRow.spacing = 10
        customRow.translatesAutoresizingMaskIntoConstraints = false

        customExtensionFeedbackLabel.isHidden = true

        let customContentStack = NSStackView(views: [customRow, customExtensionFeedbackLabel])
        customContentStack.orientation = .vertical
        customContentStack.alignment = .leading
        customContentStack.spacing = 6
        customContentStack.translatesAutoresizingMaskIntoConstraints = false

        customCard.addRow(customContentStack)
        customRow.widthAnchor.constraint(equalTo: customContentStack.widthAnchor).isActive = true
        customExtensionFeedbackLabel.widthAnchor.constraint(equalTo: customContentStack.widthAnchor).isActive = true

        fileTypesStack.addArrangedSubview(customHeader)
        fileTypesStack.addArrangedSubview(customCard)
        customCard.widthAnchor.constraint(equalTo: fileTypesStack.widthAnchor).isActive = true
    }

    private func setupFooter() {
        footerView.translatesAutoresizingMaskIntoConstraints = false

        projectConfigButton.font = .systemFont(ofSize: 11.5, weight: .medium)
        projectConfigButton.normalTintColor = PhasmColors.accentBlue
        projectConfigButton.activeTintColor = PhasmColors.accentBlue
        projectConfigButton.target = self
        projectConfigButton.action = #selector(openProjectConfigTapped)

        openGlobalConfigButton.target = self
        openGlobalConfigButton.action = #selector(openGlobalConfigTapped)

        footerView.addSubview(globalConfigPathLabel)
        footerView.addSubview(projectConfigButton)
        footerView.addSubview(openGlobalConfigButton)

        NSLayoutConstraint.activate([
            globalConfigPathLabel.leadingAnchor.constraint(equalTo: footerView.leadingAnchor, constant: 22),
            globalConfigPathLabel.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
            globalConfigPathLabel.trailingAnchor.constraint(lessThanOrEqualTo: openGlobalConfigButton.leadingAnchor, constant: -12),

            projectConfigButton.leadingAnchor.constraint(equalTo: footerView.leadingAnchor, constant: 16),
            projectConfigButton.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
            projectConfigButton.heightAnchor.constraint(equalToConstant: 26),

            openGlobalConfigButton.trailingAnchor.constraint(equalTo: footerView.trailingAnchor, constant: -22),
            openGlobalConfigButton.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
        ])
    }

    // MARK: - State Application

    private func applyState() {
        isSyncingControls = true
        defer { isSyncingControls = false }

        applyVisibleTabState()

        // Footer
        let hasProjectConfig = state.activeProjectConfigURL != nil
        projectConfigButton.isHidden = !hasProjectConfig
        globalConfigPathLabel.isHidden = hasProjectConfig
    }

    private func applyVisibleTabState() {
        let settings = state.editableSettings

        switch currentTab {
        case .general:
            // Theme popup
            rebuildThemePopup(selectedTheme: settings.theme)

            // Font combo box
            var fontOptions = Self.commonMonospaceFonts
            let currentFont = settings.editorFontName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !currentFont.isEmpty && !fontOptions.contains(currentFont) {
                fontOptions.insert(currentFont, at: 0)
            }
            fontComboBox.removeAllItems()
            fontComboBox.addItems(withObjectValues: fontOptions)
            fontComboBox.stringValue = currentFont.isEmpty ? "SFMono-Regular" : currentFont

            // Font size
            let clampedSize = max(9, min(32, Int(settings.editorFontSize.rounded())))
            fontSizeField.stringValue = String(clampedSize)
            fontSizeStepper.integerValue = clampedSize

            // Tab width
            switch settings.tabWidth {
            case 2: tabWidthSegment.selectedSegment = 0
            case 8: tabWidthSegment.selectedSegment = 2
            default: tabWidthSegment.selectedSegment = 1
            }

            // Tab limit
            let clampedLimit = max(0, min(100, settings.tabLimit))
            tabLimitField.stringValue = String(clampedLimit)
            tabLimitStepper.integerValue = clampedLimit
            tabLimitUnitLabel.stringValue = clampedLimit == 0 ? "Unlimited" : (clampedLimit == 1 ? "tab" : "tabs")

            // Format on save
            formatOnSaveCheckbox.state = settings.formatOnSave ? .on : .off

            // Restore terminals
            restoreTerminalsCheckbox.state = settings.restoreTerminals ? .on : .off

            // Automatic updates
            checkForUpdatesCheckbox.state = settings.checkForUpdatesAutomatically ? .on : .off

            // Pin important notifications
            pinImportantNotificationsCheckbox.state = settings.pinImportantNotifications ? .on : .off

            // Git staging mode
            gitStagingModePopup.selectItem(at: settings.gitStagingMode == .singleFile ? 1 : 0)

            // Terminal font combo box
            var terminalFontOptions = Self.commonMonospaceFonts
            let currentTerminalFont = settings.terminalFontName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !currentTerminalFont.isEmpty && !terminalFontOptions.contains(currentTerminalFont) {
                terminalFontOptions.insert(currentTerminalFont, at: 0)
            }
            terminalFontComboBox.removeAllItems()
            terminalFontComboBox.addItems(withObjectValues: terminalFontOptions)
            terminalFontComboBox.stringValue = currentTerminalFont

            // Terminal font size
            if let terminalSize = settings.terminalFontSize, terminalSize > 0 {
                let clampedTerminalSize = max(9, min(32, Int(terminalSize.rounded())))
                terminalFontSizeField.stringValue = String(clampedTerminalSize)
                terminalFontSizeStepper.integerValue = clampedTerminalSize
            } else {
                terminalFontSizeField.stringValue = ""
                terminalFontSizeStepper.integerValue = 13
            }

        case .agentsAndHooks:
            // Agent control
            agentControlCheckbox.state = settings.enableAgentControl ? .on : .off
            showPromptButtonCheckbox.state = settings.showPromptButton ? .on : .off

            // Hooks & CLI agents
            rebuildHooksList()
            rebuildCLIAgentsList()

        case .fileTypes:
            rebuildFileTypesList()
        }
    }

    private func rebuildThemePopup(selectedTheme: PhasmTheme) {
        themePopup.removeAllItems()
        themeItems.removeAll()

        let modes: [(title: String, theme: PhasmTheme)] = [
            ("System", .system),
            ("Dark", .dark),
            ("Light", .light),
            ("Ghostty (Auto)", .ghostty),
        ]
        for mode in modes {
            themePopup.addItem(withTitle: mode.title)
            themeItems.append(mode.theme)
        }

        let palettes = state.availablePalettes.filter {
            $0.id.caseInsensitiveCompare("ghostty") != .orderedSame
        }
        if !palettes.isEmpty {
            themePopup.menu?.addItem(.separator())
            themeItems.append(.system) // placeholder matching separator index
            for palette in palettes {
                themePopup.addItem(withTitle: palette.name)
                themeItems.append(PhasmTheme(rawValue: palette.id) ?? .preset(palette.id.lowercased()))
            }
        }

        themePopup.menu?.addItem(.separator())
        themeItems.append(.system) // placeholder matching separator index
        customThemePopupIndex = themeItems.count
        themePopup.addItem(withTitle: "Custom...")
        themeItems.append(.system) // placeholder for Custom... action item

        if let index = themeItems.enumerated().first(where: { idx, theme in
            idx != customThemePopupIndex
                && !(themePopup.item(at: idx)?.isSeparatorItem ?? true)
                && theme == selectedTheme
        })?.offset {
            themePopup.selectItem(at: index)
        } else {
            themePopup.selectItem(at: 0)
        }
    }

    private func rebuildHooksList() {
        for view in hooksListStack.arrangedSubviews {
            hooksListStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let controlEnabled = state.isAgentControlEffective
        let disabledTip = "Enable Agent Control above to manage terminal hooks"

        struct BuiltInHookSpec {
            let name: String
            let path: String
            let isInstalled: Bool
            let action: () -> Void
        }

        let codexURL = CodexHooksInstaller.hooksURL()
        let openCodeURL = OpenCodeHooksInstaller.pluginURL()
        let builtIns: [BuiltInHookSpec] = [
            BuiltInHookSpec(
                name: "Claude Code",
                path: Self.abbreviateHomePath(ClaudeHooksInstaller.defaultSettingsURL.path),
                isInstalled: PhasmAppDelegate.areClaudeHooksInstalled(),
                action: { [weak self] in
                    self?.onToggleClaudeHooks?()
                    self?.rebuildHooksList()
                }
            ),
            BuiltInHookSpec(
                name: "Antigravity",
                path: Self.abbreviateHomePath(AgyHooksInstaller.defaultHooksURL.path),
                isInstalled: PhasmAppDelegate.areAntigravityHooksInstalled(),
                action: { [weak self] in
                    self?.onToggleAntigravityHooks?()
                    self?.rebuildHooksList()
                }
            ),
            BuiltInHookSpec(
                name: "Codex",
                path: Self.abbreviateHomePath(codexURL.path),
                isInstalled: PhasmAppDelegate.areCodexHooksInstalled(hooksURL: codexURL),
                action: { [weak self] in
                    self?.onToggleCodexHooks?()
                    self?.rebuildHooksList()
                }
            ),
            BuiltInHookSpec(
                name: "OpenCode",
                path: Self.abbreviateHomePath(openCodeURL.path),
                isInstalled: PhasmAppDelegate.areOpenCodeHooksInstalled(pluginURL: openCodeURL),
                action: { [weak self] in
                    self?.onToggleOpenCodeHooks?()
                    self?.rebuildHooksList()
                }
            ),
        ]

        var addedCount = 0
        for spec in builtIns {
            if addedCount > 0 {
                let divider = PhasmHairlineView()
                hooksListStack.addArrangedSubview(divider)
                divider.widthAnchor.constraint(equalTo: hooksListStack.widthAnchor).isActive = true
            }
            let row = SettingsHookRowView(
                name: spec.name,
                pathSubtitle: spec.path,
                statusText: spec.isInstalled ? "Installed" : "Not Installed",
                statusIsPositive: spec.isInstalled,
                primaryTitle: spec.isInstalled ? "Uninstall" : "Install",
                secondaryTitle: nil,
                isEnabled: controlEnabled,
                disabledToolTip: disabledTip,
                onPrimary: spec.action,
                onSecondary: nil
            )
            hooksListStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: hooksListStack.widthAnchor).isActive = true
            addedCount += 1
        }

        for agent in state.pluginHookAgents {
            if addedCount > 0 {
                let divider = PhasmHairlineView()
                hooksListStack.addArrangedSubview(divider)
                divider.widthAnchor.constraint(equalTo: hooksListStack.widthAnchor).isActive = true
            }
            let subtitle = agent.pluginDirectory.map { Self.abbreviateHomePath($0.path) } ?? "Plugin hook"
            let hasInstall = agent.installHooksCommand != nil
            let hasUninstall = agent.uninstallHooksCommand != nil
            let primaryTitle = hasInstall ? "Install" : "Uninstall"
            let secondaryTitle: String? = (hasInstall && hasUninstall) ? "Uninstall" : nil

            let row = SettingsHookRowView(
                name: agent.name,
                pathSubtitle: subtitle,
                statusText: "Plugin",
                statusIsPositive: false,
                primaryTitle: primaryTitle,
                secondaryTitle: secondaryTitle,
                isEnabled: controlEnabled,
                disabledToolTip: disabledTip,
                onPrimary: { [weak self] in
                    self?.onRunPluginAgentHooks?(agent, hasInstall)
                },
                onSecondary: secondaryTitle != nil ? { [weak self] in
                    self?.onRunPluginAgentHooks?(agent, false)
                } : nil
            )
            hooksListStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: hooksListStack.widthAnchor).isActive = true
            addedCount += 1
        }
    }

    private func rebuildCLIAgentsList() {
        for view in cliAgentsListStack.arrangedSubviews {
            cliAgentsListStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        if state.agents.isEmpty {
            let emptyLabel = PhasmThemedLabel(
                text: "No CLI agents configured. Click Add Agent or Reset Defaults.",
                size: 12,
                weight: .regular,
                role: .tertiary
            )
            let wrapper = NSView()
            wrapper.translatesAutoresizingMaskIntoConstraints = false
            wrapper.addSubview(emptyLabel)
            NSLayoutConstraint.activate([
                emptyLabel.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 6),
                emptyLabel.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -6),
                emptyLabel.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
                emptyLabel.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
            ])
            cliAgentsListStack.addArrangedSubview(wrapper)
            wrapper.widthAnchor.constraint(equalTo: cliAgentsListStack.widthAnchor).isActive = true
            return
        }

        for (index, agent) in state.agents.enumerated() {
            if index > 0 {
                let divider = PhasmHairlineView()
                cliAgentsListStack.addArrangedSubview(divider)
                divider.widthAnchor.constraint(equalTo: cliAgentsListStack.widthAnchor).isActive = true
            }
            let row = SettingsAgentRowView(
                agent: agent,
                isFavorite: state.favoriteAgentID == agent.id,
                onToggleFavorite: { [weak self] in
                    self?.toggleFavoriteAgent(id: agent.id)
                },
                onEdit: { [weak self] in
                    self?.presentAgentEditor(editingIndex: index)
                },
                onDelete: { [weak self] in
                    self?.deleteAgent(at: index)
                }
            )
            cliAgentsListStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: cliAgentsListStack.widthAnchor).isActive = true
        }
    }

    private func rebuildFileTypesList() {
        for view in fileTypesListStack.arrangedSubviews {
            fileTypesListStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let isBundleAvailable = FileAssociationService.isPhasmAppBundle()
        bundleWarningBanner.isHidden = isBundleAvailable
        let disabledTip = "File associations require running the bundled Phasm.app"

        let statuses = FileAssociationService.groupStatuses(for: FileAssociationService.groups)
        var allGroupsDefault = true

        for (index, group) in FileAssociationService.groups.enumerated() {
            if index > 0 {
                let divider = PhasmHairlineView()
                fileTypesListStack.addArrangedSubview(divider)
                divider.widthAnchor.constraint(equalTo: fileTypesListStack.widthAnchor).isActive = true
            }

            let status = statuses[group.id] ?? FileTypeGroupStatus(
                matched: 0,
                total: group.extensions.count,
                otherAppName: nil
            )
            let isAllDefault = status.total > 0 && status.matched == status.total
            if !isAllDefault {
                allGroupsDefault = false
            }

            let pillText: String
            let pillStyle: SettingsStatusPillView.Style
            if isAllDefault {
                pillText = "Default"
                pillStyle = .positive
            } else if status.matched > 0 {
                pillText = "Partial (\(status.matched)/\(status.total))"
                pillStyle = .warning
            } else {
                pillText = status.otherAppName ?? "Other"
                pillStyle = .neutral
            }

            let extensionsText = group.extensions.map { ".\($0)" }.joined(separator: ", ")
            let row = SettingsFileTypeRowView(
                title: group.title,
                extensionsSubtitle: extensionsText,
                statusText: pillText,
                statusStyle: pillStyle,
                buttonTitle: isAllDefault ? "Default" : "Set Default",
                isButtonEnabled: isBundleAvailable && !isAllDefault && !isUpdatingFileTypes,
                disabledToolTip: isBundleAvailable ? nil : disabledTip,
                onSetDefault: { [weak self] in
                    self?.associateExtensions(group.extensions)
                }
            )
            fileTypesListStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: fileTypesListStack.widthAnchor).isActive = true
        }

        setAllDefaultButton.isEnabled = isBundleAvailable && !allGroupsDefault && !isUpdatingFileTypes
        setAllDefaultButton.toolTip = isBundleAvailable ? nil : disabledTip
        customExtensionButton.isEnabled = isBundleAvailable && !isUpdatingFileTypes
        customExtensionButton.toolTip = isBundleAvailable ? nil : disabledTip
        customExtensionField.isEnabled = isBundleAvailable && !isUpdatingFileTypes
    }

    private func updateVisibleTab(refreshContent: Bool = true) {
        generalStack.isHidden = currentTab != .general
        agentsStack.isHidden = currentTab != .agentsAndHooks
        fileTypesStack.isHidden = currentTab != .fileTypes
        if refreshContent {
            isSyncingControls = true
            defer { isSyncingControls = false }
            applyVisibleTabState()
        }
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    // MARK: - Actions

    @objc private func tabChanged() {
        currentTab = Tab(rawValue: tabSegment.selectedSegment) ?? .general
        updateVisibleTab(refreshContent: true)
    }

    @objc private func themeChanged() {
        guard !isSyncingControls else { return }
        let idx = themePopup.indexOfSelectedItem
        if idx == customThemePopupIndex {
            isSyncingControls = true
            rebuildThemePopup(selectedTheme: state.editableSettings.theme)
            isSyncingControls = false
            onRequestCustomizeTheme?()
            return
        }
        guard themeItems.indices.contains(idx), !(themePopup.item(at: idx)?.isSeparatorItem ?? true) else { return }
        let selectedTheme = themeItems[idx]
        guard state.editableSettings.theme != selectedTheme else { return }
        state.editableSettings.theme = selectedTheme
        emitSettingsUpdate()
    }

    @objc private func fontComboBoxSubmitted() {
        guard !isSyncingControls else { return }
        commitFontNameChange()
    }

    private func commitFontNameChange() {
        let trimmed = fontComboBox.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            fontComboBox.stringValue = state.editableSettings.editorFontName
            return
        }
        guard state.editableSettings.editorFontName != trimmed else { return }
        state.editableSettings.editorFontName = trimmed
        emitSettingsUpdate()
    }

    @objc private func fontSizeStepperChanged() {
        guard !isSyncingControls else { return }
        let value = max(9, min(32, fontSizeStepper.integerValue))
        fontSizeField.stringValue = String(value)
        if state.editableSettings.editorFontSize != Double(value) {
            state.editableSettings.editorFontSize = Double(value)
            emitSettingsUpdate()
        }
    }

    @objc private func fontSizeFieldSubmitted() {
        guard !isSyncingControls else { return }
        commitFontSizeText()
    }

    private func commitFontSizeText() {
        let parsed = Int(fontSizeField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
            ?? Int(state.editableSettings.editorFontSize.rounded())
        let clamped = max(9, min(32, parsed))
        fontSizeField.stringValue = String(clamped)
        fontSizeStepper.integerValue = clamped
        if state.editableSettings.editorFontSize != Double(clamped) {
            state.editableSettings.editorFontSize = Double(clamped)
            emitSettingsUpdate()
        }
    }

    @objc private func tabWidthChanged() {
        guard !isSyncingControls else { return }
        let widths = [2, 4, 8]
        let idx = tabWidthSegment.selectedSegment
        guard widths.indices.contains(idx) else { return }
        let width = widths[idx]
        guard state.editableSettings.tabWidth != width else { return }
        state.editableSettings.tabWidth = width
        emitSettingsUpdate()
    }

    @objc private func tabLimitStepperChanged() {
        guard !isSyncingControls else { return }
        let value = max(0, min(100, tabLimitStepper.integerValue))
        tabLimitField.stringValue = String(value)
        tabLimitUnitLabel.stringValue = value == 0 ? "Unlimited" : (value == 1 ? "tab" : "tabs")
        if state.editableSettings.tabLimit != value {
            state.editableSettings.tabLimit = value
            emitSettingsUpdate()
        }
    }

    @objc private func tabLimitFieldSubmitted() {
        guard !isSyncingControls else { return }
        commitTabLimitText()
    }

    private func commitTabLimitText() {
        let parsed = Int(tabLimitField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
            ?? state.editableSettings.tabLimit
        let clamped = max(0, min(100, parsed))
        tabLimitField.stringValue = String(clamped)
        tabLimitStepper.integerValue = clamped
        tabLimitUnitLabel.stringValue = clamped == 0 ? "Unlimited" : (clamped == 1 ? "tab" : "tabs")
        if state.editableSettings.tabLimit != clamped {
            state.editableSettings.tabLimit = clamped
            emitSettingsUpdate()
        }
    }

    @objc private func formatOnSaveToggled() {
        guard !isSyncingControls else { return }
        state.editableSettings.formatOnSave = (formatOnSaveCheckbox.state == .on)
        emitSettingsUpdate()
    }

    @objc private func restoreTerminalsToggled() {
        guard !isSyncingControls else { return }
        state.editableSettings.restoreTerminals = (restoreTerminalsCheckbox.state == .on)
        emitSettingsUpdate()
    }

    @objc private func checkForUpdatesAutomaticallyToggled() {
        guard !isSyncingControls else { return }
        state.editableSettings.checkForUpdatesAutomatically = (checkForUpdatesCheckbox.state == .on)
        emitSettingsUpdate()
    }

    @objc private func pinImportantNotificationsToggled() {
        guard !isSyncingControls else { return }
        state.editableSettings.pinImportantNotifications = (pinImportantNotificationsCheckbox.state == .on)
        emitSettingsUpdate()
    }

    @objc private func gitStagingModeChanged() {
        guard !isSyncingControls else { return }
        let selected: GitStagingMode = gitStagingModePopup.indexOfSelectedItem == 1 ? .singleFile : .multiFile
        guard state.editableSettings.gitStagingMode != selected else { return }
        state.editableSettings.gitStagingMode = selected
        emitSettingsUpdate()
    }

    @objc private func checkNowTapped() {
        onCheckForUpdates?()
    }

    @objc private func terminalFontComboBoxSubmitted() {
        guard !isSyncingControls else { return }
        commitTerminalFontNameChange()
    }

    private func commitTerminalFontNameChange() {
        let trimmed = terminalFontComboBox.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextValue: String? = trimmed.isEmpty ? nil : trimmed
        terminalFontComboBox.stringValue = nextValue ?? ""
        guard state.editableSettings.terminalFontName != nextValue else { return }
        state.editableSettings.terminalFontName = nextValue
        emitSettingsUpdate()
    }

    @objc private func terminalFontSizeStepperChanged() {
        guard !isSyncingControls else { return }
        let value = max(9, min(32, terminalFontSizeStepper.integerValue))
        terminalFontSizeField.stringValue = String(value)
        if state.editableSettings.terminalFontSize != Double(value) {
            state.editableSettings.terminalFontSize = Double(value)
            emitSettingsUpdate()
        }
    }

    @objc private func terminalFontSizeFieldSubmitted() {
        guard !isSyncingControls else { return }
        commitTerminalFontSizeText()
    }

    private func commitTerminalFontSizeText() {
        let trimmed = terminalFontSizeField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            terminalFontSizeField.stringValue = ""
            terminalFontSizeStepper.integerValue = 13
            if state.editableSettings.terminalFontSize != nil {
                state.editableSettings.terminalFontSize = nil
                emitSettingsUpdate()
            }
            return
        }
        guard let parsed = Double(trimmed), parsed.isFinite else {
            if let current = state.editableSettings.terminalFontSize, current > 0 {
                let clamped = max(9, min(32, Int(current.rounded())))
                terminalFontSizeField.stringValue = String(clamped)
                terminalFontSizeStepper.integerValue = clamped
            } else {
                terminalFontSizeField.stringValue = ""
                terminalFontSizeStepper.integerValue = 13
            }
            return
        }
        if parsed <= 0 {
            terminalFontSizeField.stringValue = ""
            terminalFontSizeStepper.integerValue = 13
            if state.editableSettings.terminalFontSize != nil {
                state.editableSettings.terminalFontSize = nil
                emitSettingsUpdate()
            }
            return
        }
        let clamped = max(9, min(32, Int(parsed.rounded())))
        terminalFontSizeField.stringValue = String(clamped)
        terminalFontSizeStepper.integerValue = clamped
        if state.editableSettings.terminalFontSize != Double(clamped) {
            state.editableSettings.terminalFontSize = Double(clamped)
            emitSettingsUpdate()
        }
    }

    @objc private func agentControlToggled() {
        guard !isSyncingControls else { return }
        let enabled = (agentControlCheckbox.state == .on)
        state.editableSettings.enableAgentControl = enabled
        state.isAgentControlEffective = enabled
        emitSettingsUpdate()
        rebuildHooksList()
    }

    @objc private func showPromptButtonToggled() {
        guard !isSyncingControls else { return }
        state.editableSettings.showPromptButton = (showPromptButtonCheckbox.state == .on)
        emitSettingsUpdate()
    }

    @objc private func addAgentTapped() {
        presentAgentEditor(editingIndex: nil)
    }

    @objc private func resetAgentsTapped() {
        state.agents = PhasmConfig.defaultAgents
        let clearedFavorite = state.favoriteAgentID.map { id in
            !state.agents.contains(where: { $0.id == id })
        } ?? false
        if clearedFavorite {
            state.favoriteAgentID = nil
            state.editableSettings.favoriteAgent = nil
        }
        rebuildCLIAgentsList()
        onUpdateAgents?(state.agents)
        if clearedFavorite {
            onUpdateFavoriteAgent?(nil)
        }
    }

    @objc private func openGlobalConfigTapped() {
        onOpenGlobalConfig?()
    }

    @objc private func openProjectConfigTapped() {
        onOpenProjectConfig?()
    }

    @objc private func setAllFileTypesTapped() {
        let allExtensions = FileAssociationService.groups.flatMap(\.extensions)
        associateExtensions(allExtensions)
    }

    @objc private func setCustomExtensionTapped() {
        guard !isUpdatingFileTypes else { return }
        let normalized = FileAssociationService.normalizeExtension(customExtensionField.stringValue)
        guard !normalized.isEmpty else {
            customExtensionFeedbackLabel.set(text: "Enter a file extension, e.g. .sql", style: .error)
            customExtensionFeedbackLabel.isHidden = false
            return
        }

        isUpdatingFileTypes = true
        customExtensionFeedbackLabel.isHidden = true
        rebuildFileTypesList()

        Task { @MainActor [weak self] in
            let result = await FileAssociationService.setPhasmAsDefault(for: [normalized])
            guard let self else { return }
            self.isUpdatingFileTypes = false
            self.rebuildFileTypesList()

            if let firstFailure = result.failed.first {
                self.customExtensionFeedbackLabel.set(
                    text: "Failed to associate .\(firstFailure.0): \(firstFailure.1.localizedDescription)",
                    style: .error
                )
                self.customExtensionFeedbackLabel.isHidden = false
            } else {
                self.customExtensionField.stringValue = ""
                self.customExtensionFeedbackLabel.set(
                    text: "Associated .\(normalized) with Phasm",
                    style: .positive
                )
                self.customExtensionFeedbackLabel.isHidden = false
            }
        }
    }

    private func associateExtensions(_ extensions: [String]) {
        guard !isUpdatingFileTypes else { return }
        isUpdatingFileTypes = true
        fileTypesFeedbackLabel.isHidden = true
        rebuildFileTypesList()

        Task { @MainActor [weak self] in
            let result = await FileAssociationService.setPhasmAsDefault(for: extensions)
            guard let self else { return }
            self.isUpdatingFileTypes = false
            self.rebuildFileTypesList()

            if !result.failed.isEmpty {
                let failedList = result.failed.map { ".\($0.0)" }.joined(separator: ", ")
                let detail = result.failed.first?.1.localizedDescription ?? "Unknown error"
                self.fileTypesFeedbackLabel.set(
                    text: "Failed for \(failedList): \(detail)",
                    style: .error
                )
                self.fileTypesFeedbackLabel.isHidden = false
            } else {
                self.fileTypesFeedbackLabel.isHidden = true
            }
        }
    }

    private func emitSettingsUpdate() {
        onUpdateSettings?(state.editableSettings)
    }

    private func toggleFavoriteAgent(id: String) {
        let next: String? = (state.favoriteAgentID == id) ? nil : id
        state.favoriteAgentID = next
        state.editableSettings.favoriteAgent = next
        rebuildCLIAgentsList()
        onUpdateFavoriteAgent?(next)
    }

    private func deleteAgent(at index: Int) {
        guard state.agents.indices.contains(index) else { return }
        let removed = state.agents.remove(at: index)
        let clearedFavorite = (state.favoriteAgentID == removed.id)
        if clearedFavorite {
            state.favoriteAgentID = nil
            state.editableSettings.favoriteAgent = nil
        }
        rebuildCLIAgentsList()
        onUpdateAgents?(state.agents)
        if clearedFavorite {
            onUpdateFavoriteAgent?(nil)
        }
    }

    private func presentAgentEditor(editingIndex: Int?) {
        let existing = editingIndex.flatMap { state.agents.indices.contains($0) ? state.agents[$0] : nil }
        guard let result = SettingsAgentPrompt.run(
            title: existing == nil ? "Add CLI Agent" : "Edit CLI Agent",
            confirmTitle: existing == nil ? "Add" : "Save",
            initialName: existing?.name ?? "",
            initialCommand: existing?.command ?? "",
            initialConfigPath: existing?.configPath ?? "",
            initialSessionsPath: existing?.sessionsPath ?? "",
            relativeTo: settingsWindow
        ) else {
            return
        }

        if let editingIndex, state.agents.indices.contains(editingIndex) {
            var updated = state.agents[editingIndex]
            updated.name = result.name
            updated.command = result.command
            updated.configPath = result.configPath
            updated.sessionsPath = result.sessionsPath
            state.agents[editingIndex] = updated
        } else {
            state.agents.append(AgentPreset(
                name: result.name,
                command: result.command,
                configPath: result.configPath,
                sessionsPath: result.sessionsPath
            ))
        }

        rebuildCLIAgentsList()
        onUpdateAgents?(state.agents)
    }

    // MARK: - Helpers

    private func makeSettingRow(title: String, subtitle: String?, control: NSView) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = PhasmThemedLabel(text: title, size: 12.5, weight: .medium, role: .primary, wraps: false)
        let labelStack = NSStackView(views: [titleLabel])
        labelStack.orientation = .vertical
        labelStack.alignment = .leading
        labelStack.spacing = 2
        labelStack.translatesAutoresizingMaskIntoConstraints = false

        if let subtitle, !subtitle.isEmpty {
            let subLabel = PhasmThemedLabel(text: subtitle, size: 11, weight: .regular, role: .secondary)
            labelStack.addArrangedSubview(subLabel)
        }

        control.translatesAutoresizingMaskIntoConstraints = false
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)

        container.addSubview(labelStack)
        container.addSubview(control)

        NSLayoutConstraint.activate([
            labelStack.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: 2),
            labelStack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -2),
            labelStack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            labelStack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            labelStack.trailingAnchor.constraint(lessThanOrEqualTo: control.leadingAnchor, constant: -14),

            control.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: 2),
            control.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -2),
            control.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            control.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
        ])

        return container
    }

    private static func abbreviateHomePath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}

// MARK: - Supporting Views

@MainActor
private final class SettingsWindow: NSWindow {
    var onEscape: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

@MainActor
private final class SettingsSectionHeader: NSView {
    init(title: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let label = PhasmThemedLabel(
            text: title.uppercased(),
            size: 10.5,
            weight: .semibold,
            role: .secondary,
            wraps: false
        )
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
private final class SettingsCardView: NSView, PhasmThemeRefreshable {
    private let stack = NSStackView()

    var contentWidthAnchor: NSLayoutDimension {
        stack.widthAnchor
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func addRow(_ view: NSView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    func addDivider() {
        let divider = PhasmHairlineView()
        stack.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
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
private final class SettingsStatusPillView: NSView, PhasmThemeRefreshable {
    enum Style {
        case positive
        case warning
        case neutral
    }

    private let label = NSTextField(labelWithString: "")
    private let style: Style

    convenience init(text: String, isPositive: Bool) {
        self.init(text: text, style: isPositive ? .positive : .neutral)
    }

    init(text: String, style: Style) {
        self.style = style
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.borderWidth = 1

        label.stringValue = text
        label.font = .systemFont(ofSize: 10.5, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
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
        switch style {
        case .positive:
            let green = PhasmColors.runningGreen
            label.textColor = green
            layer?.backgroundColor = green.withAlphaComponent(0.14).resolvedCGColor(in: self)
            layer?.borderColor = green.withAlphaComponent(0.35).resolvedCGColor(in: self)
        case .warning:
            let amber = PhasmColors.bellAmber
            label.textColor = amber
            layer?.backgroundColor = amber.withAlphaComponent(0.14).resolvedCGColor(in: self)
            layer?.borderColor = amber.withAlphaComponent(0.35).resolvedCGColor(in: self)
        case .neutral:
            label.textColor = PhasmColors.textSecondary
            layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: self)
            layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
        }
    }
}

@MainActor
private final class SettingsWarningBannerView: NSView, PhasmThemeRefreshable {
    private let label = NSTextField(wrappingLabelWithString: "")

    init(text: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1

        label.stringValue = text
        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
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
        let amber = PhasmColors.bellAmber
        label.textColor = amber
        layer?.backgroundColor = amber.withAlphaComponent(0.10).resolvedCGColor(in: self)
        layer?.borderColor = amber.withAlphaComponent(0.30).resolvedCGColor(in: self)
    }
}

@MainActor
private final class SettingsFeedbackLabel: NSTextField, PhasmThemeRefreshable {
    enum Style {
        case positive
        case error
        case neutral
    }

    private var style: Style = .neutral

    init() {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBezeled = false
        drawsBackground = false
        font = .systemFont(ofSize: 11.5, weight: .regular)
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = 0
        translatesAutoresizingMaskIntoConstraints = false
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func set(text: String, style: Style) {
        stringValue = text
        self.style = style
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
        switch style {
        case .positive:
            textColor = PhasmColors.runningGreen
        case .error:
            textColor = PhasmColors.gitDeleted
        case .neutral:
            textColor = PhasmColors.textSecondary
        }
    }
}

@MainActor
private final class SettingsFileTypeRowView: NSView {
    private let onSetDefault: () -> Void

    init(
        title: String,
        extensionsSubtitle: String,
        statusText: String,
        statusStyle: SettingsStatusPillView.Style,
        buttonTitle: String,
        isButtonEnabled: Bool,
        disabledToolTip: String?,
        onSetDefault: @escaping () -> Void
    ) {
        self.onSetDefault = onSetDefault
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = PhasmThemedLabel(text: title, size: 12.5, weight: .medium, role: .primary, wraps: false)
        let extLabel = PhasmThemedLabel(
            text: extensionsSubtitle,
            size: 11,
            weight: .regular,
            role: .tertiary,
            wraps: false,
            monospace: true
        )

        let textStack = NSStackView(views: [titleLabel, extLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        let statusPill = SettingsStatusPillView(text: statusText, style: statusStyle)
        statusPill.setContentHuggingPriority(.required, for: .horizontal)
        statusPill.setContentCompressionResistancePriority(.required, for: .horizontal)

        let actionButton = PhasmPillButton(
            title: buttonTitle,
            fontSize: 11.5,
            weight: .medium,
            horizontalPadding: 10,
            verticalPadding: 4,
            toolTip: isButtonEnabled ? nil : disabledToolTip
        )
        actionButton.isEnabled = isButtonEnabled
        actionButton.target = self
        actionButton.action = #selector(actionTapped)
        actionButton.setContentHuggingPriority(.required, for: .horizontal)
        actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let trailingStack = NSStackView(views: [statusPill, actionButton])
        trailingStack.orientation = .horizontal
        trailingStack.alignment = .centerY
        trailingStack.spacing = 8
        trailingStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(textStack)
        addSubview(trailingStack)

        NSLayoutConstraint.activate([
            textStack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            textStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingStack.leadingAnchor, constant: -12),

            trailingStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailingStack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func actionTapped() {
        onSetDefault()
    }
}

@MainActor
private final class SettingsHookRowView: NSView {
    private let onPrimary: () -> Void
    private let onSecondary: (() -> Void)?

    init(
        name: String,
        pathSubtitle: String,
        statusText: String,
        statusIsPositive: Bool,
        primaryTitle: String,
        secondaryTitle: String?,
        isEnabled: Bool,
        disabledToolTip: String,
        onPrimary: @escaping () -> Void,
        onSecondary: (() -> Void)?
    ) {
        self.onPrimary = onPrimary
        self.onSecondary = onSecondary
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = PhasmThemedLabel(text: name, size: 12.5, weight: .medium, role: .primary, wraps: false)
        let pathLabel = PhasmThemedLabel(
            text: pathSubtitle,
            size: 11,
            weight: .regular,
            role: .tertiary,
            wraps: false,
            monospace: true
        )

        let textStack = NSStackView(views: [nameLabel, pathLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        let statusPill = SettingsStatusPillView(text: statusText, isPositive: statusIsPositive)
        statusPill.setContentHuggingPriority(.required, for: .horizontal)
        statusPill.setContentCompressionResistancePriority(.required, for: .horizontal)

        let primaryButton = PhasmPillButton(
            title: primaryTitle,
            fontSize: 11.5,
            weight: .medium,
            horizontalPadding: 10,
            verticalPadding: 4,
            toolTip: isEnabled ? nil : disabledToolTip
        )
        primaryButton.isEnabled = isEnabled
        primaryButton.target = self
        primaryButton.action = #selector(primaryTapped)
        primaryButton.setContentHuggingPriority(.required, for: .horizontal)
        primaryButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        var trailingViews: [NSView] = [statusPill, primaryButton]
        if let secondaryTitle {
            let secondaryButton = PhasmPillButton(
                title: secondaryTitle,
                fontSize: 11.5,
                weight: .medium,
                horizontalPadding: 10,
                verticalPadding: 4,
                toolTip: isEnabled ? nil : disabledToolTip
            )
            secondaryButton.isEnabled = isEnabled
            secondaryButton.target = self
            secondaryButton.action = #selector(secondaryTapped)
            secondaryButton.setContentHuggingPriority(.required, for: .horizontal)
            secondaryButton.setContentCompressionResistancePriority(.required, for: .horizontal)
            trailingViews.append(secondaryButton)
        }

        let trailingStack = NSStackView(views: trailingViews)
        trailingStack.orientation = .horizontal
        trailingStack.alignment = .centerY
        trailingStack.spacing = 8
        trailingStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(textStack)
        addSubview(trailingStack)

        NSLayoutConstraint.activate([
            textStack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            textStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingStack.leadingAnchor, constant: -12),

            trailingStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailingStack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func primaryTapped() {
        onPrimary()
    }

    @objc private func secondaryTapped() {
        onSecondary?()
    }
}

@MainActor
private final class SettingsAgentRowView: NSView {
    private let onToggleFavorite: () -> Void
    private let onEdit: () -> Void
    private let onDelete: () -> Void

    init(
        agent: AgentPreset,
        isFavorite: Bool,
        onToggleFavorite: @escaping () -> Void,
        onEdit: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.onToggleFavorite = onToggleFavorite
        self.onEdit = onEdit
        self.onDelete = onDelete
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = PhasmThemedLabel(text: agent.name, size: 12.5, weight: .medium, role: .primary, wraps: false)
        let cmdLabel = PhasmThemedLabel(
            text: agent.command,
            size: 11.5,
            weight: .regular,
            role: .secondary,
            wraps: false,
            monospace: true
        )

        let infoStack = NSStackView(views: [nameLabel, cmdLabel])
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 2
        infoStack.translatesAutoresizingMaskIntoConstraints = false

        let favoriteButton = PhasmHoverButton(
            symbolName: isFavorite ? "star.fill" : "star",
            pointSize: 12.5,
            weight: .regular,
            cornerRadius: PhasmRadius.s,
            toolTip: isFavorite ? "Unset Favorite Agent" : "Set as Favorite Agent"
        )
        if isFavorite {
            favoriteButton.normalTintColor = .systemYellow
            favoriteButton.activeTintColor = .systemYellow
        }
        favoriteButton.target = self
        favoriteButton.action = #selector(favoriteTapped)

        let editButton = PhasmHoverButton(
            symbolName: "pencil",
            lucideName: "pencil",
            iconSize: 13,
            cornerRadius: PhasmRadius.s,
            toolTip: "Edit Agent"
        )
        editButton.target = self
        editButton.action = #selector(editTapped)

        let deleteButton = PhasmHoverButton(
            symbolName: "trash",
            lucideName: "trash-2",
            iconSize: 13,
            cornerRadius: PhasmRadius.s,
            toolTip: "Delete Agent"
        )
        deleteButton.target = self
        deleteButton.action = #selector(deleteTapped)

        let actionsStack = NSStackView(views: [favoriteButton, editButton, deleteButton])
        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 4
        actionsStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(infoStack)
        addSubview(actionsStack)

        NSLayoutConstraint.activate([
            infoStack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            infoStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            infoStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            infoStack.trailingAnchor.constraint(lessThanOrEqualTo: actionsStack.leadingAnchor, constant: -12),

            favoriteButton.widthAnchor.constraint(equalToConstant: 26),
            favoriteButton.heightAnchor.constraint(equalToConstant: 26),
            editButton.widthAnchor.constraint(equalToConstant: 26),
            editButton.heightAnchor.constraint(equalToConstant: 26),
            deleteButton.widthAnchor.constraint(equalToConstant: 26),
            deleteButton.heightAnchor.constraint(equalToConstant: 26),

            actionsStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            actionsStack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func favoriteTapped() {
        onToggleFavorite()
    }

    @objc private func editTapped() {
        onEdit()
    }

    @objc private func deleteTapped() {
        onDelete()
    }
}

// MARK: - Add / Edit Agent Prompt

@MainActor
private enum SettingsAgentPrompt {
    struct Result {
        let name: String
        let command: String
        let configPath: String?
        let sessionsPath: String?
    }

    static func run(
        title: String,
        confirmTitle: String,
        initialName: String,
        initialCommand: String,
        initialConfigPath: String,
        initialSessionsPath: String,
        relativeTo parentWindow: NSWindow?
    ) -> Result? {
        let controller = AgentPromptController(
            title: title,
            confirmTitle: confirmTitle,
            initialName: initialName,
            initialCommand: initialCommand,
            initialConfigPath: initialConfigPath,
            initialSessionsPath: initialSessionsPath
        )
        return controller.runModal(relativeTo: parentWindow)
    }
}

@MainActor
private final class AgentPromptController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let panel: PhasmCancelablePanel
    private let nameField = NSTextField()
    private let commandField = NSTextField()
    private let configPathField = NSTextField()
    private let sessionsPathField = NSTextField()
    private let confirmButton: PhasmPillButton
    private let cancelButton: PhasmPillButton

    init(
        title: String,
        confirmTitle: String,
        initialName: String,
        initialCommand: String,
        initialConfigPath: String,
        initialSessionsPath: String
    ) {
        self.panel = PhasmCancelablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 300),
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
        panel.appearance = NSApp.appearance
        panel.delegate = self
        panel.onCancel = { [weak self] in
            self?.cancelTapped()
        }

        let container = PhasmHudPanelContainerView()
        panel.contentView = container

        let titleLabel = PhasmThemedLabel(text: title, size: 13.5, weight: .semibold, role: .primary, wraps: false)
        let nameLabel = PhasmThemedLabel(text: "Name", size: 11.5, weight: .medium, role: .secondary, wraps: false)
        let cmdLabel = PhasmThemedLabel(text: "Command", size: 11.5, weight: .medium, role: .secondary, wraps: false)
        let configPathLabel = PhasmThemedLabel(text: "Config path (optional)", size: 11.5, weight: .medium, role: .secondary, wraps: false)
        let sessionsPathLabel = PhasmThemedLabel(text: "Sessions path (optional)", size: 11.5, weight: .medium, role: .secondary, wraps: false)

        nameField.placeholderString = "e.g. Claude Code"
        nameField.stringValue = initialName
        nameField.font = .systemFont(ofSize: 12.5)
        nameField.delegate = self
        nameField.translatesAutoresizingMaskIntoConstraints = false

        commandField.placeholderString = "e.g. claude"
        commandField.stringValue = initialCommand
        commandField.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        commandField.delegate = self
        commandField.translatesAutoresizingMaskIntoConstraints = false

        configPathField.stringValue = initialConfigPath
        configPathField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        configPathField.delegate = self
        configPathField.translatesAutoresizingMaskIntoConstraints = false

        sessionsPathField.stringValue = initialSessionsPath
        sessionsPathField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        sessionsPathField.delegate = self
        sessionsPathField.translatesAutoresizingMaskIntoConstraints = false

        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)
        confirmButton.target = self
        confirmButton.action = #selector(confirmTapped)

        container.addSubview(titleLabel)
        container.addSubview(nameLabel)
        container.addSubview(nameField)
        container.addSubview(cmdLabel)
        container.addSubview(commandField)
        container.addSubview(configPathLabel)
        container.addSubview(configPathField)
        container.addSubview(sessionsPathLabel)
        container.addSubview(sessionsPathField)
        container.addSubview(cancelButton)
        container.addSubview(confirmButton)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            nameLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            nameLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),

            nameField.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 4),
            nameField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            nameField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            cmdLabel.topAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 10),
            cmdLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),

            commandField.topAnchor.constraint(equalTo: cmdLabel.bottomAnchor, constant: 4),
            commandField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            commandField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            configPathLabel.topAnchor.constraint(equalTo: commandField.bottomAnchor, constant: 10),
            configPathLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),

            configPathField.topAnchor.constraint(equalTo: configPathLabel.bottomAnchor, constant: 4),
            configPathField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            configPathField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            sessionsPathLabel.topAnchor.constraint(equalTo: configPathField.bottomAnchor, constant: 10),
            sessionsPathLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),

            sessionsPathField.topAnchor.constraint(equalTo: sessionsPathLabel.bottomAnchor, constant: 4),
            sessionsPathField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            sessionsPathField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            confirmButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            confirmButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),

            cancelButton.trailingAnchor.constraint(equalTo: confirmButton.leadingAnchor, constant: -8),
            cancelButton.centerYAnchor.constraint(equalTo: confirmButton.centerYAnchor),
        ])

        updatePathPlaceholders()
        updateConfirmEnabled()
    }

    func runModal(relativeTo parentWindow: NSWindow?) -> SettingsAgentPrompt.Result? {
        PhasmFloatingPanelPositioner.position(panel, relativeTo: parentWindow)

        panel.initialFirstResponder = nameField
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nameField)

        let response = NSApp.runModal(for: panel)
        panel.onCancel = nil
        panel.delegate = nil
        panel.orderOut(nil)

        guard response == .OK else { return nil }
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let command = commandField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !command.isEmpty else { return nil }
        let rawConfigPath = configPathField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawSessionsPath = sessionsPathField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return SettingsAgentPrompt.Result(
            name: name,
            command: command,
            configPath: rawConfigPath.isEmpty ? nil : rawConfigPath,
            sessionsPath: rawSessionsPath.isEmpty ? nil : rawSessionsPath
        )
    }

    func windowWillClose(_ notification: Notification) {
        if NSApp.modalWindow === panel {
            NSApp.stopModal(withCode: .cancel)
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        updatePathPlaceholders()
        updateConfirmEnabled()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelTapped()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if confirmButton.isEnabled {
                confirmTapped()
            } else if control === nameField {
                panel.makeFirstResponder(commandField)
            }
            return true
        }
        return false
    }

    private func updatePathPlaceholders() {
        let kind = AgentSessionResume.detectKind(inCommand: commandField.stringValue)
            ?? AgentSessionResume.detectKind(fromName: nameField.stringValue, allowAliases: true)
        if let kind {
            configPathField.placeholderString = AgentSessionDiscovery.defaultConfigPath(for: kind)
            sessionsPathField.placeholderString = AgentSessionDiscovery.defaultSessionsPath(for: kind)
        } else {
            configPathField.placeholderString = "Default agent config directory"
            sessionsPathField.placeholderString = "Default agent sessions directory"
        }
    }

    private func updateConfirmEnabled() {
        let nameOK = !nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let cmdOK = !commandField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        confirmButton.isEnabled = nameOK && cmdOK
    }

    @objc private func cancelTapped() {
        NSApp.stopModal(withCode: .cancel)
    }

    @objc private func confirmTapped() {
        guard confirmButton.isEnabled else { return }
        NSApp.stopModal(withCode: .OK)
    }
}

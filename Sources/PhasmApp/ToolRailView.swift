import AppKit
import PhasmCore

@MainActor
final class ToolRailView: NSView {
    var onToggleSidebar: (() -> Void)?
    var onProject: (() -> Void)?
    var onWorkspaces: (() -> Void)?
    var onTerminals: (() -> Void)?
    var onSelectGitTab: ((GitPanelTab) -> Void)?
    var onSearch: (() -> Void)?

    var onNewTerminal: (() -> Void)?
    var onLaunchAgent: ((AgentPreset) -> Void)?
    var onNewFile: (() -> Void)?
    var onNewScratchFile: (() -> Void)?
    var onOpenWorkspaceFolder: (() -> Void)?

    private var agents: [AgentPreset] = PhasmConfig.defaultAgents
    private var isSidebarVisible = false

    private let frostedBackground = PhasmFrostedView(frame: .zero)
    private let topDragView = PhasmTitlebarDragView()
    private let topDivider = PhasmHairlineView(orientation: .horizontal)
    private var frostedTopFullConstraint: NSLayoutConstraint?
    private var frostedTopBelowHeaderConstraint: NSLayoutConstraint?
    private let stack = NSStackView()
    private let sidebarToggleButton = PhasmHoverButton(
        symbolName: "sidebar.left",
        lucideName: "panel-left",
        iconSize: 15,
        pointSize: 13.5,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Toggle Sidebar (Cmd+Shift+F12)"
    )
    private let workspacesButton = PhasmHoverButton(
        symbolName: "square.stack.3d.up",
        lucideName: "layers",
        iconSize: 15,
        pointSize: 14,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Workspaces"
    )
    private let terminalsButton = PhasmHoverButton(
        symbolName: "terminal",
        lucideName: "terminal",
        iconSize: 15,
        pointSize: 14,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Terminals (Cmd+2 / Opt+F12)"
    )
    private let gitSectionDivider = PhasmHairlineView(orientation: .horizontal)
    private let gitBranchesButton = PhasmHoverButton(
        symbolName: "arrow.triangle.branch",
        lucideName: "git-branch",
        iconSize: 15,
        pointSize: 14,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Git Branches"
    )
    private let gitChangesButton = PhasmHoverButton(
        symbolName: "plus.forwardslash.minus",
        lucideName: "file-diff",
        iconSize: 15,
        pointSize: 14,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Git Changes (Cmd+9)"
    )
    private let gitChangesBadge = RailBadgeView()
    private let gitHistoryButton = PhasmHoverButton(
        symbolName: "clock.arrow.circlepath",
        lucideName: "history",
        iconSize: 15,
        pointSize: 14,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Git History"
    )
    private let sectionDivider = PhasmHairlineView(orientation: .horizontal)
    private let addButton = PhasmHoverButton(
        symbolName: "plus",
        lucideName: "plus",
        iconSize: 15,
        pointSize: 14,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Add..."
    )
    private let projectButton = PhasmHoverButton(
        symbolName: "folder",
        lucideName: "folder",
        iconSize: 15,
        pointSize: 14,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Project Files (Cmd+1)"
    )
    private let searchButton = PhasmHoverButton(
        symbolName: "magnifyingglass",
        lucideName: "search",
        iconSize: 15,
        pointSize: 14,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Find in Files (Cmd+Shift+F)"
    )
    private let separator = PhasmHairlineView(orientation: .vertical)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        frostedBackground.translatesAutoresizingMaskIntoConstraints = false
        topDragView.backgroundColorProvider = { [weak self] in
            (self?.isSidebarVisible ?? false) ? nil : PhasmColors.mainBackground
        }
        topDragView.translatesAutoresizingMaskIntoConstraints = false

        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = PhasmSpacing.xs
        stack.translatesAutoresizingMaskIntoConstraints = false

        sidebarToggleButton.target = self
        sidebarToggleButton.action = #selector(toggleSidebarTapped)
        workspacesButton.target = self
        workspacesButton.action = #selector(workspacesTapped)
        terminalsButton.target = self
        terminalsButton.action = #selector(terminalsTapped)
        gitBranchesButton.target = self
        gitBranchesButton.action = #selector(gitBranchesTapped)
        gitChangesButton.target = self
        gitChangesButton.action = #selector(gitChangesTapped)
        gitHistoryButton.target = self
        gitHistoryButton.action = #selector(gitHistoryTapped)
        addButton.target = self
        addButton.action = #selector(addButtonTapped)
        projectButton.target = self
        projectButton.action = #selector(projectTapped)
        searchButton.target = self
        searchButton.action = #selector(searchTapped)

        let topSidebarButtons = [sidebarToggleButton, workspacesButton, terminalsButton]
        let gitButtons = [gitBranchesButton, gitChangesButton, gitHistoryButton]
        let toolButtons = [addButton, projectButton, searchButton]

        for button in topSidebarButtons {
            button.showsLeftAccentBar = true
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentHuggingPriority(.required, for: .vertical)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .vertical)
            stack.addArrangedSubview(button)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 30),
                button.heightAnchor.constraint(equalToConstant: 30),
            ])
        }

        stack.addArrangedSubview(gitSectionDivider)
        stack.setCustomSpacing(6, after: terminalsButton)
        stack.setCustomSpacing(6, after: gitSectionDivider)

        for button in gitButtons {
            button.showsLeftAccentBar = true
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentHuggingPriority(.required, for: .vertical)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .vertical)
            stack.addArrangedSubview(button)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 30),
                button.heightAnchor.constraint(equalToConstant: 30),
            ])
        }

        gitChangesButton.addSubview(gitChangesBadge)

        stack.addArrangedSubview(sectionDivider)
        stack.setCustomSpacing(6, after: gitHistoryButton)
        stack.setCustomSpacing(6, after: sectionDivider)

        projectButton.showsLeftAccentBar = true
        for button in toolButtons {
            stack.addArrangedSubview(button)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 30),
                button.heightAnchor.constraint(equalToConstant: 30),
            ])
        }

        addSubview(frostedBackground)
        addSubview(topDragView)
        addSubview(topDivider)
        addSubview(stack)
        addSubview(separator)

        let topFull = frostedBackground.topAnchor.constraint(equalTo: topAnchor)
        let topBelow = frostedBackground.topAnchor.constraint(equalTo: topDragView.bottomAnchor)
        frostedTopFullConstraint = topFull
        frostedTopBelowHeaderConstraint = topBelow

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: PhasmDesign.toolRailWidth),

            topBelow,
            frostedBackground.leadingAnchor.constraint(equalTo: leadingAnchor),
            frostedBackground.trailingAnchor.constraint(equalTo: trailingAnchor),
            frostedBackground.bottomAnchor.constraint(equalTo: bottomAnchor),

            topDragView.topAnchor.constraint(equalTo: topAnchor),
            topDragView.leadingAnchor.constraint(equalTo: leadingAnchor),
            topDragView.trailingAnchor.constraint(equalTo: trailingAnchor),
            topDragView.heightAnchor.constraint(equalToConstant: PhasmDesign.titlebarHeight),

            topDivider.topAnchor.constraint(equalTo: topDragView.bottomAnchor),
            topDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: trailingAnchor),

            gitSectionDivider.widthAnchor.constraint(equalToConstant: 20),
            sectionDivider.widthAnchor.constraint(equalToConstant: 20),

            gitChangesBadge.topAnchor.constraint(equalTo: gitChangesButton.topAnchor, constant: -2),
            gitChangesBadge.trailingAnchor.constraint(equalTo: gitChangesButton.trailingAnchor, constant: 3),

            stack.topAnchor.constraint(equalTo: topAnchor, constant: PhasmDesign.titlebarHeight + 6),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),

            separator.topAnchor.constraint(equalTo: topAnchor, constant: PhasmDesign.titlebarHeight),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.widthAnchor.constraint(equalToConstant: 1),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(
        isSidebarVisible: Bool,
        visibleSections: Set<SidebarSection>,
        focusedSection: SidebarSection?,
        isProjectTreeActive: Bool,
        activeGitTab: GitPanelTab,
        gitChangesCount: Int,
        agents: [AgentPreset] = PhasmConfig.defaultAgents
    ) {
        self.agents = agents.isEmpty ? PhasmConfig.defaultAgents : agents
        self.isSidebarVisible = isSidebarVisible
        sidebarToggleButton.isActiveState = isSidebarVisible

        if isSidebarVisible {
            frostedTopBelowHeaderConstraint?.isActive = false
            frostedTopFullConstraint?.isActive = true
            topDivider.isHidden = true
        } else {
            frostedTopFullConstraint?.isActive = false
            frostedTopBelowHeaderConstraint?.isActive = true
            topDivider.isHidden = false
        }
        topDragView.refreshTheme()

        let sectionAlpha: CGFloat = isSidebarVisible ? 1.0 : 0.45
        workspacesButton.alphaValue = sectionAlpha
        terminalsButton.alphaValue = sectionAlpha
        gitBranchesButton.alphaValue = sectionAlpha
        gitChangesButton.alphaValue = sectionAlpha
        gitHistoryButton.alphaValue = sectionAlpha

        let isGitVisible = isSidebarVisible && visibleSections.contains(.git)
        workspacesButton.isActiveState = isSidebarVisible && visibleSections.contains(.workspaces)
        terminalsButton.isActiveState = isSidebarVisible && visibleSections.contains(.terminals)
        gitBranchesButton.isActiveState = isGitVisible && activeGitTab == .branches
        gitChangesButton.isActiveState = isGitVisible && activeGitTab == .changes
        gitHistoryButton.isActiveState = isGitVisible && activeGitTab == .history
        gitChangesBadge.update(text: GitPanelFormatting.badgeText(for: gitChangesCount))

        projectButton.isActiveState = isProjectTreeActive
        searchButton.isActiveState = false
    }

    @objc private func toggleSidebarTapped() {
        onToggleSidebar?()
    }

    @objc private func addButtonTapped() {
        let menu = NSMenu()

        let termItem = NSMenuItem(title: "New Terminal", action: #selector(newTerminalTapped), keyEquivalent: "t")
        termItem.target = self
        menu.addItem(termItem)

        let agentRootItem = NSMenuItem(title: "Launch Agent", action: nil, keyEquivalent: "")
        let agentSubmenu = NSMenu(title: "Launch Agent")
        for (index, preset) in agents.enumerated() {
            let item = NSMenuItem(
                title: "\(preset.name)  (\(preset.command))",
                action: #selector(launchAgentMenuTapped(_:)),
                keyEquivalent: ""
            )
            item.tag = index
            item.target = self
            agentSubmenu.addItem(item)
        }
        agentRootItem.submenu = agentSubmenu
        menu.addItem(agentRootItem)

        menu.addItem(.separator())

        let newFileItem = NSMenuItem(title: "New File...", action: #selector(newFileTapped), keyEquivalent: "n")
        newFileItem.target = self
        menu.addItem(newFileItem)

        let newScratchItem = NSMenuItem(title: "New Scratch File", action: #selector(newScratchFileTapped), keyEquivalent: "n")
        newScratchItem.keyEquivalentModifierMask = [.command, .shift]
        newScratchItem.target = self
        menu.addItem(newScratchItem)

        let openWorkspaceItem = NSMenuItem(
            title: "Open Workspace Folder...",
            action: #selector(openWorkspaceTapped),
            keyEquivalent: "o"
        )
        openWorkspaceItem.target = self
        menu.addItem(openWorkspaceItem)

        let anchor = NSPoint(x: 0, y: addButton.bounds.height + 4)
        menu.popUp(positioning: nil, at: anchor, in: addButton)
    }

    @objc private func newTerminalTapped() {
        onNewTerminal?()
    }

    @objc private func launchAgentMenuTapped(_ sender: NSMenuItem) {
        guard agents.indices.contains(sender.tag) else { return }
        onLaunchAgent?(agents[sender.tag])
    }

    @objc private func newFileTapped() {
        onNewFile?()
    }

    @objc private func newScratchFileTapped() {
        onNewScratchFile?()
    }

    @objc private func openWorkspaceTapped() {
        onOpenWorkspaceFolder?()
    }

    @objc private func projectTapped() {
        onProject?()
    }

    @objc private func workspacesTapped() {
        onWorkspaces?()
    }

    @objc private func terminalsTapped() {
        onTerminals?()
    }

    @objc private func gitBranchesTapped() {
        onSelectGitTab?(.branches)
    }

    @objc private func gitChangesTapped() {
        onSelectGitTab?(.changes)
    }

    @objc private func gitHistoryTapped() {
        onSelectGitTab?(.history)
    }

    @objc private func searchTapped() {
        onSearch?()
    }
}

@MainActor
private final class RailBadgeView: NSView {
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6.5
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        label.font = .monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.lineBreakMode = .byClipping
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 13),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 13),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3.5),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3.5),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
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

    func update(text: String?) {
        if let text, !text.isEmpty {
            label.stringValue = text
            isHidden = false
        } else {
            label.stringValue = ""
            isHidden = true
        }
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.accentBlue.resolvedCGColor(in: self)
        label.textColor = .white
    }
}

extension ToolRailView: PhasmThemeRefreshable {
    func refreshTheme() {
        frostedBackground.refreshTheme()
        topDragView.refreshTheme()
        topDivider.refreshTheme()
        gitSectionDivider.refreshTheme()
        sectionDivider.refreshTheme()
        separator.refreshTheme()
        gitChangesBadge.refreshTheme()
        for button in [
            sidebarToggleButton,
            workspacesButton,
            terminalsButton,
            gitBranchesButton,
            gitChangesButton,
            gitHistoryButton,
            addButton,
            projectButton,
            searchButton,
        ] {
            button.refreshTheme()
        }
    }
}

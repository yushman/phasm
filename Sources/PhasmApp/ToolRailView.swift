import AppKit
import PhasmCore

@MainActor
final class ToolRailView: NSView {
    var onProject: (() -> Void)?
    var onWorkspaces: (() -> Void)?
    var onSelectGitTab: ((GitPanelTab) -> Void)?
    var onSearch: (() -> Void)?

    var onNewTerminal: (() -> Void)?
    var onLaunchAgent: ((AgentPreset) -> Void)?
    var onNewFile: (() -> Void)?
    var onNewScratchFile: (() -> Void)?
    var onOpenWorkspaceFolder: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    private var agents: [AgentPreset] = PhasmConfig.defaultAgents
    private var favoriteAgentID: String?
    private var isSidebarVisible = false

    private let frostedBackground = PhasmFrostedView(frame: .zero)
    private let topDragView = PhasmTitlebarDragView()
    private let topDivider = PhasmHairlineView(orientation: .horizontal)
    private var frostedTopFullConstraint: NSLayoutConstraint?
    private var frostedTopBelowHeaderConstraint: NSLayoutConstraint?
    private let stack = NSStackView()
    private let workspacesButton = PhasmHoverButton(
        symbolName: "square.stack.3d.up",
        lucideName: "layers",
        iconSize: 15,
        pointSize: 14,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Workspaces (Cmd+2 / Opt+F12)"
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
        lucideName: "git-compare-arrows",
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
    private let settingsButton = PhasmHoverButton(
        symbolName: "gearshape",
        lucideName: "settings",
        iconSize: 15,
        pointSize: 14,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Settings (Cmd+,)"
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

        workspacesButton.target = self
        workspacesButton.action = #selector(workspacesTapped)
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
        settingsButton.target = self
        settingsButton.action = #selector(settingsTapped)
        settingsButton.translatesAutoresizingMaskIntoConstraints = false

        let topSidebarButtons = [workspacesButton]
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
        stack.setCustomSpacing(6, after: workspacesButton)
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
        addSubview(settingsButton)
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

            gitChangesBadge.topAnchor.constraint(equalTo: gitChangesButton.topAnchor),
            gitChangesBadge.trailingAnchor.constraint(equalTo: gitChangesButton.trailingAnchor),

            stack.topAnchor.constraint(equalTo: topAnchor, constant: PhasmDesign.titlebarHeight + 6),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),

            settingsButton.centerXAnchor.constraint(equalTo: centerXAnchor),
            settingsButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            settingsButton.widthAnchor.constraint(equalToConstant: 30),
            settingsButton.heightAnchor.constraint(equalToConstant: 30),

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
        agents: [AgentPreset] = PhasmConfig.defaultAgents,
        favoriteAgentID: String? = nil
    ) {
        self.favoriteAgentID = favoriteAgentID
        self.agents = PhasmConfig.orderedAgents(
            agents.isEmpty ? PhasmConfig.defaultAgents : agents,
            favoriteID: favoriteAgentID
        )
        self.isSidebarVisible = isSidebarVisible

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
        gitBranchesButton.alphaValue = sectionAlpha
        gitChangesButton.alphaValue = sectionAlpha
        gitHistoryButton.alphaValue = sectionAlpha

        let isGitVisible = isSidebarVisible && visibleSections.contains(.git)
        workspacesButton.isActiveState = isSidebarVisible && visibleSections.contains(.workspaces)
        gitBranchesButton.isActiveState = isGitVisible && activeGitTab == .branches
        gitChangesButton.isActiveState = isGitVisible && activeGitTab == .changes
        gitHistoryButton.isActiveState = isGitVisible && activeGitTab == .history
        gitChangesBadge.update(isVisible: gitChangesCount > 0)
        gitChangesButton.toolTip = gitChangesCount > 0
            ? "Git Changes (\(gitChangesCount)) (Cmd+9)"
            : "Git Changes (Cmd+9)"

        projectButton.isActiveState = isProjectTreeActive
        searchButton.isActiveState = false
    }

    @objc private func addButtonTapped() {
        let menu = NSMenu()

        let termItem = NSMenuItem(title: "New Terminal", action: #selector(newTerminalTapped), keyEquivalent: "t")
        termItem.target = self
        menu.addItem(termItem)

        let agentRootItem = NSMenuItem(title: "Launch Agent", action: nil, keyEquivalent: "")
        let agentSubmenu = NSMenu(title: "Launch Agent")
        for (index, preset) in agents.enumerated() {
            let prefix = (preset.id == favoriteAgentID) ? "★ " : ""
            let item = NSMenuItem(
                title: "\(prefix)\(preset.name)  (\(preset.command))",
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

    @objc private func settingsTapped() {
        onOpenSettings?()
    }
}

@MainActor
private final class RailBadgeView: NSView {
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 8),
            heightAnchor.constraint(equalToConstant: 8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }

        let outerR = min(PhasmRadius.s, min(w, h))
        let innerR = min(5.5, min(w, h))
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 0, y: 0))
        path.line(to: NSPoint(x: w - outerR, y: 0))
        path.appendArc(from: NSPoint(x: w, y: 0), to: NSPoint(x: w, y: outerR), radius: outerR)
        path.line(to: NSPoint(x: w, y: h))
        path.line(to: NSPoint(x: innerR, y: h))
        path.appendArc(from: NSPoint(x: 0, y: h), to: NSPoint(x: 0, y: h - innerR), radius: innerR)
        path.close()

        PhasmColors.accentBlue.setFill()
        path.fill()
    }

    func update(isVisible: Bool) {
        isHidden = !isVisible
    }

    func refreshTheme() {
        needsDisplay = true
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
            workspacesButton,
            gitBranchesButton,
            gitChangesButton,
            gitHistoryButton,
            addButton,
            projectButton,
            searchButton,
            settingsButton,
        ] {
            button.refreshTheme()
        }
    }
}

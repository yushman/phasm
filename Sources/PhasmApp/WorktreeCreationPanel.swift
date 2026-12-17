import AppKit
import PhasmCore

@MainActor
enum WorktreeCreationPanel {
    struct Result: Sendable, Equatable {
        let branchName: String
        let worktreeURL: URL
        let baseBranch: String?
        let agent: AgentPreset?
    }

    static func run(
        repoURL: URL,
        currentBranch: String?,
        availableBranches: [String],
        agents: [AgentPreset],
        favoriteAgentID: String? = nil,
        relativeTo parentWindow: NSWindow?
    ) -> Result? {
        let controller = WorktreeCreationPanelController(
            repoURL: repoURL,
            currentBranch: currentBranch,
            availableBranches: availableBranches,
            agents: agents,
            favoriteAgentID: favoriteAgentID
        )
        return controller.runModal(relativeTo: parentWindow)
    }
}

@MainActor
private final class WorktreeCreationPanelController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let repoURL: URL
    private let defaultBranchName: String
    private let baseBranches: [String]
    private let agents: [AgentPreset]
    private let favoriteAgentID: String?

    private let panel: PhasmCancelablePanel
    private let branchField = NSTextField()
    private let pathPreviewLabel = NSTextField(labelWithString: "")
    private let baseBranchPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let agentPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let createButton: PhasmPillButton
    private let cancelButton: PhasmPillButton

    init(
        repoURL: URL,
        currentBranch: String?,
        availableBranches: [String],
        agents: [AgentPreset],
        favoriteAgentID: String? = nil
    ) {
        self.repoURL = repoURL.standardizedFileURL
        self.defaultBranchName = GitWorktreeNaming.generatedBranchName()
        self.baseBranches = Self.normalizedBaseBranches(
            currentBranch: currentBranch,
            availableBranches: availableBranches
        )
        self.favoriteAgentID = favoriteAgentID
        self.agents = PhasmConfig.orderedAgents(agents, favoriteID: favoriteAgentID)

        self.panel = PhasmCancelablePanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 274),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        self.createButton = PhasmPillButton(
            title: "Create",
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

        configurePanel()
        setupUI(currentBranch: currentBranch)
        updatePreviewAndValidation()
    }

    func runModal(relativeTo parentWindow: NSWindow?) -> WorktreeCreationPanel.Result? {
        panel.layoutIfNeeded()
        if let contentView = panel.contentView {
            let fittingHeight = ceil(contentView.fittingSize.height)
            if fittingHeight > 0 {
                panel.setContentSize(NSSize(width: 420, height: fittingHeight))
                panel.layoutIfNeeded()
            }
        }
        PhasmFloatingPanelPositioner.position(panel, relativeTo: parentWindow)
        panel.initialFirstResponder = branchField
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(branchField)
        RunLoop.main.perform(inModes: [.modalPanel, .common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, NSApp.modalWindow === self.panel else { return }
                self.panel.makeKeyAndOrderFront(nil)
                self.panel.makeFirstResponder(self.branchField)
            }
        }

        let response = NSApp.runModal(for: panel)
        panel.onCancel = nil
        panel.delegate = nil
        panel.orderOut(nil)
        parentWindow?.makeKeyAndOrderFront(nil)

        guard response == .OK else { return nil }
        let branch = effectiveBranchName
        guard isValidBranchName(branch) else { return nil }

        let worktreeURL = GitWorktreeNaming.defaultWorktreeURL(for: repoURL, branchName: branch)
        return WorktreeCreationPanel.Result(
            branchName: branch,
            worktreeURL: worktreeURL,
            baseBranch: selectedBaseBranch,
            agent: selectedAgent
        )
    }

    func windowWillClose(_ notification: Notification) {
        if NSApp.modalWindow === panel {
            NSApp.stopModal(withCode: .cancel)
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        updatePreviewAndValidation()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            createTapped()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            cancelTapped()
            return true
        default:
            return false
        }
    }

    private var effectiveBranchName: String {
        let trimmed = branchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultBranchName : trimmed
    }

    private func isValidBranchName(_ branch: String) -> Bool {
        !branch.isEmpty && !branch.hasPrefix("-") && branch.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
    }

    private var selectedBaseBranch: String? {
        guard !baseBranches.isEmpty else { return nil }
        let index = baseBranchPopup.indexOfSelectedItem
        guard index >= 0, index < baseBranches.count else { return nil }
        return baseBranches[index]
    }

    private var selectedAgent: AgentPreset? {
        let index = agentPopup.indexOfSelectedItem
        guard index > 0, (index - 1) < agents.count else { return nil }
        return agents[index - 1]
    }

    private func updatePreviewAndValidation() {
        let branch = effectiveBranchName
        let repoName = repoURL.lastPathComponent
        let sanitized = GitWorktreeNaming.sanitizeDirectoryName(branch)
        let resolvedURL = GitWorktreeNaming.defaultWorktreeURL(for: repoURL, branchName: branch)

        pathPreviewLabel.stringValue = "../\(repoName)-worktrees/\(sanitized)"
        pathPreviewLabel.toolTip = resolvedURL.path
        createButton.isEnabled = isValidBranchName(branch)
    }

    @objc private func createTapped() {
        guard isValidBranchName(effectiveBranchName) else { return }
        NSApp.stopModal(withCode: .OK)
    }

    @objc private func cancelTapped() {
        NSApp.stopModal(withCode: .cancel)
    }

    private func configurePanel() {
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = .modalPanel
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSApp.appearance
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.delegate = self
        panel.onCancel = { [weak self] in
            self?.cancelTapped()
        }
    }

    private func setupUI(currentBranch: String?) {
        let container = PhasmHudPanelContainerView()
        panel.contentView = container

        let titleLabel = NSTextField(labelWithString: "New Worktree")
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = PhasmColors.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let subtitleLabel = NSTextField(labelWithString: repoURL.lastPathComponent)
        subtitleLabel.font = .systemFont(ofSize: 11.5)
        subtitleLabel.textColor = PhasmColors.textSecondary
        subtitleLabel.lineBreakMode = .byTruncatingMiddle
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        let branchLabel = makeFieldLabel("Branch (optional)")
        let branchInputContainer = WorktreeInputContainerView()

        branchField.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        branchField.textColor = PhasmColors.textPrimary
        branchField.placeholderString = defaultBranchName
        branchField.focusRingType = .none
        branchField.isBezeled = false
        branchField.drawsBackground = false
        branchField.lineBreakMode = .byTruncatingHead
        branchField.delegate = self
        branchField.translatesAutoresizingMaskIntoConstraints = false
        branchInputContainer.addSubview(branchField)

        pathPreviewLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        pathPreviewLabel.textColor = PhasmColors.textTertiary
        pathPreviewLabel.lineBreakMode = .byTruncatingMiddle
        pathPreviewLabel.translatesAutoresizingMaskIntoConstraints = false

        let baseBranchLabel = makeFieldLabel("Base Branch")
        baseBranchPopup.font = .systemFont(ofSize: 12)
        baseBranchPopup.controlSize = .regular
        baseBranchPopup.translatesAutoresizingMaskIntoConstraints = false
        configureBaseBranchPopup(currentBranch: currentBranch)

        let agentLabel = makeFieldLabel("Agent")
        agentPopup.font = .systemFont(ofSize: 12)
        agentPopup.controlSize = .regular
        agentPopup.translatesAutoresizingMaskIntoConstraints = false
        configureAgentPopup()

        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)
        cancelButton.keyEquivalent = "\u{1b}"

        createButton.target = self
        createButton.action = #selector(createTapped)
        createButton.keyEquivalent = "\r"

        container.addSubview(titleLabel)
        container.addSubview(subtitleLabel)
        container.addSubview(branchLabel)
        container.addSubview(branchInputContainer)
        container.addSubview(pathPreviewLabel)
        container.addSubview(baseBranchLabel)
        container.addSubview(baseBranchPopup)
        container.addSubview(agentLabel)
        container.addSubview(agentPopup)
        container.addSubview(cancelButton)
        container.addSubview(createButton)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: PhasmSpacing.xxs),
            subtitleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            subtitleLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            branchLabel.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 12),
            branchLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            branchLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            branchInputContainer.topAnchor.constraint(equalTo: branchLabel.bottomAnchor, constant: PhasmSpacing.xs),
            branchInputContainer.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            branchInputContainer.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            branchInputContainer.heightAnchor.constraint(equalToConstant: 28),

            branchField.leadingAnchor.constraint(equalTo: branchInputContainer.leadingAnchor, constant: PhasmSpacing.s),
            branchField.trailingAnchor.constraint(equalTo: branchInputContainer.trailingAnchor, constant: -PhasmSpacing.s),
            branchField.centerYAnchor.constraint(equalTo: branchInputContainer.centerYAnchor),

            pathPreviewLabel.topAnchor.constraint(equalTo: branchInputContainer.bottomAnchor, constant: PhasmSpacing.xs),
            pathPreviewLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            pathPreviewLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            baseBranchLabel.topAnchor.constraint(equalTo: pathPreviewLabel.bottomAnchor, constant: 10),
            baseBranchLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            baseBranchLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            baseBranchPopup.topAnchor.constraint(equalTo: baseBranchLabel.bottomAnchor, constant: PhasmSpacing.xs),
            baseBranchPopup.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            baseBranchPopup.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            agentLabel.topAnchor.constraint(equalTo: baseBranchPopup.bottomAnchor, constant: 10),
            agentLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            agentLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            agentPopup.topAnchor.constraint(equalTo: agentLabel.bottomAnchor, constant: PhasmSpacing.xs),
            agentPopup.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            agentPopup.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            createButton.topAnchor.constraint(equalTo: agentPopup.bottomAnchor, constant: 14),
            createButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            createButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),

            cancelButton.centerYAnchor.constraint(equalTo: createButton.centerYAnchor),
            cancelButton.trailingAnchor.constraint(equalTo: createButton.leadingAnchor, constant: -PhasmSpacing.s),
        ])
    }

    private func makeFieldLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = PhasmColors.textSecondary
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    private func configureBaseBranchPopup(currentBranch: String?) {
        baseBranchPopup.removeAllItems()
        if baseBranches.isEmpty {
            baseBranchPopup.addItem(withTitle: "HEAD (Current)")
            baseBranchPopup.isEnabled = false
            return
        }

        baseBranchPopup.isEnabled = true
        for branch in baseBranches {
            baseBranchPopup.addItem(withTitle: branch)
        }

        let trimmedCurrent = currentBranch?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedCurrent, let index = baseBranches.firstIndex(of: trimmedCurrent) {
            baseBranchPopup.selectItem(at: index)
        } else {
            baseBranchPopup.selectItem(at: 0)
        }
    }

    private func configureAgentPopup() {
        agentPopup.removeAllItems()
        agentPopup.addItem(withTitle: "Shell only")
        for agent in agents {
            let prefix = (agent.id == favoriteAgentID) ? "★ " : ""
            let item = NSMenuItem(title: "\(prefix)\(agent.name)", action: nil, keyEquivalent: "")
            agentPopup.menu?.addItem(item)
        }
        agentPopup.selectItem(at: 0)
    }

    private static func isSelectableBaseBranch(_ branch: String) -> Bool {
        !branch.isEmpty && branch != "(detached)" && branch != "HEAD"
    }

    private static func normalizedBaseBranches(
        currentBranch: String?,
        availableBranches: [String]
    ) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []

        if let trimmedCurrent = currentBranch?.trimmingCharacters(in: .whitespacesAndNewlines),
           isSelectableBaseBranch(trimmedCurrent),
           seen.insert(trimmedCurrent).inserted {
            result.append(trimmedCurrent)
        }

        for branch in availableBranches {
            let trimmed = branch.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isSelectableBaseBranch(trimmed), seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }

        return result
    }
}

@MainActor
private final class WorktreeInputContainerView: NSView, PhasmThemeRefreshable {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1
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
        layer?.backgroundColor = PhasmColors.rowHover.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.focusBorder.resolvedCGColor(in: self)
    }
}

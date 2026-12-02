import AppKit
import PhasmCore

@MainActor
final class GitBlamePopoverController: NSViewController, NSPopoverDelegate {
    var onShowCommit: (() -> Void)?
    var onSendToAgent: (() -> Void)?

    private let blame: GitBlameLine
    private let popover = NSPopover()

    private let shaBadgeLabel = NSTextField(labelWithString: "")
    private let authorLabel = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private let summaryLabel = NSTextField(wrappingLabelWithString: "")
    private let showCommitButton = PhasmPillButton(
        title: "Show Commit",
        symbolName: "arrow.triangle.branch",
        lucideName: "git-commit-horizontal",
        iconSize: 11.5,
        symbolPointSize: 10.5,
        fontSize: 11.5,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 8,
        verticalPadding: 3
    )
    private let sendToAgentButton = PhasmPillButton(
        title: "Send to Agent",
        symbolName: "paperplane",
        lucideName: "send",
        iconSize: 11.5,
        symbolPointSize: 10.5,
        fontSize: 11.5,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 8,
        verticalPadding: 3
    )

    init(blame: GitBlameLine) {
        self.blame = blame
        super.init(nibName: nil, bundle: nil)
        popover.contentViewController = self
        popover.delegate = self
        popover.behavior = .transient
        popover.animates = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 110))
        root.translatesAutoresizingMaskIntoConstraints = false

        shaBadgeLabel.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        shaBadgeLabel.wantsLayer = true
        shaBadgeLabel.layer?.cornerRadius = PhasmRadius.xs
        shaBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        shaBadgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        shaBadgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        authorLabel.font = .systemFont(ofSize: 12, weight: .medium)
        authorLabel.textColor = PhasmColors.textPrimary
        authorLabel.lineBreakMode = .byTruncatingTail
        authorLabel.usesSingleLineMode = true
        authorLabel.translatesAutoresizingMaskIntoConstraints = false
        authorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        dateLabel.font = .systemFont(ofSize: 11, weight: .regular)
        dateLabel.textColor = PhasmColors.textTertiary
        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        dateLabel.setContentHuggingPriority(.required, for: .horizontal)
        dateLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        summaryLabel.font = .systemFont(ofSize: 12, weight: .regular)
        summaryLabel.textColor = PhasmColors.textSecondary
        summaryLabel.maximumNumberOfLines = 3
        summaryLabel.lineBreakMode = .byTruncatingTail
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false

        if blame.isUncommitted {
            shaBadgeLabel.stringValue = " Uncommitted "
            shaBadgeLabel.textColor = PhasmColors.gitModified
            shaBadgeLabel.layer?.backgroundColor = PhasmColors.gitModified.withAlphaComponent(0.16).cgColor
            authorLabel.stringValue = "Working Tree"
            dateLabel.stringValue = "L\(blame.lineNumber)"
            summaryLabel.stringValue = "Uncommitted change"
        } else {
            shaBadgeLabel.stringValue = " \(blame.shortHash) "
            shaBadgeLabel.textColor = PhasmColors.accentBlue
            shaBadgeLabel.layer?.backgroundColor = PhasmColors.accentBlue.withAlphaComponent(0.16).cgColor
            authorLabel.stringValue = blame.authorName.isEmpty ? "Unknown author" : blame.authorName
            dateLabel.stringValue = Self.formatDate(blame.authorDate)
            summaryLabel.stringValue = blame.summary.isEmpty ? "(no commit message)" : blame.summary
        }

        let headerRow = NSStackView(views: [shaBadgeLabel, authorLabel, dateLabel])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 6
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let mainStack = NSStackView()
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 8
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.addArrangedSubview(headerRow)
        mainStack.addArrangedSubview(summaryLabel)

        if !blame.isUncommitted {
            showCommitButton.target = self
            showCommitButton.action = #selector(showCommitTapped)

            sendToAgentButton.target = self
            sendToAgentButton.action = #selector(sendToAgentTapped)

            let actionsRow = NSStackView(views: [showCommitButton, sendToAgentButton])
            actionsRow.orientation = .horizontal
            actionsRow.alignment = .centerY
            actionsRow.spacing = 6
            actionsRow.translatesAutoresizingMaskIntoConstraints = false
            mainStack.addArrangedSubview(actionsRow)
        }

        root.addSubview(mainStack)

        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 340),
            mainStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            mainStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            mainStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            mainStack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            headerRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            summaryLabel.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
        ])

        view = root
    }

    func show(relativeTo rect: NSRect, of positioningView: NSView, preferredEdge: NSRectEdge = .maxY) {
        popover.show(relativeTo: rect, of: positioningView, preferredEdge: preferredEdge)
    }

    func close() {
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
    }

    @objc private func showCommitTapped() {
        popover.performClose(nil)
        onShowCommit?()
    }

    @objc private func sendToAgentTapped() {
        popover.performClose(nil)
        onSendToAgent?()
    }

    private static func formatDate(_ date: Date?) -> String {
        guard let date else { return "" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

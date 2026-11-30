import AppKit
import PhasmCore

@MainActor
final class CustomThemeWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate, PhasmThemeRefreshable {
    struct StartingConfiguration {
        let palette: PhasmColorPalette
        let initialName: String
        let existingCustomID: String?
    }

    var onApply: ((PhasmColorPalette) -> Bool)?
    var onDismiss: (() -> Void)?

    private enum ColorField: CaseIterable {
        case background
        case elevatedBackground
        case foreground
        case secondaryForeground
        case tertiaryForeground
        case accent
        case selectionBackground
        case cursor
        case keyword
        case string
        case comment
        case number
        case type
        case function
        case property
        case constant
        case punctuation

        static let uiFields: [ColorField] = [
            .background, .elevatedBackground, .foreground, .secondaryForeground,
            .tertiaryForeground, .accent, .selectionBackground, .cursor,
        ]

        static let syntaxFields: [ColorField] = [
            .keyword, .string, .comment, .number,
            .type, .function, .property, .constant, .punctuation,
        ]

        var label: String {
            switch self {
            case .background: return "Background"
            case .elevatedBackground: return "Elevated"
            case .foreground: return "Foreground"
            case .secondaryForeground: return "Secondary"
            case .tertiaryForeground: return "Tertiary"
            case .accent: return "Accent"
            case .selectionBackground: return "Selection"
            case .cursor: return "Cursor"
            case .keyword: return "Keyword"
            case .string: return "String"
            case .comment: return "Comment"
            case .number: return "Number"
            case .type: return "Type"
            case .function: return "Function"
            case .property: return "Property"
            case .constant: return "Constant"
            case .punctuation: return "Punctuation"
            }
        }

        func value(in palette: PhasmColorPalette) -> String {
            switch self {
            case .background: return palette.background
            case .elevatedBackground: return palette.elevatedBackground
            case .foreground: return palette.foreground
            case .secondaryForeground: return palette.secondaryForeground
            case .tertiaryForeground: return palette.tertiaryForeground
            case .accent: return palette.accent
            case .selectionBackground: return palette.selectionBackground
            case .cursor: return palette.cursor
            case .keyword: return palette.keyword
            case .string: return palette.string
            case .comment: return palette.comment
            case .number: return palette.number
            case .type: return palette.type
            case .function: return palette.function
            case .property: return palette.property
            case .constant: return palette.constant
            case .punctuation: return palette.punctuation
            }
        }
    }

    private struct FieldRow {
        let field: ColorField
        let label: NSTextField
        let swatch: NSView
        let textField: NSTextField
        let statusDot: NSView
    }

    private let dialogWindow: CustomThemeWindow
    private let rootView = CustomThemeRootView()
    private let headerDivider = PhasmHairlineView(orientation: .horizontal)
    private let splitDivider = PhasmHairlineView(orientation: .vertical)
    private let footerDivider = PhasmHairlineView(orientation: .horizontal)

    private let titleLabel = NSTextField(labelWithString: "Custom Theme")
    private let nameLabel = NSTextField(labelWithString: "Name")
    private let nameField = NSTextField()
    private let appearanceBadge = NSTextField(labelWithString: "Dark")

    private let leftScrollView = NSScrollView()
    private var sectionHeaders: [NSTextField] = []
    private var fieldRows: [ColorField: FieldRow] = [:]
    private var textFieldToColorField: [ObjectIdentifier: ColorField] = [:]

    private let previewContainer = NSView()
    private let previewTitleBar = NSView()
    private let previewTabPill = NSView()
    private let previewTabDot = NSView()
    private let previewTabLabel = NSTextField(labelWithString: "ThemePreview.swift")
    private let previewMetaLabel = NSTextField(labelWithString: "Swift")
    private let previewCodeScrollView = NSScrollView()
    private let previewCodeView = NSTextView()
    private let previewStatusBar = NSView()
    private let previewStatusPrimary = NSTextField(labelWithString: "UTF-8  ·  Spaces: 4")
    private let previewStatusTertiary = NSTextField(labelWithString: "Ln 8, Col 24")
    private let previewAccentBadge = NSTextField(labelWithString: "LIVE")

    private let footerStatusLabel = NSTextField(labelWithString: "")
    private let cancelButton = PhasmPillButton(
        title: "Cancel",
        fontSize: 12,
        weight: .medium,
        horizontalPadding: 14,
        verticalPadding: 5
    )
    private let applyButton = PhasmPillButton(
        title: "Save & Apply",
        fontSize: 12,
        weight: .semibold,
        horizontalPadding: 16,
        verticalPadding: 5
    )

    private let initialName: String
    private let existingCustomID: String?
    private var currentHexValues: [ColorField: String] = [:]
    private var invalidFields: Set<ColorField> = []

    static func makeStartingConfiguration(
        activeTheme: PhasmTheme,
        resolvedPalette: PhasmColorPalette?,
        customThemes: [PhasmColorPalette],
        effectiveAppearance: NSAppearance
    ) -> StartingConfiguration {
        if let resolvedPalette {
            let isUserCustom = customThemes.contains {
                $0.id.caseInsensitiveCompare(resolvedPalette.id) == .orderedSame
            }
            if isUserCustom {
                return StartingConfiguration(
                    palette: resolvedPalette,
                    initialName: resolvedPalette.name,
                    existingCustomID: resolvedPalette.id
                )
            }
            return StartingConfiguration(
                palette: resolvedPalette,
                initialName: "\(resolvedPalette.name) Custom",
                existingCustomID: nil
            )
        }

        let isDark: Bool
        switch activeTheme {
        case .dark:
            isDark = true
        case .light:
            isDark = false
        case .system, .ghostty, .preset:
            isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) != .aqua
        }

        let synthesized = synthesizeDefaultPalette(isDark: isDark)
        return StartingConfiguration(
            palette: synthesized,
            initialName: "Custom",
            existingCustomID: nil
        )
    }

    static func synthesizeDefaultPalette(isDark: Bool) -> PhasmColorPalette {
        if isDark {
            let bg = "#141416"
            let accent = "#4e8ef7"
            return PhasmColorPalette(
                id: "custom",
                name: "Custom",
                appearance: .dark,
                background: bg,
                elevatedBackground: "#1a1a1d",
                foreground: "#f2f2f5",
                secondaryForeground: "#8e9098",
                tertiaryForeground: "#5e6068",
                accent: accent,
                selectionBackground: PhasmColorPalette.blend(accent, with: bg, fraction: 0.72),
                cursor: "#f2f2f5",
                keyword: "#e06c75",
                string: "#e5c07b",
                comment: "#676f7d",
                number: "#c678dd",
                type: "#56b6c2",
                function: "#98c379",
                property: "#61afef",
                constant: "#c678dd",
                punctuation: "#abb2bf"
            )
        } else {
            let bg = "#fafafa"
            let accent = "#4e8ef7"
            return PhasmColorPalette(
                id: "custom",
                name: "Custom",
                appearance: .light,
                background: bg,
                elevatedBackground: "#f3f3f5",
                foreground: "#1a1a1d",
                secondaryForeground: "#6b6d75",
                tertiaryForeground: "#989aa2",
                accent: accent,
                selectionBackground: PhasmColorPalette.blend(accent, with: bg, fraction: 0.72),
                cursor: "#1a1a1d",
                keyword: "#9c2494",
                string: "#c41a17",
                comment: "#6b7887",
                number: "#1c00cf",
                type: "#1c6e7d",
                function: "#3366a3",
                property: "#305994",
                constant: "#6b38b8",
                punctuation: "#525966"
            )
        }
    }

    init(startingConfig: StartingConfiguration) {
        self.initialName = startingConfig.initialName
        self.existingCustomID = startingConfig.existingCustomID

        let window = CustomThemeWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Custom Theme"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 760, height: 480)
        window.appearance = NSApp.appearance
        self.dialogWindow = window

        for field in ColorField.allCases {
            currentHexValues[field] = field.value(in: startingConfig.palette)
        }

        super.init(window: window)
        window.delegate = self
        window.onEscape = { [weak self] in
            self?.close()
        }

        setupUI()
        nameField.stringValue = startingConfig.initialName
        refreshValidationAndPreview()
        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present(relativeTo parentWindow: NSWindow?) {
        refreshTheme()
        if !dialogWindow.isVisible {
            PhasmFloatingPanelPositioner.position(dialogWindow, relativeTo: parentWindow)
        }
        dialogWindow.makeKeyAndOrderFront(nil)
        dialogWindow.makeFirstResponder(nameField)
    }

    func refreshTheme() {
        dialogWindow.appearance = NSApp.appearance
        dialogWindow.backgroundColor = PhasmColors.mainBackground.resolvedColor(for: dialogWindow.effectiveAppearance)
        titleLabel.textColor = PhasmColors.textPrimary
        nameLabel.textColor = PhasmColors.textSecondary
        nameField.textColor = PhasmColors.textPrimary
        headerDivider.setColor(PhasmColors.hairline)
        splitDivider.setColor(PhasmColors.hairline)
        footerDivider.setColor(PhasmColors.hairline)

        for header in sectionHeaders {
            header.textColor = PhasmColors.textTertiary
        }
        for field in ColorField.allCases {
            if let row = fieldRows[field] {
                row.label.textColor = PhasmColors.textPrimary
                row.textField.textColor = PhasmColors.textPrimary
                updateFieldRowVisuals(row, isValid: !invalidFields.contains(field))
            }
        }

        appearanceBadge.textColor = PhasmColors.textSecondary
        appearanceBadge.layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: rootView)
        appearanceBadge.layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: rootView)

        previewContainer.layer?.borderColor = PhasmColors.panelBorder.resolvedCGColor(in: rootView)
        updateFooterStatus()
        refreshPhasmThemeHierarchy(in: dialogWindow.contentView)
    }

    func windowWillClose(_ notification: Notification) {
        onDismiss?()
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField else { return }
        if textField === nameField {
            updateFooterStatus()
            updateApplyButtonState()
            return
        }
        if let colorField = textFieldToColorField[ObjectIdentifier(textField)] {
            handleHexInputChange(textField.stringValue, for: colorField)
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField,
              let colorField = textFieldToColorField[ObjectIdentifier(textField)] else {
            return
        }
        if let normalized = PhasmColorPalette.normalizeHex(textField.stringValue) {
            textField.stringValue = normalized
            currentHexValues[colorField] = normalized
            invalidFields.remove(colorField)
            if let row = fieldRows[colorField] {
                updateFieldRowVisuals(row, isValid: true)
            }
            refreshPreview()
            updateFooterStatus()
            updateApplyButtonState()
        }
    }

    // MARK: - Actions

    @objc private func cancelTapped() {
        close()
    }

    @objc private func applyTapped() {
        guard let palette = buildPalette() else { return }
        if onApply?(palette) ?? true {
            close()
        }
    }

    // MARK: - UI Setup

    private func setupUI() {
        rootView.translatesAutoresizingMaskIntoConstraints = false
        dialogWindow.contentView = rootView

        let headerView = NSView()
        headerView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(headerView)

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(titleLabel)

        nameLabel.font = .systemFont(ofSize: 12, weight: .medium)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(nameLabel)

        nameField.placeholderString = "Theme name"
        nameField.font = .systemFont(ofSize: 12.5, weight: .regular)
        nameField.isBezeled = true
        nameField.bezelStyle = .roundedBezel
        nameField.focusRingType = .default
        nameField.delegate = self
        nameField.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(nameField)

        appearanceBadge.font = .systemFont(ofSize: 11, weight: .medium)
        appearanceBadge.alignment = .center
        appearanceBadge.wantsLayer = true
        appearanceBadge.layer?.cornerRadius = PhasmRadius.xs
        appearanceBadge.layer?.borderWidth = 1
        appearanceBadge.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(appearanceBadge)

        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(headerDivider)

        let bodyView = NSView()
        bodyView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(bodyView)

        setupColorList(in: bodyView)

        splitDivider.translatesAutoresizingMaskIntoConstraints = false
        bodyView.addSubview(splitDivider)

        setupPreviewPane(in: bodyView)

        footerDivider.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(footerDivider)

        let footerView = NSView()
        footerView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(footerView)

        footerStatusLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        footerStatusLabel.lineBreakMode = .byTruncatingTail
        footerStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        footerView.addSubview(footerStatusLabel)

        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)
        cancelButton.keyEquivalent = "\u{1b}"
        footerView.addSubview(cancelButton)

        applyButton.target = self
        applyButton.action = #selector(applyTapped)
        applyButton.keyEquivalent = "\r"
        footerView.addSubview(applyButton)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 28),
            headerView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 44),

            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: PhasmSpacing.m),
            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            nameLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: PhasmSpacing.l),
            nameLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            nameField.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: PhasmSpacing.s),
            nameField.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            nameField.widthAnchor.constraint(equalToConstant: 220),

            appearanceBadge.leadingAnchor.constraint(equalTo: nameField.trailingAnchor, constant: PhasmSpacing.s),
            appearanceBadge.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -PhasmSpacing.m),
            appearanceBadge.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            appearanceBadge.widthAnchor.constraint(equalToConstant: 52),
            appearanceBadge.heightAnchor.constraint(equalToConstant: 20),

            headerDivider.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            headerDivider.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),

            bodyView.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            bodyView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            bodyView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            bodyView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor),

            leftScrollView.topAnchor.constraint(equalTo: bodyView.topAnchor),
            leftScrollView.leadingAnchor.constraint(equalTo: bodyView.leadingAnchor),
            leftScrollView.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor),
            leftScrollView.widthAnchor.constraint(equalToConstant: 320),

            splitDivider.topAnchor.constraint(equalTo: bodyView.topAnchor),
            splitDivider.leadingAnchor.constraint(equalTo: leftScrollView.trailingAnchor),
            splitDivider.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor),

            previewContainer.topAnchor.constraint(equalTo: bodyView.topAnchor, constant: PhasmSpacing.m),
            previewContainer.leadingAnchor.constraint(equalTo: splitDivider.trailingAnchor, constant: PhasmSpacing.m),
            previewContainer.trailingAnchor.constraint(equalTo: bodyView.trailingAnchor, constant: -PhasmSpacing.m),
            previewContainer.bottomAnchor.constraint(equalTo: bodyView.bottomAnchor, constant: -PhasmSpacing.m),

            footerDivider.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: footerView.topAnchor),

            footerView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            footerView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            footerView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            footerView.heightAnchor.constraint(equalToConstant: 52),

            footerStatusLabel.leadingAnchor.constraint(equalTo: footerView.leadingAnchor, constant: PhasmSpacing.m),
            footerStatusLabel.trailingAnchor.constraint(lessThanOrEqualTo: cancelButton.leadingAnchor, constant: -PhasmSpacing.sm),
            footerStatusLabel.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),

            applyButton.trailingAnchor.constraint(equalTo: footerView.trailingAnchor, constant: -PhasmSpacing.m),
            applyButton.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),

            cancelButton.trailingAnchor.constraint(equalTo: applyButton.leadingAnchor, constant: -PhasmSpacing.s),
            cancelButton.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
        ])
    }

    private func setupColorList(in parent: NSView) {
        leftScrollView.hasVerticalScroller = true
        leftScrollView.hasHorizontalScroller = false
        leftScrollView.drawsBackground = false
        leftScrollView.borderType = .noBorder
        leftScrollView.autohidesScrollers = true
        leftScrollView.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(leftScrollView)

        let documentView = FlippedStackContainerView()
        documentView.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stack)

        addSection(title: "UI & EDITOR", fields: ColorField.uiFields, to: stack)
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.heightAnchor.constraint(equalToConstant: 6).isActive = true
        stack.addArrangedSubview(spacer)
        addSection(title: "SYNTAX", fields: ColorField.syntaxFields, to: stack)

        leftScrollView.documentView = documentView

        NSLayoutConstraint.activate([
            documentView.topAnchor.constraint(equalTo: leftScrollView.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: leftScrollView.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: leftScrollView.contentView.trailingAnchor),

            stack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: PhasmSpacing.sm),
            stack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: PhasmSpacing.m),
            stack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -PhasmSpacing.m),
            stack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -PhasmSpacing.m),
        ])
    }

    private func addSection(title: String, fields: [ColorField], to stack: NSStackView) {
        let header = NSTextField(labelWithString: title)
        header.font = .systemFont(ofSize: 10.5, weight: .semibold)
        header.translatesAutoresizingMaskIntoConstraints = false
        sectionHeaders.append(header)
        stack.addArrangedSubview(header)

        for field in fields {
            let rowView = NSView()
            rowView.translatesAutoresizingMaskIntoConstraints = false

            let label = NSTextField(labelWithString: field.label)
            label.font = .systemFont(ofSize: 12, weight: .regular)
            label.translatesAutoresizingMaskIntoConstraints = false

            let swatch = NSView()
            swatch.wantsLayer = true
            swatch.layer?.cornerRadius = PhasmRadius.xs
            swatch.layer?.borderWidth = 1
            swatch.translatesAutoresizingMaskIntoConstraints = false

            let textField = NSTextField()
            textField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            textField.placeholderString = "#000000"
            textField.stringValue = currentHexValues[field] ?? "#000000"
            textField.isBezeled = true
            textField.bezelStyle = .roundedBezel
            textField.focusRingType = .default
            textField.delegate = self
            textField.wantsLayer = true
            textField.layer?.cornerRadius = 5
            textField.translatesAutoresizingMaskIntoConstraints = false

            let statusDot = NSView()
            statusDot.wantsLayer = true
            statusDot.layer?.cornerRadius = 4
            statusDot.isHidden = true
            statusDot.toolTip = "Invalid HEX color (use #RRGGBB or #RGB)"
            statusDot.translatesAutoresizingMaskIntoConstraints = false

            rowView.addSubview(label)
            rowView.addSubview(swatch)
            rowView.addSubview(textField)
            rowView.addSubview(statusDot)

            NSLayoutConstraint.activate([
                rowView.heightAnchor.constraint(equalToConstant: 26),

                label.leadingAnchor.constraint(equalTo: rowView.leadingAnchor),
                label.centerYAnchor.constraint(equalTo: rowView.centerYAnchor),
                label.widthAnchor.constraint(equalToConstant: 112),

                swatch.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: PhasmSpacing.s),
                swatch.centerYAnchor.constraint(equalTo: rowView.centerYAnchor),
                swatch.widthAnchor.constraint(equalToConstant: 20),
                swatch.heightAnchor.constraint(equalToConstant: 20),

                textField.leadingAnchor.constraint(equalTo: swatch.trailingAnchor, constant: PhasmSpacing.s),
                textField.centerYAnchor.constraint(equalTo: rowView.centerYAnchor),
                textField.widthAnchor.constraint(equalToConstant: 108),

                statusDot.leadingAnchor.constraint(equalTo: textField.trailingAnchor, constant: PhasmSpacing.s),
                statusDot.centerYAnchor.constraint(equalTo: rowView.centerYAnchor),
                statusDot.widthAnchor.constraint(equalToConstant: 8),
                statusDot.heightAnchor.constraint(equalToConstant: 8),
                statusDot.trailingAnchor.constraint(lessThanOrEqualTo: rowView.trailingAnchor),
            ])

            let row = FieldRow(
                field: field,
                label: label,
                swatch: swatch,
                textField: textField,
                statusDot: statusDot
            )
            fieldRows[field] = row
            textFieldToColorField[ObjectIdentifier(textField)] = field

            stack.addArrangedSubview(rowView)
            rowView.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    private func setupPreviewPane(in parent: NSView) {
        previewContainer.wantsLayer = true
        previewContainer.layer?.cornerRadius = PhasmRadius.m
        previewContainer.layer?.masksToBounds = true
        previewContainer.layer?.borderWidth = 1
        previewContainer.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(previewContainer)

        previewTitleBar.wantsLayer = true
        previewTitleBar.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(previewTitleBar)

        previewTabPill.wantsLayer = true
        previewTabPill.layer?.cornerRadius = PhasmRadius.s
        previewTabPill.translatesAutoresizingMaskIntoConstraints = false
        previewTitleBar.addSubview(previewTabPill)

        previewTabDot.wantsLayer = true
        previewTabDot.layer?.cornerRadius = 3.5
        previewTabDot.translatesAutoresizingMaskIntoConstraints = false
        previewTabPill.addSubview(previewTabDot)

        previewTabLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        previewTabLabel.translatesAutoresizingMaskIntoConstraints = false
        previewTabPill.addSubview(previewTabLabel)

        previewMetaLabel.font = .systemFont(ofSize: 11, weight: .regular)
        previewMetaLabel.translatesAutoresizingMaskIntoConstraints = false
        previewTitleBar.addSubview(previewMetaLabel)

        previewCodeScrollView.hasVerticalScroller = true
        previewCodeScrollView.hasHorizontalScroller = false
        previewCodeScrollView.borderType = .noBorder
        previewCodeScrollView.drawsBackground = true
        previewCodeScrollView.autohidesScrollers = true
        previewCodeScrollView.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(previewCodeScrollView)

        previewCodeView.isEditable = false
        previewCodeView.isSelectable = false
        previewCodeView.isRichText = true
        previewCodeView.drawsBackground = true
        previewCodeView.textContainerInset = NSSize(width: 14, height: 14)
        previewCodeView.isVerticallyResizable = true
        previewCodeView.isHorizontallyResizable = false
        previewCodeView.autoresizingMask = [.width]
        previewCodeView.textContainer?.widthTracksTextView = true
        previewCodeScrollView.documentView = previewCodeView

        previewStatusBar.wantsLayer = true
        previewStatusBar.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(previewStatusBar)

        previewStatusPrimary.font = .systemFont(ofSize: 10.5, weight: .regular)
        previewStatusPrimary.translatesAutoresizingMaskIntoConstraints = false
        previewStatusBar.addSubview(previewStatusPrimary)

        previewStatusTertiary.font = .systemFont(ofSize: 10.5, weight: .regular)
        previewStatusTertiary.translatesAutoresizingMaskIntoConstraints = false
        previewStatusBar.addSubview(previewStatusTertiary)

        previewAccentBadge.font = .systemFont(ofSize: 9.5, weight: .semibold)
        previewAccentBadge.alignment = .center
        previewAccentBadge.wantsLayer = true
        previewAccentBadge.layer?.cornerRadius = 3
        previewAccentBadge.translatesAutoresizingMaskIntoConstraints = false
        previewStatusBar.addSubview(previewAccentBadge)

        NSLayoutConstraint.activate([
            previewTitleBar.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            previewTitleBar.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            previewTitleBar.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            previewTitleBar.heightAnchor.constraint(equalToConstant: 36),

            previewTabPill.leadingAnchor.constraint(equalTo: previewTitleBar.leadingAnchor, constant: 10),
            previewTabPill.centerYAnchor.constraint(equalTo: previewTitleBar.centerYAnchor),
            previewTabPill.heightAnchor.constraint(equalToConstant: 24),

            previewTabDot.leadingAnchor.constraint(equalTo: previewTabPill.leadingAnchor, constant: 8),
            previewTabDot.centerYAnchor.constraint(equalTo: previewTabPill.centerYAnchor),
            previewTabDot.widthAnchor.constraint(equalToConstant: 7),
            previewTabDot.heightAnchor.constraint(equalToConstant: 7),

            previewTabLabel.leadingAnchor.constraint(equalTo: previewTabDot.trailingAnchor, constant: 6),
            previewTabLabel.trailingAnchor.constraint(equalTo: previewTabPill.trailingAnchor, constant: -10),
            previewTabLabel.centerYAnchor.constraint(equalTo: previewTabPill.centerYAnchor),

            previewMetaLabel.trailingAnchor.constraint(equalTo: previewTitleBar.trailingAnchor, constant: -12),
            previewMetaLabel.centerYAnchor.constraint(equalTo: previewTitleBar.centerYAnchor),

            previewCodeScrollView.topAnchor.constraint(equalTo: previewTitleBar.bottomAnchor),
            previewCodeScrollView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            previewCodeScrollView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            previewCodeScrollView.bottomAnchor.constraint(equalTo: previewStatusBar.topAnchor),

            previewStatusBar.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            previewStatusBar.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            previewStatusBar.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),
            previewStatusBar.heightAnchor.constraint(equalToConstant: 26),

            previewAccentBadge.leadingAnchor.constraint(equalTo: previewStatusBar.leadingAnchor, constant: 10),
            previewAccentBadge.centerYAnchor.constraint(equalTo: previewStatusBar.centerYAnchor),
            previewAccentBadge.widthAnchor.constraint(equalToConstant: 38),
            previewAccentBadge.heightAnchor.constraint(equalToConstant: 16),

            previewStatusPrimary.leadingAnchor.constraint(equalTo: previewAccentBadge.trailingAnchor, constant: 10),
            previewStatusPrimary.centerYAnchor.constraint(equalTo: previewStatusBar.centerYAnchor),

            previewStatusTertiary.trailingAnchor.constraint(equalTo: previewStatusBar.trailingAnchor, constant: -10),
            previewStatusTertiary.centerYAnchor.constraint(equalTo: previewStatusBar.centerYAnchor),
        ])
    }

    // MARK: - Live Validation & Preview

    private func handleHexInputChange(_ rawValue: String, for field: ColorField) {
        if let normalized = PhasmColorPalette.normalizeHex(rawValue) {
            currentHexValues[field] = normalized
            invalidFields.remove(field)
            if let row = fieldRows[field] {
                updateFieldRowVisuals(row, isValid: true)
            }
            refreshPreview()
        } else {
            invalidFields.insert(field)
            if let row = fieldRows[field] {
                updateFieldRowVisuals(row, isValid: false)
            }
        }
        updateFooterStatus()
        updateApplyButtonState()
    }

    private func refreshValidationAndPreview() {
        invalidFields.removeAll()
        for field in ColorField.allCases {
            guard let row = fieldRows[field] else { continue }
            if let normalized = PhasmColorPalette.normalizeHex(row.textField.stringValue) {
                currentHexValues[field] = normalized
                updateFieldRowVisuals(row, isValid: true)
            } else {
                invalidFields.insert(field)
                updateFieldRowVisuals(row, isValid: false)
            }
        }
        refreshPreview()
        updateFooterStatus()
        updateApplyButtonState()
    }

    private func updateFieldRowVisuals(_ row: FieldRow, isValid: Bool) {
        let hex = currentHexValues[row.field] ?? "#000000"
        if isValid, let color = NSColor.phasmHex(hex) {
            row.swatch.layer?.backgroundColor = color.cgColor
            row.swatch.layer?.borderColor = PhasmColors.panelBorder.resolvedCGColor(in: rootView)
            row.textField.layer?.borderWidth = 0
            row.textField.layer?.borderColor = nil
            row.statusDot.isHidden = true
        } else {
            row.swatch.layer?.backgroundColor = NSColor.clear.cgColor
            row.swatch.layer?.borderColor = NSColor.systemRed.cgColor
            row.textField.layer?.borderWidth = 1.5
            row.textField.layer?.borderColor = NSColor.systemRed.cgColor
            row.statusDot.layer?.backgroundColor = NSColor.systemRed.cgColor
            row.statusDot.isHidden = false
        }
    }

    private func updateFooterStatus() {
        let trimmedName = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty {
            footerStatusLabel.stringValue = "Enter a theme name"
            footerStatusLabel.textColor = .systemRed
        } else if !invalidFields.isEmpty {
            let count = invalidFields.count
            footerStatusLabel.stringValue = count == 1
                ? "1 color has an invalid HEX value (use #RRGGBB)"
                : "\(count) colors have invalid HEX values (use #RRGGBB)"
            footerStatusLabel.textColor = .systemRed
        } else {
            footerStatusLabel.stringValue = "Saves to ~/.config/phasm/config.toml"
            footerStatusLabel.textColor = PhasmColors.textTertiary
        }
    }

    private func updateApplyButtonState() {
        let trimmedName = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        applyButton.isEnabled = !trimmedName.isEmpty && invalidFields.isEmpty
    }

    private func color(for field: ColorField) -> NSColor {
        if let hex = currentHexValues[field], let color = NSColor.phasmHex(hex) {
            return color
        }
        return .white
    }

    private func refreshPreview() {
        let bgHex = currentHexValues[.background] ?? "#141416"
        let appearance = PhasmColorPalette.inferredAppearance(forBackgroundHex: bgHex)
        appearanceBadge.stringValue = appearance == .dark ? "Dark" : "Light"

        let bg = color(for: .background)
        let elevated = color(for: .elevatedBackground)
        let fg = color(for: .foreground)
        let secondary = color(for: .secondaryForeground)
        let tertiary = color(for: .tertiaryForeground)
        let accent = color(for: .accent)
        let selection = color(for: .selectionBackground)
        let cursor = color(for: .cursor)

        previewContainer.layer?.backgroundColor = bg.cgColor
        previewTitleBar.layer?.backgroundColor = elevated.cgColor
        previewTabPill.layer?.backgroundColor = bg.cgColor
        previewTabDot.layer?.backgroundColor = accent.cgColor
        previewTabLabel.textColor = fg
        previewMetaLabel.textColor = secondary

        previewCodeScrollView.backgroundColor = bg
        previewCodeView.backgroundColor = bg

        previewStatusBar.layer?.backgroundColor = elevated.cgColor
        previewStatusPrimary.textColor = secondary
        previewStatusTertiary.textColor = tertiary
        previewAccentBadge.layer?.backgroundColor = accent.cgColor
        previewAccentBadge.textColor = PhasmColorPalette.inferredAppearance(forBackgroundHex: currentHexValues[.accent] ?? "#4e8ef7") == .dark ? .white : .black

        let attributed = buildPreviewCodeString(
            foreground: fg,
            selection: selection,
            cursor: cursor,
            keyword: color(for: .keyword),
            string: color(for: .string),
            comment: color(for: .comment),
            number: color(for: .number),
            type: color(for: .type),
            function: color(for: .function),
            property: color(for: .property),
            constant: color(for: .constant),
            punctuation: color(for: .punctuation)
        )
        previewCodeView.textStorage?.setAttributedString(attributed)
    }

    private func buildPreviewCodeString(
        foreground: NSColor,
        selection: NSColor,
        cursor: NSColor,
        keyword: NSColor,
        string: NSColor,
        comment: NSColor,
        number: NSColor,
        type: NSColor,
        function: NSColor,
        property: NSColor,
        constant: NSColor,
        punctuation: NSColor
    ) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4

        let result = NSMutableAttributedString()

        func append(_ text: String, color: NSColor, background: NSColor? = nil) {
            var attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph,
            ]
            if let background {
                attrs[.backgroundColor] = background
            }
            result.append(NSAttributedString(string: text, attributes: attrs))
        }

        // Line 1: comment
        append("// Live preview of your custom Phasm theme\n", color: comment)

        // Line 2: import Foundation
        append("import ", color: keyword)
        append("Foundation\n\n", color: type)

        // Line 4: struct ThemePreview {
        append("struct ", color: keyword)
        append("ThemePreview ", color: type)
        append("{\n", color: punctuation)

        // Line 5: static let maxChannels: Int = 255
        append("    ", color: foreground)
        append("static let ", color: keyword)
        append("maxChannels", color: constant)
        append(": ", color: punctuation)
        append("Int ", color: type)
        append("= ", color: punctuation)
        append("255\n", color: number)

        // Line 6: let name: String
        append("    ", color: foreground)
        append("let ", color: keyword)
        append("name", color: property)
        append(": ", color: punctuation)
        append("String\n", color: type)

        // Line 7: var opacity: Double = 0.85
        append("    ", color: foreground)
        append("var ", color: keyword)
        append("opacity", color: property)
        append(": ", color: punctuation)
        append("Double ", color: type)
        append("= ", color: punctuation)
        append("0.85\n\n", color: number)

        // Line 9 (highlighted with selection + cursor)
        append("    ", color: foreground, background: selection)
        append("func ", color: keyword, background: selection)
        append("render", color: function, background: selection)
        append("(", color: punctuation, background: selection)
        append("enabled", color: foreground, background: selection)
        append(": ", color: punctuation, background: selection)
        append("Bool ", color: type, background: selection)
        append("= ", color: punctuation, background: selection)
        append("true", color: constant, background: selection)
        append(") -> ", color: punctuation, background: selection)
        append("String", color: type, background: selection)
        append(" ", color: foreground, background: selection)
        append("▎", color: cursor, background: selection)
        append(" {\n", color: punctuation)

        // Line 10: guard enabled else { return "disabled" }
        append("        ", color: foreground)
        append("guard ", color: keyword)
        append("enabled ", color: foreground)
        append("else ", color: keyword)
        append("{ ", color: punctuation)
        append("return ", color: keyword)
        append("\"disabled\" ", color: string)
        append("}\n", color: punctuation)

        // Line 11: let label = formatHex(self.name, alpha: 42)
        append("        ", color: foreground)
        append("let ", color: keyword)
        append("label ", color: foreground)
        append("= ", color: punctuation)
        append("formatHex", color: function)
        append("(", color: punctuation)
        append("self", color: keyword)
        append(".", color: punctuation)
        append("name", color: property)
        append(", ", color: punctuation)
        append("alpha", color: property)
        append(": ", color: punctuation)
        append("42", color: number)
        append(")\n", color: punctuation)

        // Line 12: return "Phasm: \(label)"
        append("        ", color: foreground)
        append("return ", color: keyword)
        append("\"Phasm: ", color: string)
        append("\\(", color: punctuation)
        append("label", color: foreground)
        append(")", color: punctuation)
        append("\"\n", color: string)

        // Line 13-14: closing braces
        append("    ", color: foreground)
        append("}\n", color: punctuation)
        append("}", color: punctuation)

        return result
    }

    private static func sanitizedThemeName(_ raw: String) -> String {
        raw.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func buildPalette() -> PhasmColorPalette? {
        let trimmedName = Self.sanitizedThemeName(nameField.stringValue)
        guard !trimmedName.isEmpty, invalidFields.isEmpty else { return nil }

        let resolvedID: String
        if let existingCustomID,
           trimmedName.caseInsensitiveCompare(initialName) == .orderedSame {
            resolvedID = existingCustomID
        } else {
            var slug = AgentPreset.makeID(from: trimmedName)
            if slug.isEmpty {
                slug = "custom"
            }
            let reserved: Set<String> = ["system", "dark", "light", "ghostty"]
            if reserved.contains(slug) {
                slug = "\(slug)-custom"
            }
            resolvedID = slug
        }

        let bgHex = currentHexValues[.background] ?? "#141416"
        let appearance = PhasmColorPalette.inferredAppearance(forBackgroundHex: bgHex)

        return PhasmColorPalette(
            id: resolvedID,
            name: trimmedName,
            appearance: appearance,
            background: bgHex,
            elevatedBackground: currentHexValues[.elevatedBackground] ?? bgHex,
            foreground: currentHexValues[.foreground] ?? "#f2f2f5",
            secondaryForeground: currentHexValues[.secondaryForeground] ?? "#8e9098",
            tertiaryForeground: currentHexValues[.tertiaryForeground] ?? "#5e6068",
            accent: currentHexValues[.accent] ?? "#4e8ef7",
            selectionBackground: currentHexValues[.selectionBackground] ?? "#243655",
            cursor: currentHexValues[.cursor] ?? "#f2f2f5",
            keyword: currentHexValues[.keyword] ?? "#e06c75",
            string: currentHexValues[.string] ?? "#e5c07b",
            comment: currentHexValues[.comment] ?? "#676f7d",
            number: currentHexValues[.number] ?? "#c678dd",
            type: currentHexValues[.type] ?? "#56b6c2",
            function: currentHexValues[.function] ?? "#98c379",
            property: currentHexValues[.property] ?? "#61afef",
            constant: currentHexValues[.constant] ?? "#c678dd",
            punctuation: currentHexValues[.punctuation] ?? "#abb2bf"
        )
    }
}

@MainActor
private final class CustomThemeWindow: NSWindow {
    var onEscape: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

@MainActor
private final class CustomThemeRootView: NSView, PhasmThemeRefreshable {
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
private final class FlippedStackContainerView: NSView {
    override var isFlipped: Bool { true }
}

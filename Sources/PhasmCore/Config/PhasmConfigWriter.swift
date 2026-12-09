import Foundation

public enum PhasmConfigWriter: Sendable {
    public struct EditableSettings: Sendable, Equatable {
        public var theme: PhasmTheme
        public var editorFontName: String
        public var editorFontSize: Double
        public var terminalFontName: String?
        public var terminalFontSize: Double?
        public var tabWidth: Int
        public var tabLimit: Int
        public var formatOnSave: Bool
        public var enableAgentControl: Bool
        public var restoreTerminals: Bool
        public var checkForUpdatesAutomatically: Bool
        public var pinImportantNotifications: Bool
        public var showPromptButton: Bool
        public var gitStagingMode: GitStagingMode

        public init(
            theme: PhasmTheme = .system,
            editorFontName: String = "SFMono-Regular",
            editorFontSize: Double = 13,
            terminalFontName: String? = nil,
            terminalFontSize: Double? = nil,
            tabWidth: Int = 4,
            tabLimit: Int = 10,
            formatOnSave: Bool = true,
            enableAgentControl: Bool = false,
            restoreTerminals: Bool = false,
            checkForUpdatesAutomatically: Bool = true,
            pinImportantNotifications: Bool = true,
            showPromptButton: Bool = true,
            gitStagingMode: GitStagingMode = .multiFile
        ) {
            self.theme = theme
            self.editorFontName = editorFontName
            self.editorFontSize = editorFontSize
            self.terminalFontName = terminalFontName
            self.terminalFontSize = terminalFontSize
            self.tabWidth = tabWidth
            self.tabLimit = tabLimit
            self.formatOnSave = formatOnSave
            self.enableAgentControl = enableAgentControl
            self.restoreTerminals = restoreTerminals
            self.checkForUpdatesAutomatically = checkForUpdatesAutomatically
            self.pinImportantNotifications = pinImportantNotifications
            self.showPromptButton = showPromptButton
            self.gitStagingMode = gitStagingMode
        }

        public init(config: PhasmConfig) {
            self.theme = config.theme
            self.editorFontName = config.editorFontName
            self.editorFontSize = config.editorFontSize
            self.terminalFontName = config.terminalFontName
            self.terminalFontSize = config.terminalFontSize
            self.tabWidth = config.tabWidth
            self.tabLimit = config.tabLimit
            self.formatOnSave = config.formatOnSave
            self.enableAgentControl = config.enableAgentControl
            self.restoreTerminals = config.restoreTerminals
            self.checkForUpdatesAutomatically = config.checkForUpdatesAutomatically
            self.pinImportantNotifications = config.pinImportantNotifications
            self.showPromptButton = config.showPromptButton
            self.gitStagingMode = config.gitStagingMode
        }
    }

    public static func updateGlobalSettings(
        _ settings: EditableSettings,
        at url: URL = PhasmConfigLoader.defaultGlobalConfigURL
    ) throws {
        let existing = try readExistingConfig(at: url)
        let updated = updatingSettings(settings, in: existing)
        try writeAtomically(updated, to: url)
    }

    public static func updateGlobalAgents(
        _ agents: [AgentPreset],
        at url: URL = PhasmConfigLoader.defaultGlobalConfigURL
    ) throws {
        let existing = try readExistingConfig(at: url)
        let updated = updatingAgents(agents, in: existing)
        try writeAtomically(updated, to: url)
    }

    public static func saveCustomTheme(
        _ palette: PhasmColorPalette,
        selectAsActive: Bool = true,
        at url: URL = PhasmConfigLoader.defaultGlobalConfigURL
    ) throws {
        let existing = try readExistingConfig(at: url)
        let updated = savingCustomTheme(palette, selectAsActive: selectAsActive, in: existing)
        try writeAtomically(updated, to: url)
    }

    private static func readExistingConfig(at url: URL) throws -> String {
        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return ""
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
            return ""
        }
    }

    @discardableResult
    public static func ensureGlobalConfigFile(
        at url: URL = PhasmConfigLoader.defaultGlobalConfigURL,
        defaults: PhasmConfig = PhasmConfig()
    ) throws -> URL {
        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        let content = renderStarterConfig(EditableSettings(config: defaults))
        try writeAtomically(content, to: url)
        return url
    }

    // MARK: - TOML Transformation

    private static func renderStarterConfig(_ settings: EditableSettings) -> String {
        var lines = ["# Phasm global configuration"]
        for (_, canonicalKey, formattedValue) in orderedEntries(for: settings) {
            guard let formattedValue else { continue }
            lines.append("\(canonicalKey) = \(formattedValue)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func orderedEntries(
        for settings: EditableSettings
    ) -> [(normalizedKey: String, canonicalKey: String, value: String?)] {
        let terminalFontValue: String? = settings.terminalFontName
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : quoteTOMLString($0) }
        let terminalFontSizeValue: String? = settings.terminalFontSize
            .flatMap { ($0.isFinite && $0 > 0) ? formatNumber(min(32, max(9, $0))) : nil }

        return [
            ("theme", "theme", quoteTOMLString(settings.theme.rawValue)),
            ("editorfontname", "editor_font_name", quoteTOMLString(settings.editorFontName)),
            ("editorfontsize", "editor_font_size", formatNumber(settings.editorFontSize)),
            ("terminalfontname", "terminal_font_name", terminalFontValue),
            ("terminalfontsize", "terminal_font_size", terminalFontSizeValue),
            ("tabwidth", "tab_width", String(settings.tabWidth)),
            ("tablimit", "tab_limit", String(settings.tabLimit)),
            ("formatonsave", "format_on_save", settings.formatOnSave ? "true" : "false"),
            ("enableagentcontrol", "enable_agent_control", settings.enableAgentControl ? "true" : "false"),
            ("restoreterminals", "restore_terminals", settings.restoreTerminals ? "true" : "false"),
            ("checkforupdatesautomatically", "check_for_updates_automatically", settings.checkForUpdatesAutomatically ? "true" : "false"),
            ("pinimportantnotifications", "pin_important_notifications", settings.pinImportantNotifications ? "true" : "false"),
            ("showpromptbutton", "show_prompt_button", settings.showPromptButton ? "true" : "false"),
            ("gitstagingmode", "git_staging_mode", quoteTOMLString(settings.gitStagingMode.rawValue)),
        ]
    }

    private static func updatingSettings(_ settings: EditableSettings, in source: String) -> String {
        updatingTopLevelEntries(orderedEntries(for: settings), in: source)
    }

    private static func updatingAgents(_ agents: [AgentPreset], in source: String) -> String {
        var lines = splitLines(source)
        var currentSection = ""
        var currentArrayTable: String?
        var inAgentEnvSubtable = false
        var bracketDepth = 0
        var braceDepth = 0

        var agentBlockRanges: [ClosedRange<Int>] = []
        var activeBlockStart: Int?
        var activeBlockLastCodeLine: Int?

        func closeActiveBlockIfNeeded() {
            if let start = activeBlockStart, let end = activeBlockLastCodeLine {
                agentBlockRanges.append(start...end)
            }
            activeBlockStart = nil
            activeBlockLastCodeLine = nil
        }

        for index in lines.indices {
            let line = lines[index]
            let (code, _) = splitCodeAndComment(line)
            let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)

            if bracketDepth > 0 || braceDepth > 0 {
                updateDelimiterDepth(code, bracketDepth: &bracketDepth, braceDepth: &braceDepth)
                if activeBlockStart != nil && !trimmed.isEmpty {
                    activeBlockLastCodeLine = index
                }
                continue
            }

            if trimmed.isEmpty {
                continue
            }

            if let header = parseHeader(trimmed) {
                switch header {
                case .array(let name):
                    let normalized = normalizeIdentifier(name)
                    if normalized == "agents" {
                        if activeBlockStart == nil {
                            activeBlockStart = index
                        }
                        activeBlockLastCodeLine = index
                    } else {
                        closeActiveBlockIfNeeded()
                    }
                case .table(let name):
                    let normalized = normalizeIdentifier(name)
                    if normalized == "agents.env", currentArrayTable == "agents" {
                        activeBlockLastCodeLine = index
                    } else {
                        closeActiveBlockIfNeeded()
                    }
                }
                applyHeader(
                    header,
                    currentSection: &currentSection,
                    currentArrayTable: &currentArrayTable,
                    inAgentEnvSubtable: &inAgentEnvSubtable
                )
                continue
            }

            if let eqIndex = findAssignmentEquals(in: code) {
                let valuePart = String(code[code.index(after: eqIndex)...])
                updateDelimiterDepth(valuePart, bracketDepth: &bracketDepth, braceDepth: &braceDepth)
            }

            if activeBlockStart != nil {
                activeBlockLastCodeLine = index
            }
        }
        closeActiveBlockIfNeeded()

        let renderedAgentLines = renderAgents(agents)

        if agentBlockRanges.isEmpty {
            guard !renderedAgentLines.isEmpty else {
                return source.isEmpty ? "" : finalizeLines(lines)
            }
            while let last = lines.last, last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.removeLast()
            }
            if !lines.isEmpty {
                lines.append("")
            }
            lines.append(contentsOf: renderedAgentLines)
            return finalizeLines(lines)
        }

        let insertionIndex = agentBlockRanges[0].lowerBound
        for range in agentBlockRanges.reversed() {
            lines.removeSubrange(range)
        }

        if !renderedAgentLines.isEmpty {
            let safeIndex = min(insertionIndex, lines.count)
            lines.insert(contentsOf: renderedAgentLines, at: safeIndex)
        }

        lines = collapseExcessiveBlankLines(lines)
        return finalizeLines(lines)
    }

    private static func renderAgents(_ agents: [AgentPreset]) -> [String] {
        var result: [String] = []
        for (idx, agent) in agents.enumerated() {
            if idx > 0 {
                result.append("")
            }
            result.append("[[agents]]")
            let trimmedID = agent.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let derivedID = AgentPreset.makeID(from: agent.name)
            if !trimmedID.isEmpty, trimmedID != derivedID {
                result.append("id = \(quoteTOMLString(trimmedID))")
            }
            result.append("name = \(quoteTOMLString(agent.name))")
            result.append("command = \(quoteTOMLString(agent.command))")

            if let installHooks = agent.installHooksCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
               !installHooks.isEmpty {
                result.append("install_hooks = \(quoteTOMLString(installHooks))")
            }
            if let uninstallHooks = agent.uninstallHooksCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
               !uninstallHooks.isEmpty {
                result.append("uninstall_hooks = \(quoteTOMLString(uninstallHooks))")
            }
            if !agent.env.isEmpty {
                result.append("[agents.env]")
                for key in agent.env.keys.sorted() {
                    if let value = agent.env[key] {
                        result.append("\(formatTOMLKey(key)) = \(quoteTOMLString(value))")
                    }
                }
            }
        }
        return result
    }

    private struct ThemeBlock {
        var start: Int
        var end: Int
        var explicitID: String?
        var explicitName: String?

        var resolvedID: String? {
            if let explicitID, !explicitID.isEmpty {
                return explicitID
            }
            if let explicitName, !explicitName.isEmpty {
                return AgentPreset.makeID(from: explicitName)
            }
            return nil
        }
    }

    private static func savingCustomTheme(
        _ palette: PhasmColorPalette,
        selectAsActive: Bool,
        in source: String
    ) -> String {
        var updated = upsertingTheme(palette, in: source)
        if selectAsActive {
            updated = updatingTopLevelEntries(
                [(normalizedKey: "theme", canonicalKey: "theme", value: quoteTOMLString(palette.id))],
                in: updated
            )
        }
        return updated
    }

    private static func upsertingTheme(_ palette: PhasmColorPalette, in source: String) -> String {
        var lines = splitLines(source)
        var currentSection = ""
        var currentArrayTable: String?
        var inAgentEnvSubtable = false
        var bracketDepth = 0
        var braceDepth = 0

        var themeBlocks: [ThemeBlock] = []
        var activeBlock: ThemeBlock?

        func closeActiveBlockIfNeeded() {
            if let block = activeBlock {
                themeBlocks.append(block)
                activeBlock = nil
            }
        }

        for index in lines.indices {
            let line = lines[index]
            let (code, _) = splitCodeAndComment(line)
            let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)

            if bracketDepth > 0 || braceDepth > 0 {
                updateDelimiterDepth(code, bracketDepth: &bracketDepth, braceDepth: &braceDepth)
                if activeBlock != nil && !trimmed.isEmpty {
                    activeBlock?.end = index
                }
                continue
            }

            if trimmed.isEmpty {
                continue
            }

            if let header = parseHeader(trimmed) {
                closeActiveBlockIfNeeded()
                if case .array(let name) = header, normalizeIdentifier(name) == "themes" {
                    activeBlock = ThemeBlock(start: index, end: index)
                }
                applyHeader(
                    header,
                    currentSection: &currentSection,
                    currentArrayTable: &currentArrayTable,
                    inAgentEnvSubtable: &inAgentEnvSubtable
                )
                continue
            }

            if let eqIndex = findAssignmentEquals(in: code) {
                let rawKeyPart = String(code[..<eqIndex])
                let rawKeyTrimmed = rawKeyPart.trimmingCharacters(in: .whitespacesAndNewlines)
                let unquotedKey = unquoteKey(rawKeyTrimmed)
                let valuePart = String(code[code.index(after: eqIndex)...])
                updateDelimiterDepth(valuePart, bracketDepth: &bracketDepth, braceDepth: &braceDepth)

                if activeBlock != nil {
                    activeBlock?.end = index
                    let normalizedKey = normalizeIdentifier(unquotedKey)
                    if normalizedKey == "id",
                       let parsed = PhasmConfigLoader.parseString(valuePart.trimmingCharacters(in: .whitespacesAndNewlines))?
                           .trimmingCharacters(in: .whitespacesAndNewlines),
                       !parsed.isEmpty {
                        activeBlock?.explicitID = parsed
                    } else if normalizedKey == "name",
                              let parsed = PhasmConfigLoader.parseString(valuePart.trimmingCharacters(in: .whitespacesAndNewlines))?
                                  .trimmingCharacters(in: .whitespacesAndNewlines),
                              !parsed.isEmpty {
                        activeBlock?.explicitName = parsed
                    }
                }
            } else if activeBlock != nil {
                activeBlock?.end = index
            }
        }
        closeActiveBlockIfNeeded()

        let renderedThemeLines = renderTheme(palette)
        let matchingBlocks = themeBlocks.filter { block in
            guard let resolvedID = block.resolvedID else { return false }
            return resolvedID.caseInsensitiveCompare(palette.id) == .orderedSame
        }

        if matchingBlocks.isEmpty {
            while let last = lines.last, last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.removeLast()
            }
            if !lines.isEmpty {
                lines.append("")
            }
            lines.append(contentsOf: renderedThemeLines)
            return finalizeLines(lines)
        }

        let insertionIndex = matchingBlocks[0].start
        for block in matchingBlocks.reversed() {
            lines.removeSubrange(block.start...block.end)
        }

        let safeIndex = min(insertionIndex, lines.count)
        lines.insert(contentsOf: renderedThemeLines, at: safeIndex)
        lines = collapseExcessiveBlankLines(lines)
        return finalizeLines(lines)
    }

    private static func updatingTopLevelEntries(
        _ entries: [(normalizedKey: String, canonicalKey: String, value: String?)],
        in source: String
    ) -> String {
        let valuesByNormalizedKey = Dictionary(
            uniqueKeysWithValues: entries.map { ($0.normalizedKey, $0.value) }
        )

        var lines = splitLines(source)
        var currentSection = ""
        var currentArrayTable: String?
        var inAgentEnvSubtable = false
        var bracketDepth = 0
        var braceDepth = 0

        var firstHeaderIndex: Int?
        var lastTopLevelAssignmentEndIndex: Int?
        var inTopLevelMultilineAssignment = false
        var updatedKeys = Set<String>()
        var indicesToRemove = Set<Int>()

        for index in lines.indices {
            let line = lines[index]
            let (code, comment) = splitCodeAndComment(line)
            let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)

            if bracketDepth > 0 || braceDepth > 0 {
                updateDelimiterDepth(code, bracketDepth: &bracketDepth, braceDepth: &braceDepth)
                if inTopLevelMultilineAssignment, bracketDepth == 0, braceDepth == 0 {
                    lastTopLevelAssignmentEndIndex = index
                    inTopLevelMultilineAssignment = false
                }
                continue
            }

            if trimmed.isEmpty {
                continue
            }

            if let header = parseHeader(trimmed) {
                if firstHeaderIndex == nil {
                    firstHeaderIndex = index
                }
                applyHeader(
                    header,
                    currentSection: &currentSection,
                    currentArrayTable: &currentArrayTable,
                    inAgentEnvSubtable: &inAgentEnvSubtable
                )
                continue
            }

            if let eqIndex = findAssignmentEquals(in: code) {
                let rawKeyPart = String(code[..<eqIndex])
                let rawKeyTrimmed = rawKeyPart.trimmingCharacters(in: .whitespacesAndNewlines)
                let unquotedKey = unquoteKey(rawKeyTrimmed)
                let valuePart = String(code[code.index(after: eqIndex)...])

                updateDelimiterDepth(valuePart, bracketDepth: &bracketDepth, braceDepth: &braceDepth)

                var removedThisLine = false
                if currentArrayTable == nil && !inAgentEnvSubtable && !unquotedKey.isEmpty {
                    let normalized = normalizeKey(section: currentSection, key: unquotedKey)
                    if let entryValue = valuesByNormalizedKey[normalized], bracketDepth == 0, braceDepth == 0 {
                        if let newValue = entryValue {
                            lines[index] = rebuildAssignmentLine(
                                originalLine: line,
                                rawKeyTrimmed: rawKeyTrimmed,
                                newValue: newValue,
                                comment: comment
                            )
                        } else {
                            indicesToRemove.insert(index)
                            removedThisLine = true
                        }
                        updatedKeys.insert(normalized)
                    }
                }

                let isTopLevel = firstHeaderIndex == nil && currentArrayTable == nil && currentSection.isEmpty
                if isTopLevel && !removedThisLine {
                    if bracketDepth == 0 && braceDepth == 0 {
                        lastTopLevelAssignmentEndIndex = index
                    } else {
                        inTopLevelMultilineAssignment = true
                    }
                }
            }
        }

        if !indicesToRemove.isEmpty {
            for index in indicesToRemove.sorted(by: >) {
                lines.remove(at: index)
            }
            if let lastIdx = lastTopLevelAssignmentEndIndex {
                let removedBefore = indicesToRemove.filter { $0 < lastIdx }.count
                lastTopLevelAssignmentEndIndex = lastIdx - removedBefore
            }
        }

        let missingLines = entries
            .compactMap { entry -> String? in
                guard !updatedKeys.contains(entry.normalizedKey),
                      let value = entry.value else {
                    return nil
                }
                return "\(entry.canonicalKey) = \(value)"
            }

        if !missingLines.isEmpty {
            if let insertAfter = lastTopLevelAssignmentEndIndex {
                lines.insert(contentsOf: missingLines, at: insertAfter + 1)
            } else if firstHeaderIndex != nil {
                var prefix = missingLines
                prefix.append("")
                lines.insert(contentsOf: prefix, at: 0)
            } else {
                while let last = lines.last, last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    lines.removeLast()
                }
                lines.append(contentsOf: missingLines)
            }
        }

        return finalizeLines(lines)
    }

    private static func renderTheme(_ palette: PhasmColorPalette) -> [String] {
        var result: [String] = [
            "[[themes]]",
            "id = \(quoteTOMLString(palette.id))",
            "name = \(quoteTOMLString(palette.name))",
            "appearance = \(quoteTOMLString(palette.appearance.rawValue))",
            "background = \(quoteTOMLString(palette.background))",
            "elevated_background = \(quoteTOMLString(palette.elevatedBackground))",
            "foreground = \(quoteTOMLString(palette.foreground))",
            "secondary_foreground = \(quoteTOMLString(palette.secondaryForeground))",
            "tertiary_foreground = \(quoteTOMLString(palette.tertiaryForeground))",
            "accent = \(quoteTOMLString(palette.accent))",
            "selection_background = \(quoteTOMLString(palette.selectionBackground))",
            "cursor = \(quoteTOMLString(palette.cursor))",
            "keyword = \(quoteTOMLString(palette.keyword))",
            "string = \(quoteTOMLString(palette.string))",
            "comment = \(quoteTOMLString(palette.comment))",
            "number = \(quoteTOMLString(palette.number))",
            "type = \(quoteTOMLString(palette.type))",
            "function = \(quoteTOMLString(palette.function))",
            "property = \(quoteTOMLString(palette.property))",
            "constant = \(quoteTOMLString(palette.constant))",
            "punctuation = \(quoteTOMLString(palette.punctuation))",
        ]
        if !palette.ansiPalette.isEmpty {
            let quoted = palette.ansiPalette.map { quoteTOMLString($0) }.joined(separator: ", ")
            result.append("ansi_palette = [\(quoted)]")
        }
        return result
    }

    // MARK: - TOML Helpers

    private enum Header {
        case array(String)
        case table(String)
    }

    private static func parseHeader(_ trimmedCode: String) -> Header? {
        if trimmedCode.hasPrefix("[[") && trimmedCode.hasSuffix("]]") && !trimmedCode.contains("=") {
            let inner = trimmedCode.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespacesAndNewlines)
            return .array(inner)
        }
        if trimmedCode.hasPrefix("[") && trimmedCode.hasSuffix("]") && !trimmedCode.contains("=") {
            let inner = trimmedCode.dropFirst().dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
            return .table(inner)
        }
        return nil
    }

    private static func applyHeader(
        _ header: Header,
        currentSection: inout String,
        currentArrayTable: inout String?,
        inAgentEnvSubtable: inout Bool
    ) {
        switch header {
        case .array(let inner):
            currentSection = ""
            inAgentEnvSubtable = false
            currentArrayTable = normalizeIdentifier(inner)
        case .table(let inner):
            let normalized = normalizeIdentifier(inner)
            if normalized == "agents.env", currentArrayTable == "agents" {
                inAgentEnvSubtable = true
            } else {
                inAgentEnvSubtable = false
                currentArrayTable = nil
                currentSection = inner
            }
        }
    }

    private static func normalizeIdentifier(_ value: String) -> String {
        value.replacingOccurrences(of: "_", with: "").lowercased()
    }

    private static func normalizeKey(section: String, key: String) -> String {
        let cleanKey = normalizeIdentifier(key)
        let cleanSection = normalizeIdentifier(section)

        if cleanSection.isEmpty {
            if cleanKey == "enablenotifications" {
                return "pinimportantnotifications"
            }
            return cleanKey
        }
        if cleanSection == "editor" {
            switch cleanKey {
            case "fontname": return "editorfontname"
            case "fontsize": return "editorfontsize"
            default: return cleanKey
            }
        }
        if cleanSection == "terminal" {
            switch cleanKey {
            case "fontname": return "terminalfontname"
            case "fontsize": return "terminalfontsize"
            default: return cleanKey
            }
        }
        if cleanSection == "layout" || cleanSection == "ui" || cleanSection == "sidebar" {
            switch cleanKey {
            case "leftwidth": return "leftsidebarwidth"
            case "rightwidth": return "rightterminalwidth"
            default: return cleanKey
            }
        }
        if cleanSection == "features" || cleanSection == "experimental" {
            switch cleanKey {
            case "agentcontrol", "enableagentcontrol": return "enableagentcontrol"
            case "notifications", "enablenotifications", "pinimportantnotifications": return "pinimportantnotifications"
            default: return cleanKey
            }
        }
        if cleanSection == "notifications" {
            switch cleanKey {
            case "enabled", "enable", "enablenotifications", "pinimportant", "pinimportantnotifications": return "pinimportantnotifications"
            default: return cleanKey
            }
        }
        if cleanSection == "git" {
            switch cleanKey {
            case "stagingmode": return "gitstagingmode"
            default: return cleanKey
            }
        }
        return cleanKey
    }

    private static func rebuildAssignmentLine(
        originalLine: String,
        rawKeyTrimmed: String,
        newValue: String,
        comment: String
    ) -> String {
        let indent = String(originalLine.prefix(while: { $0 == " " || $0 == "\t" }))
        if comment.isEmpty {
            return "\(indent)\(rawKeyTrimmed) = \(newValue)"
        }
        return "\(indent)\(rawKeyTrimmed) = \(newValue) \(comment)"
    }

    private static func splitCodeAndComment(_ line: String) -> (code: String, comment: String) {
        var inDoubleQuote = false
        var inSingleQuote = false
        var escaped = false

        for index in line.indices {
            let ch = line[index]
            if inDoubleQuote {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDoubleQuote = false
                }
            } else if inSingleQuote {
                if ch == "'" {
                    inSingleQuote = false
                }
            } else if ch == "#" {
                return (String(line[..<index]), String(line[index...]))
            } else if ch == "\"" {
                inDoubleQuote = true
            } else if ch == "'" {
                inSingleQuote = true
            }
        }
        return (line, "")
    }

    private static func findAssignmentEquals(in code: String) -> String.Index? {
        var inDoubleQuote = false
        var inSingleQuote = false
        var escaped = false

        for index in code.indices {
            let ch = code[index]
            if inDoubleQuote {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDoubleQuote = false
                }
            } else if inSingleQuote {
                if ch == "'" {
                    inSingleQuote = false
                }
            } else if ch == "\"" {
                inDoubleQuote = true
            } else if ch == "'" {
                inSingleQuote = true
            } else if ch == "=" {
                return index
            }
        }
        return nil
    }

    private static func updateDelimiterDepth(
        _ code: String,
        bracketDepth: inout Int,
        braceDepth: inout Int
    ) {
        var inDoubleQuote = false
        var inSingleQuote = false
        var escaped = false

        for ch in code {
            if inDoubleQuote {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDoubleQuote = false
                }
            } else if inSingleQuote {
                if ch == "'" {
                    inSingleQuote = false
                }
            } else {
                switch ch {
                case "\"": inDoubleQuote = true
                case "'": inSingleQuote = true
                case "[": bracketDepth += 1
                case "]": bracketDepth = max(0, bracketDepth - 1)
                case "{": braceDepth += 1
                case "}": braceDepth = max(0, braceDepth - 1)
                default: break
                }
            }
        }
    }

    private static func unquoteKey(_ raw: String) -> String {
        PhasmConfigLoader.parseString(raw) ?? raw
    }

    private static func formatNumber(_ value: Double) -> String {
        if value.isFinite,
           value.rounded() == value,
           value >= Double(Int.min),
           value <= Double(Int.max) {
            return String(Int(value))
        }
        return String(value)
    }

    private static func quoteTOMLString(_ value: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(value.unicodeScalars.count + 2)
        escaped.append("\"")
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\": escaped.append("\\\\")
            case "\"": escaped.append("\\\"")
            case "\n": escaped.append("\\n")
            case "\r": escaped.append("\\r")
            case "\t": escaped.append("\\t")
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    continue
                }
                escaped.unicodeScalars.append(scalar)
            }
        }
        escaped.append("\"")
        return escaped
    }

    private static func formatTOMLKey(_ key: String) -> String {
        let isBareKey = !key.isEmpty && key.unicodeScalars.allSatisfy { scalar in
            (scalar >= "A" && scalar <= "Z")
                || (scalar >= "a" && scalar <= "z")
                || (scalar >= "0" && scalar <= "9")
                || scalar == "_"
                || scalar == "-"
        }
        return isBareKey ? key : quoteTOMLString(key)
    }

    private static func splitLines(_ source: String) -> [String] {
        guard !source.isEmpty else { return [] }
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" {
            lines.removeLast()
        }
        return lines
    }

    private static func collapseExcessiveBlankLines(_ lines: [String]) -> [String] {
        var result: [String] = []
        var previousWasBlank = false
        for line in lines {
            let isBlank = line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if isBlank {
                if !previousWasBlank && !result.isEmpty {
                    result.append("")
                }
                previousWasBlank = true
            } else {
                result.append(line)
                previousWasBlank = false
            }
        }
        while let last = result.last, last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            result.removeLast()
        }
        return result
    }

    private static func finalizeLines(_ lines: [String]) -> String {
        var trimmed = lines
        while let last = trimmed.last, last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else { return "" }
        return trimmed.joined(separator: "\n") + "\n"
    }

    private static func writeAtomically(_ content: String, to url: URL) throws {
        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
    }
}

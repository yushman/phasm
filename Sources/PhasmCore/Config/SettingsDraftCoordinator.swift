import Foundation

public struct SettingsState: Sendable {
    public var editableSettings: PhasmConfigWriter.EditableSettings
    public var availablePalettes: [PhasmColorPalette]
    public var agents: [AgentPreset]
    public var favoriteAgentID: String?
    public var pluginHookAgents: [AgentPreset]
    public var isAgentControlEffective: Bool
    public var activeProjectConfigURL: URL?

    public init(
        editableSettings: PhasmConfigWriter.EditableSettings,
        availablePalettes: [PhasmColorPalette],
        agents: [AgentPreset],
        favoriteAgentID: String?,
        pluginHookAgents: [AgentPreset],
        isAgentControlEffective: Bool,
        activeProjectConfigURL: URL?
    ) {
        self.editableSettings = editableSettings
        self.availablePalettes = availablePalettes
        self.agents = agents
        self.favoriteAgentID = favoriteAgentID
        self.pluginHookAgents = pluginHookAgents
        self.isAgentControlEffective = isAgentControlEffective
        self.activeProjectConfigURL = activeProjectConfigURL
    }
}

public enum SettingsThemeOption: Equatable, Sendable {
    case theme(title: String, theme: PhasmTheme)
    case separator
    case customAction(title: String)
}

public struct BuiltInHookSpec: Sendable, Equatable {
    public let provider: AgentHookProvider
    public let name: String
    public let path: String
    public let isInstalled: Bool

    public init(
        provider: AgentHookProvider,
        name: String,
        path: String,
        isInstalled: Bool
    ) {
        self.provider = provider
        self.name = name
        self.path = path
        self.isInstalled = isInstalled
    }
}

public struct AgentPresetFormInput: Sendable, Equatable {
    public let name: String
    public let command: String
    public let configPath: String?
    public let sessionsPath: String?

    public init(
        name: String,
        command: String,
        configPath: String?,
        sessionsPath: String?
    ) {
        self.name = name
        self.command = command
        self.configPath = configPath
        self.sessionsPath = sessionsPath
    }
}

public struct AgentPresetFormPlaceholders: Sendable, Equatable {
    public let configPath: String
    public let sessionsPath: String

    public init(configPath: String, sessionsPath: String) {
        self.configPath = configPath
        self.sessionsPath = sessionsPath
    }
}

public enum AgentPresetFormValidator {
    public static let defaultConfigPlaceholder = "Default agent config directory"
    public static let defaultSessionsPlaceholder = "Default agent sessions directory"

    public static func canSubmit(name: String, command: String) -> Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedName.isEmpty && !trimmedCommand.isEmpty
    }

    public static func validate(
        name: String,
        command: String,
        configPath: String,
        sessionsPath: String
    ) -> AgentPresetFormInput? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedCommand.isEmpty else { return nil }
        let trimmedConfig = configPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSessions = sessionsPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return AgentPresetFormInput(
            name: trimmedName,
            command: trimmedCommand,
            configPath: trimmedConfig.isEmpty ? nil : trimmedConfig,
            sessionsPath: trimmedSessions.isEmpty ? nil : trimmedSessions
        )
    }

    public static func placeholders(name: String, command: String) -> AgentPresetFormPlaceholders {
        let kind = AgentSessionResume.detectKind(inCommand: command)
            ?? AgentSessionResume.detectKind(fromName: name, allowAliases: true)
        if let kind {
            return AgentPresetFormPlaceholders(
                configPath: AgentSessionDiscovery.defaultConfigPath(for: kind),
                sessionsPath: AgentSessionDiscovery.defaultSessionsPath(for: kind)
            )
        }
        return AgentPresetFormPlaceholders(
            configPath: defaultConfigPlaceholder,
            sessionsPath: defaultSessionsPlaceholder
        )
    }
}

public struct AgentMutationResult: Sendable, Equatable {
    public let agents: [AgentPreset]
    public let favoriteAgentID: String?
    public let clearedFavorite: Bool

    public init(agents: [AgentPreset], favoriteAgentID: String?, clearedFavorite: Bool) {
        self.agents = agents
        self.favoriteAgentID = favoriteAgentID
        self.clearedFavorite = clearedFavorite
    }
}

public struct TerminalFontSizeParseResult: Sendable, Equatable {
    public let size: Double?
    public let displayText: String
    public let stepperValue: Int
    public let shouldEmitUpdate: Bool

    public init(size: Double?, displayText: String, stepperValue: Int, shouldEmitUpdate: Bool) {
        self.size = size
        self.displayText = displayText
        self.stepperValue = stepperValue
        self.shouldEmitUpdate = shouldEmitUpdate
    }
}

public struct PluginHookRunOutcome: Sendable, Equatable {
    public let alertTitle: String
    public let alertMessage: String
    public let isError: Bool

    public init(alertTitle: String, alertMessage: String, isError: Bool) {
        self.alertTitle = alertTitle
        self.alertMessage = alertMessage
        self.isError = isError
    }
}

public enum SettingsDraftCoordinator {
    public static let commonMonospaceFonts: [String] = [
        "SFMono-Regular",
        "Menlo-Regular",
        "Monaco",
        "JetBrainsMono-Regular",
        "FiraCode-Regular",
        "MesloLGS-NF-Regular",
    ]

    public static let validTabWidths: [Int] = [2, 4, 8]
    public static let fontSizeRange: ClosedRange<Int> = 9...32
    public static let tabLimitRange: ClosedRange<Int> = 0...100
    public static let defaultTerminalFontSizeStepperValue = 13

    public static func clampFontSize(_ value: Double) -> Int {
        clampFontSize(Int(value.rounded()))
    }

    public static func clampFontSize(_ value: Int) -> Int {
        max(fontSizeRange.lowerBound, min(fontSizeRange.upperBound, value))
    }

    public static func parseFontSize(_ text: String, fallback: Double) -> Int {
        let parsed = Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
            ?? Int(fallback.rounded())
        return clampFontSize(parsed)
    }

    public static func parseTerminalFontSize(
        _ text: String,
        current: Double?
    ) -> TerminalFontSizeParseResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return TerminalFontSizeParseResult(
                size: nil,
                displayText: "",
                stepperValue: defaultTerminalFontSizeStepperValue,
                shouldEmitUpdate: current != nil
            )
        }
        guard let parsed = Double(trimmed), parsed.isFinite else {
            if let current, current > 0 {
                let clamped = clampFontSize(current)
                return TerminalFontSizeParseResult(
                    size: current,
                    displayText: String(clamped),
                    stepperValue: clamped,
                    shouldEmitUpdate: false
                )
            }
            return TerminalFontSizeParseResult(
                size: nil,
                displayText: "",
                stepperValue: defaultTerminalFontSizeStepperValue,
                shouldEmitUpdate: false
            )
        }
        if parsed <= 0 {
            return TerminalFontSizeParseResult(
                size: nil,
                displayText: "",
                stepperValue: defaultTerminalFontSizeStepperValue,
                shouldEmitUpdate: current != nil
            )
        }
        let clamped = clampFontSize(parsed)
        let nextSize = Double(clamped)
        return TerminalFontSizeParseResult(
            size: nextSize,
            displayText: String(clamped),
            stepperValue: clamped,
            shouldEmitUpdate: current != nextSize
        )
    }

    public static func clampTabLimit(_ value: Int) -> Int {
        max(tabLimitRange.lowerBound, min(tabLimitRange.upperBound, value))
    }

    public static func parseTabLimit(_ text: String, fallback: Int) -> Int {
        let parsed = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? fallback
        return clampTabLimit(parsed)
    }

    public static func tabLimitUnitLabel(for limit: Int) -> String {
        if limit == 0 {
            return "Unlimited"
        }
        return limit == 1 ? "tab" : "tabs"
    }

    public static func tabWidthSegmentIndex(for tabWidth: Int) -> Int {
        switch tabWidth {
        case 2:
            return 0
        case 8:
            return 2
        default:
            return 1
        }
    }

    public static func tabWidth(forSegmentIndex index: Int) -> Int? {
        guard validTabWidths.indices.contains(index) else { return nil }
        return validTabWidths[index]
    }

    public static func normalizeEditorFontName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func normalizeTerminalFontName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func fontOptions(currentFont: String?) -> [String] {
        var options = commonMonospaceFonts
        let trimmed = currentFont?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty, !options.contains(trimmed) {
            options.insert(trimmed, at: 0)
        }
        return options
    }

    public static func normalizeFavoriteAgentID(_ raw: String?) -> String? {
        raw
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    public static func abbreviateHomePath(
        _ path: String,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String {
        if path.hasPrefix(homePath) {
            return "~" + path.dropFirst(homePath.count)
        }
        return path
    }

    public static func buildThemeOptions(
        availablePalettes: [PhasmColorPalette]
    ) -> [SettingsThemeOption] {
        var options: [SettingsThemeOption] = [
            .theme(title: "System", theme: .system),
            .theme(title: "Dark", theme: .dark),
            .theme(title: "Light", theme: .light),
            .theme(title: "Ghostty (Auto)", theme: .ghostty),
        ]

        let palettes = availablePalettes.filter {
            $0.id.caseInsensitiveCompare("ghostty") != .orderedSame
        }
        if !palettes.isEmpty {
            options.append(.separator)
            for palette in palettes {
                let theme = PhasmTheme(rawValue: palette.id) ?? .preset(palette.id.lowercased())
                options.append(.theme(title: palette.name, theme: theme))
            }
        }

        options.append(.separator)
        options.append(.customAction(title: "Custom..."))
        return options
    }

    public static func selectedThemeOptionIndex(
        in options: [SettingsThemeOption],
        selectedTheme: PhasmTheme
    ) -> Int {
        for (index, option) in options.enumerated() {
            if case .theme(_, let theme) = option, theme == selectedTheme {
                return index
            }
        }
        return 0
    }

    public static func builtInHookSpecs(
        manager: AgentHookManager = .shared,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> [BuiltInHookSpec] {
        let codexURL = CodexHooksInstaller.hooksURL()
        let openCodeURL = OpenCodeHooksInstaller.pluginURL()
        return [
            BuiltInHookSpec(
                provider: .claudeCode,
                name: AgentHookProvider.claudeCode.displayName,
                path: abbreviateHomePath(manager.claudeSettingsURL.path, homePath: homePath),
                isInstalled: manager.isInstalled(.claudeCode)
            ),
            BuiltInHookSpec(
                provider: .antigravity,
                name: AgentHookProvider.antigravity.displayName,
                path: abbreviateHomePath(manager.antigravityHooksURL.path, homePath: homePath),
                isInstalled: manager.isInstalled(.antigravity)
            ),
            BuiltInHookSpec(
                provider: .codex,
                name: AgentHookProvider.codex.displayName,
                path: abbreviateHomePath(codexURL.path, homePath: homePath),
                isInstalled: manager.isInstalled(.codex, targetURL: codexURL)
            ),
            BuiltInHookSpec(
                provider: .openCode,
                name: AgentHookProvider.openCode.displayName,
                path: abbreviateHomePath(openCodeURL.path, homePath: homePath),
                isInstalled: manager.isInstalled(.openCode, targetURL: openCodeURL)
            ),
        ]
    }

    @discardableResult
    public static func toggleFavoriteAgent(id: String, in state: inout SettingsState) -> String? {
        let next: String? = state.favoriteAgentID == id ? nil : id
        state.favoriteAgentID = next
        state.editableSettings.favoriteAgent = next
        return next
    }

    public static func deleteAgent(at index: Int, in state: inout SettingsState) -> AgentMutationResult? {
        guard state.agents.indices.contains(index) else { return nil }
        let removed = state.agents.remove(at: index)
        let clearedFavorite = state.favoriteAgentID == removed.id
        if clearedFavorite {
            state.favoriteAgentID = nil
            state.editableSettings.favoriteAgent = nil
        }
        return AgentMutationResult(
            agents: state.agents,
            favoriteAgentID: state.favoriteAgentID,
            clearedFavorite: clearedFavorite
        )
    }

    @discardableResult
    public static func upsertAgent(
        _ input: AgentPresetFormInput,
        editingIndex: Int?,
        in state: inout SettingsState
    ) -> [AgentPreset] {
        if let editingIndex, state.agents.indices.contains(editingIndex) {
            var updated = state.agents[editingIndex]
            updated.name = input.name
            updated.command = input.command
            updated.configPath = input.configPath
            updated.sessionsPath = input.sessionsPath
            state.agents[editingIndex] = updated
        } else {
            state.agents.append(
                AgentPreset(
                    name: input.name,
                    command: input.command,
                    configPath: input.configPath,
                    sessionsPath: input.sessionsPath
                )
            )
        }
        return state.agents
    }

    public static func resetDefaultAgents(in state: inout SettingsState) -> AgentMutationResult {
        state.agents = PhasmConfig.defaultAgents
        let clearedFavorite = state.favoriteAgentID.map { id in
            !state.agents.contains(where: { $0.id == id })
        } ?? false
        if clearedFavorite {
            state.favoriteAgentID = nil
            state.editableSettings.favoriteAgent = nil
        }
        return AgentMutationResult(
            agents: state.agents,
            favoriteAgentID: state.favoriteAgentID,
            clearedFavorite: clearedFavorite
        )
    }

    public static func applyEditableSettings(
        _ editable: PhasmConfigWriter.EditableSettings,
        to config: inout PhasmConfig
    ) {
        let clampedTabLimit = clampTabLimit(editable.tabLimit)
        config.theme = editable.theme
        config.editorFontName = editable.editorFontName
        config.editorFontSize = editable.editorFontSize
        config.terminalFontName = editable.terminalFontName
        config.terminalFontSize = editable.terminalFontSize
        config.tabWidth = editable.tabWidth
        config.tabLimit = clampedTabLimit
        config.formatOnSave = editable.formatOnSave
        config.enableAgentControl = editable.enableAgentControl
        config.pinImportantNotifications = editable.pinImportantNotifications
        config.showPromptButton = editable.showPromptButton
        config.restoreTerminals = editable.restoreTerminals
        config.checkForUpdatesAutomatically = editable.checkForUpdatesAutomatically
        config.gitStagingMode = editable.gitStagingMode
        config.favoriteAgent = editable.favoriteAgent
    }

    public static func applyGlobalSettingsUpdate(
        _ editable: PhasmConfigWriter.EditableSettings,
        to config: inout PhasmConfig,
        writeQueue: DispatchQueue,
        configURL: URL? = nil,
        onError: @escaping @MainActor @Sendable (Error) -> Void
    ) {
        applyEditableSettings(editable, to: &config)
        writeQueue.async {
            do {
                if let configURL {
                    try PhasmConfigWriter.updateGlobalSettings(editable, at: configURL)
                } else {
                    try PhasmConfigWriter.updateGlobalSettings(editable)
                }
            } catch {
                Task { @MainActor in
                    onError(error)
                }
            }
        }
    }

    public static func applyGlobalAgentsUpdate(
        _ agents: [AgentPreset],
        to config: inout PhasmConfig,
        writeQueue: DispatchQueue,
        configURL: URL? = nil,
        onSuccess: @escaping @MainActor @Sendable ([AgentPreset]) -> Void,
        onError: @escaping @MainActor @Sendable (Error) -> Void
    ) {
        config.agents = agents
        writeQueue.async {
            do {
                if let configURL {
                    try PhasmConfigWriter.updateGlobalAgents(agents, at: configURL)
                } else {
                    try PhasmConfigWriter.updateGlobalAgents(agents)
                }
                Task { @MainActor in
                    onSuccess(agents)
                }
            } catch {
                Task { @MainActor in
                    onError(error)
                }
            }
        }
    }

    @discardableResult
    public static func applyGlobalFavoriteAgentUpdate(
        _ favoriteAgent: String?,
        to config: inout PhasmConfig,
        writeQueue: DispatchQueue,
        configURL: URL? = nil,
        onError: @escaping @MainActor @Sendable (Error) -> Void
    ) -> String? {
        let normalized = normalizeFavoriteAgentID(favoriteAgent)
        config.favoriteAgent = normalized
        writeQueue.async {
            do {
                if let configURL {
                    try PhasmConfigWriter.updateGlobalFavoriteAgent(normalized, at: configURL)
                } else {
                    try PhasmConfigWriter.updateGlobalFavoriteAgent(normalized)
                }
            } catch {
                Task { @MainActor in
                    onError(error)
                }
            }
        }
        return normalized
    }

    public static func saveAndApplyCustomTheme(
        _ palette: PhasmColorPalette,
        writeQueue: DispatchQueue,
        configURL: URL? = nil,
        onSuccess: @escaping @MainActor @Sendable (PhasmConfig, PhasmTheme) -> Void,
        onError: @escaping @MainActor @Sendable (Error) -> Void
    ) {
        writeQueue.async {
            do {
                if let configURL {
                    try PhasmConfigWriter.saveCustomTheme(palette, selectAsActive: true, at: configURL)
                } else {
                    try PhasmConfigWriter.saveCustomTheme(palette, selectAsActive: true)
                }
                let reloadedGlobal = PhasmConfigLoader.load(
                    globalURL: configURL ?? PhasmConfigLoader.defaultGlobalConfigURL
                )
                let theme = PhasmTheme(rawValue: palette.id) ?? .preset(palette.id.lowercased())
                Task { @MainActor in
                    onSuccess(reloadedGlobal, theme)
                }
            } catch {
                Task { @MainActor in
                    onError(error)
                }
            }
        }
    }

    public static func runPluginAgentHooks(
        agent: AgentPreset,
        install: Bool,
        workspaceRoot: URL?,
        socketPath: String?,
        cliPath: String?
    ) async -> PluginHookRunOutcome? {
        guard let command = install ? agent.installHooksCommand : agent.uninstallHooksCommand else {
            return nil
        }
        do {
            let result = try await PluginActionService.runHookCommand(
                command,
                agent: agent,
                workspaceRoot: workspaceRoot,
                socketPath: socketPath,
                cliPath: cliPath
            )
            let actionWord = install ? "Installed" : "Uninstalled"
            let output = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            let message = output.isEmpty
                ? "\(agent.name) hooks \(actionWord.lowercased()) successfully."
                : output
            return PluginHookRunOutcome(
                alertTitle: "\(agent.name) Hooks \(actionWord)",
                alertMessage: message,
                isError: false
            )
        } catch {
            let actionWord = install ? "Install" : "Uninstall"
            return PluginHookRunOutcome(
                alertTitle: "Failed to \(actionWord) \(agent.name) Hooks",
                alertMessage: error.localizedDescription,
                isError: true
            )
        }
    }
}

import Foundation

public struct AgentPreset: Identifiable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var command: String
    public var env: [String: String]
    public var installHooksCommand: String?
    public var uninstallHooksCommand: String?
    public var pluginDirectory: URL?
    public var configPath: String?
    public var sessionsPath: String?

    public init(
        id: String? = nil,
        name: String,
        command: String,
        env: [String: String] = [:],
        installHooksCommand: String? = nil,
        uninstallHooksCommand: String? = nil,
        pluginDirectory: URL? = nil,
        configPath: String? = nil,
        sessionsPath: String? = nil
    ) {
        self.id = id ?? Self.makeID(from: name)
        self.name = name
        self.command = command
        self.env = env
        self.installHooksCommand = installHooksCommand
        self.uninstallHooksCommand = uninstallHooksCommand
        self.pluginDirectory = pluginDirectory?.standardizedFileURL
        self.configPath = configPath
        self.sessionsPath = sessionsPath
    }

    public static func makeID(from name: String) -> String {
        let lowercased = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var slug = ""
        var previousWasDash = false
        for scalar in lowercased.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                slug.append(Character(scalar))
                previousWasDash = false
            } else if !previousWasDash, !slug.isEmpty {
                slug.append("-")
                previousWasDash = true
            }
        }
        while slug.hasSuffix("-") {
            slug.removeLast()
        }
        return slug.isEmpty ? lowercased : slug
    }
}

public struct FormatterPreset: Identifiable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var extensions: [String]
    public var command: String
    public var args: [String]
    public var onSave: Bool

    public init(
        id: String? = nil,
        name: String? = nil,
        extensions: [String],
        command: String,
        args: [String] = [],
        onSave: Bool = true
    ) {
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedExtensions = Self.normalizeExtensions(extensions)
        let explicitName = name?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let hasExplicitName = explicitName.map { !$0.isEmpty } ?? false
        let resolvedName = hasExplicitName
            ? explicitName!
            : Self.defaultName(forCommand: trimmedCommand)
        let explicitID = id?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedID: String
        if let explicitID, !explicitID.isEmpty {
            resolvedID = explicitID
        } else if hasExplicitName {
            resolvedID = AgentPreset.makeID(from: resolvedName)
        } else {
            let parts = [resolvedName] + normalizedExtensions
            resolvedID = AgentPreset.makeID(from: parts.joined(separator: " "))
        }

        self.id = resolvedID
        self.name = resolvedName
        self.extensions = normalizedExtensions
        self.command = trimmedCommand
        self.args = args
        self.onSave = onSave
    }

    public static func defaultName(forCommand command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let basename = URL(fileURLWithPath: trimmed).lastPathComponent
        return basename.isEmpty ? trimmed : basename
    }

    public static func normalizeExtension(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while value.hasPrefix(".") {
            value.removeFirst()
        }
        return value
    }

    public static func normalizeExtensions(_ rawExtensions: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in rawExtensions {
            let normalized = normalizeExtension(raw)
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
            result.append(normalized)
        }
        return result
    }
}

public enum GitStagingMode: String, Sendable, Equatable, Codable, CaseIterable {
    case multiFile = "multi"
    case singleFile = "single"

    public static func parse(_ raw: String) -> GitStagingMode? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "multi", "multi_file", "multifile", "unified", "checkboxes":
            return .multiFile
        case "single", "single_file", "singlefile", "split", "classic":
            return .singleFile
        default:
            return nil
        }
    }
}

public struct PhasmConfig: Sendable, Equatable {
    public static let defaultAgents: [AgentPreset] = [
        AgentPreset(id: "claude-code", name: "Claude Code", command: "claude"),
        AgentPreset(id: "codex", name: "Codex", command: "codex"),
        AgentPreset(id: "antigravity", name: "Antigravity", command: "agy"),
        AgentPreset(id: "opencode", name: "OpenCode", command: "opencode"),
    ]

    public var theme: PhasmTheme
    public var editorFontName: String
    public var editorFontSize: Double
    public var terminalFontName: String?
    public var terminalFontSize: Double?
    public var tabWidth: Int
    public var tabLimit: Int
    public var leftSidebarWidth: Double
    public var ignoredDirectories: [String]
    public var largeFileThresholdBytes: Int
    public var agents: [AgentPreset]
    public var favoriteAgent: String?
    public var enableAgentControl: Bool
    public var formatOnSave: Bool
    public var restoreTerminals: Bool
    public var checkForUpdatesAutomatically: Bool
    public var pinImportantNotifications: Bool
    public var showPromptButton: Bool
    public var gitStagingMode: GitStagingMode
    public var formatters: [FormatterPreset]
    public var actions: [PluginAction]
    public var pluginViews: [PluginView]
    public var themes: [PhasmColorPalette]
    public var plugins: [PhasmPlugin]

    public init(
        theme: PhasmTheme = .system,
        editorFontName: String = "SFMono-Regular",
        editorFontSize: Double = 13,
        terminalFontName: String? = nil,
        terminalFontSize: Double? = nil,
        tabWidth: Int = 4,
        tabLimit: Int = 10,
        leftSidebarWidth: Double = 250,
        ignoredDirectories: [String] = [".DS_Store", ".build", ".git", ".swiftpm", "node_modules"],
        largeFileThresholdBytes: Int = 1_048_576,
        agents: [AgentPreset] = PhasmConfig.defaultAgents,
        favoriteAgent: String? = nil,
        enableAgentControl: Bool = false,
        formatOnSave: Bool = true,
        restoreTerminals: Bool = false,
        checkForUpdatesAutomatically: Bool = true,
        pinImportantNotifications: Bool = true,
        showPromptButton: Bool = true,
        gitStagingMode: GitStagingMode = .multiFile,
        formatters: [FormatterPreset] = [],
        actions: [PluginAction] = [],
        pluginViews: [PluginView] = [],
        themes: [PhasmColorPalette] = [],
        plugins: [PhasmPlugin] = []
    ) {
        self.theme = theme
        self.editorFontName = editorFontName
        self.editorFontSize = editorFontSize
        self.terminalFontName = terminalFontName
        self.terminalFontSize = terminalFontSize
        self.tabWidth = tabWidth
        self.tabLimit = max(0, min(tabLimit, 100))
        self.leftSidebarWidth = leftSidebarWidth
        self.ignoredDirectories = ignoredDirectories
        self.largeFileThresholdBytes = largeFileThresholdBytes
        self.agents = agents
        self.favoriteAgent = favoriteAgent
        self.enableAgentControl = enableAgentControl
        self.formatOnSave = formatOnSave
        self.restoreTerminals = restoreTerminals
        self.checkForUpdatesAutomatically = checkForUpdatesAutomatically
        self.pinImportantNotifications = pinImportantNotifications
        self.showPromptButton = showPromptButton
        self.gitStagingMode = gitStagingMode
        self.formatters = formatters
        self.actions = actions
        self.pluginViews = pluginViews
        self.themes = themes
        self.plugins = plugins
    }

    private func mergedPresetThemes() -> [PhasmColorPalette] {
        var result = PhasmThemePresets.all
        for custom in themes {
            if let existingIndex = result.firstIndex(where: {
                $0.id.caseInsensitiveCompare(custom.id) == .orderedSame
                    || $0.name.caseInsensitiveCompare(custom.name) == .orderedSame
            }) {
                result[existingIndex] = custom
            } else {
                result.append(custom)
            }
        }
        return result
    }

    public func availableThemes(
        ghosttyConfigURL: URL = GhosttyThemeParser.defaultConfigURL
    ) -> [PhasmColorPalette] {
        var result = mergedPresetThemes()
        if let ghosttyPalette = GhosttyThemeParser.loadPalette(configURL: ghosttyConfigURL),
           !result.contains(where: { $0.id.caseInsensitiveCompare(ghosttyPalette.id) == .orderedSame }) {
            result.append(ghosttyPalette)
        }
        return result
    }

    public func resolvePalette(
        for targetTheme: PhasmTheme? = nil,
        ghosttyConfigURL: URL = GhosttyThemeParser.defaultConfigURL
    ) -> PhasmColorPalette? {
        let resolvedTheme = targetTheme ?? theme
        switch resolvedTheme {
        case .system, .dark, .light:
            return nil
        case .ghostty:
            return GhosttyThemeParser.loadPalette(configURL: ghosttyConfigURL)
        case .preset(let id):
            let lowered = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let slug = AgentPreset.makeID(from: lowered)
            let matches: (PhasmColorPalette) -> Bool = { palette in
                palette.id.lowercased() == lowered
                    || AgentPreset.makeID(from: palette.id) == slug
                    || palette.name.caseInsensitiveCompare(lowered) == .orderedSame
            }
            if let preset = mergedPresetThemes().first(where: matches) {
                return preset
            }
            if let ghosttyPalette = GhosttyThemeParser.loadPalette(configURL: ghosttyConfigURL),
               matches(ghosttyPalette) {
                return ghosttyPalette
            }
            return nil
        }
    }

    public static func orderedAgents(_ agents: [AgentPreset], favoriteID: String?) -> [AgentPreset] {
        guard let favoriteID = favoriteID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !favoriteID.isEmpty,
              let index = agents.firstIndex(where: { $0.id == favoriteID }) else {
            return agents
        }
        var ordered = agents
        let favorite = ordered.remove(at: index)
        ordered.insert(favorite, at: 0)
        return ordered
    }

    public func agentPreset(for kind: AgentResumeKind) -> AgentPreset? {
        if let match = agents.first(where: { AgentSessionResume.detectKind(inCommand: $0.command) == kind }) {
            return match
        }
        return agents.first {
            AgentSessionResume.detectKind(fromName: $0.id, allowAliases: true) == kind
                || AgentSessionResume.detectKind(fromName: $0.name, allowAliases: true) == kind
        }
    }

    public func formatter(for fileURL: URL, forSave: Bool) -> FormatterPreset? {
        if forSave && !formatOnSave {
            return nil
        }
        let ext = FormatterPreset.normalizeExtension(fileURL.pathExtension)
        guard !ext.isEmpty else { return nil }
        guard let match = formatters.last(where: { $0.extensions.contains(ext) }) else {
            return nil
        }
        if forSave && !match.onSave {
            return nil
        }
        return match
    }
}

public enum PhasmConfigLoader {
    public static var defaultGlobalConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/phasm/config.toml")
    }

    public static func load(
        globalURL: URL? = defaultGlobalConfigURL,
        globalPluginsDirectory: URL? = PhasmPluginLoader.defaultGlobalPluginsDirectory,
        projectRoot: URL? = nil
    ) -> PhasmConfig {
        var config = PhasmConfig()

        if let globalPluginsDirectory {
            for plugin in PhasmPluginLoader.discoverPlugins(in: globalPluginsDirectory) {
                PhasmPluginLoader.apply(plugin, to: &config)
            }
        }

        if let globalURL, let contents = try? String(contentsOf: globalURL, encoding: .utf8) {
            apply(toml: contents, to: &config)
        }

        if let projectRoot {
            let projectPluginsDir = PhasmPluginLoader.projectPluginsDirectory(for: projectRoot)
            for plugin in PhasmPluginLoader.discoverPlugins(in: projectPluginsDir) {
                PhasmPluginLoader.apply(plugin, to: &config)
            }

            let projectConfigURL = projectRoot.standardizedFileURL.appendingPathComponent(".phasm.toml")
            if let contents = try? String(contentsOf: projectConfigURL, encoding: .utf8) {
                apply(toml: contents, to: &config)
            }
        }

        return config
    }

    public static func parse(_ toml: String) -> PhasmConfig {
        var config = PhasmConfig()
        apply(toml: toml, to: &config)
        return config
    }

    public static func apply(toml: String, to config: inout PhasmConfig) {
        let parsed = parseTOML(toml)
        for (section, key, rawValue) in parsed.entries {
            applyEntry(section: section, key: key, rawValue: rawValue, to: &config)
        }
        for agent in buildAgents(from: parsed.agentTables, pluginDirectory: nil) {
            upsertAgent(agent, into: &config)
        }
        for parsedFormatter in buildFormatters(from: parsed.formatterTables, pluginDirectory: nil) {
            upsertFormatter(
                parsedFormatter.preset,
                explicitID: parsedFormatter.explicitID,
                explicitName: parsedFormatter.explicitName,
                into: &config
            )
        }
        for action in buildActions(from: parsed.actionTables, pluginDirectory: nil) {
            upsertAction(action, into: &config)
        }
        for palette in buildThemes(from: parsed.themeTables) {
            upsertTheme(palette, into: &config)
        }
    }

    struct ParsedAgentTable {
        var fields: [String: String] = [:]
        var env: [String: String] = [:]
    }

    struct ParsedTOML {
        var entries: [(section: String, key: String, value: String)]
        var agentTables: [ParsedAgentTable]
        var formatterTables: [[String: String]]
        var actionTables: [[String: String]]
        var viewTables: [[String: String]]
        var themeTables: [[String: String]]
        var hasSyntaxError: Bool
    }

    struct ParsedFormatterEntry {
        var preset: FormatterPreset
        var explicitID: String?
        var explicitName: String?
    }

    static func buildFormatters(
        from tables: [[String: String]],
        pluginDirectory: URL?
    ) -> [ParsedFormatterEntry] {
        var result: [ParsedFormatterEntry] = []
        for table in tables {
            guard let rawCommand = table["command"],
                  let parsedCommand = parseString(rawCommand)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !parsedCommand.isEmpty,
                  let rawExtensions = table["extensions"],
                  let parsedExtensions = parseStringArray(rawExtensions) else {
                continue
            }

            let normalizedExtensions = FormatterPreset.normalizeExtensions(parsedExtensions)
            guard !normalizedExtensions.isEmpty else { continue }

            let command = pluginDirectory.map {
                PhasmPluginLoader.resolveRelativeExecutablePath(parsedCommand, relativeTo: $0)
            } ?? parsedCommand

            let explicitID = table["id"]
                .flatMap(parseString)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }

            let explicitName = table["name"]
                .flatMap(parseString)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }

            let args = table["args"].flatMap(parseStringArray) ?? []
            let onSave = (table["on_save"] ?? table["onsave"]).flatMap(parseBool) ?? true

            let candidate = FormatterPreset(
                id: explicitID,
                name: explicitName,
                extensions: normalizedExtensions,
                command: command,
                args: args,
                onSave: onSave
            )
            result.append(ParsedFormatterEntry(preset: candidate, explicitID: explicitID, explicitName: explicitName))
        }
        return result
    }

    static func upsertFormatter(
        _ candidate: FormatterPreset,
        explicitID: String? = nil,
        explicitName: String? = nil,
        into config: inout PhasmConfig
    ) {
        if let existingIndex = config.formatters.firstIndex(where: { existing in
            if existing.id == candidate.id {
                return true
            }
            if let explicitName,
               existing.name.caseInsensitiveCompare(explicitName) == .orderedSame {
                return true
            }
            return false
        }) {
            let resolvedID = explicitID ?? config.formatters[existingIndex].id
            config.formatters[existingIndex] = FormatterPreset(
                id: resolvedID,
                name: candidate.name,
                extensions: candidate.extensions,
                command: candidate.command,
                args: candidate.args,
                onSave: candidate.onSave
            )
        } else {
            config.formatters.append(candidate)
        }
    }

    static func buildAgents(
        from tables: [ParsedAgentTable],
        pluginDirectory: URL?
    ) -> [AgentPreset] {
        var result: [AgentPreset] = []
        for table in tables {
            guard let rawName = table.fields["name"],
                  let name = parseString(rawName)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty,
                  let rawCommand = table.fields["command"],
                  let parsedCommand = parseString(rawCommand)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !parsedCommand.isEmpty else {
                continue
            }

            let command = pluginDirectory.map {
                PhasmPluginLoader.resolveRelativeShellCommand(parsedCommand, relativeTo: $0)
            } ?? parsedCommand

            let explicitID = table.fields["id"]
                .flatMap(parseString)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }

            var env: [String: String] = [:]
            if let rawInlineEnv = table.fields["env"],
               let parsedInlineEnv = parseInlineStringMap(rawInlineEnv) {
                env.merge(parsedInlineEnv) { _, new in new }
            }
            for (k, rawV) in table.env {
                if let val = parseString(rawV) {
                    env[k] = val
                }
            }

            let rawInstallHooks = (table.fields["install_hooks"] ?? table.fields["installhooks"])
                .flatMap(parseString)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }
            let installHooksCommand = rawInstallHooks.map { cmd in
                pluginDirectory.map {
                    PhasmPluginLoader.resolveRelativeShellCommand(cmd, relativeTo: $0)
                } ?? cmd
            }

            let rawUninstallHooks = (table.fields["uninstall_hooks"] ?? table.fields["uninstallhooks"])
                .flatMap(parseString)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }
            let uninstallHooksCommand = rawUninstallHooks.map { cmd in
                pluginDirectory.map {
                    PhasmPluginLoader.resolveRelativeShellCommand(cmd, relativeTo: $0)
                } ?? cmd
            }

            let configPath = (table.fields["config_path"] ?? table.fields["configpath"])
                .flatMap(parseString)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }

            let sessionsPath = (table.fields["sessions_path"] ?? table.fields["sessionspath"])
                .flatMap(parseString)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }

            result.append(AgentPreset(
                id: explicitID,
                name: name,
                command: command,
                env: env,
                installHooksCommand: installHooksCommand,
                uninstallHooksCommand: uninstallHooksCommand,
                pluginDirectory: pluginDirectory,
                configPath: configPath,
                sessionsPath: sessionsPath
            ))
        }
        return result
    }

    static func upsertAgent(_ candidate: AgentPreset, into config: inout PhasmConfig) {
        if let existingIndex = config.agents.firstIndex(where: {
            $0.id == candidate.id || $0.name.caseInsensitiveCompare(candidate.name) == .orderedSame
        }) {
            let existing = config.agents[existingIndex]
            let mergedEnv = existing.env.merging(candidate.env) { _, new in new }
            config.agents[existingIndex] = AgentPreset(
                id: candidate.id.isEmpty ? existing.id : candidate.id,
                name: candidate.name,
                command: candidate.command,
                env: mergedEnv,
                installHooksCommand: candidate.installHooksCommand ?? existing.installHooksCommand,
                uninstallHooksCommand: candidate.uninstallHooksCommand ?? existing.uninstallHooksCommand,
                pluginDirectory: candidate.pluginDirectory ?? existing.pluginDirectory,
                configPath: candidate.configPath ?? existing.configPath,
                sessionsPath: candidate.sessionsPath ?? existing.sessionsPath
            )
        } else {
            config.agents.append(candidate)
        }
    }

    static func buildActions(
        from tables: [[String: String]],
        pluginDirectory: URL?
    ) -> [PluginAction] {
        var result: [PluginAction] = []
        for table in tables {
            guard let rawName = table["name"],
                  let name = parseString(rawName)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty,
                  let rawCommand = table["command"],
                  let parsedCommand = parseString(rawCommand)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !parsedCommand.isEmpty else {
                continue
            }

            let command = pluginDirectory.map {
                PhasmPluginLoader.resolveRelativeExecutablePath(parsedCommand, relativeTo: $0)
            } ?? parsedCommand

            let explicitID = table["id"]
                .flatMap(parseString)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }

            let args = table["args"].flatMap(parseStringArray) ?? []

            let contexts: [PluginActionContext] = (table["contexts"].flatMap(parseStringArray) ?? [])
                .compactMap(PluginActionContext.parse)

            let extensions = table["extensions"].flatMap(parseStringArray) ?? []
            let inTerminal = (table["in_terminal"] ?? table["interminal"]).flatMap(parseBool) ?? false

            result.append(PluginAction(
                id: explicitID,
                name: name,
                command: command,
                args: args,
                contexts: contexts,
                extensions: extensions,
                inTerminal: inTerminal,
                pluginDirectory: pluginDirectory
            ))
        }
        return result
    }

    static func upsertAction(_ candidate: PluginAction, into config: inout PhasmConfig) {
        if let existingIndex = config.actions.firstIndex(where: {
            $0.id == candidate.id || $0.name.caseInsensitiveCompare(candidate.name) == .orderedSame
        }) {
            let existing = config.actions[existingIndex]
            config.actions[existingIndex] = PluginAction(
                id: candidate.id.isEmpty ? existing.id : candidate.id,
                name: candidate.name,
                command: candidate.command,
                args: candidate.args,
                contexts: candidate.contexts,
                extensions: candidate.extensions,
                inTerminal: candidate.inTerminal,
                pluginDirectory: candidate.pluginDirectory ?? existing.pluginDirectory
            )
        } else {
            config.actions.append(candidate)
        }
    }

    static func buildViews(
        from tables: [[String: String]],
        pluginID: String,
        pluginDirectory: URL
    ) -> [PluginView] {
        var result: [PluginView] = []
        for table in tables {
            guard let rawName = table["name"],
                  let name = parseString(rawName)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty,
                  let rawEntry = table["entry"],
                  let entry = parseString(rawEntry)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !entry.isEmpty else {
                continue
            }

            let explicitID = table["id"]
                .flatMap(parseString)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }

            let devURL = (table["dev_url"] ?? table["devurl"])
                .flatMap(parseString)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }

            let icon = table["icon"]
                .flatMap(parseString)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.isEmpty ? nil : $0 }

            let singleton = table["singleton"].flatMap(parseBool) ?? true

            result.append(PluginView(
                id: explicitID,
                pluginID: pluginID,
                name: name,
                entry: entry,
                devURL: devURL,
                icon: icon,
                singleton: singleton,
                pluginDirectory: pluginDirectory
            ))
        }
        return result
    }

    static func upsertView(_ candidate: PluginView, into config: inout PhasmConfig) {
        if let existingIndex = config.pluginViews.firstIndex(where: {
            $0.pluginID == candidate.pluginID && $0.id == candidate.id
        }) {
            config.pluginViews[existingIndex] = candidate
        } else {
            config.pluginViews.append(candidate)
        }
    }

    static func buildThemes(from tables: [[String: String]]) -> [PhasmColorPalette] {
        var result: [PhasmColorPalette] = []
        for table in tables {
            let normalizedTable: [String: String] = Dictionary(
                table.map { ($0.key.replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "").lowercased(), $0.value) },
                uniquingKeysWith: { _, latest in latest }
            )

            func str(_ keys: String...) -> String? {
                for key in keys {
                    if let raw = normalizedTable[key],
                       let parsed = parseString(raw)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !parsed.isEmpty {
                        return parsed
                    }
                }
                return nil
            }

            func hex(_ keys: String...) -> String? {
                for key in keys {
                    if let raw = normalizedTable[key],
                       let parsed = parseString(raw),
                       let normalized = PhasmColorPalette.normalizeHex(parsed) {
                        return normalized
                    }
                }
                return nil
            }

            let explicitID = str("id")
            let explicitName = str("name")
            guard explicitID != nil || explicitName != nil else { continue }
            guard let background = hex("background", "bg") else { continue }

            let name = explicitName ?? explicitID!
            let id = explicitID ?? AgentPreset.makeID(from: name)
            guard !id.isEmpty else { continue }

            let appearance: PhasmThemeAppearance
            if let rawAppearance = str("appearance")?.lowercased(),
               let parsedAppearance = PhasmThemeAppearance(rawValue: rawAppearance) {
                appearance = parsedAppearance
            } else {
                appearance = PhasmColorPalette.inferredAppearance(forBackgroundHex: background)
            }

            let foreground = hex("foreground", "fg")
                ?? (appearance == .dark ? "#e6e6eb" : "#1a1a1d")
            let elevated = hex("elevatedbackground", "elevatedsurface", "surface")
                ?? PhasmColorPalette.blend(background, with: foreground, fraction: appearance == .dark ? 0.06 : 0.04)
            let secondaryFg = hex("secondaryforeground", "textsecondary")
                ?? PhasmColorPalette.blend(foreground, with: background, fraction: 0.35)
            let tertiaryFg = hex("tertiaryforeground", "texttertiary")
                ?? PhasmColorPalette.blend(foreground, with: background, fraction: 0.55)
            let accent = hex("accent", "accentcolor")
                ?? (appearance == .dark ? "#4e8ef7" : "#1e66f5")
            let selectionBg = hex("selectionbackground", "selection")
                ?? PhasmColorPalette.blend(accent, with: background, fraction: 0.72)
            let cursor = hex("cursor", "cursorcolor") ?? foreground

            let ansiRaw = (normalizedTable["ansipalette"] ?? normalizedTable["palette"])
                .flatMap(parseStringArray) ?? []

            let palette = PhasmColorPalette(
                id: id,
                name: name,
                appearance: appearance,
                background: background,
                elevatedBackground: elevated,
                foreground: foreground,
                secondaryForeground: secondaryFg,
                tertiaryForeground: tertiaryFg,
                accent: accent,
                selectionBackground: selectionBg,
                cursor: cursor,
                keyword: hex("keyword") ?? (appearance == .dark ? "#fc5ea3" : "#9c2494"),
                string: hex("string") ?? (appearance == .dark ? "#fc6b5c" : "#c41a17"),
                comment: hex("comment") ?? tertiaryFg,
                number: hex("number") ?? (appearance == .dark ? "#d1bf69" : "#1c00cf"),
                type: hex("type") ?? (appearance == .dark ? "#5cd9d9" : "#1c6e7d"),
                function: hex("function") ?? (appearance == .dark ? "#66b8f5" : "#3366a3"),
                property: hex("property") ?? (appearance == .dark ? "#a1c7fa" : "#305994"),
                constant: hex("constant") ?? (appearance == .dark ? "#ad8ff5" : "#6b38b8"),
                punctuation: hex("punctuation") ?? secondaryFg,
                ansiPalette: ansiRaw
            )
            result.append(palette)
        }
        return result
    }

    static func upsertTheme(_ candidate: PhasmColorPalette, into config: inout PhasmConfig) {
        if let existingIndex = config.themes.firstIndex(where: {
            $0.id.caseInsensitiveCompare(candidate.id) == .orderedSame
                || $0.name.caseInsensitiveCompare(candidate.name) == .orderedSame
        }) {
            config.themes[existingIndex] = candidate
        } else {
            config.themes.append(candidate)
        }
    }

    private static func applyEntry(
        section: String,
        key: String,
        rawValue: String,
        to config: inout PhasmConfig
    ) {
        let normalizedKey = normalizeKey(section: section, key: key)

        switch normalizedKey {
        case "theme":
            if let str = parseString(rawValue),
               let theme = PhasmTheme(rawValue: str.lowercased()) {
                config.theme = theme
            }
        case "editorfontname":
            if let str = parseString(rawValue), !str.isEmpty {
                config.editorFontName = str
            }
        case "editorfontsize":
            if let num = parseDouble(rawValue), num >= 6, num <= 72 {
                config.editorFontSize = num
            }
        case "terminalfontname":
            if let str = parseString(rawValue) {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                config.terminalFontName = trimmed.isEmpty ? nil : trimmed
            }
        case "terminalfontsize":
            if let num = parseDouble(rawValue) {
                if num <= 0 {
                    config.terminalFontSize = nil
                } else {
                    config.terminalFontSize = min(32, max(9, num))
                }
            } else if let str = parseString(rawValue),
                      str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                config.terminalFontSize = nil
            }
        case "tabwidth":
            if let num = parseInt(rawValue), num >= 1, num <= 16 {
                config.tabWidth = num
            }
        case "tablimit":
            if let num = parseInt(rawValue) {
                config.tabLimit = max(0, min(num, 100))
            }
        case "leftsidebarwidth":
            if let num = parseDouble(rawValue), num >= 120, num <= 1000 {
                config.leftSidebarWidth = num
            }
        case "ignoreddirectories":
            if let array = parseStringArray(rawValue) {
                config.ignoredDirectories = array
            }
        case "largefilethresholdbytes":
            if let num = parseInt(rawValue), num > 0 {
                config.largeFileThresholdBytes = num
            }
        case "enableagentcontrol":
            if let flag = parseBool(rawValue) {
                config.enableAgentControl = flag
            }
        case "formatonsave":
            if let flag = parseBool(rawValue) {
                config.formatOnSave = flag
            }
        case "restoreterminals":
            if let flag = parseBool(rawValue) {
                config.restoreTerminals = flag
            }
        case "checkforupdatesautomatically":
            if let flag = parseBool(rawValue) {
                config.checkForUpdatesAutomatically = flag
            }
        case "pinimportantnotifications", "enablenotifications":
            if let flag = parseBool(rawValue) {
                config.pinImportantNotifications = flag
            }
        case "showpromptbutton":
            if let flag = parseBool(rawValue) {
                config.showPromptButton = flag
            }
        case "gitstagingmode":
            if let str = parseString(rawValue),
               let mode = GitStagingMode.parse(str) {
                config.gitStagingMode = mode
            }
        case "favoriteagent":
            if let str = parseString(rawValue) {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                config.favoriteAgent = trimmed.isEmpty ? nil : trimmed
            }
        default:
            break
        }
    }

    static func normalizeKey(section: String, key: String) -> String {
        let cleanKey = key.replacingOccurrences(of: "_", with: "").lowercased()
        let cleanSection = section.replacingOccurrences(of: "_", with: "").lowercased()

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

    static func parseTOML(_ source: String) -> ParsedTOML {
        var entries: [(String, String, String)] = []
        var agentTables: [ParsedAgentTable] = []
        var formatterTables: [[String: String]] = []
        var actionTables: [[String: String]] = []
        var viewTables: [[String: String]] = []
        var themeTables: [[String: String]] = []
        var currentSection = ""
        var currentArrayTable: String?
        var inAgentEnvSubtable = false

        let split = splitLogicalStatements(source)
        var hasSyntaxError = split.hasUnclosedDelimiter

        for line in split.statements {
            let trimmed = stripComments(line).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if trimmed.hasPrefix("[[") && trimmed.hasSuffix("]]") && !trimmed.contains("=") {
                let inner = trimmed.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespacesAndNewlines)
                let normalizedTable = inner.replacingOccurrences(of: "_", with: "").lowercased()
                currentSection = ""
                inAgentEnvSubtable = false
                currentArrayTable = normalizedTable
                if normalizedTable == "agents" {
                    agentTables.append(ParsedAgentTable())
                } else if normalizedTable == "formatters" {
                    formatterTables.append([:])
                } else if normalizedTable == "actions" {
                    actionTables.append([:])
                } else if normalizedTable == "views" {
                    viewTables.append([:])
                } else if normalizedTable == "themes" {
                    themeTables.append([:])
                }
                continue
            }

            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") && !trimmed.contains("=") {
                let inner = trimmed.dropFirst().dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
                let normalizedSection = inner.replacingOccurrences(of: "_", with: "").lowercased()
                if normalizedSection == "agents.env", currentArrayTable == "agents", !agentTables.isEmpty {
                    inAgentEnvSubtable = true
                } else {
                    inAgentEnvSubtable = false
                    currentArrayTable = nil
                    currentSection = inner
                }
                continue
            }

            guard let eqIndex = findAssignmentEquals(in: trimmed) else {
                hasSyntaxError = true
                continue
            }
            let rawKey = trimmed[..<eqIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            let rawVal = trimmed[trimmed.index(after: eqIndex)...].trimmingCharacters(in: .whitespacesAndNewlines)
            let key = unquoteKey(rawKey)
            guard !key.isEmpty, !rawVal.isEmpty else {
                hasSyntaxError = true
                continue
            }

            if let currentArrayTable {
                if currentArrayTable == "agents", !agentTables.isEmpty {
                    if inAgentEnvSubtable {
                        agentTables[agentTables.count - 1].env[key] = rawVal
                    } else {
                        agentTables[agentTables.count - 1].fields[key.lowercased()] = rawVal
                    }
                } else if currentArrayTable == "formatters", !formatterTables.isEmpty {
                    formatterTables[formatterTables.count - 1][key.lowercased()] = rawVal
                } else if currentArrayTable == "actions", !actionTables.isEmpty {
                    actionTables[actionTables.count - 1][key.lowercased()] = rawVal
                } else if currentArrayTable == "views", !viewTables.isEmpty {
                    viewTables[viewTables.count - 1][key.lowercased()] = rawVal
                } else if currentArrayTable == "themes", !themeTables.isEmpty {
                    themeTables[themeTables.count - 1][key.lowercased()] = rawVal
                }
            } else {
                entries.append((currentSection, key, rawVal))
            }
        }

        return ParsedTOML(
            entries: entries,
            agentTables: agentTables,
            formatterTables: formatterTables,
            actionTables: actionTables,
            viewTables: viewTables,
            themeTables: themeTables,
            hasSyntaxError: hasSyntaxError
        )
    }

    private static func splitLogicalStatements(_ source: String) -> (statements: [String], hasUnclosedDelimiter: Bool) {
        var statements: [String] = []
        var current = ""
        var bracketDepth = 0
        var braceDepth = 0
        var inDoubleQuote = false
        var inSingleQuote = false
        var escaped = false
        var inComment = false

        for ch in source {
            if inComment {
                if ch == "\n" || ch == "\r" {
                    inComment = false
                    if bracketDepth == 0 && braceDepth == 0 {
                        statements.append(current)
                        current = ""
                    } else {
                        current.append("\n")
                    }
                }
                continue
            }

            if inDoubleQuote {
                current.append(ch)
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDoubleQuote = false
                }
                continue
            }

            if inSingleQuote {
                current.append(ch)
                if ch == "'" {
                    inSingleQuote = false
                }
                continue
            }

            switch ch {
            case "#":
                inComment = true
            case "\"":
                inDoubleQuote = true
                current.append(ch)
            case "'":
                inSingleQuote = true
                current.append(ch)
            case "[":
                bracketDepth += 1
                current.append(ch)
            case "]":
                bracketDepth = max(0, bracketDepth - 1)
                current.append(ch)
            case "{":
                braceDepth += 1
                current.append(ch)
            case "}":
                braceDepth = max(0, braceDepth - 1)
                current.append(ch)
            case "\n", "\r":
                if bracketDepth == 0 && braceDepth == 0 {
                    statements.append(current)
                    current = ""
                } else {
                    current.append(" ")
                }
            default:
                current.append(ch)
            }
        }

        if !current.isEmpty {
            statements.append(current)
        }
        let unclosed = inDoubleQuote || inSingleQuote || bracketDepth > 0 || braceDepth > 0
        return (statements, unclosed)
    }

    private static func stripComments(_ line: String) -> String {
        var result = ""
        var inDoubleQuote = false
        var inSingleQuote = false
        var escaped = false

        for ch in line {
            if inDoubleQuote {
                result.append(ch)
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDoubleQuote = false
                }
            } else if inSingleQuote {
                result.append(ch)
                if ch == "'" {
                    inSingleQuote = false
                }
            } else if ch == "#" {
                break
            } else {
                if ch == "\"" { inDoubleQuote = true }
                if ch == "'" { inSingleQuote = true }
                result.append(ch)
            }
        }
        return result
    }

    static func findAssignmentEquals(in line: String) -> String.Index? {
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

    static func unquoteKey(_ raw: String) -> String {
        parseString(raw) ?? raw
    }

    static func parseString(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= 2, trimmed.hasPrefix("\""), trimmed.hasSuffix("\"") {
            let inner = trimmed.dropFirst().dropLast()
            var out = ""
            var escaped = false
            for ch in inner {
                if escaped {
                    switch ch {
                    case "n": out.append("\n")
                    case "t": out.append("\t")
                    case "r": out.append("\r")
                    case "\\": out.append("\\")
                    case "\"": out.append("\"")
                    default: out.append(ch)
                    }
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else {
                    out.append(ch)
                }
            }
            return out
        }

        if trimmed.count >= 2, trimmed.hasPrefix("'"), trimmed.hasSuffix("'") {
            return String(trimmed.dropFirst().dropLast())
        }

        return nil
    }

    private static func parseInt(_ raw: String) -> Int? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "")
        return Int(cleaned)
    }

    private static func parseDouble(_ raw: String) -> Double? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "")
        return Double(cleaned)
    }

    static func parseBool(_ raw: String) -> Bool? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true": return true
        case "false": return false
        default: return nil
        }
    }

    private static func parseStringArray(_ raw: String) -> [String]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("["), trimmed.hasSuffix("]") else { return nil }
        let inner = trimmed.dropFirst().dropLast()

        var items: [String] = []
        var token = ""
        var inDoubleQuote = false
        var inSingleQuote = false
        var escaped = false

        for ch in inner {
            if inDoubleQuote {
                token.append(ch)
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDoubleQuote = false
                }
            } else if inSingleQuote {
                token.append(ch)
                if ch == "'" {
                    inSingleQuote = false
                }
            } else if ch == "\"" {
                inDoubleQuote = true
                token.append(ch)
            } else if ch == "'" {
                inSingleQuote = true
                token.append(ch)
            } else if ch == "," {
                let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    guard let value = parseString(cleaned) else { return nil }
                    items.append(value)
                }
                token = ""
            } else {
                token.append(ch)
            }
        }

        let trailing = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trailing.isEmpty {
            guard let value = parseString(trailing) else { return nil }
            items.append(value)
        }

        return items
    }

    static func parseInlineStringMap(_ raw: String) -> [String: String]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}") else { return nil }
        let inner = trimmed.dropFirst().dropLast()

        var pairs: [String] = []
        var token = ""
        var inDoubleQuote = false
        var inSingleQuote = false
        var escaped = false

        for ch in inner {
            if inDoubleQuote {
                token.append(ch)
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDoubleQuote = false
                }
            } else if inSingleQuote {
                token.append(ch)
                if ch == "'" {
                    inSingleQuote = false
                }
            } else if ch == "\"" {
                inDoubleQuote = true
                token.append(ch)
            } else if ch == "'" {
                inSingleQuote = true
                token.append(ch)
            } else if ch == "," {
                let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    pairs.append(cleaned)
                }
                token = ""
            } else {
                token.append(ch)
            }
        }

        let trailing = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trailing.isEmpty {
            pairs.append(trailing)
        }

        var map: [String: String] = [:]
        for pair in pairs {
            guard let eqIndex = findAssignmentEquals(in: pair) else { return nil }
            let rawKey = pair[..<eqIndex].trimmingCharacters(in: .whitespacesAndNewlines)
            let rawVal = pair[pair.index(after: eqIndex)...].trimmingCharacters(in: .whitespacesAndNewlines)
            let key = unquoteKey(rawKey)
            guard !key.isEmpty, let value = parseString(rawVal) else { return nil }
            map[key] = value
        }
        return map
    }
}

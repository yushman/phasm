import Foundation

public enum PluginActionContext: String, Sendable, Equatable, CaseIterable, Hashable {
    case editor
    case fileTree = "file_tree"
    case global

    public static func parse(_ raw: String) -> PluginActionContext? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
        {
        case "editor":
            return .editor
        case "file_tree", "filetree", "project_tree", "tree":
            return .fileTree
        case "global", "palette", "command_palette":
            return .global
        default:
            return nil
        }
    }
}

public struct PluginAction: Identifiable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var command: String
    public var args: [String]
    public var contexts: [PluginActionContext]
    public var extensions: [String]
    public var inTerminal: Bool
    public var pluginDirectory: URL?

    public init(
        id: String? = nil,
        name: String,
        command: String,
        args: [String] = [],
        contexts: [PluginActionContext] = [],
        extensions: [String] = [],
        inTerminal: Bool = false,
        pluginDirectory: URL? = nil
    ) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let explicitID = id?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let explicitID, !explicitID.isEmpty {
            self.id = explicitID
        } else {
            self.id = AgentPreset.makeID(from: trimmedName)
        }
        self.name = trimmedName
        self.command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        self.args = args
        self.contexts = contexts
        self.extensions = FormatterPreset.normalizeExtensions(extensions)
        self.inTerminal = inTerminal
        self.pluginDirectory = pluginDirectory?.standardizedFileURL
    }

    public func matches(context: PluginActionContext, fileURL: URL?) -> Bool {
        matches(contexts: [context], fileURL: fileURL)
    }

    public func matches(contexts activeContexts: Set<PluginActionContext>, fileURL: URL?) -> Bool {
        if !contexts.isEmpty && !contexts.contains(where: { activeContexts.contains($0) }) {
            return false
        }
        if !extensions.isEmpty {
            guard let fileURL else { return false }
            let ext = FormatterPreset.normalizeExtension(fileURL.pathExtension)
            guard !ext.isEmpty, extensions.contains(ext) else { return false }
        }
        return true
    }
}

public struct PluginView: Identifiable, Sendable, Equatable {
    public let id: String
    public var pluginID: String
    public var name: String
    public var entry: String
    public var devURL: String?
    public var icon: String?
    public var singleton: Bool
    public var pluginDirectory: URL

    public init(
        id: String? = nil,
        pluginID: String,
        name: String,
        entry: String,
        devURL: String? = nil,
        icon: String? = nil,
        singleton: Bool = true,
        pluginDirectory: URL
    ) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let explicitID = id?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let explicitID, !explicitID.isEmpty {
            self.id = explicitID
        } else {
            self.id = AgentPreset.makeID(from: trimmedName)
        }
        self.pluginID = pluginID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmedName
        self.entry = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDevURL = devURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.devURL = (trimmedDevURL?.isEmpty == false) ? trimmedDevURL : nil
        let trimmedIcon = icon?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.icon = (trimmedIcon?.isEmpty == false) ? trimmedIcon : nil
        self.singleton = singleton
        self.pluginDirectory = pluginDirectory.standardizedFileURL
    }
}

public enum PluginViewAssetResolver {
    public struct ResolvedAsset: Sendable, Equatable {
        public let url: URL
        public let mimeType: String

        public init(url: URL, mimeType: String) {
            self.url = url
            self.mimeType = mimeType
        }
    }

    public static func resolve(
        requestPath: String,
        in pluginDirectory: URL,
        fileManager: FileManager = .default
    ) -> ResolvedAsset? {
        var cleaned = requestPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if let delimiterIndex = cleaned.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            cleaned = String(cleaned[..<delimiterIndex])
        }
        guard let decoded = cleaned.removingPercentEncoding,
              !decoded.contains("\0") else {
            return nil
        }

        var relativePath = decoded
        while relativePath.hasPrefix("/") {
            relativePath.removeFirst()
        }
        guard !relativePath.isEmpty else { return nil }

        let segments = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        if segments.contains("..") {
            return nil
        }

        let rootURL = pluginDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let rootPath = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"

        let candidateURL = rootURL
            .appendingPathComponent(relativePath)
            .standardizedFileURL
            .resolvingSymlinksInPath()

        guard candidateURL.path.hasPrefix(rootPath) else {
            return nil
        }

        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: candidateURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            return nil
        }

        return ResolvedAsset(
            url: candidateURL,
            mimeType: mimeType(for: candidateURL)
        )
    }

    public static func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "html", "htm":
            return "text/html; charset=utf-8"
        case "js", "mjs", "cjs":
            return "application/javascript; charset=utf-8"
        case "css":
            return "text/css; charset=utf-8"
        case "json", "map":
            return "application/json; charset=utf-8"
        case "svg":
            return "image/svg+xml"
        case "png":
            return "image/png"
        case "jpg", "jpeg":
            return "image/jpeg"
        case "gif":
            return "image/gif"
        case "webp":
            return "image/webp"
        case "ico":
            return "image/x-icon"
        case "woff":
            return "font/woff"
        case "woff2":
            return "font/woff2"
        case "ttf":
            return "font/ttf"
        case "otf":
            return "font/otf"
        case "wasm":
            return "application/wasm"
        case "txt":
            return "text/plain; charset=utf-8"
        default:
            return "application/octet-stream"
        }
    }
}

public struct PhasmPlugin: Identifiable, Sendable, Equatable {
    struct FormatterMetadata: Sendable, Equatable {
        var explicitID: String?
        var explicitName: String?
    }

    public let id: String
    public var name: String
    public var version: String?
    public var description: String?
    public var enabled: Bool
    public var directory: URL
    public var theme: PhasmTheme?
    public var themes: [PhasmColorPalette]
    public var agents: [AgentPreset]
    public var formatters: [FormatterPreset]
    public var actions: [PluginAction]
    public var views: [PluginView]
    var formatterMetadata: [FormatterMetadata]

    public init(
        id: String,
        name: String,
        version: String? = nil,
        description: String? = nil,
        enabled: Bool = true,
        directory: URL,
        theme: PhasmTheme? = nil,
        themes: [PhasmColorPalette] = [],
        agents: [AgentPreset] = [],
        formatters: [FormatterPreset] = [],
        actions: [PluginAction] = [],
        views: [PluginView] = []
    ) {
        self.init(
            id: id,
            name: name,
            version: version,
            description: description,
            enabled: enabled,
            directory: directory,
            theme: theme,
            themes: themes,
            agents: agents,
            formatters: formatters,
            actions: actions,
            views: views,
            formatterMetadata: []
        )
    }

    init(
        id: String,
        name: String,
        version: String? = nil,
        description: String? = nil,
        enabled: Bool = true,
        directory: URL,
        theme: PhasmTheme? = nil,
        themes: [PhasmColorPalette] = [],
        agents: [AgentPreset] = [],
        formatters: [FormatterPreset] = [],
        actions: [PluginAction] = [],
        views: [PluginView] = [],
        formatterMetadata: [FormatterMetadata]
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.description = description
        self.enabled = enabled
        self.directory = directory.standardizedFileURL
        self.theme = theme
        self.themes = themes
        self.agents = agents
        self.formatters = formatters
        self.actions = actions
        self.views = views
        self.formatterMetadata = formatterMetadata
    }

    public static func == (lhs: PhasmPlugin, rhs: PhasmPlugin) -> Bool {
        lhs.id == rhs.id
            && lhs.name == rhs.name
            && lhs.version == rhs.version
            && lhs.description == rhs.description
            && lhs.enabled == rhs.enabled
            && lhs.directory == rhs.directory
            && lhs.theme == rhs.theme
            && lhs.themes == rhs.themes
            && lhs.agents == rhs.agents
            && lhs.formatters == rhs.formatters
            && lhs.actions == rhs.actions
            && lhs.views == rhs.views
    }
}

public enum PhasmPluginLoader {
    public static var defaultGlobalPluginsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/phasm/plugins", isDirectory: true)
    }

    public static func projectPluginsDirectory(for projectRoot: URL) -> URL {
        projectRoot.standardizedFileURL
            .appendingPathComponent(".phasm/plugins", isDirectory: true)
    }

    public static func discoverPlugins(
        in pluginsDirectory: URL,
        fileManager: FileManager = .default
    ) -> [PhasmPlugin] {
        let root = pluginsDirectory.standardizedFileURL
        guard let entries = try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let directories = entries
            .filter { url in
                var isDir: ObjCBool = false
                return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var plugins: [PhasmPlugin] = []
        for dir in directories {
            let manifestURL = dir.appendingPathComponent("plugin.toml")
            guard fileManager.fileExists(atPath: manifestURL.path),
                  let contents = try? String(contentsOf: manifestURL, encoding: .utf8),
                  let plugin = parse(toml: contents, directory: dir),
                  plugin.enabled else {
                continue
            }
            plugins.append(plugin)
        }
        return plugins
    }

    public static func parse(toml: String, directory: URL) -> PhasmPlugin? {
        let parsed = PhasmConfigLoader.parseTOML(toml)
        guard !parsed.hasSyntaxError else { return nil }

        let standardizedDir = directory.standardizedFileURL
        let folderName = standardizedDir.lastPathComponent

        var pluginID = AgentPreset.makeID(from: folderName)
        var pluginName = folderName
        var version: String?
        var description: String?
        var enabled = true
        var theme: PhasmTheme?

        for (section, key, rawValue) in parsed.entries {
            let cleanSection = section.replacingOccurrences(of: "_", with: "").lowercased()
            let cleanKey = key.replacingOccurrences(of: "_", with: "").lowercased()

            if cleanSection == "plugin" {
                switch cleanKey {
                case "id":
                    if let str = PhasmConfigLoader.parseString(rawValue)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !str.isEmpty {
                        pluginID = str
                    }
                case "name":
                    if let str = PhasmConfigLoader.parseString(rawValue)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !str.isEmpty {
                        pluginName = str
                    }
                case "version":
                    if let str = PhasmConfigLoader.parseString(rawValue)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !str.isEmpty {
                        version = str
                    }
                case "description":
                    if let str = PhasmConfigLoader.parseString(rawValue)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !str.isEmpty {
                        description = str
                    }
                case "enabled":
                    if let flag = PhasmConfigLoader.parseBool(rawValue) {
                        enabled = flag
                    }
                case "theme":
                    if let str = PhasmConfigLoader.parseString(rawValue),
                       let parsedTheme = PhasmTheme(rawValue: str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
                        theme = parsedTheme
                    }
                default:
                    break
                }
            } else if cleanSection.isEmpty && cleanKey == "theme" {
                if let str = PhasmConfigLoader.parseString(rawValue),
                   let parsedTheme = PhasmTheme(rawValue: str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
                    theme = parsedTheme
                }
            }
        }

        let agents = PhasmConfigLoader.buildAgents(
            from: parsed.agentTables,
            pluginDirectory: standardizedDir
        )
        let parsedFormatters = PhasmConfigLoader.buildFormatters(
            from: parsed.formatterTables,
            pluginDirectory: standardizedDir
        )
        let formatters = parsedFormatters.map(\.preset)
        let formatterMetadata = parsedFormatters.map {
            PhasmPlugin.FormatterMetadata(explicitID: $0.explicitID, explicitName: $0.explicitName)
        }
        let actions = PhasmConfigLoader.buildActions(
            from: parsed.actionTables,
            pluginDirectory: standardizedDir
        )
        let views = PhasmConfigLoader.buildViews(
            from: parsed.viewTables,
            pluginID: pluginID,
            pluginDirectory: standardizedDir
        )
        let themes = PhasmConfigLoader.buildThemes(from: parsed.themeTables)

        return PhasmPlugin(
            id: pluginID,
            name: pluginName,
            version: version,
            description: description,
            enabled: enabled,
            directory: standardizedDir,
            theme: theme,
            themes: themes,
            agents: agents,
            formatters: formatters,
            actions: actions,
            views: views,
            formatterMetadata: formatterMetadata
        )
    }

    public static func apply(_ plugin: PhasmPlugin, to config: inout PhasmConfig) {
        guard plugin.enabled else { return }

        if let theme = plugin.theme {
            config.theme = theme
        }
        for palette in plugin.themes {
            PhasmConfigLoader.upsertTheme(palette, into: &config)
        }
        for agent in plugin.agents {
            PhasmConfigLoader.upsertAgent(agent, into: &config)
        }
        for (index, formatter) in plugin.formatters.enumerated() {
            let metadata = index < plugin.formatterMetadata.count ? plugin.formatterMetadata[index] : nil
            PhasmConfigLoader.upsertFormatter(
                formatter,
                explicitID: metadata?.explicitID,
                explicitName: metadata?.explicitName,
                into: &config
            )
        }
        for action in plugin.actions {
            PhasmConfigLoader.upsertAction(action, into: &config)
        }
        for view in plugin.views {
            PhasmConfigLoader.upsertView(view, into: &config)
        }
        config.plugins.append(plugin)
    }

    public static func resolveRelativeExecutablePath(_ command: String, relativeTo pluginDirectory: URL) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("./") || trimmed.hasPrefix("../") else {
            return trimmed
        }
        return pluginDirectory.standardizedFileURL
            .appendingPathComponent(trimmed)
            .standardizedFileURL
            .path
    }

    public static func resolveRelativeShellCommand(_ command: String, relativeTo pluginDirectory: URL) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("./") || trimmed.hasPrefix("../") else {
            return trimmed
        }

        if let splitIndex = trimmed.firstIndex(where: { $0.isWhitespace }) {
            let firstToken = String(trimmed[..<splitIndex])
            let remainder = String(trimmed[splitIndex...])
            let resolvedPath = pluginDirectory.standardizedFileURL
                .appendingPathComponent(firstToken)
                .standardizedFileURL
                .path
            return PluginActionService.shellQuote(resolvedPath) + remainder
        } else {
            let resolvedPath = pluginDirectory.standardizedFileURL
                .appendingPathComponent(trimmed)
                .standardizedFileURL
                .path
            return PluginActionService.shellQuote(resolvedPath)
        }
    }
}

public struct PluginAllowedOrigin: Equatable, Sendable {
    public let scheme: String
    public let host: String
    public let port: Int?

    public init?(urlString: String?) {
        guard let urlString,
              let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = Self.normalizedHost(from: url),
              host == "localhost" || host == "127.0.0.1" || host == "::1" else {
            return nil
        }
        self.scheme = scheme
        self.host = host
        self.port = url.port
    }

    public func matches(_ url: URL) -> Bool {
        guard let urlScheme = url.scheme?.lowercased(),
              let urlHost = Self.normalizedHost(from: url) else {
            return false
        }
        return urlScheme == scheme && urlHost == host && url.port == port
    }

    private static func normalizedHost(from url: URL) -> String? {
        guard let raw = url.host?.lowercased(), !raw.isEmpty else {
            return nil
        }
        return raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    }
}

public enum PluginPathResolver {
    public static func resolvePathURL(
        _ rawPath: String,
        workspaceRoot: URL?,
        pluginDirectory: URL
    ) -> URL {
        let expanded = (rawPath as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded).standardizedFileURL
        }
        let base = workspaceRoot ?? pluginDirectory
        return base.appendingPathComponent(expanded).standardizedFileURL
    }
}

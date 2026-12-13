import Foundation

public enum AgentCapabilityScope: String, Sendable, Equatable {
    case project
    case global
    case plugin
    case session
}

public struct AgentSkillItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let description: String?
    public let scope: AgentCapabilityScope
    public let sourcePath: URL

    public init(
        id: String,
        name: String,
        description: String?,
        scope: AgentCapabilityScope,
        sourcePath: URL
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.scope = scope
        self.sourcePath = sourcePath
    }
}

public struct AgentMCPServerItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let detail: String?
    public let toolCount: Int?
    public let scope: AgentCapabilityScope
    public let sourcePath: URL

    public init(
        id: String,
        name: String,
        detail: String?,
        toolCount: Int?,
        scope: AgentCapabilityScope,
        sourcePath: URL
    ) {
        self.id = id
        self.name = name
        self.detail = detail
        self.toolCount = toolCount
        self.scope = scope
        self.sourcePath = sourcePath
    }
}

public struct AgentToolItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let source: String?
    public let scope: AgentCapabilityScope

    public init(
        id: String,
        name: String,
        source: String?,
        scope: AgentCapabilityScope
    ) {
        self.id = id
        self.name = name
        self.source = source
        self.scope = scope
    }
}

public struct AgentCapabilitiesSnapshot: Sendable, Equatable {
    public static let empty = AgentCapabilitiesSnapshot(skills: [], mcpServers: [], tools: [])

    public let skills: [AgentSkillItem]
    public let mcpServers: [AgentMCPServerItem]
    public let tools: [AgentToolItem]

    public var isEmpty: Bool {
        skills.isEmpty && mcpServers.isEmpty && tools.isEmpty
    }

    public init(
        skills: [AgentSkillItem],
        mcpServers: [AgentMCPServerItem],
        tools: [AgentToolItem]
    ) {
        self.skills = skills
        self.mcpServers = mcpServers
        self.tools = tools
    }
}

public enum AgentCapabilitiesLoader: Sendable {
    private static let frontmatterReadBytes = 16_384
    private static let sessionHeadReadBytes = 65_536
    private static let maxSessionHeadLines = 80

    public static func load(
        agentKind: AgentResumeKind,
        preset: AgentPreset? = nil,
        workingDirectory: URL? = nil,
        repositoryRoot: URL? = nil,
        externalSessionID: String? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> AgentCapabilitiesSnapshot {
        let fm = FileManager.default
        let configURL = AgentSessionDiscovery.resolvedConfigURL(
            for: agentKind,
            preset: preset,
            homeDirectory: homeDirectory
        )
        let projectRoots = deduplicatedProjectRoots(
            workingDirectory: workingDirectory,
            repositoryRoot: repositoryRoot
        )

        let skills = discoverSkills(
            agentKind: agentKind,
            configURL: configURL,
            projectRoots: projectRoots,
            homeDirectory: homeDirectory,
            fileManager: fm
        )

        let (mcpServers, agyMCPTools) = discoverMCPServers(
            agentKind: agentKind,
            configURL: configURL,
            projectRoots: projectRoots,
            homeDirectory: homeDirectory,
            fileManager: fm
        )

        let tools = discoverTools(
            agentKind: agentKind,
            preset: preset,
            configURL: configURL,
            projectRoots: projectRoots,
            externalSessionID: externalSessionID,
            homeDirectory: homeDirectory,
            agyMCPTools: agyMCPTools,
            fileManager: fm
        )

        return AgentCapabilitiesSnapshot(
            skills: skills,
            mcpServers: mcpServers,
            tools: tools
        )
    }

    // MARK: - Skills Discovery

    private static func discoverSkills(
        agentKind: AgentResumeKind,
        configURL: URL,
        projectRoots: [URL],
        homeDirectory: URL,
        fileManager: FileManager
    ) -> [AgentSkillItem] {
        var results: [AgentSkillItem] = []
        var seenNames = Set<String>()

        func appendSkill(_ item: AgentSkillItem) {
            let key = item.name.lowercased()
            guard !key.isEmpty, seenNames.insert(key).inserted else { return }
            results.append(item)
        }

        // 1. Project roots (highest priority)
        for root in projectRoots {
            switch agentKind {
            case .claude:
                for item in loadSkillsDirectory(
                    root.appendingPathComponent(".claude/skills", isDirectory: true),
                    scope: .project,
                    fileManager: fileManager
                ) {
                    appendSkill(item)
                }
                for item in loadCommandsDirectory(
                    root.appendingPathComponent(".claude/commands", isDirectory: true),
                    scope: .project,
                    fileManager: fileManager
                ) {
                    appendSkill(item)
                }
            case .codex:
                for item in loadSkillsDirectory(
                    root.appendingPathComponent(".codex/skills", isDirectory: true),
                    scope: .project,
                    fileManager: fileManager
                ) {
                    appendSkill(item)
                }
            case .opencode:
                for item in loadSkillsDirectory(
                    root.appendingPathComponent(".opencode/skills", isDirectory: true),
                    scope: .project,
                    fileManager: fileManager
                ) {
                    appendSkill(item)
                }
            case .agy:
                break
            }

            // Shared .agents/skills across all agents
            for item in loadSkillsDirectory(
                root.appendingPathComponent(".agents/skills", isDirectory: true),
                scope: .project,
                fileManager: fileManager
            ) {
                appendSkill(item)
            }
        }

        // 2. Plugin roots (plugin > global)
        if agentKind == .agy {
            let pluginsRoot = configURL
                .appendingPathComponent("config", isDirectory: true)
                .appendingPathComponent("plugins", isDirectory: true)
            for pluginDir in subdirectories(in: pluginsRoot, fileManager: fileManager) {
                let skillsDir = pluginDir.appendingPathComponent("skills", isDirectory: true)
                for item in loadSkillsDirectory(skillsDir, scope: .plugin, fileManager: fileManager) {
                    appendSkill(item)
                }
            }
        }

        // 3. Global roots
        switch agentKind {
        case .claude:
            for item in loadSkillsDirectory(
                configURL.appendingPathComponent("skills", isDirectory: true),
                scope: .global,
                fileManager: fileManager
            ) {
                appendSkill(item)
            }
            for item in loadCommandsDirectory(
                configURL.appendingPathComponent("commands", isDirectory: true),
                scope: .global,
                fileManager: fileManager
            ) {
                appendSkill(item)
            }
        case .codex:
            for item in loadSkillsDirectory(
                configURL.appendingPathComponent("skills", isDirectory: true),
                scope: .global,
                fileManager: fileManager
            ) {
                appendSkill(item)
            }
        case .agy:
            for item in loadSkillsDirectory(
                configURL.appendingPathComponent("skills", isDirectory: true),
                scope: .global,
                fileManager: fileManager
            ) {
                appendSkill(item)
            }
            for item in loadSkillsDirectory(
                configURL.appendingPathComponent("builtin/skills", isDirectory: true),
                scope: .global,
                fileManager: fileManager
            ) {
                appendSkill(item)
            }
        case .opencode:
            let xdgOpenCode = homeDirectory
                .appendingPathComponent(".config/opencode", isDirectory: true)
                .standardizedFileURL
            for item in loadSkillsDirectory(
                xdgOpenCode.appendingPathComponent("skills", isDirectory: true),
                scope: .global,
                fileManager: fileManager
            ) {
                appendSkill(item)
            }
            if normalizePath(configURL.path) != normalizePath(xdgOpenCode.path) {
                for item in loadSkillsDirectory(
                    configURL.appendingPathComponent("skills", isDirectory: true),
                    scope: .global,
                    fileManager: fileManager
                ) {
                    appendSkill(item)
                }
            }
        }

        return results.sorted(by: compareByName)
    }

    private static func loadSkillsDirectory(
        _ directory: URL,
        scope: AgentCapabilityScope,
        fileManager: FileManager
    ) -> [AgentSkillItem] {
        guard directoryExists(at: directory, fileManager: fileManager) else { return [] }
        var items: [AgentSkillItem] = []
        for subdir in subdirectories(in: directory, fileManager: fileManager) {
            let skillFile = subdir.appendingPathComponent("SKILL.md")
            guard regularFileExists(at: skillFile, fileManager: fileManager) else { continue }
            let frontmatter = parseMarkdownFrontmatter(at: skillFile)
            let fallbackName = subdir.lastPathComponent
            let name = nonEmptyTrimmed(frontmatter.name) ?? fallbackName
            guard !name.isEmpty else { continue }
            items.append(AgentSkillItem(
                id: "\(scope.rawValue):\(name.lowercased())",
                name: name,
                description: frontmatter.description,
                scope: scope,
                sourcePath: skillFile.standardizedFileURL
            ))
        }
        return items
    }

    private static func loadCommandsDirectory(
        _ directory: URL,
        scope: AgentCapabilityScope,
        fileManager: FileManager
    ) -> [AgentSkillItem] {
        guard directoryExists(at: directory, fileManager: fileManager) else { return [] }
        let files = (try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        var items: [AgentSkillItem] = []
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard file.pathExtension.lowercased() == "md" else { continue }
            guard regularFileExists(at: file, fileManager: fileManager) else { continue }
            let frontmatter = parseMarkdownFrontmatter(at: file)
            let fallbackName = file.deletingPathExtension().lastPathComponent
            let name = nonEmptyTrimmed(frontmatter.name) ?? fallbackName
            guard !name.isEmpty else { continue }
            items.append(AgentSkillItem(
                id: "\(scope.rawValue):\(name.lowercased())",
                name: name,
                description: frontmatter.description,
                scope: scope,
                sourcePath: file.standardizedFileURL
            ))
        }
        return items
    }

    // MARK: - MCP Discovery

    private static func discoverMCPServers(
        agentKind: AgentResumeKind,
        configURL: URL,
        projectRoots: [URL],
        homeDirectory: URL,
        fileManager: FileManager
    ) -> (servers: [AgentMCPServerItem], agyTools: [AgentToolItem]) {
        var results: [AgentMCPServerItem] = []
        var indexByKey: [String: Int] = [:]
        var agyTools: [AgentToolItem] = []

        func appendServer(_ item: AgentMCPServerItem) {
            let key = item.name.lowercased()
            guard !key.isEmpty, indexByKey[key] == nil else { return }
            indexByKey[key] = results.count
            results.append(item)
        }

        switch agentKind {
        case .claude:
            // Project .mcp.json
            for root in projectRoots {
                let mcpJSON = root.appendingPathComponent(".mcp.json")
                for item in loadJSONMCPServers(at: mcpJSON, key: "mcpServers", scope: .project, fileManager: fileManager) {
                    appendServer(item)
                }
            }

            // Global ~/.claude.json (project-specific projects[<cwd>].mcpServers first, then top-level mcpServers)
            let claudeJSON = homeDirectory.appendingPathComponent(".claude.json").standardizedFileURL
            if let rootObj = readJSONObject(at: claudeJSON, fileManager: fileManager) {
                if let projects = rootObj["projects"] as? [String: Any], !projectRoots.isEmpty {
                    let normalizedRoots = Set(projectRoots.map { normalizePath($0.path) })
                    for (projectKey, rawEntry) in projects.sorted(by: { $0.key < $1.key }) {
                        guard normalizedRoots.contains(normalizePath(projectKey)),
                              let entry = rawEntry as? [String: Any],
                              let servers = entry["mcpServers"] as? [String: Any]
                        else { continue }
                        for item in parseJSONMCPServersDict(servers, scope: .project, sourcePath: claudeJSON) {
                            appendServer(item)
                        }
                    }
                }
                if let servers = rootObj["mcpServers"] as? [String: Any] {
                    for item in parseJSONMCPServersDict(servers, scope: .global, sourcePath: claudeJSON) {
                        appendServer(item)
                    }
                }
            }

            // Global <configURL>/settings.json
            let settingsJSON = configURL.appendingPathComponent("settings.json")
            for item in loadJSONMCPServers(at: settingsJSON, key: "mcpServers", scope: .global, fileManager: fileManager) {
                appendServer(item)
            }

        case .codex:
            // Project .codex/config.toml
            for root in projectRoots {
                let projectTOML = root.appendingPathComponent(".codex/config.toml")
                for item in loadCodexTOMLMCPServers(at: projectTOML, scope: .project, fileManager: fileManager) {
                    appendServer(item)
                }
            }
            // Global <configURL>/config.toml
            let globalTOML = configURL.appendingPathComponent("config.toml")
            for item in loadCodexTOMLMCPServers(at: globalTOML, scope: .global, fileManager: fileManager) {
                appendServer(item)
            }

        case .agy:
            let mcpConfigJSON = configURL.appendingPathComponent("mcp_config.json")
            for item in loadJSONMCPServers(at: mcpConfigJSON, key: "mcpServers", scope: .global, fileManager: fileManager) {
                appendServer(item)
            }

            let mcpDir = configURL.appendingPathComponent("mcp", isDirectory: true)
            for serverDir in subdirectories(in: mcpDir, fileManager: fileManager) {
                let serverName = serverDir.lastPathComponent
                guard !serverName.isEmpty else { continue }
                let toolFiles = jsonFiles(in: serverDir, fileManager: fileManager)
                let toolCount = toolFiles.count

                for toolFile in toolFiles {
                    let toolName = toolFile.deletingPathExtension().lastPathComponent
                    guard !toolName.isEmpty else { continue }
                    agyTools.append(AgentToolItem(
                        id: "global:mcp:\(serverName.lowercased()):\(toolName.lowercased())",
                        name: toolName,
                        source: "MCP: \(serverName)",
                        scope: .global
                    ))
                }

                let key = serverName.lowercased()
                if let existingIndex = indexByKey[key] {
                    let existing = results[existingIndex]
                    results[existingIndex] = AgentMCPServerItem(
                        id: existing.id,
                        name: existing.name,
                        detail: existing.detail,
                        toolCount: toolCount,
                        scope: existing.scope,
                        sourcePath: existing.sourcePath
                    )
                } else {
                    appendServer(AgentMCPServerItem(
                        id: "global:\(key)",
                        name: serverName,
                        detail: nil,
                        toolCount: toolCount,
                        scope: .global,
                        sourcePath: serverDir.standardizedFileURL
                    ))
                }
            }

        case .opencode:
            // Project opencode.json
            for root in projectRoots {
                let projectJSON = root.appendingPathComponent("opencode.json")
                for item in loadJSONMCPServers(at: projectJSON, key: "mcp", scope: .project, fileManager: fileManager) {
                    appendServer(item)
                }
            }
            // Global ~/.config/opencode/opencode.json
            let globalJSON = homeDirectory
                .appendingPathComponent(".config/opencode/opencode.json")
                .standardizedFileURL
            for item in loadJSONMCPServers(at: globalJSON, key: "mcp", scope: .global, fileManager: fileManager) {
                appendServer(item)
            }
        }

        return (results.sorted(by: compareByName), agyTools)
    }

    private static func loadJSONMCPServers(
        at url: URL,
        key: String,
        scope: AgentCapabilityScope,
        fileManager: FileManager
    ) -> [AgentMCPServerItem] {
        guard let root = readJSONObject(at: url, fileManager: fileManager),
              let dict = root[key] as? [String: Any]
        else { return [] }
        return parseJSONMCPServersDict(dict, scope: scope, sourcePath: url.standardizedFileURL)
    }

    private static func parseJSONMCPServersDict(
        _ dict: [String: Any],
        scope: AgentCapabilityScope,
        sourcePath: URL
    ) -> [AgentMCPServerItem] {
        var items: [AgentMCPServerItem] = []
        for (rawName, rawConfig) in dict.sorted(by: { $0.key < $1.key }) {
            guard let name = nonEmptyTrimmed(rawName) else { continue }
            let detail = extractMCPDetail(from: rawConfig as? [String: Any])
            items.append(AgentMCPServerItem(
                id: "\(scope.rawValue):\(name.lowercased())",
                name: name,
                detail: detail,
                toolCount: nil,
                scope: scope,
                sourcePath: sourcePath
            ))
        }
        return items
    }

    private static func extractMCPDetail(from config: [String: Any]?) -> String? {
        guard let config else { return nil }
        if let url = nonEmptyTrimmed(config["url"] as? String) {
            return url
        }
        if let serverURL = nonEmptyTrimmed(config["serverUrl"] as? String) {
            return serverURL
        }
        if let command = nonEmptyTrimmed(config["command"] as? String) {
            let args = (config["args"] as? [String] ?? []).compactMap(nonEmptyTrimmed)
            if args.isEmpty {
                return command
            }
            let previewArgs = args.prefix(2).joined(separator: " ")
            return "\(command) \(previewArgs)"
        }
        if let commandArray = config["command"] as? [String] {
            let parts = commandArray.compactMap(nonEmptyTrimmed)
            if !parts.isEmpty {
                return parts.prefix(3).joined(separator: " ")
            }
        }
        return nil
    }

    private static func loadCodexTOMLMCPServers(
        at url: URL,
        scope: AgentCapabilityScope,
        fileManager: FileManager
    ) -> [AgentMCPServerItem] {
        guard regularFileExists(at: url, fileManager: fileManager),
              let content = try? String(contentsOf: url, encoding: .utf8)
        else { return [] }

        struct ParsedServer {
            var name: String
            var url: String?
            var command: String?
            var args: [String] = []
        }

        var servers: [String: ParsedServer] = [:]
        var orderedKeys: [String] = []
        var activeServerKey: String?

        content.enumerateLines { rawLine, _ in
            let line = stripTOMLComment(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return }

            if line.hasPrefix("["), line.hasSuffix("]") {
                let header = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                if let serverName = parseCodexMCPTableHeader(header) {
                    let key = serverName.lowercased()
                    if servers[key] == nil {
                        servers[key] = ParsedServer(name: serverName)
                        orderedKeys.append(key)
                    }
                    activeServerKey = key
                } else {
                    activeServerKey = nil
                }
                return
            }

            guard let activeKey = activeServerKey,
                  let eqIndex = line.firstIndex(of: "=")
            else { return }

            let field = line[..<eqIndex].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eqIndex)...].trimmingCharacters(in: .whitespaces)

            switch field {
            case "url":
                if let parsed = parseTOMLString(value) {
                    servers[activeKey]?.url = parsed
                }
            case "command":
                if let parsed = parseTOMLString(value) {
                    servers[activeKey]?.command = parsed
                }
            case "args":
                let parsedArgs = parseTOMLStringArray(value)
                if !parsedArgs.isEmpty {
                    servers[activeKey]?.args = parsedArgs
                }
            default:
                break
            }
        }

        let standardized = url.standardizedFileURL
        return orderedKeys.compactMap { key in
            guard let entry = servers[key] else { return nil }
            let detail: String?
            if let serverURL = nonEmptyTrimmed(entry.url) {
                detail = serverURL
            } else if let command = nonEmptyTrimmed(entry.command) {
                if entry.args.isEmpty {
                    detail = command
                } else {
                    detail = "\(command) \(entry.args.prefix(2).joined(separator: " "))"
                }
            } else {
                detail = nil
            }
            return AgentMCPServerItem(
                id: "\(scope.rawValue):\(key)",
                name: entry.name,
                detail: detail,
                toolCount: nil,
                scope: scope,
                sourcePath: standardized
            )
        }
    }

    private static func parseCodexMCPTableHeader(_ header: String) -> String? {
        let prefix = "mcp_servers."
        guard header.hasPrefix(prefix) else { return nil }
        let remainder = String(header.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        guard !remainder.isEmpty else { return nil }

        if remainder.hasPrefix("\"") {
            let inner = remainder.dropFirst()
            guard let closingQuote = inner.firstIndex(of: "\"") else { return nil }
            let afterClosing = inner[inner.index(after: closingQuote)...].trimmingCharacters(in: .whitespaces)
            guard afterClosing.isEmpty else { return nil }
            return nonEmptyTrimmed(String(inner[..<closingQuote]))
        }
        if remainder.hasPrefix("'") {
            let inner = remainder.dropFirst()
            guard let closingQuote = inner.firstIndex(of: "'") else { return nil }
            let afterClosing = inner[inner.index(after: closingQuote)...].trimmingCharacters(in: .whitespaces)
            guard afterClosing.isEmpty else { return nil }
            return nonEmptyTrimmed(String(inner[..<closingQuote]))
        }
        // Ignore subtables such as mcp_servers.github.env
        guard !remainder.contains(".") else { return nil }
        return nonEmptyTrimmed(remainder)
    }

    private static func stripTOMLComment(_ line: String) -> String {
        var inDoubleQuotes = false
        var inSingleQuotes = false
        var escaped = false

        for (index, ch) in line.enumerated() {
            if escaped {
                escaped = false
                continue
            }
            if ch == "\\" && inDoubleQuotes {
                escaped = true
                continue
            }
            if ch == "\"" && !inSingleQuotes {
                inDoubleQuotes.toggle()
            } else if ch == "'" && !inDoubleQuotes {
                inSingleQuotes.toggle()
            } else if ch == "#" && !inDoubleQuotes && !inSingleQuotes {
                let cut = line.index(line.startIndex, offsetBy: index)
                return String(line[..<cut])
            }
        }
        return line
    }

    private static func parseTOMLString(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return nil }
        if trimmed.hasPrefix("\""), trimmed.hasSuffix("\"") {
            let inner = String(trimmed.dropFirst().dropLast())
            return nonEmptyTrimmed(
                inner
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\\\", with: "\\")
            )
        }
        if trimmed.hasPrefix("'"), trimmed.hasSuffix("'") {
            return nonEmptyTrimmed(String(trimmed.dropFirst().dropLast()))
        }
        return nil
    }

    private static func parseTOMLStringArray(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("["), trimmed.hasSuffix("]") else { return [] }
        let body = String(trimmed.dropFirst().dropLast())
        var items: [String] = []
        var current = ""
        var inDouble = false
        var inSingle = false
        var escaped = false

        for ch in body {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && inDouble {
                current.append(ch)
                escaped = true
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
                current.append(ch)
            } else if ch == "'" && !inDouble {
                inSingle.toggle()
                current.append(ch)
            } else if ch == "," && !inDouble && !inSingle {
                if let parsed = parseTOMLString(current) {
                    items.append(parsed)
                }
                current = ""
            } else {
                current.append(ch)
            }
        }
        if let parsed = parseTOMLString(current) {
            items.append(parsed)
        }
        return items
    }

    // MARK: - Tools Discovery

    private static func discoverTools(
        agentKind: AgentResumeKind,
        preset: AgentPreset?,
        configURL: URL,
        projectRoots: [URL],
        externalSessionID: String?,
        homeDirectory: URL,
        agyMCPTools: [AgentToolItem],
        fileManager: FileManager
    ) -> [AgentToolItem] {
        var results: [AgentToolItem] = []
        var seenNames = Set<String>()

        func appendTool(_ item: AgentToolItem) {
            let key = item.name.lowercased()
            guard !key.isEmpty, seenNames.insert(key).inserted else { return }
            results.append(item)
        }

        switch agentKind {
        case .claude:
            if let sessionID = nonEmptyTrimmed(externalSessionID) {
                let sessionsURL = AgentSessionDiscovery.resolvedSessionsURL(
                    for: .claude,
                    preset: preset,
                    homeDirectory: homeDirectory
                )
                if let jsonlURL = locateClaudeSessionJSONL(
                    sessionID: sessionID,
                    sessionsURL: sessionsURL,
                    projectRoots: projectRoots,
                    fileManager: fileManager
                ) {
                    for toolName in extractClaudeSessionInitTools(at: jsonlURL) {
                        appendTool(AgentToolItem(
                            id: "session:\(toolName.lowercased())",
                            name: toolName,
                            source: "Session",
                            scope: .session
                        ))
                    }
                }
            }

            for root in projectRoots {
                let projectSettings = root.appendingPathComponent(".claude/settings.json")
                for entry in loadClaudeAllowedPermissions(at: projectSettings, fileManager: fileManager) {
                    appendTool(AgentToolItem(
                        id: "project:\(entry.lowercased())",
                        name: entry,
                        source: "Allowed",
                        scope: .project
                    ))
                }
            }

            let globalSettings = configURL.appendingPathComponent("settings.json")
            for entry in loadClaudeAllowedPermissions(at: globalSettings, fileManager: fileManager) {
                appendTool(AgentToolItem(
                    id: "global:\(entry.lowercased())",
                    name: entry,
                    source: "Allowed",
                    scope: .global
                ))
            }

        case .agy:
            for item in agyMCPTools {
                appendTool(item)
            }

        case .codex, .opencode:
            break
        }

        return results.sorted(by: compareByName)
    }

    private static func locateClaudeSessionJSONL(
        sessionID: String,
        sessionsURL: URL,
        projectRoots: [URL],
        fileManager: FileManager
    ) -> URL? {
        guard directoryExists(at: sessionsURL, fileManager: fileManager) else { return nil }
        let fileName = "\(sessionID).jsonl"

        for root in projectRoots {
            let encoded = normalizePath(root.path).replacingOccurrences(of: "/", with: "-")
            let candidate = sessionsURL
                .appendingPathComponent(encoded, isDirectory: true)
                .appendingPathComponent(fileName)
            if regularFileExists(at: candidate, fileManager: fileManager) {
                return candidate
            }
        }

        for subdir in subdirectories(in: sessionsURL, fileManager: fileManager) {
            let candidate = subdir.appendingPathComponent(fileName)
            if regularFileExists(at: candidate, fileManager: fileManager) {
                return candidate
            }
        }
        return nil
    }

    private static func extractClaudeSessionInitTools(at url: URL) -> [String] {
        for line in readHeadLines(at: url, maxBytes: sessionHeadReadBytes, maxLines: maxSessionHeadLines) {
            guard let data = line.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  (obj["type"] as? String) == "system",
                  (obj["subtype"] as? String) == "init",
                  let tools = obj["tools"] as? [String]
            else { continue }
            return tools.compactMap(nonEmptyTrimmed)
        }
        return []
    }

    private static func loadClaudeAllowedPermissions(
        at url: URL,
        fileManager: FileManager
    ) -> [String] {
        guard let root = readJSONObject(at: url, fileManager: fileManager),
              let permissions = root["permissions"] as? [String: Any],
              let allow = permissions["allow"] as? [String]
        else { return [] }
        return allow.compactMap(nonEmptyTrimmed)
    }

    // MARK: - Frontmatter Parsing

    private static func parseMarkdownFrontmatter(at url: URL) -> (name: String?, description: String?) {
        guard let data = readHeadData(at: url, maxBytes: frontmatterReadBytes),
              var text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        else { return (nil, nil) }

        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }

        var lines: [String] = []
        text.enumerateLines { line, _ in
            lines.append(line)
        }
        guard let firstLine = lines.first,
              firstLine.trimmingCharacters(in: .whitespaces) == "---"
        else { return (nil, nil) }

        var frontmatterLines: [String] = []
        var foundClosing = false
        for line in lines.dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                foundClosing = true
                break
            }
            frontmatterLines.append(line)
        }
        guard foundClosing else { return (nil, nil) }

        var name: String?
        var description: String?
        var index = 0
        while index < frontmatterLines.count {
            let line = frontmatterLines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                index += 1
                continue
            }

            if let colonIndex = line.firstIndex(of: ":") {
                let rawKey = line[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
                let rawValue = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespaces)

                if rawKey == "name" || rawKey == "description" {
                    let resolvedValue: String?
                    if rawValue == "|" || rawValue == ">" || rawValue == "|-" || rawValue == ">-" {
                        var blockParts: [String] = []
                        var nextIndex = index + 1
                        while nextIndex < frontmatterLines.count {
                            let nextLine = frontmatterLines[nextIndex]
                            if nextLine.hasPrefix(" ") || nextLine.hasPrefix("\t") {
                                let part = nextLine.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !part.isEmpty {
                                    blockParts.append(part)
                                }
                                nextIndex += 1
                            } else if nextLine.trimmingCharacters(in: .whitespaces).isEmpty {
                                nextIndex += 1
                            } else {
                                break
                            }
                        }
                        index = nextIndex
                        resolvedValue = collapseSingleLine(blockParts.joined(separator: " "))
                    } else {
                        index += 1
                        resolvedValue = collapseSingleLine(unquoteYAMLValue(rawValue))
                    }

                    if rawKey == "name", name == nil {
                        name = resolvedValue
                    } else if rawKey == "description", description == nil {
                        description = resolvedValue
                    }
                    continue
                }
            }
            index += 1
        }

        return (name, description)
    }

    private static func unquoteYAMLValue(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return trimmed }
        if (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\""))
            || (trimmed.hasPrefix("'") && trimmed.hasSuffix("'"))
        {
            return String(trimmed.dropFirst().dropLast())
        }
        return trimmed
    }

    private static func collapseSingleLine(_ text: String) -> String? {
        let parts = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " ")
    }

    // MARK: - Filesystem & Helpers

    private static func deduplicatedProjectRoots(
        workingDirectory: URL?,
        repositoryRoot: URL?
    ) -> [URL] {
        var result: [URL] = []
        var seen = Set<String>()
        for candidate in [workingDirectory, repositoryRoot].compactMap({ $0 }) {
            let standardized = candidate.standardizedFileURL
            let key = normalizePath(standardized.path)
            if seen.insert(key).inserted {
                result.append(standardized)
            }
        }
        return result
    }

    private static func subdirectories(in directory: URL, fileManager: FileManager) -> [URL] {
        guard directoryExists(at: directory, fileManager: fileManager) else { return [] }
        let items = (try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return items
            .filter { directoryExists(at: $0, fileManager: fileManager) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func jsonFiles(in directory: URL, fileManager: FileManager) -> [URL] {
        guard directoryExists(at: directory, fileManager: fileManager) else { return [] }
        let items = (try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return items
            .filter { $0.pathExtension.lowercased() == "json" && regularFileExists(at: $0, fileManager: fileManager) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func readJSONObject(at url: URL, fileManager: FileManager) -> [String: Any]? {
        guard regularFileExists(at: url, fileManager: fileManager),
              let data = try? Data(contentsOf: url),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        return obj
    }

    private static func readHeadData(at url: URL, maxBytes: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: maxBytes)
    }

    private static func readHeadLines(at url: URL, maxBytes: Int, maxLines: Int) -> [String] {
        guard let data = readHeadData(at: url, maxBytes: maxBytes),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        else { return [] }
        var lines: [String] = []
        lines.reserveCapacity(min(maxLines, 32))
        text.enumerateLines { line, stop in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                lines.append(trimmed)
                if lines.count >= maxLines {
                    stop = true
                }
            }
        }
        return lines
    }

    private static func directoryExists(at url: URL, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private static func regularFileExists(at url: URL, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
    }

    private static func normalizePath(_ path: String) -> String {
        var resolved = URL(fileURLWithPath: path)
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path
        while resolved.count > 1 && resolved.hasSuffix("/") {
            resolved.removeLast()
        }
        return resolved
    }

    private static func nonEmptyTrimmed(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else { return nil }
        return trimmed
    }

    private static func compareByName(_ lhs: AgentSkillItem, _ rhs: AgentSkillItem) -> Bool {
        let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
        return cmp == .orderedSame ? lhs.name < rhs.name : cmp == .orderedAscending
    }

    private static func compareByName(_ lhs: AgentMCPServerItem, _ rhs: AgentMCPServerItem) -> Bool {
        let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
        return cmp == .orderedSame ? lhs.name < rhs.name : cmp == .orderedAscending
    }

    private static func compareByName(_ lhs: AgentToolItem, _ rhs: AgentToolItem) -> Bool {
        let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
        return cmp == .orderedSame ? lhs.name < rhs.name : cmp == .orderedAscending
    }
}

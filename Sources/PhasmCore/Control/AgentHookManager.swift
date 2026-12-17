import Foundation

public enum AgentHookProvider: String, CaseIterable, Sendable, Hashable {
    case claudeCode
    case codex
    case antigravity
    case openCode

    public var displayName: String {
        switch self {
        case .claudeCode:
            return "Claude Code"
        case .codex:
            return "Codex"
        case .antigravity:
            return "Antigravity"
        case .openCode:
            return "OpenCode"
        }
    }

    public var defaultConfigURL: URL {
        switch self {
        case .claudeCode:
            return ClaudeHooksInstaller.defaultSettingsURL
        case .codex:
            return CodexHooksInstaller.defaultHooksURL
        case .antigravity:
            return AgyHooksInstaller.defaultHooksURL
        case .openCode:
            return OpenCodeHooksInstaller.defaultPluginURL
        }
    }
}

public enum AgentHookManagerError: Error, LocalizedError, Equatable, Sendable {
    case cliNotFound

    public var errorDescription: String? {
        switch self {
        case .cliNotFound:
            return "Could not locate the phasm CLI binary next to the app executable."
        }
    }
}

public struct AgentHookToggleOutcome: Sendable, Equatable {
    public let provider: AgentHookProvider
    public let isInstalled: Bool
    public let targetURL: URL

    public init(provider: AgentHookProvider, isInstalled: Bool, targetURL: URL) {
        self.provider = provider
        self.isInstalled = isInstalled
        self.targetURL = targetURL
    }

    public var alertTitle: String {
        "\(provider.displayName) Hooks \(isInstalled ? "Installed" : "Uninstalled")"
    }

    public var alertMessage: String {
        switch (provider, isInstalled) {
        case (.openCode, true):
            return "Installed Phasm plugin in \(targetURL.path)."
        case (.openCode, false):
            return "Removed Phasm plugin from \(targetURL.path)."
        case (_, true):
            return "Added Phasm hooks to \(targetURL.path)."
        case (_, false):
            return "Removed Phasm hooks from \(targetURL.path)."
        }
    }
}

public struct AgentHookManager: Sendable {
    public static let shared = AgentHookManager()

    public let bundleExecutableURL: URL?
    public let commandLineExecutablePath: String?
    public let claudeSettingsURL: URL
    public let antigravityHooksURL: URL
    public let codexHooksURL: URL
    public let openCodePluginURL: URL

    public init(
        bundleExecutableURL: URL? = Bundle.main.executableURL,
        commandLineExecutablePath: String? = CommandLine.arguments.first,
        claudeSettingsURL: URL = ClaudeHooksInstaller.defaultSettingsURL,
        antigravityHooksURL: URL = AgyHooksInstaller.defaultHooksURL,
        codexHooksURL: URL = CodexHooksInstaller.defaultHooksURL,
        openCodePluginURL: URL = OpenCodeHooksInstaller.defaultPluginURL
    ) {
        self.bundleExecutableURL = bundleExecutableURL
        self.commandLineExecutablePath = commandLineExecutablePath
        self.claudeSettingsURL = claudeSettingsURL
        self.antigravityHooksURL = antigravityHooksURL
        self.codexHooksURL = codexHooksURL
        self.openCodePluginURL = openCodePluginURL
    }

    public func targetURL(for provider: AgentHookProvider) -> URL {
        switch provider {
        case .claudeCode:
            return claudeSettingsURL
        case .antigravity:
            return antigravityHooksURL
        case .codex:
            return codexHooksURL
        case .openCode:
            return openCodePluginURL
        }
    }

    public func resolvePhasmCLIPath(fileManager: FileManager = .default) -> String? {
        if let execURL = bundleExecutableURL {
            let candidate = execURL.deletingLastPathComponent().appendingPathComponent("phasm")
            if fileManager.isExecutableFile(atPath: candidate.path) {
                return candidate.path
            }
        }
        if let firstArg = commandLineExecutablePath {
            let execURL = URL(fileURLWithPath: firstArg).standardizedFileURL
            let candidate = execURL.deletingLastPathComponent().appendingPathComponent("phasm")
            if fileManager.isExecutableFile(atPath: candidate.path) {
                return candidate.path
            }
        }
        return nil
    }

    public func isInstalled(
        _ provider: AgentHookProvider,
        targetURL overrideURL: URL? = nil,
        fileManager: FileManager = .default
    ) -> Bool {
        guard let phasmPath = resolvePhasmCLIPath(fileManager: fileManager) else {
            return false
        }
        let url = overrideURL ?? targetURL(for: provider)
        switch provider {
        case .claudeCode:
            return ClaudeHooksInstaller.isInstalled(settingsURL: url, expectedExecutablePath: phasmPath)
        case .antigravity:
            return AgyHooksInstaller.isInstalled(hooksURL: url, expectedExecutablePath: phasmPath)
        case .codex:
            return CodexHooksInstaller.isInstalled(hooksURL: url, expectedExecutablePath: phasmPath)
        case .openCode:
            return OpenCodeHooksInstaller.isInstalled(pluginURL: url, expectedExecutablePath: phasmPath)
        }
    }

    @discardableResult
    public func install(
        _ provider: AgentHookProvider,
        targetURL overrideURL: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        guard let phasmPath = resolvePhasmCLIPath(fileManager: fileManager) else {
            throw AgentHookManagerError.cliNotFound
        }
        let url = overrideURL ?? targetURL(for: provider)
        switch provider {
        case .claudeCode:
            try ClaudeHooksInstaller.install(settingsURL: url, phasmExecutablePath: phasmPath)
        case .antigravity:
            try AgyHooksInstaller.install(hooksURL: url, phasmExecutablePath: phasmPath)
        case .codex:
            try CodexHooksInstaller.install(hooksURL: url, phasmExecutablePath: phasmPath)
        case .openCode:
            try OpenCodeHooksInstaller.install(pluginURL: url, phasmExecutablePath: phasmPath)
        }
        return url
    }

    @discardableResult
    public func uninstall(
        _ provider: AgentHookProvider,
        targetURL overrideURL: URL? = nil
    ) throws -> URL {
        let url = overrideURL ?? targetURL(for: provider)
        switch provider {
        case .claudeCode:
            try ClaudeHooksInstaller.uninstall(settingsURL: url)
        case .antigravity:
            try AgyHooksInstaller.uninstall(hooksURL: url)
        case .codex:
            try CodexHooksInstaller.uninstall(hooksURL: url)
        case .openCode:
            try OpenCodeHooksInstaller.uninstall(pluginURL: url)
        }
        return url
    }

    public func toggle(
        _ provider: AgentHookProvider,
        targetURL overrideURL: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> AgentHookToggleOutcome {
        let url = overrideURL ?? targetURL(for: provider)
        if isInstalled(provider, targetURL: url, fileManager: fileManager) {
            try uninstall(provider, targetURL: url)
            return AgentHookToggleOutcome(provider: provider, isInstalled: false, targetURL: url)
        }
        try install(provider, targetURL: url, fileManager: fileManager)
        return AgentHookToggleOutcome(provider: provider, isInstalled: true, targetURL: url)
    }

    public func refreshInstalledHooksIfNeeded(
        isDevMode: Bool = false,
        fileManager: FileManager = .default
    ) {
        guard !isDevMode else { return }
        guard let phasmPath = resolvePhasmCLIPath(fileManager: fileManager) else { return }
        _ = try? ClaudeHooksInstaller.refreshIfInstalled(
            settingsURL: claudeSettingsURL,
            phasmExecutablePath: phasmPath
        )
        _ = try? AgyHooksInstaller.refreshIfInstalled(
            hooksURL: antigravityHooksURL,
            phasmExecutablePath: phasmPath
        )
        _ = try? CodexHooksInstaller.refreshIfInstalled(
            hooksURL: codexHooksURL,
            phasmExecutablePath: phasmPath
        )
        _ = try? OpenCodeHooksInstaller.refreshIfInstalled(
            pluginURL: openCodePluginURL,
            phasmExecutablePath: phasmPath
        )
    }
}

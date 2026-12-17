import Foundation

@MainActor
public final class AgentSessionLauncher {
    public typealias ClaudeHooksInstalledCheck = (String) -> Bool
    public typealias WriteClaudeHookSettings = (UUID, String, String?) -> URL?
    public typealias DirectoryExistsCheck = (URL) -> Bool

    private let claudeHooksInstalledCheck: ClaudeHooksInstalledCheck
    private let writeClaudeHookSettingsOp: WriteClaudeHookSettings
    private let directoryExists: DirectoryExistsCheck

    public private(set) var temporaryHookSettingsURLs: [URL] = []

    public init(
        claudeHooksInstalledCheck: @escaping ClaudeHooksInstalledCheck = {
            ClaudeHooksInstaller.isInstalled(expectedExecutablePath: $0)
        },
        writeClaudeHookSettings: @escaping WriteClaudeHookSettings = { sessionID, phasmPath, socketPath in
            TerminalControlEnvironment.writeClaudeHookSettings(
                sessionID: sessionID,
                phasmExecutablePath: phasmPath,
                socketPath: socketPath
            )
        },
        directoryExists: @escaping DirectoryExistsCheck = { url in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        }
    ) {
        self.claudeHooksInstalledCheck = claudeHooksInstalledCheck
        self.writeClaudeHookSettingsOp = writeClaudeHookSettings
        self.directoryExists = directoryExists
    }

    public func cleanupTemporaryHookSettings(fileManager: FileManager = .default) {
        for url in temporaryHookSettingsURLs {
            try? fileManager.removeItem(at: url)
        }
        temporaryHookSettingsURLs.removeAll()
    }

    @discardableResult
    public func writeClaudeHookSettings(
        sessionID: UUID,
        phasmPath: String,
        socketPath: String?
    ) -> URL? {
        guard let url = writeClaudeHookSettingsOp(sessionID, phasmPath, socketPath) else {
            return nil
        }
        temporaryHookSettingsURLs.append(url)
        return url
    }

    public static func makeTerminalSession(
        in workspace: WorkspaceContext,
        workingDirectory: URL? = nil
    ) -> TerminalSession {
        let terminalCount = workspace.mainPaneRoot.allTabGroups
            .flatMap(\.tabs)
            .filter {
                if case .terminal = $0.kind { return true }
                return false
            }
            .count
        return TerminalSession(
            title: "zsh \(terminalCount + 1)",
            workingDirectory: workingDirectory ?? workspace.rootURL,
            foregroundProcess: "zsh",
            activity: .idle
        )
    }

    public func prepareRestoredTerminals(
        in appState: inout AppWorkspaceState,
        isAgentControlEnabled: Bool,
        phasmPath: String?,
        socketPath: String?
    ) {
        let resolvedPhasmPath = isAgentControlEnabled ? phasmPath : nil
        let needsPerSessionClaudeHooks: Bool = {
            guard let resolvedPhasmPath else { return false }
            return !claudeHooksInstalledCheck(resolvedPhasmPath)
        }()

        for wsIndex in appState.workspaces.indices {
            let terminalTabIDs = appState.workspaces[wsIndex].terminalTabs().map(\.id)
            for tabID in terminalTabIDs {
                _ = appState.workspaces[wsIndex].updateTerminalSession(tabID: tabID) { session in
                    guard let rawBase = session.persistedInitialCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !rawBase.isEmpty else {
                        return
                    }

                    var launchCommand = rawBase
                    if let extID = session.externalSessionID?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !extID.isEmpty {
                        launchCommand = AgentSessionResume.resumeCommand(
                            for: launchCommand,
                            externalSessionID: extID,
                            agentKind: session.externalAgentKind
                        )
                    }

                    if needsPerSessionClaudeHooks,
                       let resolvedPhasmPath,
                       ClaudeHooksConfig.isClaudeCommand(rawBase) || session.externalAgentKind == .claude,
                       let settingsURL = self.writeClaudeHookSettings(
                           sessionID: session.id,
                           phasmPath: resolvedPhasmPath,
                           socketPath: socketPath
                       ) {
                        launchCommand = ClaudeHooksConfig.commandWithSettings(
                            launchCommand,
                            settingsFilePath: settingsURL.path
                        )
                    }

                    session.persistedInitialCommand = rawBase
                    session.initialCommand = launchCommand
                }
            }
        }
    }

    public func makeAgentSession(
        preset: AgentPreset,
        workingDirectory: URL,
        isAgentControlEnabled: Bool,
        phasmPath: String?,
        socketPath: String?,
        sessionID: UUID = UUID()
    ) -> TerminalSession {
        let cleanCommand = PluginActionService.agentLaunchCommand(for: preset)
        var launchCommand = cleanCommand
        if isAgentControlEnabled,
           ClaudeHooksConfig.isClaudePreset(id: preset.id, command: preset.command),
           let phasmPath,
           !claudeHooksInstalledCheck(phasmPath),
           let settingsURL = writeClaudeHookSettings(
               sessionID: sessionID,
               phasmPath: phasmPath,
               socketPath: socketPath
           ) {
            var envPreset = preset
            envPreset.command = ClaudeHooksConfig.commandWithSettings(preset.command, settingsFilePath: settingsURL.path)
            launchCommand = PluginActionService.agentLaunchCommand(for: envPreset)
        }
        return TerminalSession(
            id: sessionID,
            title: preset.name,
            workingDirectory: workingDirectory,
            foregroundProcess: preset.name,
            activity: .running,
            initialCommand: launchCommand,
            persistedInitialCommand: cleanCommand
        )
    }

    public func makeResumedAgentSession(
        discovered: AgentDiscoveredSession,
        config: PhasmConfig,
        fallbackWorkingDirectory: URL,
        isAgentControlEnabled: Bool,
        phasmPath: String?,
        socketPath: String?,
        sessionID: UUID = UUID()
    ) -> TerminalSession {
        let matchedPreset = config.agentPreset(for: discovered.agentKind)
        let fallbackExecutable: String = {
            switch discovered.agentKind {
            case .claude: return "claude"
            case .codex: return "codex"
            case .agy: return "agy"
            case .opencode: return "opencode"
            }
        }()
        let displayName = matchedPreset?.name ?? {
            switch discovered.agentKind {
            case .claude: return "Claude Code"
            case .codex: return "Codex"
            case .agy: return "Antigravity"
            case .opencode: return "OpenCode"
            }
        }()

        let basePreset = matchedPreset ?? AgentPreset(name: displayName, command: fallbackExecutable)
        let cleanBaseCommand = PluginActionService.agentLaunchCommand(for: basePreset)
        var launchCommand = AgentSessionResume.resumeCommand(
            for: cleanBaseCommand,
            externalSessionID: discovered.id,
            agentKind: discovered.agentKind
        )

        if isAgentControlEnabled,
           discovered.agentKind == .claude,
           let phasmPath,
           !claudeHooksInstalledCheck(phasmPath),
           let settingsURL = writeClaudeHookSettings(
               sessionID: sessionID,
               phasmPath: phasmPath,
               socketPath: socketPath
           ) {
            launchCommand = ClaudeHooksConfig.commandWithSettings(
                launchCommand,
                settingsFilePath: settingsURL.path
            )
        }

        let targetDirectory: URL = {
            if let rawDir = discovered.workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawDir.isEmpty {
                let candidate = URL(fileURLWithPath: rawDir).standardizedFileURL
                if directoryExists(candidate) {
                    return candidate
                }
            }
            return fallbackWorkingDirectory
        }()

        return TerminalSession(
            id: sessionID,
            title: displayName,
            workingDirectory: targetDirectory,
            foregroundProcess: displayName,
            activity: .running,
            initialCommand: launchCommand,
            persistedInitialCommand: cleanBaseCommand,
            externalSessionID: discovered.id,
            externalAgentKind: discovered.agentKind
        )
    }
}

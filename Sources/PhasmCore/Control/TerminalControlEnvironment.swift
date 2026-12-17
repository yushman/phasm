import Foundation

public enum TerminalControlEnvironment {
    public static func buildEnvironment(
        socketPath: String?,
        sessionID: UUID,
        workspaceID: UUID,
        phasmCLIPath: String?,
        existingPath: String? = ProcessInfo.processInfo.environment["PATH"]
    ) -> [String: String] {
        guard let socketPath else {
            return [:]
        }

        var env: [String: String] = [
            "PHASM_SOCKET": socketPath,
            "PHASM_SESSION_ID": sessionID.uuidString,
            "PHASM_WORKSPACE_ID": workspaceID.uuidString,
        ]

        if let phasmCLIPath {
            env["PHASM_CLI"] = phasmCLIPath
            let binDir = URL(fileURLWithPath: phasmCLIPath).deletingLastPathComponent().path
            let resolvedExistingPath = existingPath ?? "/usr/bin:/bin:/usr/sbin:/sbin"
            let pathComponents = resolvedExistingPath.split(separator: ":").map(String.init)
            if !pathComponents.contains(binDir) {
                env["PATH"] = "\(binDir):\(resolvedExistingPath)"
            }
        }

        return env
    }

    public static func writeClaudeHookSettings(
        sessionID: UUID,
        phasmExecutablePath: String,
        socketPath: String?,
        directory: URL = FileManager.default.temporaryDirectory
    ) -> URL? {
        guard let data = try? ClaudeHooksConfig.settingsJSONData(
            phasmExecutablePath: phasmExecutablePath,
            sessionID: sessionID,
            socketPath: socketPath
        ) else {
            return nil
        }
        let url = directory.appendingPathComponent(
            "phasm-claude-hooks-\(sessionID.uuidString).json",
            isDirectory: false
        )
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    public static func resolveWorkspaceID(
        forFileURL fileURL: URL,
        sessionID: UUID?,
        in appState: AppWorkspaceState
    ) -> UUID? {
        if let sessionID, let wsID = appState.workspaceID(forSessionID: sessionID) {
            return wsID
        }
        let resolvedFilePath = fileURL.resolvingSymlinksInPath().path
        if let match = appState.workspaces.first(where: { ws in
            let rootPath = ws.rootURL.resolvingSymlinksInPath().path
            let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            return resolvedFilePath == rootPath || resolvedFilePath.hasPrefix(prefix)
        }) {
            return match.id
        }
        return appState.activeWorkspaceID ?? appState.workspaces.first?.id
    }

    public static func containsWorkspace(
        containingFileURL fileURL: URL,
        in appState: AppWorkspaceState
    ) -> Bool {
        let resolvedFilePath = fileURL.resolvingSymlinksInPath().path
        return appState.workspaces.contains { ws in
            let rootPath = ws.rootURL.resolvingSymlinksInPath().path
            let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            return resolvedFilePath == rootPath || resolvedFilePath.hasPrefix(prefix)
        }
    }
}

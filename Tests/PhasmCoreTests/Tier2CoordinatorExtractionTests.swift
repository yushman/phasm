import Foundation
import Testing
@testable import PhasmCore

@Suite("Tier 2 Coordinator Extractions")
struct Tier2CoordinatorExtractionTests {
    private func makeTempDirectory(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeExecutableFile(at url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try "#!/bin/sh\nexit 0\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    @Test("AgentHookManager resolves CLI path from bundle executable or command line fallback")
    func agentHookManagerCLIPathResolution() throws {
        let root = try makeTempDirectory(prefix: "phasm-hook-cli")
        defer { try? FileManager.default.removeItem(at: root) }

        let binDir = root.appendingPathComponent("MacOS", isDirectory: true)
        let appExec = binDir.appendingPathComponent("Phasm")
        let cliExec = binDir.appendingPathComponent("phasm")

        let missingManager = AgentHookManager(
            bundleExecutableURL: appExec,
            commandLineExecutablePath: appExec.path
        )
        #expect(missingManager.resolvePhasmCLIPath() == nil)

        try makeExecutableFile(at: cliExec)

        let bundleManager = AgentHookManager(
            bundleExecutableURL: appExec,
            commandLineExecutablePath: nil
        )
        #expect(bundleManager.resolvePhasmCLIPath() == cliExec.path)

        let cliFallbackManager = AgentHookManager(
            bundleExecutableURL: root.appendingPathComponent("Other/Phasm"),
            commandLineExecutablePath: appExec.path
        )
        #expect(cliFallbackManager.resolvePhasmCLIPath() == cliExec.path)
    }

    @Test("AgentHookManager installs, toggles, refreshes, and uninstalls all providers")
    func agentHookManagerLifecycle() throws {
        let root = try makeTempDirectory(prefix: "phasm-hook-lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }

        let appExec = root.appendingPathComponent("bin/Phasm")
        let cliExec = root.appendingPathComponent("bin/phasm")
        try makeExecutableFile(at: cliExec)

        let claudeURL = root.appendingPathComponent("claude/settings.json")
        let agyURL = root.appendingPathComponent("agy/hooks.json")
        let codexURL = root.appendingPathComponent("codex/hooks.json")
        let openCodeURL = root.appendingPathComponent("opencode/phasm.js")

        let manager = AgentHookManager(
            bundleExecutableURL: appExec,
            commandLineExecutablePath: nil,
            claudeSettingsURL: claudeURL,
            antigravityHooksURL: agyURL,
            codexHooksURL: codexURL,
            openCodePluginURL: openCodeURL
        )

        for provider in AgentHookProvider.allCases {
            #expect(!manager.isInstalled(provider))

            let installed = try manager.toggle(provider)
            #expect(installed.provider == provider)
            #expect(installed.isInstalled)
            #expect(manager.isInstalled(provider))
            #expect(installed.alertTitle == "\(provider.displayName) Hooks Installed")
            if provider == .openCode {
                #expect(installed.alertMessage.contains("Installed Phasm plugin in"))
            } else {
                #expect(installed.alertMessage.contains("Added Phasm hooks to"))
            }

            let uninstalled = try manager.toggle(provider)
            #expect(!uninstalled.isInstalled)
            #expect(!manager.isInstalled(provider))
            #expect(uninstalled.alertTitle == "\(provider.displayName) Hooks Uninstalled")
        }

        let noCLIManager = AgentHookManager(
            bundleExecutableURL: root.appendingPathComponent("missing/Phasm"),
            commandLineExecutablePath: nil,
            claudeSettingsURL: claudeURL,
            antigravityHooksURL: agyURL,
            codexHooksURL: codexURL,
            openCodePluginURL: openCodeURL
        )
        #expect(throws: AgentHookManagerError.cliNotFound) {
            try noCLIManager.toggle(.claudeCode)
        }
    }

    @Test("TerminalControlEnvironment builds env dicts, writes Claude settings, and resolves workspaces")
    func terminalControlEnvironmentHelpers() throws {
        let root = try makeTempDirectory(prefix: "phasm-ctrl-env")
        defer { try? FileManager.default.removeItem(at: root) }

        let sessionID = UUID()
        let workspaceID = UUID()

        let emptyEnv = TerminalControlEnvironment.buildEnvironment(
            socketPath: nil,
            sessionID: sessionID,
            workspaceID: workspaceID,
            phasmCLIPath: "/Applications/Phasm.app/Contents/MacOS/phasm",
            existingPath: "/usr/bin:/bin"
        )
        #expect(emptyEnv.isEmpty)

        let env = TerminalControlEnvironment.buildEnvironment(
            socketPath: "/tmp/phasm.sock",
            sessionID: sessionID,
            workspaceID: workspaceID,
            phasmCLIPath: "/Applications/Phasm.app/Contents/MacOS/phasm",
            existingPath: "/usr/bin:/bin"
        )
        #expect(env["PHASM_SOCKET"] == "/tmp/phasm.sock")
        #expect(env["PHASM_SESSION_ID"] == sessionID.uuidString)
        #expect(env["PHASM_WORKSPACE_ID"] == workspaceID.uuidString)
        #expect(env["PHASM_CLI"] == "/Applications/Phasm.app/Contents/MacOS/phasm")
        #expect(env["PATH"] == "/Applications/Phasm.app/Contents/MacOS:/usr/bin:/bin")

        let alreadyInPathEnv = TerminalControlEnvironment.buildEnvironment(
            socketPath: "/tmp/phasm.sock",
            sessionID: sessionID,
            workspaceID: workspaceID,
            phasmCLIPath: "/usr/local/bin/phasm",
            existingPath: "/usr/local/bin:/usr/bin:/bin"
        )
        #expect(alreadyInPathEnv["PATH"] == nil)

        let settingsURL = TerminalControlEnvironment.writeClaudeHookSettings(
            sessionID: sessionID,
            phasmExecutablePath: "/usr/local/bin/phasm",
            socketPath: "/tmp/phasm.sock",
            directory: root
        )
        #expect(settingsURL != nil)
        if let settingsURL {
            let data = try Data(contentsOf: settingsURL)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            #expect(json?["hooks"] != nil)
        }

        let ws1Dir = root.appendingPathComponent("ws1", isDirectory: true)
        let ws2Dir = root.appendingPathComponent("ws2", isDirectory: true)
        try FileManager.default.createDirectory(at: ws1Dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ws2Dir, withIntermediateDirectories: true)

        var appState = AppWorkspaceState()
        let ws1 = appState.addOrSelectWorkspace(rootURL: ws1Dir)
        let ws2 = appState.addOrSelectWorkspace(rootURL: ws2Dir)

        let termSession = TerminalSession(
            title: "Claude",
            workingDirectory: ws1Dir
        )
        appState.updateWorkspace(id: ws1.id) { ctx in
            _ = ctx.openTerminal(termSession)
        }

        let fileInWS2 = ws2Dir.appendingPathComponent("Sources/Main.swift")
        let outsideFile = root.appendingPathComponent("outside/Other.swift")

        #expect(
            TerminalControlEnvironment.resolveWorkspaceID(
                forFileURL: fileInWS2,
                sessionID: termSession.id,
                in: appState
            ) == ws1.id
        )
        #expect(
            TerminalControlEnvironment.resolveWorkspaceID(
                forFileURL: fileInWS2,
                sessionID: nil,
                in: appState
            ) == ws2.id
        )
        #expect(
            TerminalControlEnvironment.resolveWorkspaceID(
                forFileURL: outsideFile,
                sessionID: nil,
                in: appState
            ) == appState.activeWorkspaceID
        )
        #expect(TerminalControlEnvironment.containsWorkspace(containingFileURL: fileInWS2, in: appState))
        #expect(!TerminalControlEnvironment.containsWorkspace(containingFileURL: outsideFile, in: appState))
    }

    @Test("TurnDiffCoordinator tracks baseline/checkpoint/finalize transitions and invalidates stale generations")
    @MainActor
    func turnDiffCoordinatorLifecycleAndInvalidation() async {
        let workspaceID = UUID()
        let rootURL = URL(fileURLWithPath: "/tmp/phasm-turn-diff-test")
        let sampleFile = GitTurnDiffFile(path: "Sources/A.swift", status: .modified, additions: 3, deletions: 1)

        actor Counter {
            var calls = 0
            func nextSHA() -> String {
                calls += 1
                return "tree-\(calls)"
            }
        }
        let counter = Counter()
        var changeNotifications: [UUID] = []

        let coordinator = TurnDiffCoordinator(
            captureTreeSnapshot: { _ in
                await counter.nextSHA()
            },
            diffTreeFiles: { _, _, _ in
                [sampleFile]
            },
            isWorkspaceValid: { $0 == workspaceID },
            onSnapshotDidChange: { id in
                changeNotifications.append(id)
            }
        )

        coordinator.handleStatusTransition(
            workspaceID: workspaceID,
            rootURL: rootURL,
            hasGitRepository: true,
            previousStatus: .idle,
            newStatus: .working
        )

        for _ in 0..<50 {
            if coordinator.tracker(for: workspaceID)?.activeBaselineTreeSHA != nil {
                break
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(coordinator.tracker(for: workspaceID)?.activeBaselineTreeSHA == "tree-1")

        coordinator.handleStatusTransition(
            workspaceID: workspaceID,
            rootURL: rootURL,
            hasGitRepository: true,
            previousStatus: .working,
            newStatus: .done
        )

        for _ in 0..<50 {
            if coordinator.lastNonEmptySnapshot(for: workspaceID) != nil {
                break
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }

        let snapshot = coordinator.lastNonEmptySnapshot(for: workspaceID)
        #expect(snapshot?.baselineTreeSHA == "tree-1")
        #expect(snapshot?.afterTreeSHA == "tree-2")
        #expect(snapshot?.isInProgress == false)
        #expect(snapshot?.files == [sampleFile])
        #expect(changeNotifications == [workspaceID])

        let delayedCoordinator = TurnDiffCoordinator(
            captureTreeSnapshot: { _ in
                try? await Task.sleep(nanoseconds: 80_000_000)
                return "stale-tree"
            },
            diffTreeFiles: { _, _, _ in
                [sampleFile]
            },
            isWorkspaceValid: { $0 == workspaceID },
            onSnapshotDidChange: { _ in }
        )

        delayedCoordinator.handleStatusTransition(
            workspaceID: workspaceID,
            rootURL: rootURL,
            hasGitRepository: true,
            previousStatus: .idle,
            newStatus: .working
        )
        delayedCoordinator.cancelAndReset(workspaceID: workspaceID)
        try? await Task.sleep(nanoseconds: 120_000_000)
        #expect(delayedCoordinator.tracker(for: workspaceID) == nil)
        #expect(delayedCoordinator.lastNonEmptySnapshot(for: workspaceID) == nil)
    }

    @Test("WorkspaceChangeCoalescer classifies paths, deduplicates URLs, and coalesces debounced batches")
    @MainActor
    func workspaceChangeCoalescerClassificationAndBatching() async {
        #expect(WorkspaceChangeCoalescer.classify(path: "/repo/.git/HEAD") == .gitMetadata)
        #expect(WorkspaceChangeCoalescer.classify(path: "/repo/.git/index") == .gitMetadata)
        #expect(WorkspaceChangeCoalescer.classify(path: "/repo/.git/refs/heads/main") == .gitMetadata)
        #expect(WorkspaceChangeCoalescer.classify(path: "/repo/.git/worktrees/wt1/HEAD") == .gitMetadata)
        #expect(WorkspaceChangeCoalescer.classify(path: "/repo/.git/index.lock") == .ignored)
        #expect(WorkspaceChangeCoalescer.classify(path: "/repo/.git/objects/aa/bb") == .ignored)
        #expect(WorkspaceChangeCoalescer.classify(path: "/repo/.build/debug/Phasm") == .ignored)
        #expect(WorkspaceChangeCoalescer.classify(path: "/repo/node_modules/a/index.js") == .ignored)
        #expect(WorkspaceChangeCoalescer.classify(path: "/repo/Sources/App.swift") == .workingTree)

        let u1 = URL(fileURLWithPath: "/repo/Sources/../Sources/App.swift")
        let u2 = URL(fileURLWithPath: "/repo/Sources/App.swift")
        let u3 = URL(fileURLWithPath: "/repo/Sources/Other.swift")
        #expect(WorkspaceChangeCoalescer.deduplicate([u1, u2, u3]) == [u2.standardizedFileURL, u3.standardizedFileURL])

        let workspaceID = UUID()
        var batches: [WorkspaceChangeBatch] = []
        let coalescer = WorkspaceChangeCoalescer(debounceNanoseconds: 30_000_000) { batch in
            batches.append(batch)
        }

        coalescer.enqueueRawPaths(
            [
                "/repo/.git/HEAD",
                "/repo/.git/index.lock",
                "/repo/Sources/App.swift",
                "/repo/Sources/App.swift",
                "/repo/.build/out",
            ],
            in: workspaceID
        )
        coalescer.enqueueChanges([u3], in: workspaceID)
        #expect(coalescer.hasPendingChanges(for: workspaceID))

        for _ in 0..<50 {
            if !batches.isEmpty {
                break
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }

        #expect(batches.count == 1)
        #expect(batches[0].workspaceID == workspaceID)
        #expect(batches[0].hasGitMetadataChange)
        #expect(batches[0].changedURLs == [u2.standardizedFileURL, u3.standardizedFileURL])
        #expect(!coalescer.hasPendingChanges(for: workspaceID))

        let cancelledWorkspaceID = UUID()
        coalescer.enqueueChanges([u2], in: cancelledWorkspaceID)
        coalescer.cancel(for: cancelledWorkspaceID)
        try? await Task.sleep(nanoseconds: 60_000_000)
        #expect(batches.count == 1)
    }
}

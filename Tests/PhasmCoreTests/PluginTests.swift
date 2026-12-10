import Foundation
import Testing
@testable import PhasmCore

@Suite("PluginTests")
struct PluginTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-plugin-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("PhasmPluginLoader discovers plugin.toml manifests in sorted order and skips disabled or malformed plugins")
    func discoversPluginsInSortedOrderAndSkipsDisabledOrMalformed() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let pluginsDir = root.appendingPathComponent("plugins", isDirectory: true)
        let zetaDir = pluginsDir.appendingPathComponent("zeta", isDirectory: true)
        let alphaDir = pluginsDir.appendingPathComponent("alpha", isDirectory: true)
        let disabledDir = pluginsDir.appendingPathComponent("disabled-plugin", isDirectory: true)
        let malformedDir = pluginsDir.appendingPathComponent("malformed-plugin", isDirectory: true)

        for dir in [zetaDir, alphaDir, disabledDir, malformedDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        try """
        [plugin]
        name = "Zeta Tools"
        version = "1.2.0"
        description = "Zeta helper"

        theme = "dark"

        [[agents]]
        id = "aider"
        name = "Aider"
        command = "./bin/aider --no-auto-commits"
        env = { AIDER_MODEL = "gpt-4o", AIDER_THEME = "dark" }
        install_hooks = "./scripts/install-hooks.sh"
        uninstall_hooks = "./scripts/uninstall-hooks.sh"

        [[formatters]]
        name = "ZetaFmt"
        extensions = [".swift", "RS"]
        command = "./bin/zetafmt"
        args = ["--stdin"]

        [[actions]]
        id = "zeta-lint"
        name = "Zeta Lint"
        command = "./bin/lint.sh"
        args = ["--fix"]
        contexts = ["editor", "file_tree"]
        extensions = [".swift", "ts"]
        in_terminal = true
        """.write(to: zetaDir.appendingPathComponent("plugin.toml"), atomically: true, encoding: .utf8)

        try """
        [plugin]
        name = "Alpha"

        theme = "light"

        [[actions]]
        name = "Alpha Check"
        command = "echo"
        args = ["ok"]
        contexts = ["global"]
        """.write(to: alphaDir.appendingPathComponent("plugin.toml"), atomically: true, encoding: .utf8)

        try """
        [plugin]
        name = "Disabled"
        enabled = false

        [[actions]]
        name = "Should Not Load"
        command = "true"
        """.write(to: disabledDir.appendingPathComponent("plugin.toml"), atomically: true, encoding: .utf8)

        try """
        [plugin]
        name = "Broken
        not valid toml without equals
        """.write(to: malformedDir.appendingPathComponent("plugin.toml"), atomically: true, encoding: .utf8)

        let discovered = PhasmPluginLoader.discoverPlugins(in: pluginsDir)
        #expect(discovered.map(\.name) == ["Alpha", "Zeta Tools"])

        let zeta = try #require(discovered.last)
        #expect(zeta.version == "1.2.0")
        #expect(zeta.description == "Zeta helper")
        #expect(zeta.theme == .dark)
        #expect(zeta.directory == zetaDir.standardizedFileURL)

        let aider = try #require(zeta.agents.first)
        #expect(aider.id == "aider")
        #expect(aider.name == "Aider")
        #expect(aider.command == "\(zetaDir.standardizedFileURL.appendingPathComponent("bin/aider").path) --no-auto-commits")
        #expect(aider.env == ["AIDER_MODEL": "gpt-4o", "AIDER_THEME": "dark"])
        #expect(aider.installHooksCommand == zetaDir.standardizedFileURL.appendingPathComponent("scripts/install-hooks.sh").path)
        #expect(aider.uninstallHooksCommand == zetaDir.standardizedFileURL.appendingPathComponent("scripts/uninstall-hooks.sh").path)
        #expect(aider.pluginDirectory == zetaDir.standardizedFileURL)

        let formatter = try #require(zeta.formatters.first)
        #expect(formatter.command == zetaDir.standardizedFileURL.appendingPathComponent("bin/zetafmt").path)
        #expect(formatter.extensions == ["swift", "rs"])

        let action = try #require(zeta.actions.first)
        #expect(action.id == "zeta-lint")
        #expect(action.name == "Zeta Lint")
        #expect(action.command == zetaDir.standardizedFileURL.appendingPathComponent("bin/lint.sh").path)
        #expect(action.args == ["--fix"])
        #expect(action.contexts == [.editor, .fileTree])
        #expect(action.extensions == ["swift", "ts"])
        #expect(action.inTerminal == true)
        #expect(action.pluginDirectory == zetaDir.standardizedFileURL)

        #expect(action.matches(context: .editor, fileURL: URL(fileURLWithPath: "/tmp/App.swift")))
        #expect(action.matches(context: .fileTree, fileURL: URL(fileURLWithPath: "/tmp/index.TS")))
        #expect(!action.matches(context: .global, fileURL: URL(fileURLWithPath: "/tmp/App.swift")))
        #expect(!action.matches(context: .editor, fileURL: URL(fileURLWithPath: "/tmp/README.md")))
        #expect(!action.matches(context: .editor, fileURL: nil))
    }

    @Test("PhasmPluginLoader.resolveRelativeShellCommand quotes paths with spaces and single quotes")
    func quotesRelativeShellCommandsWithSpacesAndQuotes() {
        let pluginDir = URL(fileURLWithPath: "/tmp/my plugins/bob's plugin")

        let agentCmd = PhasmPluginLoader.resolveRelativeShellCommand("./bin/agent", relativeTo: pluginDir)
        #expect(agentCmd == "'/tmp/my plugins/bob'\\''s plugin/bin/agent'")

        let agentWithArgs = PhasmPluginLoader.resolveRelativeShellCommand("./bin/agent --verbose", relativeTo: pluginDir)
        #expect(agentWithArgs == "'/tmp/my plugins/bob'\\''s plugin/bin/agent' --verbose")

        let installHooks = PhasmPluginLoader.resolveRelativeShellCommand("./scripts/install.sh", relativeTo: pluginDir)
        #expect(installHooks == "'/tmp/my plugins/bob'\\''s plugin/scripts/install.sh'")

        let quoteOnlyDir = URL(fileURLWithPath: "/tmp/bob's-plugin")
        let quoteOnlyWithArgs = PhasmPluginLoader.resolveRelativeShellCommand("./bin/agent --flag", relativeTo: quoteOnlyDir)
        #expect(quoteOnlyWithArgs == "'/tmp/bob'\\''s-plugin/bin/agent' --flag")
    }

    @Test("PhasmConfigLoader merges global plugins, global config, project plugins, and project config in precedence order")
    func mergesPluginsAndConfigsWithPrecedence() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let globalPluginsDir = root.appendingPathComponent("global-plugins", isDirectory: true)
        let globalPluginA = globalPluginsDir.appendingPathComponent("01-base", isDirectory: true)
        let projectRoot = root.appendingPathComponent("workspace", isDirectory: true)
        let projectPlugin = projectRoot.appendingPathComponent(".phasm/plugins/01-proj", isDirectory: true)

        for dir in [globalPluginA, projectPlugin] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        try """
        theme = "dark"

        [[agents]]
        id = "custom-agent"
        name = "Custom Agent"
        command = "custom-v1"
        env = { TOKEN = "from-global-plugin" }

        [[formatters]]
        name = "SwiftFmt"
        extensions = ["swift"]
        command = "swift-format-plugin"

        [[actions]]
        id = "run-check"
        name = "Run Check"
        command = "global-check"
        """.write(to: globalPluginA.appendingPathComponent("plugin.toml"), atomically: true, encoding: .utf8)

        let globalConfigURL = root.appendingPathComponent("config.toml")
        try """
        theme = "light"

        [[agents]]
        id = "custom-agent"
        name = "Custom Agent"
        command = "custom-v2"

        [[formatters]]
        name = "SwiftFmt"
        extensions = ["swift"]
        command = "swift-format-global"
        """.write(to: globalConfigURL, atomically: true, encoding: .utf8)

        try """
        theme = "dark"

        [[actions]]
        id = "run-check"
        name = "Run Check"
        command = "project-plugin-check"

        [[actions]]
        id = "proj-only"
        name = "Project Only"
        command = "proj-cmd"
        """.write(to: projectPlugin.appendingPathComponent("plugin.toml"), atomically: true, encoding: .utf8)

        try """
        theme = "system"

        [[actions]]
        id = "run-check"
        name = "Run Check"
        command = "project-config-check"
        """.write(to: projectRoot.appendingPathComponent(".phasm.toml"), atomically: true, encoding: .utf8)

        // Global config overrides global plugin
        let globalOnly = PhasmConfigLoader.load(
            globalURL: globalConfigURL,
            globalPluginsDirectory: globalPluginsDir,
            projectRoot: nil
        )
        #expect(globalOnly.theme == .light)
        let globalAgent = try #require(globalOnly.agents.first(where: { $0.id == "custom-agent" }))
        #expect(globalAgent.command == "custom-v2")
        #expect(globalAgent.env["TOKEN"] == "from-global-plugin")
        let globalFmt = try #require(globalOnly.formatter(for: URL(fileURLWithPath: "/tmp/a.swift"), forSave: true))
        #expect(globalFmt.command == "swift-format-global")
        #expect(globalOnly.actions.first(where: { $0.id == "run-check" })?.command == "global-check")

        // Full chain: project config overrides project plugin which overrides global config
        let full = PhasmConfigLoader.load(
            globalURL: globalConfigURL,
            globalPluginsDirectory: globalPluginsDir,
            projectRoot: projectRoot
        )
        #expect(full.theme == .system)
        #expect(full.actions.first(where: { $0.id == "run-check" })?.command == "project-config-check")
        #expect(full.actions.first(where: { $0.id == "proj-only" })?.command == "proj-cmd")
        #expect(full.plugins.count == 2)
    }

    @Test("PhasmConfigLoader preserves distinct unnamed formatters sharing a command basename")
    func preservesDistinctUnnamedFormattersSharingCommandBasename() throws {
        let toml = """
        [[formatters]]
        extensions = ["js"]
        command = "prettier"
        args = ["--parser", "babel"]

        [[formatters]]
        extensions = ["ts"]
        command = "prettier"
        args = ["--parser", "typescript"]
        """

        let config = PhasmConfigLoader.parse(toml)
        let jsFormatter = try #require(config.formatter(for: URL(fileURLWithPath: "/tmp/app.js"), forSave: true))
        let tsFormatter = try #require(config.formatter(for: URL(fileURLWithPath: "/tmp/app.ts"), forSave: true))
        #expect(jsFormatter.args == ["--parser", "babel"])
        #expect(tsFormatter.args == ["--parser", "typescript"])
        #expect(config.formatters.count == 2)
    }

    @Test("PluginActionService builds PHASM_* environment and POSIX-quoted terminal and agent commands")
    func buildsEnvironmentAndQuotedShellCommands() {
        let pluginDir = URL(fileURLWithPath: "/tmp/my plugins/helper")
        let workspaceRoot = URL(fileURLWithPath: "/tmp/work space")
        let fileURL = workspaceRoot.appendingPathComponent("src/Main's File.swift")

        let action = PluginAction(
            id: "explain",
            name: "Explain",
            command: "./run tool.sh",
            args: ["--mode", "it's fast"],
            inTerminal: true,
            pluginDirectory: pluginDir
        )

        let context = PluginActionContextData(
            workspaceRoot: workspaceRoot,
            fileURL: fileURL,
            line: 42,
            selection: "let x = 'hi'",
            socketPath: "/tmp/phasm.sock"
        )

        let env = PluginActionService.buildEnvironment(
            for: action,
            context: context,
            baseEnvironment: ["EXISTING": "1"]
        )
        #expect(env["EXISTING"] == "1")
        #expect(env["PHASM_FILE"] == fileURL.standardizedFileURL.path)
        #expect(env["PHASM_LINE"] == "42")
        #expect(env["PHASM_SELECTION"] == "let x = 'hi'")
        #expect(env["PHASM_WORKSPACE"] == workspaceRoot.standardizedFileURL.path)
        #expect(env["PHASM_SOCKET"] == "/tmp/phasm.sock")
        #expect(env["PHASM_PLUGIN_DIR"] == pluginDir.standardizedFileURL.path)

        let terminalCmd = PluginActionService.terminalCommand(for: action, context: context)
        #expect(terminalCmd.contains("PHASM_FILE='/tmp/work space/src/Main'\\''s File.swift'"))
        #expect(terminalCmd.contains("PHASM_LINE=42"))
        #expect(terminalCmd.contains("PHASM_SELECTION='let x = '\\''hi'\\'''"))
        #expect(terminalCmd.contains("PHASM_PLUGIN_DIR='/tmp/my plugins/helper'"))
        #expect(terminalCmd.contains("'/tmp/my plugins/helper/run tool.sh'"))
        #expect(terminalCmd.contains("'it'\\''s fast'"))

        let agent = AgentPreset(
            id: "custom",
            name: "Custom",
            command: "custom-cli --flag",
            env: ["API_KEY": "a'b c", "PLAIN": "ok"],
            pluginDirectory: pluginDir
        )
        let agentCmd = PluginActionService.agentLaunchCommand(for: agent)
        #expect(agentCmd == "API_KEY='a'\\''b c' PHASM_PLUGIN_DIR='/tmp/my plugins/helper' PLAIN=ok custom-cli --flag")

        let plainAgent = AgentPreset(id: "claude", name: "Claude", command: "claude")
        #expect(PluginActionService.agentLaunchCommand(for: plainAgent) == "claude")
    }

    @Test("PluginActionService runs plugin-relative background actions with PHASM_* env, errors, and timeout")
    func runsBackgroundActionsWithEnvErrorsAndTimeout() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let pluginDir = root.appendingPathComponent("plugin", isDirectory: true)
        let workspaceDir = root.appendingPathComponent("workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: pluginDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)

        let scriptURL = pluginDir.appendingPathComponent("echo-env.sh")
        try """
        #!/bin/sh
        printf "%s|%s|%s|%s|%s|%s|%s" "$PHASM_FILE" "$PHASM_LINE" "$PHASM_SELECTION" "$PHASM_WORKSPACE" "$PHASM_SOCKET" "$PHASM_PLUGIN_DIR" "$1"
        """.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let fileURL = workspaceDir.appendingPathComponent("hello.swift")
        let action = PluginAction(
            id: "echo-env",
            name: "Echo Env",
            command: "./echo-env.sh",
            args: ["arg1"],
            pluginDirectory: pluginDir
        )
        let context = PluginActionContextData(
            workspaceRoot: workspaceDir,
            fileURL: fileURL,
            line: 7,
            selection: "foo",
            socketPath: "/tmp/s.sock"
        )

        let result = try await PluginActionService.runBackground(action: action, context: context)
        #expect(result.exitCode == 0)
        #expect(result.stdout == "\(fileURL.standardizedFileURL.path)|7|foo|\(workspaceDir.standardizedFileURL.path)|/tmp/s.sock|\(pluginDir.standardizedFileURL.path)|arg1")

        // Non-zero exit reports error
        let failScriptURL = pluginDir.appendingPathComponent("fail.sh")
        try """
        #!/bin/sh
        echo "boom" >&2
        exit 3
        """.write(to: failScriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: failScriptURL.path)

        let failAction = PluginAction(
            id: "fail",
            name: "Fail",
            command: "./fail.sh",
            pluginDirectory: pluginDir
        )
        do {
            _ = try await PluginActionService.runBackground(action: failAction, context: context)
            Issue.record("Expected nonZeroExit error")
        } catch let error as PluginActionError {
            #expect(error == .nonZeroExit(code: 3, stderr: "boom\n"))
        }

        // Timeout reports timedOut
        let slowScriptURL = pluginDir.appendingPathComponent("slow.sh")
        try """
        #!/bin/sh
        sleep 5
        """.write(to: slowScriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: slowScriptURL.path)

        let slowAction = PluginAction(
            id: "slow",
            name: "Slow",
            command: "./slow.sh",
            pluginDirectory: pluginDir
        )
        do {
            _ = try await PluginActionService.runBackground(
                action: slowAction,
                context: context,
                timeoutSeconds: 0.2
            )
            Issue.record("Expected timedOut error")
        } catch let error as PluginActionError {
            #expect(error == .timedOut(seconds: 0.2))
        }
    }

    @Test("PluginActionService reliably captures stdout from short-lived echo actions")
    func capturesStdoutFromShortLivedEchoActions() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let action = PluginAction(
            id: "fast-echo",
            name: "Fast Echo",
            command: "/bin/echo",
            args: ["hello"]
        )
        let context = PluginActionContextData(workspaceRoot: root)

        for _ in 0..<25 {
            let result = try await PluginActionService.runBackground(action: action, context: context)
            #expect(result.exitCode == 0)
            #expect(!result.stdout.isEmpty)
            #expect(result.stdout == "hello\n")
        }
    }

    @Test("PluginActionService omits unsafe agent.env keys from agentLaunchCommand")
    func omitsUnsafeAgentEnvKeysFromAgentLaunchCommand() {
        let agent = AgentPreset(
            id: "custom",
            name: "Custom",
            command: "my-agent",
            env: [
                "SAFE_KEY_1": "ok",
                "_PRIVATE": "yes",
                "1INVALID": "bad",
                "FOO;rm -rf /": "bad",
                "A B": "bad",
                "": "bad",
                "BAD-DASH": "bad",
                "$(id)": "bad",
            ]
        )

        let cmd = PluginActionService.agentLaunchCommand(for: agent)
        #expect(cmd == "SAFE_KEY_1=ok _PRIVATE=yes my-agent")

        let onlyUnsafe = AgentPreset(
            id: "unsafe",
            name: "Unsafe",
            command: "my-agent",
            env: ["FOO;echo pwn": "1", "9NOPE": "2"]
        )
        #expect(PluginActionService.agentLaunchCommand(for: onlyUnsafe) == "my-agent")
    }

    @Test("PluginActionService terminates child process promptly when background task is cancelled")
    func terminatesChildProcessPromptlyWhenTaskIsCancelled() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let action = PluginAction(
            id: "sleep-cancel",
            name: "Sleep Cancel",
            command: "/bin/sleep",
            args: ["10"]
        )
        let context = PluginActionContextData(workspaceRoot: root)

        let task = Task {
            try await PluginActionService.runBackground(
                action: action,
                context: context,
                timeoutSeconds: 10
            )
        }

        try await Task.sleep(for: .milliseconds(150))
        let cancelStart = Date()
        task.cancel()

        var caughtCancellation = false
        do {
            _ = try await task.value
            Issue.record("Expected cancellation error")
        } catch is CancellationError {
            caughtCancellation = true
        } catch {
            Issue.record("Expected CancellationError, got \(error)")
        }

        let elapsedSinceCancel = Date().timeIntervalSince(cancelStart)
        #expect(caughtCancellation)
        #expect(elapsedSinceCancel < 3.0)
    }

    @Test("Later config layer overrides plugin formatter by explicit name without duplicating")
    func laterLayerOverridesPluginFormatterByExplicitNameWithoutDuplicating() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let globalPluginsDir = root.appendingPathComponent("global-plugins", isDirectory: true)
        let globalPlugin = globalPluginsDir.appendingPathComponent("01-base", isDirectory: true)
        let projectRoot = root.appendingPathComponent("workspace", isDirectory: true)
        let projectPlugin = projectRoot.appendingPathComponent(".phasm/plugins/01-proj", isDirectory: true)

        for dir in [globalPlugin, projectPlugin] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        try """
        [[formatters]]
        id = "swift-fmt-id"
        name = "SwiftFmt"
        extensions = ["swift"]
        command = "swift-format-v1"
        """.write(to: globalPlugin.appendingPathComponent("plugin.toml"), atomically: true, encoding: .utf8)

        try """
        [[formatters]]
        name = "SwiftFmt"
        extensions = ["swift"]
        command = "swift-format-v2"
        """.write(to: projectPlugin.appendingPathComponent("plugin.toml"), atomically: true, encoding: .utf8)

        let config = PhasmConfigLoader.load(
            globalURL: nil,
            globalPluginsDirectory: globalPluginsDir,
            projectRoot: projectRoot
        )

        #expect(config.formatters.count == 1)
        let fmt = try #require(config.formatters.first)
        #expect(fmt.id == "swift-fmt-id")
        #expect(fmt.name == "SwiftFmt")
        #expect(fmt.command == "swift-format-v2")
    }

    @Test("PhasmPluginLoader parses [[views]] with defaults, explicit fields, and project overrides")
    func parsesPluginViewsAndProjectOverrides() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let globalPluginsDir = root.appendingPathComponent("global-plugins", isDirectory: true)
        let globalLogcat = globalPluginsDir.appendingPathComponent("android-tools", isDirectory: true)
        let globalOther = globalPluginsDir.appendingPathComponent("other-tools", isDirectory: true)
        let projectRoot = root.appendingPathComponent("workspace", isDirectory: true)
        let projectLogcat = projectRoot.appendingPathComponent(".phasm/plugins/android-tools", isDirectory: true)

        for dir in [globalLogcat, globalOther, projectLogcat] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        try """
        [plugin]
        id = "android-tools"
        name = "Android Tools"

        [[views]]
        name = "Logcat Viewer"
        entry = "dist/index.html"

        [[views]]
        id = "device-inspector"
        name = "Device Inspector"
        entry = "dist/inspector.html"
        dev_url = "http://localhost:5173"
        icon = "iphone"
        singleton = false

        [[views]]
        name = "Missing Entry"
        """.write(to: globalLogcat.appendingPathComponent("plugin.toml"), atomically: true, encoding: .utf8)

        try """
        [plugin]
        id = "other-tools"
        name = "Other Tools"

        [[views]]
        id = "logcat-viewer"
        name = "Other Logcat"
        entry = "dist/other.html"
        """.write(to: globalOther.appendingPathComponent("plugin.toml"), atomically: true, encoding: .utf8)

        try """
        [plugin]
        id = "android-tools"
        name = "Android Tools"

        [[views]]
        id = "logcat-viewer"
        name = "Logcat Pro"
        entry = "dist/pro.html"
        icon = "list.bullet.rectangle"
        """.write(to: projectLogcat.appendingPathComponent("plugin.toml"), atomically: true, encoding: .utf8)

        let config = PhasmConfigLoader.load(
            globalURL: nil,
            globalPluginsDirectory: globalPluginsDir,
            projectRoot: projectRoot
        )

        #expect(config.pluginViews.count == 3)

        let overridden = try #require(config.pluginViews.first { $0.pluginID == "android-tools" && $0.id == "logcat-viewer" })
        #expect(overridden.name == "Logcat Pro")
        #expect(overridden.entry == "dist/pro.html")
        #expect(overridden.devURL == nil)
        #expect(overridden.icon == "list.bullet.rectangle")
        #expect(overridden.singleton == true)
        #expect(overridden.pluginDirectory == projectLogcat.standardizedFileURL)

        let inspector = try #require(config.pluginViews.first { $0.pluginID == "android-tools" && $0.id == "device-inspector" })
        #expect(inspector.name == "Device Inspector")
        #expect(inspector.entry == "dist/inspector.html")
        #expect(inspector.devURL == "http://localhost:5173")
        #expect(inspector.icon == "iphone")
        #expect(inspector.singleton == false)
        #expect(inspector.pluginDirectory == globalLogcat.standardizedFileURL)

        let other = try #require(config.pluginViews.first { $0.pluginID == "other-tools" && $0.id == "logcat-viewer" })
        #expect(other.name == "Other Logcat")
        #expect(other.entry == "dist/other.html")
    }

    @Test("PluginViewAssetResolver resolves nested assets, maps MIME types, and blocks path traversal")
    func assetResolverSecurityAndMimeTypes() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let pluginDir = root.appendingPathComponent("my-plugin", isDirectory: true)
        let distDir = pluginDir.appendingPathComponent("dist", isDirectory: true)
        let assetsDir = distDir.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        let indexURL = distDir.appendingPathComponent("index.html")
        let jsURL = assetsDir.appendingPathComponent("app.mjs")
        let cssURL = assetsDir.appendingPathComponent("style.css")
        let svgURL = assetsDir.appendingPathComponent("logo.svg")
        let wasmURL = assetsDir.appendingPathComponent("engine.wasm")
        let mapURL = assetsDir.appendingPathComponent("app.js.map")
        let outsideURL = root.appendingPathComponent("secret.txt")

        for url in [indexURL, jsURL, cssURL, svgURL, wasmURL, mapURL, outsideURL] {
            try "data".write(to: url, atomically: true, encoding: .utf8)
        }

        let escapingSymlink = assetsDir.appendingPathComponent("escape.txt")
        try FileManager.default.createSymbolicLink(at: escapingSymlink, withDestinationURL: outsideURL)

        let resolvedIndex = try #require(PluginViewAssetResolver.resolve(requestPath: "/dist/index.html", in: pluginDir))
        #expect(resolvedIndex.url == indexURL.standardizedFileURL.resolvingSymlinksInPath())
        #expect(resolvedIndex.mimeType == "text/html; charset=utf-8")

        let resolvedJS = try #require(PluginViewAssetResolver.resolve(requestPath: "dist/assets/app.mjs", in: pluginDir))
        #expect(resolvedJS.mimeType == "application/javascript; charset=utf-8")

        #expect(PluginViewAssetResolver.resolve(requestPath: "dist/assets/style.css", in: pluginDir)?.mimeType == "text/css; charset=utf-8")
        #expect(PluginViewAssetResolver.resolve(requestPath: "dist/assets/logo.svg", in: pluginDir)?.mimeType == "image/svg+xml")
        #expect(PluginViewAssetResolver.resolve(requestPath: "dist/assets/engine.wasm", in: pluginDir)?.mimeType == "application/wasm")
        #expect(PluginViewAssetResolver.resolve(requestPath: "dist/assets/app.js.map", in: pluginDir)?.mimeType == "application/json; charset=utf-8")

        // Traversal, symlink escape, directory, and missing files must be rejected
        #expect(PluginViewAssetResolver.resolve(requestPath: "../secret.txt", in: pluginDir) == nil)
        #expect(PluginViewAssetResolver.resolve(requestPath: "dist/../../secret.txt", in: pluginDir) == nil)
        #expect(PluginViewAssetResolver.resolve(requestPath: "/dist/assets/escape.txt", in: pluginDir) == nil)
        #expect(PluginViewAssetResolver.resolve(requestPath: "dist/assets", in: pluginDir) == nil)
        #expect(PluginViewAssetResolver.resolve(requestPath: "dist/missing.html", in: pluginDir) == nil)
        #expect(PluginViewAssetResolver.resolve(requestPath: "", in: pluginDir) == nil)
    }

    @Test("AppWorkspaceState opens plugin views with singleton reuse, .plugins category, and non-closable unmodified semantics")
    func workspaceOpensPluginViewsCorrectly() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let pluginDir = root.appendingPathComponent("plugin", isDirectory: true)
        let singletonView = PluginView(
            id: "logcat",
            pluginID: "android",
            name: "Logcat",
            entry: "dist/index.html",
            icon: "list.bullet.rectangle",
            singleton: true,
            pluginDirectory: pluginDir
        )
        let multiView = PluginView(
            id: "inspector",
            pluginID: "android",
            name: "Inspector",
            entry: "dist/inspector.html",
            singleton: false,
            pluginDirectory: pluginDir
        )

        var state = AppWorkspaceState()
        state.addOrSelectWorkspace(rootURL: root)

        let openedFirst = state.openPluginView(singletonView)
        let first = try #require(openedFirst)
        #expect(first.title == "Logcat")
        #expect(first.isUnmodifiedClosable == false)
        #expect(first.category(showAgentStatus: false) == .plugins)
        #expect(SavedTabItem(tab: first) == nil)

        // Open a regular file tab, then re-open singleton view -> should reuse existing tab
        let fileURL = root.appendingPathComponent("App.swift")
        state.updateActiveWorkspace { ctx in
            _ = ctx.openFile(fileURL)
        }
        let openedReused = state.openPluginView(singletonView)
        let reused = try #require(openedReused)
        #expect(reused.id == first.id)
        #expect(state.activeWorkspace?.activeTab?.id == first.id)

        // Non-singleton view opens distinct tabs each time
        let openedMulti1 = state.openPluginView(multiView)
        let multi1 = try #require(openedMulti1)
        let openedMulti2 = state.openPluginView(multiView)
        let multi2 = try #require(openedMulti2)
        #expect(multi1.id != multi2.id)

        // closeUnmodifiedTabs closes the file tab but preserves plugin views
        state.updateActiveWorkspace { ctx in
            _ = ctx.closeUnmodifiedTabs()
        }
        let remainingTabs = state.activeWorkspace?.activeGroup?.tabs ?? []
        #expect(remainingTabs.count == 3)
        #expect(remainingTabs.contains { $0.id == first.id })
        #expect(remainingTabs.contains { $0.id == multi1.id })
        #expect(remainingTabs.contains { $0.id == multi2.id })
    }

    @Test("PluginProcessRunner supports one-shot exec, streaming spawn with batching, and kill")
    func processRunnerExecSpawnAndKill() async throws {
        let runner = PluginProcessRunner()

        // 1. One-shot exec captures stdout, stderr, and non-zero exit code without throwing
        let okResult = try await runner.exec(
            command: "/bin/sh",
            args: ["-c", "printf 'hello out'; printf 'hello err' >&2; exit 7"]
        )
        #expect(okResult.exitCode == 7)
        #expect(okResult.stdout == "hello out")
        #expect(okResult.stderr == "hello err")

        // 2. Missing executable throws executableNotFound
        var threwNotFound = false
        do {
            _ = try await runner.exec(command: "definitely-not-a-real-phasm-binary-xyz")
        } catch PluginProcessError.executableNotFound {
            threwNotFound = true
        }
        #expect(threwNotFound)

        // 3. Streaming spawn batches rapid output and invokes onExit after flushing
        final class OutputCollector: @unchecked Sendable {
            private let lock = NSLock()
            private var stdoutParts: [String] = []
            private var stderrParts: [String] = []
            private var exitCode: Int32?
            private let semaphore = DispatchSemaphore(value: 0)

            func record(stream: PluginProcessStream, data: String) {
                lock.lock()
                switch stream {
                case .stdout: stdoutParts.append(data)
                case .stderr: stderrParts.append(data)
                }
                lock.unlock()
            }

            func recordExit(_ code: Int32) {
                lock.lock()
                exitCode = code
                lock.unlock()
                semaphore.signal()
            }

            func waitForExit(timeout: TimeInterval) -> Int32? {
                _ = semaphore.wait(timeout: .now() + timeout)
                lock.lock()
                defer { lock.unlock() }
                return exitCode
            }

            var snapshot: (stdout: String, stderr: String, stdoutChunkCount: Int) {
                lock.lock()
                defer { lock.unlock() }
                return (stdoutParts.joined(), stderrParts.joined(), stdoutParts.count)
            }
        }

        let collector = OutputCollector()
        _ = try await runner.spawn(
            command: "/bin/sh",
            args: ["-c", "i=0; while [ $i -lt 50 ]; do printf 'line-%d\\n' $i; i=$((i+1)); done; printf 'err-line\\n' >&2"],
            flushInterval: 0.035,
            maxBufferBytes: 32 * 1024,
            onOutput: { stream, text in
                collector.record(stream: stream, data: text)
            },
            onExit: { code in
                collector.recordExit(code)
            }
        )

        let exitCode = collector.waitForExit(timeout: 5.0)
        #expect(exitCode == 0)
        let snapshot = collector.snapshot
        #expect(snapshot.stdout.contains("line-0\n"))
        #expect(snapshot.stdout.contains("line-49\n"))
        #expect(snapshot.stderr == "err-line\n")
        #expect(snapshot.stdoutChunkCount < 50)

        // 4. Kill terminates a long-running process promptly
        let killCollector = OutputCollector()
        let sleepPID = try await runner.spawn(
            command: "/bin/sleep",
            args: ["30"],
            onOutput: { _, _ in },
            onExit: { code in
                killCollector.recordExit(code)
            }
        )

        let killStart = Date()
        runner.kill(processID: sleepPID)
        let killedExit = killCollector.waitForExit(timeout: 3.0)
        let elapsed = Date().timeIntervalSince(killStart)
        #expect(killedExit != nil)
        #expect(killedExit != 0)
        #expect(elapsed < 2.5)
    }

    @Test("PluginProcessRunner.exec handles >64KB simultaneous stdout and stderr without pipe deadlock")
    func processRunnerExecLargeSimultaneousStdoutAndStderr() async throws {
        let runner = PluginProcessRunner()
        let byteCount = 96 * 1024
        let script = """
        python3 -c '
        import sys
        chunk = ("A" * 4096).encode()
        err_chunk = ("B" * 4096).encode()
        for _ in range(24):
            sys.stdout.buffer.write(chunk)
            sys.stdout.buffer.flush()
            sys.stderr.buffer.write(err_chunk)
            sys.stderr.buffer.flush()
        '
        """

        let result = try await runner.exec(
            command: "/bin/sh",
            args: ["-c", script],
            timeoutSeconds: 10
        )
        #expect(result.exitCode == 0)
        #expect(result.stdout.utf8.count == byteCount)
        #expect(result.stderr.utf8.count == byteCount)
    }

    @Test("PluginProcessRunner.exec enforces timeout and Swift Task cancellation")
    func processRunnerExecTimeoutAndCancellation() async throws {
        let runner = PluginProcessRunner()

        // Timeout
        var timedOut = false
        do {
            _ = try await runner.exec(
                command: "/bin/sleep",
                args: ["10"],
                timeoutSeconds: 0.2
            )
        } catch PluginProcessError.timedOut(let seconds) {
            #expect(seconds == 0.2)
            timedOut = true
        }
        #expect(timedOut)

        // Task cancellation
        let task = Task {
            try await runner.exec(
                command: "/bin/sleep",
                args: ["10"],
                timeoutSeconds: 10
            )
        }
        try await Task.sleep(for: .milliseconds(150))
        let cancelStart = Date()
        task.cancel()

        var caughtCancellation = false
        do {
            _ = try await task.value
        } catch is CancellationError {
            caughtCancellation = true
        }
        let elapsed = Date().timeIntervalSince(cancelStart)
        #expect(caughtCancellation)
        #expect(elapsed < 3.0)
    }

    @Test("PluginProcessRunner.spawn preserves split multibyte UTF-8 and decodes invalid UTF-8 with U+FFFD")
    func processRunnerSpawnUTF8SplitAndInvalidBytes() async throws {
        final class UTF8Collector: @unchecked Sendable {
            private let lock = NSLock()
            private var stdoutParts: [String] = []
            private var exitCode: Int32?
            private let semaphore = DispatchSemaphore(value: 0)

            func append(_ text: String) {
                lock.lock()
                stdoutParts.append(text)
                lock.unlock()
            }

            func recordExit(_ code: Int32) {
                lock.lock()
                exitCode = code
                lock.unlock()
                semaphore.signal()
            }

            func waitForExit(timeout: TimeInterval) -> Int32? {
                _ = semaphore.wait(timeout: .now() + timeout)
                lock.lock()
                defer { lock.unlock() }
                return exitCode
            }

            var output: String {
                lock.lock()
                defer { lock.unlock() }
                return stdoutParts.joined()
            }
        }

        let runner = PluginProcessRunner()
        let collector = UTF8Collector()

        // Split 4-byte emoji (🚀 = F0 9F 9A 80) and 3-byte euro (€ = E2 82 AC) across flush boundaries,
        // and include invalid UTF-8 bytes (FF FE) between valid ASCII markers.
        let script = """
        python3 -c '
        import sys, time
        out = sys.stdout.buffer
        out.write(b"start:")
        out.write(b"\\xf0\\x9f")
        out.flush()
        time.sleep(0.03)
        out.write(b"\\x9a\\x80:")
        out.write(b"\\xe2")
        out.flush()
        time.sleep(0.03)
        out.write(b"\\x82\\xac:")
        out.write(b"bad:\\xff\\xfe:end")
        out.flush()
        '
        """

        _ = try await runner.spawn(
            command: "/bin/sh",
            args: ["-c", script],
            flushInterval: 0.01,
            maxBufferBytes: 1024,
            onOutput: { stream, text in
                if stream == .stdout {
                    collector.append(text)
                }
            },
            onExit: { code in
                collector.recordExit(code)
            }
        )

        let exitCode = collector.waitForExit(timeout: 5.0)
        #expect(exitCode == 0)
        let output = collector.output
        #expect(output.contains("start:🚀:€:bad:"))
        #expect(output.contains("\u{FFFD}"))
        #expect(output.hasSuffix(":end"))
    }

    @Test("PluginProcessRunner.killAll terminates multiple spawned processes cleanly")
    func processRunnerKillAllTerminatesMultipleProcesses() async throws {
        final class ExitCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var codes: [Int32] = []
            private let group = DispatchGroup()

            init(expected: Int) {
                for _ in 0..<expected {
                    group.enter()
                }
            }

            func record(_ code: Int32) {
                lock.lock()
                codes.append(code)
                lock.unlock()
                group.leave()
            }

            func waitAll(timeout: TimeInterval) -> [Int32] {
                _ = group.wait(timeout: .now() + timeout)
                lock.lock()
                defer { lock.unlock() }
                return codes
            }
        }

        let runner = PluginProcessRunner()
        let counter = ExitCounter(expected: 3)

        for idx in 0..<3 {
            _ = try await runner.spawn(
                processID: "sleep-\(idx)",
                command: "/bin/sleep",
                args: ["30"],
                onOutput: { _, _ in },
                onExit: { code in
                    counter.record(code)
                }
            )
        }

        let start = Date()
        runner.killAll()
        let codes = counter.waitAll(timeout: 3.0)
        let elapsed = Date().timeIntervalSince(start)

        #expect(codes.count == 3)
        #expect(codes.allSatisfy { $0 != 0 })
        #expect(elapsed < 2.5)
    }

    @Test("PluginViewAssetResolver strips query/fragment, decodes percent-encoding, and blocks sibling-prefix escapes")
    func assetResolverQueryFragmentPercentAndSiblingPrefix() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let pluginDir = root.appendingPathComponent("my-plugin", isDirectory: true)
        let distDir = pluginDir.appendingPathComponent("dist", isDirectory: true)
        let siblingEvilDir = root.appendingPathComponent("my-plugin-evil", isDirectory: true)
        try FileManager.default.createDirectory(at: distDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: siblingEvilDir, withIntermediateDirectories: true)

        let indexURL = distDir.appendingPathComponent("index.html")
        let spacedFileURL = distDir.appendingPathComponent("my script.js")
        let evilFileURL = siblingEvilDir.appendingPathComponent("secret.txt")
        for url in [indexURL, spacedFileURL, evilFileURL] {
            try "ok".write(to: url, atomically: true, encoding: .utf8)
        }

        let siblingSymlink = distDir.appendingPathComponent("evil-link.txt")
        try FileManager.default.createSymbolicLink(at: siblingSymlink, withDestinationURL: evilFileURL)

        // Query & fragment stripping
        let withQuery = try #require(
            PluginViewAssetResolver.resolve(requestPath: "/dist/index.html?v=42&mode=dev#section", in: pluginDir)
        )
        #expect(withQuery.url == indexURL.standardizedFileURL.resolvingSymlinksInPath())
        #expect(withQuery.mimeType == "text/html; charset=utf-8")

        // Percent-encoded filename
        let withPercent = try #require(
            PluginViewAssetResolver.resolve(requestPath: "/dist/my%20script.js?t=1", in: pluginDir)
        )
        #expect(withPercent.url == spacedFileURL.standardizedFileURL.resolvingSymlinksInPath())
        #expect(withPercent.mimeType == "application/javascript; charset=utf-8")

        // Sibling-prefix traversal via relative path, percent-encoded dot-dot, and symlink must be rejected
        #expect(PluginViewAssetResolver.resolve(requestPath: "../my-plugin-evil/secret.txt", in: pluginDir) == nil)
        #expect(PluginViewAssetResolver.resolve(requestPath: "%2e%2e/my-plugin-evil/secret.txt", in: pluginDir) == nil)
        #expect(PluginViewAssetResolver.resolve(requestPath: "dist/evil-link.txt", in: pluginDir) == nil)
    }
}

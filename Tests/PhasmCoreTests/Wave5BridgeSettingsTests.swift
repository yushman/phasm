import Foundation
import Testing
@testable import PhasmCore

@Suite("Wave 5 Plugin Bridge, Settings Coordinator, Notification Overlay & File Types Tests")
struct Wave5BridgeSettingsTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-wave5-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makePluginView(pluginDirectory: URL) -> PluginView {
        PluginView(
            id: "demo-view",
            pluginID: "Acme_Plugin.v1",
            name: "Demo View",
            entry: "./dist/index.html",
            devURL: nil,
            icon: nil,
            pluginDirectory: pluginDirectory
        )
    }

    private func makeNotification(title: String = "Notice", body: String = "Body") -> AppNotification {
        AppNotification(
            id: UUID(),
            title: title,
            body: body,
            severity: .info,
            kind: .common,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    private func makeSettingsState() -> SettingsState {
        let config = PhasmConfig()
        return SettingsState(
            editableSettings: PhasmConfigWriter.EditableSettings(config: config),
            availablePalettes: config.availableThemes(),
            agents: [
                AgentPreset(id: "claude", name: "Claude Code", command: "claude"),
                AgentPreset(id: "codex", name: "Codex", command: "codex"),
            ],
            favoriteAgentID: "claude",
            pluginHookAgents: [],
            isAgentControlEffective: true,
            activeProjectConfigURL: nil
        )
    }

    @Test("PluginWebViewBridge parses valid and rejects invalid RPC messages")
    func bridgeRequestParsing() {
        let valid = PluginWebViewBridgeRequest.parse(body: [
            "id": "42",
            "method": "openFile",
            "params": ["path": "README.md", "line": 10],
        ])
        #expect(valid?.id == "42")
        #expect(valid?.method == "openFile")
        #expect(valid?.params["path"] as? String == "README.md")
        #expect(valid?.params["line"] as? Int == 10)

        let missingParams = PluginWebViewBridgeRequest.parse(body: [
            "id": "7",
            "method": "getContext",
        ])
        #expect(missingParams?.id == "7")
        #expect(missingParams?.method == "getContext")
        #expect(missingParams?.params.isEmpty == true)

        #expect(PluginWebViewBridgeRequest.parse(body: "not-a-dict") == nil)
        #expect(PluginWebViewBridgeRequest.parse(body: ["id": "1"]) == nil)
        #expect(PluginWebViewBridgeRequest.parse(body: ["method": "getContext"]) == nil)
    }

    @Test("PluginWebViewBridge dispatches getContext, openFile, pasteToTerminal, and unknown methods")
    @MainActor
    func bridgeCommandDispatch() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let workspaceDir = dir.appendingPathComponent("workspace", isDirectory: true)
        let pluginDir = dir.appendingPathComponent("plugin", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: pluginDir, withIntermediateDirectories: true)

        let targetFile = workspaceDir.appendingPathComponent("hello.swift")
        try "print(1)\n".write(to: targetFile, atomically: true, encoding: .utf8)

        let bridge = PluginWebViewBridge(
            pluginView: makePluginView(pluginDirectory: pluginDir),
            workspaceRoot: workspaceDir
        )

        var scripts: [String] = []
        bridge.evaluateJavaScript = { scripts.append($0) }
        bridge.themeProvider = {
            PluginWebViewThemePayload(appearance: "light", colors: ["bg": "#ffffff"])
        }

        var openedFile: (URL, Int?, Int?)?
        bridge.onOpenFile = { url, line, col in
            openedFile = (url, line, col)
        }

        var pastedCalls: [(String, Bool)] = []
        bridge.onPasteToTerminal = { text, sendEnter in
            pastedCalls.append((text, sendEnter))
            return true
        }

        bridge.handleMessageBody(["id": "1", "method": "getContext"])
        #expect(scripts.count == 1)
        #expect(scripts[0].contains("_resolve(\"1\","))
        #expect(scripts[0].contains("\"pluginId\":\"Acme_Plugin.v1\""))
        #expect(scripts[0].contains("\"appearance\":\"light\""))

        bridge.handleMessageBody([
            "id": "2",
            "method": "openFile",
            "params": ["path": "hello.swift", "line": 3, "column": 5],
        ])
        #expect(openedFile?.0.standardizedFileURL == targetFile.standardizedFileURL)
        #expect(openedFile?.1 == 3)
        #expect(openedFile?.2 == 5)
        #expect(scripts.last?.contains("_resolve(\"2\", null)") == true)

        bridge.handleMessageBody([
            "id": "3",
            "method": "openFile",
            "params": ["path": "missing.swift"],
        ])
        #expect(scripts.last?.contains("_reject(\"3\",") == true)
        #expect(scripts.last?.contains("File not found") == true)

        bridge.handleMessageBody([
            "id": "4",
            "method": "openFile",
            "params": ["path": "   "],
        ])
        #expect(scripts.last?.contains("_reject(\"4\", \"Missing file path.\")") == true)

        bridge.handleMessageBody([
            "id": "5",
            "method": "pasteToTerminal",
            "params": ["text": "ls -la", "sendEnter": true],
        ])
        #expect(pastedCalls.count == 1)
        #expect(pastedCalls[0].0 == "ls -la")
        #expect(pastedCalls[0].1 == true)
        #expect(scripts.last?.contains("_resolve(\"5\", true)") == true)

        bridge.handleMessageBody([
            "id": "6",
            "method": "pasteToTerminal",
            "params": [:],
        ])
        #expect(scripts.last?.contains("_reject(\"6\", \"Missing text to paste.\")") == true)

        bridge.handleMessageBody(["id": "7", "method": "noSuchMethod"])
        #expect(scripts.last?.contains("_reject(\"7\", \"Unknown bridge method: noSuchMethod\")") == true)

        let countBeforeInvalid = scripts.count
        bridge.handleMessageBody(["bad": "payload"])
        #expect(scripts.count == countBeforeInvalid)

        bridge.tearDown()
        bridge.handleMessageBody(["id": "8", "method": "getContext"])
        #expect(scripts.count == countBeforeInvalid)
    }

    @Test("PluginWebViewBridge injects transport expression into bridge JavaScript and builds entry URLs")
    func bridgeJavaScriptTransportAndURLBuilder() {
        let defaultJS = PluginWebViewBridge.bridgeJavaScriptSource()
        #expect(defaultJS.contains("window.webkit.messageHandlers.phasm.postMessage({"))
        #expect(defaultJS.contains("window.phasm = {"))

        let webView2JS = PluginWebViewBridge.bridgeJavaScriptSource(
            postMessageExpression: "window.chrome.webview.postMessage"
        )
        #expect(webView2JS.contains("window.chrome.webview.postMessage({"))
        #expect(!webView2JS.contains("window.webkit.messageHandlers"))

        #expect(PluginWebViewURLBuilder.sanitizedHost(from: "Acme_Plugin.v1") == "acme-plugin-v1")
        #expect(PluginWebViewURLBuilder.sanitizedHost(from: "___") == "plugin")

        let view = makePluginView(pluginDirectory: URL(fileURLWithPath: "/tmp/plugin"))
        let url = PluginWebViewURLBuilder.entryURL(for: view)
        #expect(url?.scheme == "phasm-plugin")
        #expect(url?.host == "acme-plugin-v1")
        #expect(url?.path == "/dist/index.html")
    }

    @Test("SettingsDraftCoordinator validates and clamps font size, terminal font size, tab limit, and tab width")
    func settingsValidationAndClamping() {
        #expect(SettingsDraftCoordinator.clampFontSize(4) == 9)
        #expect(SettingsDraftCoordinator.clampFontSize(48) == 32)
        #expect(SettingsDraftCoordinator.clampFontSize(13.6) == 14)

        #expect(SettingsDraftCoordinator.parseFontSize("16", fallback: 13) == 16)
        #expect(SettingsDraftCoordinator.parseFontSize("invalid", fallback: 13) == 13)
        #expect(SettingsDraftCoordinator.parseFontSize("99", fallback: 13) == 32)

        let autoResult = SettingsDraftCoordinator.parseTerminalFontSize("  ", current: 14)
        #expect(autoResult.size == nil)
        #expect(autoResult.displayText == "")
        #expect(autoResult.stepperValue == 13)
        #expect(autoResult.shouldEmitUpdate == true)

        let zeroResult = SettingsDraftCoordinator.parseTerminalFontSize("0", current: nil)
        #expect(zeroResult.size == nil)
        #expect(zeroResult.shouldEmitUpdate == false)

        let invalidResult = SettingsDraftCoordinator.parseTerminalFontSize("abc", current: 15)
        #expect(invalidResult.size == 15)
        #expect(invalidResult.displayText == "15")
        #expect(invalidResult.shouldEmitUpdate == false)

        let clampedTerminal = SettingsDraftCoordinator.parseTerminalFontSize("40", current: 14)
        #expect(clampedTerminal.size == 32)
        #expect(clampedTerminal.displayText == "32")
        #expect(clampedTerminal.stepperValue == 32)
        #expect(clampedTerminal.shouldEmitUpdate == true)

        #expect(SettingsDraftCoordinator.clampTabLimit(-5) == 0)
        #expect(SettingsDraftCoordinator.clampTabLimit(250) == 100)
        #expect(SettingsDraftCoordinator.parseTabLimit("bad", fallback: 12) == 12)
        #expect(SettingsDraftCoordinator.tabLimitUnitLabel(for: 0) == "Unlimited")
        #expect(SettingsDraftCoordinator.tabLimitUnitLabel(for: 1) == "tab")
        #expect(SettingsDraftCoordinator.tabLimitUnitLabel(for: 5) == "tabs")

        #expect(SettingsDraftCoordinator.tabWidthSegmentIndex(for: 2) == 0)
        #expect(SettingsDraftCoordinator.tabWidthSegmentIndex(for: 4) == 1)
        #expect(SettingsDraftCoordinator.tabWidthSegmentIndex(for: 8) == 2)
        #expect(SettingsDraftCoordinator.tabWidth(forSegmentIndex: 0) == 2)
        #expect(SettingsDraftCoordinator.tabWidth(forSegmentIndex: 2) == 8)
        #expect(SettingsDraftCoordinator.tabWidth(forSegmentIndex: 9) == nil)

        #expect(SettingsDraftCoordinator.normalizeEditorFontName("  ") == nil)
        #expect(SettingsDraftCoordinator.normalizeEditorFontName(" Menlo-Regular ") == "Menlo-Regular")
        #expect(SettingsDraftCoordinator.normalizeTerminalFontName("  ") == nil)
        #expect(SettingsDraftCoordinator.fontOptions(currentFont: "CustomMono").first == "CustomMono")
        #expect(SettingsDraftCoordinator.abbreviateHomePath("/Users/test/.config/phasm", homePath: "/Users/test") == "~/.config/phasm")
    }

    @Test("SettingsDraftCoordinator builds theme options and resolves selected index")
    func themeListBuilder() {
        let builtIns = PhasmConfig().availableThemes().filter {
            $0.id.caseInsensitiveCompare("ghostty") != .orderedSame
        }
        let ghosttyPalette = PhasmColorPalette(
            id: "ghostty",
            name: "Ghostty",
            appearance: .dark,
            background: "#141416",
            elevatedBackground: "#1a1a1d",
            foreground: "#f2f2f5",
            secondaryForeground: "#8e9098",
            tertiaryForeground: "#666870",
            accent: "#4e8ef7",
            selectionBackground: "#2c3a52",
            cursor: "#f2f2f5",
            keyword: "#fc5ea3",
            string: "#a6e3a1",
            comment: "#6c7086",
            number: "#fab387",
            type: "#89b4fa",
            function: "#89dceb",
            property: "#cba6f7",
            constant: "#f9e2af",
            punctuation: "#9399b2"
        )
        let palettes = [ghosttyPalette] + builtIns
        let options = SettingsDraftCoordinator.buildThemeOptions(availablePalettes: palettes)

        #expect(options.count == 4 + 1 + builtIns.count + 2)
        if case .theme(let title, let theme) = options[0] {
            #expect(title == "System")
            #expect(theme == .system)
        } else {
            Issue.record("Expected System theme at index 0")
        }
        #expect(options[4] == .separator)
        #expect(options.last == .customAction(title: "Custom..."))

        let darkIdx = SettingsDraftCoordinator.selectedThemeOptionIndex(in: options, selectedTheme: .dark)
        #expect(darkIdx == 1)

        if let firstPreset = builtIns.first {
            let presetTheme = PhasmTheme(rawValue: firstPreset.id) ?? .preset(firstPreset.id.lowercased())
            let presetIdx = SettingsDraftCoordinator.selectedThemeOptionIndex(in: options, selectedTheme: presetTheme)
            #expect(presetIdx == 5)
        }

        let unknownIdx = SettingsDraftCoordinator.selectedThemeOptionIndex(
            in: options,
            selectedTheme: .preset("nonexistent-theme")
        )
        #expect(unknownIdx == 0)
    }

    @Test("SettingsDraftCoordinator manages agent presets CRUD, favorite toggling, and form validation")
    func agentPresetsAndValidator() {
        var state = makeSettingsState()

        let unsetFavorite = SettingsDraftCoordinator.toggleFavoriteAgent(id: "claude", in: &state)
        #expect(unsetFavorite == nil)
        #expect(state.favoriteAgentID == nil)
        #expect(state.editableSettings.favoriteAgent == nil)

        let setFavorite = SettingsDraftCoordinator.toggleFavoriteAgent(id: "codex", in: &state)
        #expect(setFavorite == "codex")
        #expect(state.favoriteAgentID == "codex")
        #expect(state.editableSettings.favoriteAgent == "codex")

        let newInput = AgentPresetFormInput(
            name: "Aider",
            command: "aider",
            configPath: "~/.aider",
            sessionsPath: nil
        )
        SettingsDraftCoordinator.upsertAgent(newInput, editingIndex: nil, in: &state)
        #expect(state.agents.count == 3)
        #expect(state.agents[2].name == "Aider")
        #expect(state.agents[2].configPath == "~/.aider")

        let editInput = AgentPresetFormInput(
            name: "Aider Pro",
            command: "aider --model sonnet",
            configPath: nil,
            sessionsPath: "~/.aider/sessions"
        )
        SettingsDraftCoordinator.upsertAgent(editInput, editingIndex: 2, in: &state)
        #expect(state.agents[2].name == "Aider Pro")
        #expect(state.agents[2].sessionsPath == "~/.aider/sessions")

        let deleted = SettingsDraftCoordinator.deleteAgent(at: 1, in: &state)
        #expect(deleted?.clearedFavorite == true)
        #expect(state.favoriteAgentID == nil)
        #expect(state.agents.count == 2)

        state.favoriteAgentID = "custom-only-id"
        let reset = SettingsDraftCoordinator.resetDefaultAgents(in: &state)
        #expect(reset.clearedFavorite == true)
        #expect(state.agents == PhasmConfig.defaultAgents)

        #expect(AgentPresetFormValidator.canSubmit(name: "Claude", command: "claude") == true)
        #expect(AgentPresetFormValidator.canSubmit(name: "  ", command: "claude") == false)
        #expect(AgentPresetFormValidator.canSubmit(name: "Claude", command: "") == false)

        let validated = AgentPresetFormValidator.validate(
            name: " Claude ",
            command: " claude ",
            configPath: "   ",
            sessionsPath: " ~/.claude/projects "
        )
        #expect(validated == AgentPresetFormInput(
            name: "Claude",
            command: "claude",
            configPath: nil,
            sessionsPath: "~/.claude/projects"
        ))
        #expect(AgentPresetFormValidator.validate(name: "", command: "claude", configPath: "", sessionsPath: "") == nil)

        let genericPlaceholders = AgentPresetFormValidator.placeholders(name: "MyTool", command: "mytool")
        #expect(genericPlaceholders.configPath == AgentPresetFormValidator.defaultConfigPlaceholder)
        #expect(genericPlaceholders.sessionsPath == AgentPresetFormValidator.defaultSessionsPlaceholder)

        let claudePlaceholders = AgentPresetFormValidator.placeholders(name: "Claude", command: "claude")
        #expect(claudePlaceholders.configPath != AgentPresetFormValidator.defaultConfigPlaceholder)
    }

    @Test("NotificationOverlayState handles presentation transitions and auto-collapse")
    func notificationOverlayTransitions() {
        var state = NotificationOverlayState()
        #expect(state.presentation == .hidden)
        #expect(state.isExpanded == false)
        #expect(state.canExpand == false)

        let n1 = makeNotification(title: "First")
        let n2 = makeNotification(title: "Second")
        let n3 = makeNotification(title: "Third")

        let t1 = state.update(notifications: [n1])
        #expect(t1.shouldRebuild == true)
        #expect(t1.expandedChanged == false)
        #expect(state.presentation == .single(n1))

        let cannotExpandSingle = state.setExpanded(true)
        #expect(cannotExpandSingle.expandedChanged == false)
        #expect(state.isExpanded == false)

        let t2 = state.update(notifications: [n1, n2])
        #expect(t2.shouldRebuild == true)
        #expect(state.presentation == .deck(top: n1, totalCount: 2))

        let tSame = state.update(notifications: [n1, n2])
        #expect(tSame.shouldRebuild == false)
        #expect(tSame.notificationsChanged == false)

        let tExpand = state.setExpanded(true)
        #expect(tExpand.expandedChanged == true)
        #expect(tExpand.isExpanded == true)
        #expect(state.presentation == .expanded([n1, n2]))

        let tAdd = state.update(notifications: [n1, n2, n3])
        #expect(tAdd.shouldRebuild == true)
        #expect(tAdd.expandedChanged == false)
        #expect(state.presentation == .expanded([n1, n2, n3]))

        let tDropToOne = state.update(notifications: [n1])
        #expect(tDropToOne.expandedChanged == true)
        #expect(tDropToOne.isExpanded == false)
        #expect(state.presentation == .single(n1))

        state.update(notifications: [n1, n2])
        state.setExpanded(true)
        let tCollapse = state.collapse()
        #expect(tCollapse.expandedChanged == true)
        #expect(state.presentation == .deck(top: n1, totalCount: 2))

        let tEmpty = state.update(notifications: [])
        #expect(tEmpty.shouldRebuild == true)
        #expect(state.presentation == .hidden)
    }

    @Test("FileTypeCatalog normalizes extensions, strips app suffix, and preserves group integrity")
    func fileTypeCatalogIntegrity() {
        #expect(FileTypeCatalog.normalizeExtension(" .SWIFT ") == "swift")
        #expect(FileTypeCatalog.normalizeExtension("...md") == "md")
        #expect(FileTypeCatalog.normalizeExtension("   ") == "")
        #expect(FileTypeCatalog.normalizeExtension("TsX") == "tsx")

        #expect(FileTypeCatalog.stripAppSuffix("Phasm.app") == "Phasm")
        #expect(FileTypeCatalog.stripAppSuffix("Visual Studio Code.APP") == "Visual Studio Code")
        #expect(FileTypeCatalog.stripAppSuffix("Xcode") == "Xcode")

        let groups = FileTypeCatalog.groups
        #expect(!groups.isEmpty)
        let ids = groups.map(\.id)
        #expect(Set(ids).count == ids.count)

        for group in groups {
            #expect(!group.title.isEmpty)
            #expect(!group.extensions.isEmpty)
            let normalized = group.extensions.map(FileTypeCatalog.normalizeExtension)
            #expect(normalized == group.extensions)
            #expect(Set(group.extensions).count == group.extensions.count)
        }

        let allDefault = FileTypeGroupStatus(matched: 3, total: 3, otherAppName: nil)
        let partial = FileTypeGroupStatus(matched: 1, total: 3, otherAppName: "Xcode")
        #expect(allDefault.isAllDefault == true)
        #expect(partial.isAllDefault == false)
        #expect(FileAssociationError.notAppBundle.errorDescription?.contains("Phasm.app") == true)
        #expect(FileAssociationError.invalidExtension("xyz").errorDescription?.contains(".xyz") == true)
    }
}

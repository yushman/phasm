import Foundation
import Testing
@testable import PhasmCore

@Suite("PhasmConfigWriterTests")
struct PhasmConfigWriterTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-config-writer-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("updateGlobalSettings creates missing directories and round-trips through PhasmConfigLoader")
    func createsNewFileAndRoundTrips() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("nested/config/config.toml")
        let settings = PhasmConfigWriter.EditableSettings(
            theme: .preset("tokyo-night"),
            editorFontName: "JetBrains Mono",
            editorFontSize: 13.5,
            tabWidth: 2,
            tabLimit: 24,
            formatOnSave: false,
            enableAgentControl: true,
            restoreTerminals: true
        )

        try PhasmConfigWriter.updateGlobalSettings(settings, at: configURL)

        let raw = try String(contentsOf: configURL, encoding: .utf8)
        #expect(raw.contains("theme = \"tokyo-night\""))
        #expect(raw.contains("editor_font_name = \"JetBrains Mono\""))
        #expect(raw.contains("editor_font_size = 13.5"))
        #expect(raw.contains("tab_width = 2"))
        #expect(raw.contains("tab_limit = 24"))
        #expect(raw.contains("format_on_save = false"))
        #expect(raw.contains("enable_agent_control = true"))
        #expect(raw.contains("restore_terminals = true"))

        let loaded = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loaded.theme == .preset("tokyo-night"))
        #expect(loaded.editorFontName == "JetBrains Mono")
        #expect(loaded.editorFontSize == 13.5)
        #expect(loaded.tabWidth == 2)
        #expect(loaded.tabLimit == 24)
        #expect(loaded.formatOnSave == false)
        #expect(loaded.enableAgentControl == true)
        #expect(loaded.restoreTerminals == true)
    }

    @Test("editor_font_size formats whole numbers without decimal suffix")
    func formatsWholeFontSizeCleanly() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.toml")
        let settings = PhasmConfigWriter.EditableSettings(editorFontSize: 14.0)

        try PhasmConfigWriter.updateGlobalSettings(settings, at: configURL)

        let raw = try String(contentsOf: configURL, encoding: .utf8)
        #expect(raw.contains("editor_font_size = 14\n"))
        #expect(!raw.contains("14.0"))
    }

    @Test("updateGlobalSettings preserves comments, multiline arrays, and unrelated tables")
    func updatesKeysWhilePreservingCommentsAndTables() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.toml")
        let initial = """
        # Top-level user comment
        theme = "dark" # keep inline comment
        editor_font_size = 12
        ignored_directories = [
            ".git",
            "dist",
        ]

        # Custom formatters
        [[formatters]]
        name = "SwiftFormat"
        command = "swiftformat"
        extensions = ["swift"]
        args = ["--stdinpath", "{file}"]

        # Custom themes
        [[themes]]
        id = "midnight"
        name = "Midnight"
        background = "#0b0e14"
        foreground = "#e6e6eb"

        # Custom actions
        [[actions]]
        name = "Run Tests"
        command = "swift"
        args = ["test"]
        contexts = ["file"]

        [[agents]]
        name = "Custom Bot"
        command = "custom-bot --fast"
        """
        try initial.write(to: configURL, atomically: true, encoding: .utf8)

        let updatedSettings = PhasmConfigWriter.EditableSettings(
            theme: .light,
            editorFontName: "Fira Code",
            editorFontSize: 15,
            tabWidth: 2,
            tabLimit: 18,
            formatOnSave: false,
            enableAgentControl: true
        )

        try PhasmConfigWriter.updateGlobalSettings(updatedSettings, at: configURL)

        let raw = try String(contentsOf: configURL, encoding: .utf8)
        #expect(raw.contains("# Top-level user comment"))
        #expect(raw.contains("theme = \"light\" # keep inline comment"))
        #expect(raw.contains("editor_font_size = 15"))
        #expect(raw.contains("# Custom formatters\n[[formatters]]"))
        #expect(raw.contains("# Custom themes\n[[themes]]"))
        #expect(raw.contains("# Custom actions\n[[actions]]"))

        let loaded = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loaded.theme == .light)
        #expect(loaded.editorFontName == "Fira Code")
        #expect(loaded.editorFontSize == 15)
        #expect(loaded.tabWidth == 2)
        #expect(loaded.tabLimit == 18)
        #expect(loaded.formatOnSave == false)
        #expect(loaded.enableAgentControl == true)
        #expect(loaded.ignoredDirectories == [".git", "dist"])
        #expect(loaded.formatters.count == 1)
        #expect(loaded.formatters[0].name == "SwiftFormat")
        #expect(loaded.themes.count == 1)
        #expect(loaded.themes[0].id == "midnight")
        #expect(loaded.actions.count == 1)
        #expect(loaded.actions[0].name == "Run Tests")
        #expect(loaded.agents.contains(where: { $0.name == "Custom Bot" && $0.command == "custom-bot --fast" }))
    }

    @Test("updateGlobalSettings updates keys in [editor] and [features] without stale override conflicts")
    func avoidsStaleSectionOverrides() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.toml")
        let initial = """
        theme = "dark"
        editor_font_size = 13

        [editor]
        font_name = "Menlo"
        font_size = 12
        tab_width = 4
        tab_limit = 10
        format_on_save = true

        [features]
        agent_control = false
        """
        try initial.write(to: configURL, atomically: true, encoding: .utf8)

        let updatedSettings = PhasmConfigWriter.EditableSettings(
            theme: .ghostty,
            editorFontName: "Berkeley Mono",
            editorFontSize: 14.5,
            tabWidth: 2,
            tabLimit: 30,
            formatOnSave: false,
            enableAgentControl: true
        )

        try PhasmConfigWriter.updateGlobalSettings(updatedSettings, at: configURL)

        let loaded = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loaded.theme == .ghostty)
        #expect(loaded.editorFontName == "Berkeley Mono")
        #expect(loaded.editorFontSize == 14.5)
        #expect(loaded.tabWidth == 2)
        #expect(loaded.tabLimit == 30)
        #expect(loaded.formatOnSave == false)
        #expect(loaded.enableAgentControl == true)
    }

    @Test("updateGlobalAgents replaces agents with escaping and preserves other tables and comments")
    func replacesAgentsAndRoundTrips() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.toml")
        let initial = """
        # Keep top-level comment
        theme = "dark"

        # Agent definitions
        [[agents]]
        name = "Old Agent"
        command = "old-cli"
        [agents.env]
        OLD_VAR = "1"

        # Formatter definitions
        [[formatters]]
        name = "Prettier"
        command = "prettier"
        extensions = ["ts"]

        [[agents]]
        name = "Second Old"
        command = "second-old"

        # Action definitions
        [[actions]]
        name = "Build"
        command = "swift"
        args = ["build"]
        """
        try initial.write(to: configURL, atomically: true, encoding: .utf8)

        let agents = [
            AgentPreset(
                name: "My Helper",
                command: #"my-cli --prompt "fix \"bugs\"" --path C:\work\repo"#
            ),
            AgentPreset(
                id: "custom-id",
                name: "Special Agent",
                command: "special --flag",
                env: ["API_MODE": "local", "QUOTED_VAL": #"a"b\c"#],
                installHooksCommand: "special hooks install",
                uninstallHooksCommand: "special hooks uninstall",
                configPath: "~/.special",
                sessionsPath: "~/.special/sessions"
            ),
        ]

        try PhasmConfigWriter.updateGlobalAgents(agents, at: configURL)

        let raw = try String(contentsOf: configURL, encoding: .utf8)
        #expect(raw.contains("# Keep top-level comment"))
        #expect(raw.contains("# Agent definitions"))
        #expect(raw.contains("# Formatter definitions\n[[formatters]]"))
        #expect(raw.contains("# Action definitions\n[[actions]]"))
        #expect(!raw.contains("Old Agent"))
        #expect(!raw.contains("Second Old"))
        #expect(!raw.contains("OLD_VAR"))
        #expect(!raw.contains("id = \"my-helper\""))
        #expect(raw.contains("id = \"custom-id\""))

        let loaded = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loaded.theme == .dark)
        #expect(loaded.formatters.count == 1)
        #expect(loaded.formatters[0].name == "Prettier")
        #expect(loaded.actions.count == 1)
        #expect(loaded.actions[0].name == "Build")

        let helper = loaded.agents.first(where: { $0.id == "my-helper" })
        #expect(helper?.name == "My Helper")
        #expect(helper?.command == #"my-cli --prompt "fix \"bugs\"" --path C:\work\repo"#)

        let special = loaded.agents.first(where: { $0.id == "custom-id" })
        #expect(special?.name == "Special Agent")
        #expect(special?.command == "special --flag")
        #expect(special?.env == ["API_MODE": "local", "QUOTED_VAL": #"a"b\c"#])
        #expect(special?.installHooksCommand == "special hooks install")
        #expect(special?.uninstallHooksCommand == "special hooks uninstall")
        #expect(special?.configPath == "~/.special")
        #expect(special?.sessionsPath == "~/.special/sessions")
        #expect(raw.contains("config_path = \"~/.special\""))
        #expect(raw.contains("sessions_path = \"~/.special/sessions\""))
        #expect(!loaded.agents.contains(where: { $0.name == "Old Agent" }))
        #expect(!loaded.agents.contains(where: { $0.name == "Second Old" }))

        // Removing all agents removes [[agents]] blocks while preserving other tables
        try PhasmConfigWriter.updateGlobalAgents([], at: configURL)
        let afterClear = try String(contentsOf: configURL, encoding: .utf8)
        #expect(!afterClear.contains("[[agents]]"))
        #expect(afterClear.contains("[[formatters]]"))
        #expect(afterClear.contains("[[actions]]"))

        let loadedAfterClear = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(!loadedAfterClear.agents.contains(where: { $0.id == "my-helper" }))
        #expect(!loadedAfterClear.agents.contains(where: { $0.id == "custom-id" }))
        #expect(loadedAfterClear.formatters.count == 1)
    }

    @Test("ensureGlobalConfigFile creates starter file when missing and does not overwrite existing file")
    func ensureGlobalConfigFileBehavior() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("phasm/config.toml")
        let customDefaults = PhasmConfig(
            theme: .dark,
            editorFontName: "SFMono-Regular",
            editorFontSize: 14,
            tabWidth: 2,
            tabLimit: 12,
            enableAgentControl: true,
            formatOnSave: false
        )

        let createdURL = try PhasmConfigWriter.ensureGlobalConfigFile(
            at: configURL,
            defaults: customDefaults
        )
        #expect(createdURL == configURL)
        #expect(FileManager.default.fileExists(atPath: configURL.path))

        let loaded = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loaded.theme == .dark)
        #expect(loaded.editorFontName == "SFMono-Regular")
        #expect(loaded.editorFontSize == 14)
        #expect(loaded.tabWidth == 2)
        #expect(loaded.tabLimit == 12)
        #expect(loaded.formatOnSave == false)
        #expect(loaded.enableAgentControl == true)

        // Write sentinel content and ensure calling again does NOT overwrite
        let sentinel = "# Custom untouched config\ntheme = \"light\"\n"
        try sentinel.write(to: configURL, atomically: true, encoding: .utf8)

        let returnedURL = try PhasmConfigWriter.ensureGlobalConfigFile(
            at: configURL,
            defaults: customDefaults
        )
        #expect(returnedURL == configURL)
        let afterEnsure = try String(contentsOf: configURL, encoding: .utf8)
        #expect(afterEnsure == sentinel)
    }

    @Test("PhasmConfigWriter throws instead of overwriting when existing config file cannot be read")
    func throwsInsteadOfOverwritingUnreadableConfigFile() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.toml")
        let invalidUTF8 = Data([0xFF, 0xFE, 0x80, 0x81])
        try invalidUTF8.write(to: configURL)

        var settingsThrew = false
        do {
            try PhasmConfigWriter.updateGlobalSettings(
                PhasmConfigWriter.EditableSettings(theme: .dark),
                at: configURL
            )
        } catch {
            settingsThrew = true
        }
        #expect(settingsThrew)
        #expect(try Data(contentsOf: configURL) == invalidUTF8)

        var agentsThrew = false
        do {
            try PhasmConfigWriter.updateGlobalAgents(
                [AgentPreset(name: "Bot", command: "bot")],
                at: configURL
            )
        } catch {
            agentsThrew = true
        }
        #expect(agentsThrew)
        #expect(try Data(contentsOf: configURL) == invalidUTF8)
    }

    @Test("saveCustomTheme appends a new [[themes]] entry, sets theme, and preserves existing config")
    func saveCustomThemeAppendsAndPreservesExistingConfig() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.toml")
        let initial = """
        # Top-level user comment
        theme = "dark" # active theme comment
        editor_font_size = 14

        [[themes]]
        id = "midnight"
        name = "Midnight"
        background = "#0b0e14"
        foreground = "#e6e6eb"

        [[agents]]
        name = "Custom Bot"
        command = "custom-bot"
        """
        try initial.write(to: configURL, atomically: true, encoding: .utf8)

        let custom = PhasmColorPalette(
            id: "aurora-night",
            name: "Aurora Night",
            appearance: .dark,
            background: "#10131a",
            elevatedBackground: "#171c26",
            foreground: "#e4e8f0",
            secondaryForeground: "#98a2b3",
            tertiaryForeground: "#667085",
            accent: "#38bdf8",
            selectionBackground: "#1e3a5f",
            cursor: "#f472b6",
            keyword: "#c084fc",
            string: "#86efac",
            comment: "#64748b",
            number: "#fbbf24",
            type: "#22d3ee",
            function: "#60a5fa",
            property: "#93c5fd",
            constant: "#f472b6",
            punctuation: "#94a3b8"
        )

        try PhasmConfigWriter.saveCustomTheme(custom, selectAsActive: true, at: configURL)

        let raw = try String(contentsOf: configURL, encoding: .utf8)
        #expect(raw.contains("# Top-level user comment"))
        #expect(raw.contains("theme = \"aurora-night\" # active theme comment"))
        #expect(raw.contains("editor_font_size = 14"))
        #expect(raw.contains("id = \"midnight\""))
        #expect(raw.contains("name = \"Custom Bot\""))

        let loaded = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loaded.theme == .preset("aurora-night"))
        #expect(loaded.editorFontSize == 14)
        #expect(loaded.themes.count == 2)
        #expect(loaded.themes.contains(where: { $0.id == "midnight" }))
        let roundTripped = loaded.resolvePalette(for: .preset("aurora-night"))
        #expect(roundTripped == custom)
    }

    @Test("saveCustomTheme updates an existing [[themes]] entry in place without duplicating")
    func saveCustomThemeUpdatesExistingInPlace() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.toml")
        let initial = """
        theme = "sunset"

        [[themes]]
        id = "sunset"
        name = "Sunset"
        background = "#1a1014"
        foreground = "#f0e6e8"

        [[themes]]
        id = "forest"
        name = "Forest"
        background = "#0f1712"
        foreground = "#dce8df"
        """
        try initial.write(to: configURL, atomically: true, encoding: .utf8)

        let updated = PhasmColorPalette(
            id: "sunset",
            name: "Sunset Revised",
            appearance: .dark,
            background: "#201218",
            elevatedBackground: "#2a1820",
            foreground: "#f8edf0",
            secondaryForeground: "#c2a6b0",
            tertiaryForeground: "#8a6d77",
            accent: "#fb7185",
            selectionBackground: "#4c1d2e",
            cursor: "#fda4af",
            keyword: "#f472b6",
            string: "#fcd34d",
            comment: "#9ca3af",
            number: "#fb923c",
            type: "#38bdf8",
            function: "#a78bfa",
            property: "#67e8f9",
            constant: "#fda4af",
            punctuation: "#d1d5db"
        )

        try PhasmConfigWriter.saveCustomTheme(updated, selectAsActive: true, at: configURL)

        let raw = try String(contentsOf: configURL, encoding: .utf8)
        let themeHeadersCount = raw.components(separatedBy: "[[themes]]").count - 1
        #expect(themeHeadersCount == 2)

        let loaded = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loaded.theme == .preset("sunset"))
        #expect(loaded.themes.count == 2)
        #expect(loaded.themes.first(where: { $0.id == "sunset" }) == updated)
        #expect(loaded.themes.contains(where: { $0.id == "forest" }))
    }

    @Test("saveCustomTheme round-trips all UI and syntax colors cleanly on a new config file")
    func saveCustomThemeCreatesFileAndRoundTripsAllColors() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("new-dir/config.toml")
        let lightPalette = PhasmColorPalette(
            id: "paper-ink",
            name: "Paper Ink",
            appearance: .light,
            background: "#f8f7f4",
            elevatedBackground: "#efede8",
            foreground: "#1e1f24",
            secondaryForeground: "#5a5d69",
            tertiaryForeground: "#8d91a0",
            accent: "#2563eb",
            selectionBackground: "#dbeafe",
            cursor: "#1d4ed8",
            keyword: "#7c3aed",
            string: "#15803d",
            comment: "#6b7280",
            number: "#b45309",
            type: "#0f766e",
            function: "#1d4ed8",
            property: "#0369a1",
            constant: "#be185d",
            punctuation: "#4b5563"
        )

        try PhasmConfigWriter.saveCustomTheme(lightPalette, selectAsActive: true, at: configURL)

        let loaded = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loaded.theme == .preset("paper-ink"))
        #expect(loaded.themes.count == 1)
        #expect(loaded.resolvePalette(for: .preset("paper-ink")) == lightPalette)
    }

    @Test("saveCustomTheme escapes CRLF in theme names and updates in place without duplicating [[themes]]")
    func saveCustomThemeEscapesCRLFAndUpdatesInPlace() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.toml")
        let initial = PhasmColorPalette(
            id: "crlf-theme",
            name: "Line One\r\nLine Two",
            appearance: .dark,
            background: "#121318",
            elevatedBackground: "#191b22",
            foreground: "#f0f2f5",
            secondaryForeground: "#9aa0aa",
            tertiaryForeground: "#666c75",
            accent: "#4e8ef7",
            selectionBackground: "#263854",
            cursor: "#f0f2f5",
            keyword: "#ff7b72",
            string: "#a5d6ff",
            comment: "#8b949e",
            number: "#79c0ff",
            type: "#ffa657",
            function: "#d2a8ff",
            property: "#79c0ff",
            constant: "#a5d6ff",
            punctuation: "#c9d1d9"
        )

        try PhasmConfigWriter.saveCustomTheme(initial, selectAsActive: true, at: configURL)

        let firstLoaded = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(firstLoaded.theme == .preset("crlf-theme"))
        #expect(firstLoaded.themes == [initial])

        var updated = initial
        updated.background = "#161820"
        updated.accent = "#ff6b6b"

        try PhasmConfigWriter.saveCustomTheme(updated, selectAsActive: true, at: configURL)

        let raw = try String(contentsOf: configURL, encoding: .utf8)
        let themeHeadersCount = raw.components(separatedBy: "[[themes]]").count - 1
        #expect(themeHeadersCount == 1)
        #expect(raw.contains(#"name = "Line One\r\nLine Two""#))

        let secondLoaded = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(secondLoaded.theme == .preset("crlf-theme"))
        #expect(secondLoaded.themes == [updated])
    }

    @Test("terminal_font_name and terminal_font_size parse aliases, clamp range, and treat empty or non-positive as nil")
    func parsesTerminalFontSettings() {
        let snake = PhasmConfigLoader.parse("""
        terminal_font_name = "JetBrainsMono-Regular"
        terminal_font_size = 15
        """)
        #expect(snake.terminalFontName == "JetBrainsMono-Regular")
        #expect(snake.terminalFontSize == 15)

        let compact = PhasmConfigLoader.parse("""
        terminalfontname = "Menlo"
        terminalfontsize = 13.5
        """)
        #expect(compact.terminalFontName == "Menlo")
        #expect(compact.terminalFontSize == 13.5)

        let clampedLow = PhasmConfigLoader.parse("terminal_font_size = 4")
        #expect(clampedLow.terminalFontSize == 9)

        let clampedHigh = PhasmConfigLoader.parse("terminal_font_size = 64")
        #expect(clampedHigh.terminalFontSize == 32)

        let cleared = PhasmConfigLoader.parse("""
        terminal_font_name = "   "
        terminal_font_size = 0
        """)
        #expect(cleared.terminalFontName == nil)
        #expect(cleared.terminalFontSize == nil)

        let negativeAndEmpty = PhasmConfigLoader.parse("""
        terminal_font_name = ""
        terminal_font_size = -5
        """)
        #expect(negativeAndEmpty.terminalFontName == nil)
        #expect(negativeAndEmpty.terminalFontSize == nil)

        let emptySizeString = PhasmConfigLoader.parse("""
        terminal_font_size = ""
        """)
        #expect(emptySizeString.terminalFontSize == nil)
    }

    @Test("updateGlobalSettings writes, updates, and clears terminal font settings cleanly")
    func writesUpdatesAndClearsTerminalFontSettings() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.toml")

        // Default nil values should not pollute config file
        let defaults = PhasmConfigWriter.EditableSettings()
        try PhasmConfigWriter.updateGlobalSettings(defaults, at: configURL)
        let rawDefaults = try String(contentsOf: configURL, encoding: .utf8)
        #expect(!rawDefaults.contains("terminal_font_name"))
        #expect(!rawDefaults.contains("terminal_font_size"))

        let loadedDefaults = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loadedDefaults.terminalFontName == nil)
        #expect(loadedDefaults.terminalFontSize == nil)

        // Set terminal font name and size
        var withFonts = defaults
        withFonts.terminalFontName = "FiraCode-Regular"
        withFonts.terminalFontSize = 14
        try PhasmConfigWriter.updateGlobalSettings(withFonts, at: configURL)

        let rawWithFonts = try String(contentsOf: configURL, encoding: .utf8)
        #expect(rawWithFonts.contains("terminal_font_name = \"FiraCode-Regular\""))
        #expect(rawWithFonts.contains("terminal_font_size = 14\n"))

        let loadedWithFonts = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loadedWithFonts.terminalFontName == "FiraCode-Regular")
        #expect(loadedWithFonts.terminalFontSize == 14)

        // Clear terminal font name and size
        var cleared = withFonts
        cleared.terminalFontName = nil
        cleared.terminalFontSize = nil
        try PhasmConfigWriter.updateGlobalSettings(cleared, at: configURL)

        let rawCleared = try String(contentsOf: configURL, encoding: .utf8)
        #expect(!rawCleared.contains("terminal_font_name"))
        #expect(!rawCleared.contains("terminal_font_size"))
        #expect(rawCleared.contains("editor_font_name = \"SFMono-Regular\""))

        let loadedCleared = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loadedCleared.terminalFontName == nil)
        #expect(loadedCleared.terminalFontSize == nil)
    }

    @Test("parses and writes check_for_updates_automatically with default true")
    func parsesAndWritesCheckForUpdatesAutomatically() throws {
        let defaultConfig = PhasmConfig()
        #expect(defaultConfig.checkForUpdatesAutomatically == true)
        #expect(PhasmConfigWriter.EditableSettings().checkForUpdatesAutomatically == true)

        let parsedFalse = PhasmConfigLoader.parse("check_for_updates_automatically = false")
        #expect(parsedFalse.checkForUpdatesAutomatically == false)

        let parsedTrue = PhasmConfigLoader.parse("check_for_updates_automatically = true")
        #expect(parsedTrue.checkForUpdatesAutomatically == true)

        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.toml")
        var settings = PhasmConfigWriter.EditableSettings()
        settings.checkForUpdatesAutomatically = false
        try PhasmConfigWriter.updateGlobalSettings(settings, at: configURL)

        let rawFalse = try String(contentsOf: configURL, encoding: .utf8)
        #expect(rawFalse.contains("check_for_updates_automatically = false"))

        let loadedFalse = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loadedFalse.checkForUpdatesAutomatically == false)

        settings.checkForUpdatesAutomatically = true
        try PhasmConfigWriter.updateGlobalSettings(settings, at: configURL)

        let rawTrue = try String(contentsOf: configURL, encoding: .utf8)
        #expect(rawTrue.contains("check_for_updates_automatically = true"))

        let loadedTrue = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loadedTrue.checkForUpdatesAutomatically == true)
    }

    @Test("GitStagingMode parses canonical and alias values and round-trips through PhasmConfigWriter")
    func parsesAndWritesGitStagingMode() throws {
        #expect(PhasmConfig().gitStagingMode == .multiFile)
        #expect(PhasmConfigWriter.EditableSettings().gitStagingMode == .multiFile)

        for raw in ["multi", "MULTI", "multi_file", "multifile", "unified", "checkboxes", "  Multi_File  "] {
            #expect(GitStagingMode.parse(raw) == .multiFile)
        }
        for raw in ["single", "SINGLE", "single_file", "singlefile", "split", "classic", "  Classic  "] {
            #expect(GitStagingMode.parse(raw) == .singleFile)
        }
        #expect(GitStagingMode.parse("") == nil)
        #expect(GitStagingMode.parse("unknown") == nil)

        #expect(PhasmConfigLoader.parse("git_staging_mode = \"single\"").gitStagingMode == .singleFile)
        #expect(PhasmConfigLoader.parse("git_staging_mode = \"classic\"").gitStagingMode == .singleFile)
        #expect(PhasmConfigLoader.parse("[git]\nstaging_mode = \"split\"").gitStagingMode == .singleFile)
        #expect(PhasmConfigLoader.parse("git_staging_mode = \"unified\"").gitStagingMode == .multiFile)
        #expect(PhasmConfigLoader.parse("git_staging_mode = \"invalid\"").gitStagingMode == .multiFile)

        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.toml")
        let projectRoot = dir.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: projectRoot, withIntermediateDirectories: true)

        var settings = PhasmConfigWriter.EditableSettings()
        settings.gitStagingMode = .singleFile
        try PhasmConfigWriter.updateGlobalSettings(settings, at: configURL)

        let rawSingle = try String(contentsOf: configURL, encoding: .utf8)
        #expect(rawSingle.contains("git_staging_mode = \"single\""))

        let loadedSingle = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: projectRoot
        )
        #expect(loadedSingle.gitStagingMode == .singleFile)

        // Project .phasm.toml overrides global config
        let projectConfigURL = projectRoot.appendingPathComponent(".phasm.toml")
        try "git_staging_mode = \"checkboxes\"\n".write(to: projectConfigURL, atomically: true, encoding: .utf8)
        let loadedOverridden = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: projectRoot
        )
        #expect(loadedOverridden.gitStagingMode == .multiFile)

        // Switching back to multiFile persists canonical "multi"
        settings.gitStagingMode = .multiFile
        try PhasmConfigWriter.updateGlobalSettings(settings, at: configURL)
        let rawMulti = try String(contentsOf: configURL, encoding: .utf8)
        #expect(rawMulti.contains("git_staging_mode = \"multi\""))

        let loadedMulti = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loadedMulti.gitStagingMode == .multiFile)
    }

    @Test("parses and writes pin_important_notifications with default true and legacy enable_notifications alias")
    func parsesAndWritesPinImportantNotifications() throws {
        #expect(PhasmConfig().pinImportantNotifications == true)
        #expect(PhasmConfigWriter.EditableSettings().pinImportantNotifications == true)
        #expect(PhasmConfigWriter.EditableSettings(config: PhasmConfig(pinImportantNotifications: false)).pinImportantNotifications == false)

        #expect(PhasmConfigLoader.parse("pin_important_notifications = false").pinImportantNotifications == false)
        #expect(PhasmConfigLoader.parse("pin_important_notifications = true").pinImportantNotifications == true)
        #expect(PhasmConfigLoader.parse("enable_notifications = false").pinImportantNotifications == false)
        #expect(PhasmConfigLoader.parse("enable_notifications = true").pinImportantNotifications == true)
        #expect(PhasmConfigLoader.parse("[notifications]\npin_important = false").pinImportantNotifications == false)
        #expect(PhasmConfigLoader.parse("[notifications]\npin_important_notifications = false").pinImportantNotifications == false)
        #expect(PhasmConfigLoader.parse("[notifications]\nenabled = false").pinImportantNotifications == false)
        #expect(PhasmConfigLoader.parse("[notifications]\nenable = false").pinImportantNotifications == false)
        #expect(PhasmConfigLoader.parse("[notifications]\nenable_notifications = false").pinImportantNotifications == false)
        #expect(PhasmConfigLoader.parse("[features]\nnotifications = false").pinImportantNotifications == false)
        #expect(PhasmConfigLoader.parse("[features]\nenable_notifications = false").pinImportantNotifications == false)

        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.toml")
        var settings = PhasmConfigWriter.EditableSettings()
        settings.pinImportantNotifications = false
        try PhasmConfigWriter.updateGlobalSettings(settings, at: configURL)

        let rawFalse = try String(contentsOf: configURL, encoding: .utf8)
        #expect(rawFalse.contains("pin_important_notifications = false"))

        let loadedFalse = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loadedFalse.pinImportantNotifications == false)

        settings.pinImportantNotifications = true
        try PhasmConfigWriter.updateGlobalSettings(settings, at: configURL)

        let rawTrue = try String(contentsOf: configURL, encoding: .utf8)
        #expect(rawTrue.contains("pin_important_notifications = true"))

        let loadedTrue = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loadedTrue.pinImportantNotifications == true)

        // Updating existing legacy top-level and section-scoped aliases avoids stale override conflicts
        let sectionConfig = """
        enable_notifications = false

        [notifications]
        enabled = false

        [features]
        notifications = false
        """
        try sectionConfig.write(to: configURL, atomically: true, encoding: .utf8)

        settings.pinImportantNotifications = true
        try PhasmConfigWriter.updateGlobalSettings(settings, at: configURL)

        let loadedFromSections = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loadedFromSections.pinImportantNotifications == true)
    }

    @Test("parses and writes show_prompt_button with default true")
    func parsesAndWritesShowPromptButton() throws {
        #expect(PhasmConfig().showPromptButton == true)
        #expect(PhasmConfigWriter.EditableSettings().showPromptButton == true)
        #expect(PhasmConfigWriter.EditableSettings(config: PhasmConfig(showPromptButton: false)).showPromptButton == false)

        #expect(PhasmConfigLoader.parse("show_prompt_button = false").showPromptButton == false)
        #expect(PhasmConfigLoader.parse("show_prompt_button = true").showPromptButton == true)
        #expect(PhasmConfigLoader.parse("[agents]\nshow_prompt_button = false").showPromptButton == false)
        #expect(PhasmConfigLoader.parse("[terminal]\nshow_prompt_button = false").showPromptButton == false)
        #expect(PhasmConfigLoader.parse("[features]\nshow_prompt_button = false").showPromptButton == false)

        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.toml")
        var settings = PhasmConfigWriter.EditableSettings()
        settings.showPromptButton = false
        try PhasmConfigWriter.updateGlobalSettings(settings, at: configURL)

        let rawFalse = try String(contentsOf: configURL, encoding: .utf8)
        #expect(rawFalse.contains("show_prompt_button = false"))

        let loadedFalse = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loadedFalse.showPromptButton == false)

        settings.showPromptButton = true
        try PhasmConfigWriter.updateGlobalSettings(settings, at: configURL)

        let rawTrue = try String(contentsOf: configURL, encoding: .utf8)
        #expect(rawTrue.contains("show_prompt_button = true"))

        let loadedTrue = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loadedTrue.showPromptButton == true)

        let sectionConfig = """
        [agents]
        show_prompt_button = false

        [terminal]
        show_prompt_button = false

        [features]
        show_prompt_button = false
        """
        try sectionConfig.write(to: configURL, atomically: true, encoding: .utf8)

        settings.showPromptButton = true
        try PhasmConfigWriter.updateGlobalSettings(settings, at: configURL)

        let loadedFromSections = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        #expect(loadedFromSections.showPromptButton == true)
    }

    @Test("favorite_agent parses with trimming and empty-to-nil handling")
    func parsesFavoriteAgent() {
        #expect(PhasmConfig().favoriteAgent == nil)
        #expect(PhasmConfigLoader.parse("").favoriteAgent == nil)
        #expect(PhasmConfigLoader.parse("favorite_agent = \"codex\"").favoriteAgent == "codex")
        #expect(PhasmConfigLoader.parse("favorite_agent = \"  claude-code  \"").favoriteAgent == "claude-code")
        #expect(PhasmConfigLoader.parse("favorite_agent = \"   \"").favoriteAgent == nil)
        #expect(PhasmConfigLoader.parse("favorite_agent = \"\"").favoriteAgent == nil)
    }

    @Test("favorite_agent persists and clears via updateGlobalSettings and updateGlobalFavoriteAgent")
    func writesAndClearsFavoriteAgent() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let configURL = dir.appendingPathComponent("config.toml")
        let initial = """
        theme = "dark"

        [[agents]]
        name = "Codex"
        command = "codex"
        """
        try initial.write(to: configURL, atomically: true, encoding: .utf8)

        try PhasmConfigWriter.updateGlobalFavoriteAgent("codex", at: configURL)
        let rawAfterSet = try String(contentsOf: configURL, encoding: .utf8)
        #expect(rawAfterSet.contains("favorite_agent = \"codex\""))
        #expect(rawAfterSet.contains("command = \"codex\""))
        let loadedSet = PhasmConfigLoader.load(globalURL: configURL, globalPluginsDirectory: nil, projectRoot: nil)
        #expect(loadedSet.favoriteAgent == "codex")

        var settings = PhasmConfigWriter.EditableSettings(config: loadedSet)
        #expect(settings.favoriteAgent == "codex")
        settings.favoriteAgent = "antigravity"
        try PhasmConfigWriter.updateGlobalSettings(settings, at: configURL)
        let loadedUpdated = PhasmConfigLoader.load(globalURL: configURL, globalPluginsDirectory: nil, projectRoot: nil)
        #expect(loadedUpdated.favoriteAgent == "antigravity")

        try PhasmConfigWriter.updateGlobalFavoriteAgent(nil, at: configURL)
        let rawAfterClear = try String(contentsOf: configURL, encoding: .utf8)
        #expect(!rawAfterClear.contains("favorite_agent"))
        let loadedCleared = PhasmConfigLoader.load(globalURL: configURL, globalPluginsDirectory: nil, projectRoot: nil)
        #expect(loadedCleared.favoriteAgent == nil)
    }

    @Test("PhasmConfig.orderedAgents places favorite first while preserving relative order")
    func orderedAgentsPlacesFavoriteFirst() {
        let agents = PhasmConfig.defaultAgents
        let reordered = PhasmConfig.orderedAgents(agents, favoriteID: "antigravity")
        #expect(reordered.map(\.id) == ["antigravity", "claude-code", "codex", "opencode"])

        let unchangedNil = PhasmConfig.orderedAgents(agents, favoriteID: nil)
        #expect(unchangedNil.map(\.id) == agents.map(\.id))

        let unchangedEmpty = PhasmConfig.orderedAgents(agents, favoriteID: "   ")
        #expect(unchangedEmpty.map(\.id) == agents.map(\.id))

        let unchangedUnknown = PhasmConfig.orderedAgents(agents, favoriteID: "non-existent")
        #expect(unchangedUnknown.map(\.id) == agents.map(\.id))

        let alreadyFirst = PhasmConfig.orderedAgents(agents, favoriteID: "claude-code")
        #expect(alreadyFirst.map(\.id) == agents.map(\.id))
    }
}

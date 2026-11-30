import Foundation
import Testing
@testable import PhasmCore

@Suite("ThemeTests")
struct ThemeTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-theme-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("PhasmTheme parses built-in modes, ghostty, and preset IDs")
    func parsesPhasmThemeValues() {
        #expect(PhasmTheme(rawValue: "system") == .system)
        #expect(PhasmTheme(rawValue: "DARK") == .dark)
        #expect(PhasmTheme(rawValue: " light ") == .light)
        #expect(PhasmTheme(rawValue: "ghostty") == .ghostty)
        #expect(PhasmTheme(rawValue: "tokyo-night") == .preset("tokyo-night"))
        #expect(PhasmTheme(rawValue: "Catppuccin-Mocha") == .preset("catppuccin-mocha"))
        #expect(PhasmTheme(rawValue: "   ") == nil)

        #expect(PhasmTheme.system.rawValue == "system")
        #expect(PhasmTheme.dark.rawValue == "dark")
        #expect(PhasmTheme.light.rawValue == "light")
        #expect(PhasmTheme.ghostty.rawValue == "ghostty")
        #expect(PhasmTheme.preset("nord").rawValue == "nord")
    }

    @Test("PhasmColorPalette normalizes hex colors, infers appearance, and fills 16 ANSI slots")
    func normalizesHexAndAppearance() {
        #expect(PhasmColorPalette.normalizeHex("#ABC") == "#aabbcc")
        #expect(PhasmColorPalette.normalizeHex("1A2B3C") == "#1a2b3c")
        #expect(PhasmColorPalette.normalizeHex(" #0b0e14 ") == "#0b0e14")
        #expect(PhasmColorPalette.normalizeHex("not-hex") == nil)
        #expect(PhasmColorPalette.normalizeHex("#12345") == nil)

        #expect(PhasmColorPalette.inferredAppearance(forBackgroundHex: "#0b0e14") == .dark)
        #expect(PhasmColorPalette.inferredAppearance(forBackgroundHex: "#2e3440") == .dark)
        #expect(PhasmColorPalette.inferredAppearance(forBackgroundHex: "#fdf6e3") == .light)
        #expect(PhasmColorPalette.inferredAppearance(forBackgroundHex: "#eff1f5") == .light)

        let palette = PhasmColorPalette(
            id: "mini",
            name: "Mini",
            appearance: .dark,
            background: "112233",
            elevatedBackground: "#223344",
            foreground: "#eee",
            secondaryForeground: "#aaa",
            tertiaryForeground: "#666",
            accent: "#4E8EF7",
            selectionBackground: "#334455",
            cursor: "#fff",
            keyword: "#ff00ff",
            string: "#00ff00",
            comment: "#777777",
            number: "#ffff00",
            type: "#00ffff",
            function: "#0088ff",
            property: "#88aaff",
            constant: "#aa88ff",
            punctuation: "#cccccc",
            ansiPalette: ["#111", "ff0000"]
        )
        #expect(palette.background == "#112233")
        #expect(palette.foreground == "#eeeeee")
        #expect(palette.accent == "#4e8ef7")
        #expect(palette.cursor == "#ffffff")
        #expect(palette.ansiPalette.count == 16)
        #expect(palette.ansiPalette[0] == "#111111")
        #expect(palette.ansiPalette[1] == "#ff0000")
    }

    @Test("Built-in presets include all 7 themes with valid hex colors and 16 ANSI entries")
    func builtInPresetsAreComplete() {
        let ids = PhasmThemePresets.all.map(\.id)
        #expect(ids == [
            "ayu-dark",
            "tokyo-night",
            "catppuccin-mocha",
            "catppuccin-latte",
            "gruvbox-dark",
            "nord",
            "solarized-light",
        ])

        for preset in PhasmThemePresets.all {
            #expect(PhasmColorPalette.normalizeHex(preset.background) == preset.background)
            #expect(PhasmColorPalette.normalizeHex(preset.foreground) == preset.foreground)
            #expect(PhasmColorPalette.normalizeHex(preset.accent) == preset.accent)
            #expect(PhasmColorPalette.normalizeHex(preset.keyword) == preset.keyword)
            #expect(preset.ansiPalette.count == 16)
            for ansi in preset.ansiPalette {
                #expect(PhasmColorPalette.normalizeHex(ansi) == ansi)
            }
        }

        #expect(PhasmThemePresets.catppuccinLatte.appearance == .light)
        #expect(PhasmThemePresets.solarizedLight.appearance == .light)
        #expect(PhasmThemePresets.tokyoNight.appearance == .dark)
        #expect(PhasmThemePresets.nord.appearance == .dark)
    }

    @Test("GhosttyThemeParser parses direct colors, palette entries, and theme file inheritance")
    func ghosttyParserParsesConfigAndThemeFiles() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let themesDir = root.appendingPathComponent("themes", isDirectory: true)
        try FileManager.default.createDirectory(at: themesDir, withIntermediateDirectories: true)

        let baseThemeFile = themesDir.appendingPathComponent("CustomNight")
        try """
        # Ghostty theme file
        background = #1a1b26
        foreground = #c0caf5
        selection-background = #33467c
        cursor-color = #c0caf5
        palette = 0=#15161e
        palette = 2=9ece6a
        palette = 4=#7aa2f7
        palette = 5=#bb9af7
        """.write(to: baseThemeFile, atomically: true, encoding: .utf8)

        let configURL = root.appendingPathComponent("config")
        try """
        # User ghostty config
        font-family = JetBrains Mono
        theme = CustomNight
        cursor-color = #ff9e64
        palette = 2=#a6e3a1
        """.write(to: configURL, atomically: true, encoding: .utf8)

        let palette = try #require(
            GhosttyThemeParser.loadPalette(configURL: configURL, themesDirectories: [themesDir])
        )
        #expect(palette.id == "ghostty")
        #expect(palette.appearance == .dark)
        #expect(palette.background == "#1a1b26")
        #expect(palette.foreground == "#c0caf5")
        #expect(palette.selectionBackground == "#33467c")
        #expect(palette.cursor == "#ff9e64")
        #expect(palette.ansiPalette.count == 16)
        #expect(palette.ansiPalette[0] == "#15161e")
        #expect(palette.ansiPalette[2] == "#a6e3a1")
        #expect(palette.ansiPalette[4] == "#7aa2f7")
        #expect(palette.keyword == "#bb9af7")
        #expect(palette.string == "#a6e3a1")
    }

    @Test("GhosttyThemeParser infers light appearance and returns nil when missing or colorless")
    func ghosttyParserLightAndMissingBehavior() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let missingURL = root.appendingPathComponent("does-not-exist")
        #expect(GhosttyThemeParser.loadPalette(configURL: missingURL, themesDirectories: []) == nil)

        let colorlessConfig = """
        font-size = 14
        window-padding-x = 8
        """
        #expect(GhosttyThemeParser.parse(configText: colorlessConfig, themesDirectories: []) == nil)

        let lightConfig = """
        background = #fdf6e3
        foreground = #657b83
        """
        let lightPalette = try #require(GhosttyThemeParser.parse(configText: lightConfig, themesDirectories: []))
        #expect(lightPalette.appearance == .light)
        #expect(lightPalette.background == "#fdf6e3")
        #expect(lightPalette.foreground == "#657b83")
    }

    @Test("[[themes]] parses in config.toml, .phasm.toml, and plugin.toml with full precedence")
    func themesTableParsingAndPrecedence() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let globalPluginsDir = root.appendingPathComponent("global-plugins", isDirectory: true)
        let globalPluginDir = globalPluginsDir.appendingPathComponent("sunset", isDirectory: true)
        try FileManager.default.createDirectory(at: globalPluginDir, withIntermediateDirectories: true)

        try """
        [plugin]
        name = "Sunset Theme Pack"
        theme = "sunset-dark"

        [[themes]]
        id = "sunset-dark"
        name = "Sunset Dark"
        background = "#181018"
        foreground = "#f4e8e1"
        accent = "#ff7b54"
        keyword = "#ff5e78"

        [[themes]]
        id = "nord"
        name = "Nord"
        background = "#2a303c"
        foreground = "#d8dee9"
        """.write(to: globalPluginDir.appendingPathComponent("plugin.toml"), atomically: true, encoding: .utf8)

        let globalConfigURL = root.appendingPathComponent("config.toml")
        try """
        theme = "nord"

        [[themes]]
        id = "nord"
        name = "Nord"
        background = "#202630"
        foreground = "#eceff4"
        """.write(to: globalConfigURL, atomically: true, encoding: .utf8)

        let projectRoot = root.appendingPathComponent("project", isDirectory: true)
        let projectPluginDir = projectRoot.appendingPathComponent(".phasm/plugins/brand", isDirectory: true)
        try FileManager.default.createDirectory(at: projectPluginDir, withIntermediateDirectories: true)

        try """
        [plugin]
        name = "Brand Theme"

        [[themes]]
        id = "brand-light"
        name = "Brand Light"
        background = "#faf8f5"
        foreground = "#222222"
        accent = "#0055ff"
        """.write(to: projectPluginDir.appendingPathComponent("plugin.toml"), atomically: true, encoding: .utf8)

        try """
        theme = "brand-light"

        [[themes]]
        id = "brand-light"
        name = "Brand Light"
        background = "#ffffff"
        foreground = "#111111"
        accent = "#0066ff"

        [[themes]]
        name = "Invalid Without Background"
        """.write(to: projectRoot.appendingPathComponent(".phasm.toml"), atomically: true, encoding: .utf8)

        let missingGhostty = root.appendingPathComponent("no-ghostty")
        let config = PhasmConfigLoader.load(
            globalURL: globalConfigURL,
            globalPluginsDirectory: globalPluginsDir,
            projectRoot: projectRoot
        )

        #expect(config.theme == .preset("brand-light"))
        let available = config.availableThemes(ghosttyConfigURL: missingGhostty)
        #expect(available.contains(where: { $0.id == "sunset-dark" }))
        #expect(available.contains(where: { $0.id == "brand-light" }))
        #expect(!available.contains(where: { $0.name == "Invalid Without Background" }))

        // Global config overrides global plugin which overrides built-in Nord
        let nord = try #require(config.resolvePalette(for: .preset("nord"), ghosttyConfigURL: missingGhostty))
        #expect(nord.background == "#202630")

        // Project .phasm.toml overrides project plugin
        let brand = try #require(config.resolvePalette(for: nil, ghosttyConfigURL: missingGhostty))
        #expect(brand.id == "brand-light")
        #expect(brand.appearance == .light)
        #expect(brand.background == "#ffffff")
        #expect(brand.accent == "#0066ff")

        // Built-in modes resolve to nil palette
        #expect(config.resolvePalette(for: .system, ghosttyConfigURL: missingGhostty) == nil)
        #expect(config.resolvePalette(for: .dark, ghosttyConfigURL: missingGhostty) == nil)
        #expect(config.resolvePalette(for: .light, ghosttyConfigURL: missingGhostty) == nil)
        #expect(config.resolvePalette(for: .ghostty, ghosttyConfigURL: missingGhostty) == nil)
        #expect(config.resolvePalette(for: .preset("nonexistent"), ghosttyConfigURL: missingGhostty) == nil)
    }

    @Test("availableThemes and resolvePalette include Ghostty when config exists")
    func resolvesGhosttyThemeWhenPresent() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let ghosttyURL = root.appendingPathComponent("ghostty-config")
        try """
        background = #12161f
        foreground = #d0d7de
        """.write(to: ghosttyURL, atomically: true, encoding: .utf8)

        let config = PhasmConfigLoader.parse(#"theme = "ghostty""#)
        #expect(config.theme == .ghostty)

        let resolved = try #require(config.resolvePalette(ghosttyConfigURL: ghosttyURL))
        #expect(resolved.id == "ghostty")
        #expect(resolved.background == "#12161f")
        #expect(resolved.foreground == "#d0d7de")

        let available = config.availableThemes(ghosttyConfigURL: ghosttyURL)
        #expect(available.contains(where: { $0.id == "ghostty" }))
    }

    @Test("GhosttyThemeParser ignores theme names attempting .. path traversal outside themesDirectories")
    func ghosttyParserRejectsPathTraversalAndEscapingSymlinks() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let themesDir = root.appendingPathComponent("themes", isDirectory: true)
        try FileManager.default.createDirectory(at: themesDir, withIntermediateDirectories: true)

        let outsideFile = root.appendingPathComponent("secret-theme")
        try """
        background = #112233
        foreground = #ddeeff
        """.write(to: outsideFile, atomically: true, encoding: .utf8)

        let escapingSymlink = themesDir.appendingPathComponent("escaped")
        try FileManager.default.createSymbolicLink(at: escapingSymlink, withDestinationURL: outsideFile)

        #expect(
            GhosttyThemeParser.parse(
                configText: "theme = ../secret-theme",
                themesDirectories: [themesDir]
            ) == nil
        )
        #expect(
            GhosttyThemeParser.parse(
                configText: "theme = escaped",
                themesDirectories: [themesDir]
            ) == nil
        )
    }

    @Test("PhasmConfig.resolvePalette skips Ghostty config disk read for built-in and custom presets")
    func resolvePaletteSkipsGhosttyReadForNonGhosttyPresets() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let fifoURL = root.appendingPathComponent("ghostty-fifo")
        #expect(mkfifo(fifoURL.path, 0o600) == 0)

        final class ProbeState: @unchecked Sendable {
            private let lock = NSLock()
            private var finished = false
            var opened = false

            func markOpenedIfActive() {
                lock.lock()
                if !finished {
                    opened = true
                }
                lock.unlock()
            }

            func finish() {
                lock.lock()
                finished = true
                lock.unlock()
            }
        }

        let probe = ProbeState()
        let writerDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            let fd = open(fifoURL.path, O_WRONLY)
            if fd >= 0 {
                probe.markOpenedIfActive()
                close(fd)
            }
            writerDone.signal()
        }
        defer {
            probe.finish()
            let readFD = open(fifoURL.path, O_RDONLY | O_NONBLOCK)
            if readFD >= 0 {
                close(readFD)
            }
            _ = writerDone.wait(timeout: .now() + 2)
        }

        Thread.sleep(forTimeInterval: 0.02)

        let config = PhasmConfigLoader.parse("""
        [[themes]]
        id = "my-custom"
        name = "My Custom"
        background = "#10141c"
        foreground = "#e6edf3"
        """)

        let builtIn = config.resolvePalette(for: .preset("nord"), ghosttyConfigURL: fifoURL)
        #expect(builtIn?.id == "nord")

        let custom = config.resolvePalette(for: .preset("my-custom"), ghosttyConfigURL: fifoURL)
        #expect(custom?.id == "my-custom")

        #expect(!probe.opened)
    }

    @Test("Mixed-case [[themes]] id loaded via PhasmConfigLoader matches PhasmTheme(rawValue:) as active theme")
    func mixedCaseCustomThemeIDMatchesNormalizedActiveTheme() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let configURL = root.appendingPathComponent("config.toml")
        try """
        theme = "My-Custom-Theme"

        [[themes]]
        id = "My-Custom-Theme"
        name = "My Custom Theme"
        background = "#10141c"
        foreground = "#e6edf3"
        """.write(to: configURL, atomically: true, encoding: .utf8)

        let config = PhasmConfigLoader.load(
            globalURL: configURL,
            globalPluginsDirectory: nil,
            projectRoot: nil
        )
        let palette = try #require(config.themes.first)
        #expect(palette.id == "My-Custom-Theme")

        let normalizedTheme = PhasmTheme(rawValue: palette.id) ?? .preset(palette.id.lowercased())
        #expect(config.theme == normalizedTheme)
        #expect(config.resolvePalette(for: normalizedTheme) == palette)
    }
}

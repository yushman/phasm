import Darwin
import Foundation
import os

public enum PhasmTheme: RawRepresentable, Sendable, Equatable, Hashable {
    case system
    case dark
    case light
    case ghostty
    case preset(String)

    public var rawValue: String {
        switch self {
        case .system: return "system"
        case .dark: return "dark"
        case .light: return "light"
        case .ghostty: return "ghostty"
        case .preset(let id): return id
        }
    }

    public init?(rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()
        switch lowered {
        case "system":
            self = .system
        case "dark":
            self = .dark
        case "light":
            self = .light
        case "ghostty":
            self = .ghostty
        default:
            self = .preset(lowered)
        }
    }
}

public enum PhasmThemeAppearance: String, Sendable, Equatable, Hashable {
    case dark
    case light
}

public struct PhasmColorPalette: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public var name: String
    public var appearance: PhasmThemeAppearance

    // UI / Editor
    public var background: String
    public var elevatedBackground: String
    public var foreground: String
    public var secondaryForeground: String
    public var tertiaryForeground: String
    public var accent: String
    public var selectionBackground: String
    public var cursor: String

    // Syntax
    public var keyword: String
    public var string: String
    public var comment: String
    public var number: String
    public var type: String
    public var function: String
    public var property: String
    public var constant: String
    public var punctuation: String

    // Terminal (16 ANSI colors)
    public var ansiPalette: [String]

    public init(
        id: String,
        name: String,
        appearance: PhasmThemeAppearance,
        background: String,
        elevatedBackground: String,
        foreground: String,
        secondaryForeground: String,
        tertiaryForeground: String,
        accent: String,
        selectionBackground: String,
        cursor: String,
        keyword: String,
        string: String,
        comment: String,
        number: String,
        type: String,
        function: String,
        property: String,
        constant: String,
        punctuation: String,
        ansiPalette: [String] = []
    ) {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = trimmedID.isEmpty ? AgentPreset.makeID(from: trimmedName) : trimmedID
        self.name = trimmedName.isEmpty ? trimmedID : trimmedName
        self.appearance = appearance

        let defaultBg = appearance == .dark ? "#141416" : "#fafafa"
        let defaultFg = appearance == .dark ? "#f2f2f5" : "#1a1a1d"

        self.background = Self.normalizeHex(background) ?? defaultBg
        self.elevatedBackground = Self.normalizeHex(elevatedBackground)
            ?? Self.blend(self.background, with: defaultFg, fraction: appearance == .dark ? 0.06 : 0.04)
        self.foreground = Self.normalizeHex(foreground) ?? defaultFg
        self.secondaryForeground = Self.normalizeHex(secondaryForeground)
            ?? Self.blend(self.foreground, with: self.background, fraction: 0.35)
        self.tertiaryForeground = Self.normalizeHex(tertiaryForeground)
            ?? Self.blend(self.foreground, with: self.background, fraction: 0.55)
        self.accent = Self.normalizeHex(accent) ?? "#4e8ef7"
        self.selectionBackground = Self.normalizeHex(selectionBackground)
            ?? Self.blend(self.accent, with: self.background, fraction: 0.72)
        self.cursor = Self.normalizeHex(cursor) ?? self.foreground

        self.keyword = Self.normalizeHex(keyword) ?? (appearance == .dark ? "#fc5ea3" : "#9c2494")
        self.string = Self.normalizeHex(string) ?? (appearance == .dark ? "#fc6b5c" : "#c41a17")
        self.comment = Self.normalizeHex(comment) ?? self.tertiaryForeground
        self.number = Self.normalizeHex(number) ?? (appearance == .dark ? "#d1bf69" : "#1c00cf")
        self.type = Self.normalizeHex(type) ?? (appearance == .dark ? "#5cd9d9" : "#1c6e7d")
        self.function = Self.normalizeHex(function) ?? (appearance == .dark ? "#66b8f5" : "#3366a3")
        self.property = Self.normalizeHex(property) ?? (appearance == .dark ? "#a1c7fa" : "#305994")
        self.constant = Self.normalizeHex(constant) ?? (appearance == .dark ? "#ad8ff5" : "#6b38b8")
        self.punctuation = Self.normalizeHex(punctuation) ?? self.secondaryForeground

        self.ansiPalette = Self.normalizedANSIPalette(
            ansiPalette,
            appearance: appearance,
            background: self.background,
            foreground: self.foreground,
            accent: self.accent,
            keyword: self.keyword,
            string: self.string,
            comment: self.comment,
            number: self.number,
            type: self.type,
            function: self.function,
            property: self.property,
            constant: self.constant
        )
    }

    public static func normalizeHex(_ raw: String) -> String? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        let lower = cleaned.lowercased()
        if lower.count == 3, lower.allSatisfy({ $0.isHexDigit }) {
            let expanded = lower.map { "\($0)\($0)" }.joined()
            return "#\(expanded)"
        }
        if lower.count == 6, lower.allSatisfy({ $0.isHexDigit }) {
            return "#\(lower)"
        }
        return nil
    }

    public static func rgbComponents(fromHex hex: String) -> (r: Double, g: Double, b: Double)? {
        guard let normalized = normalizeHex(hex) else { return nil }
        let hexBody = normalized.dropFirst()
        guard let value = UInt32(hexBody, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return (r, g, b)
    }

    public static func hexString(r: Double, g: Double, b: Double) -> String {
        let ri = Int(round(min(max(r, 0), 1) * 255.0))
        let gi = Int(round(min(max(g, 0), 1) * 255.0))
        let bi = Int(round(min(max(b, 0), 1) * 255.0))
        return String(format: "#%02x%02x%02x", ri, gi, bi)
    }

    public static func relativeLuminance(ofHex hex: String) -> Double? {
        guard let (r, g, b) = rgbComponents(fromHex: hex) else { return nil }
        func linearize(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    public static func inferredAppearance(forBackgroundHex hex: String) -> PhasmThemeAppearance {
        guard let lum = relativeLuminance(ofHex: hex) else { return .dark }
        return lum < 0.35 ? .dark : .light
    }

    public static func blend(_ hex1: String, with hex2: String, fraction: Double) -> String {
        guard let c1 = rgbComponents(fromHex: hex1),
              let c2 = rgbComponents(fromHex: hex2) else {
            return normalizeHex(hex1) ?? "#000000"
        }
        let t = min(max(fraction, 0), 1)
        return hexString(
            r: c1.r + (c2.r - c1.r) * t,
            g: c1.g + (c2.g - c1.g) * t,
            b: c1.b + (c2.b - c1.b) * t
        )
    }

    static func normalizedANSIPalette(
        _ provided: [String],
        appearance: PhasmThemeAppearance,
        background: String,
        foreground: String,
        accent: String,
        keyword: String,
        string: String,
        comment: String,
        number: String,
        type: String,
        function: String,
        property: String,
        constant: String
    ) -> [String] {
        let defaults: [String] = [
            appearance == .dark ? blend(background, with: foreground, fraction: 0.12) : foreground,
            appearance == .dark ? "#ea6c73" : "#d20f39",
            string,
            number,
            function,
            keyword,
            type,
            appearance == .dark ? foreground : blend(background, with: foreground, fraction: 0.15),
            comment,
            appearance == .dark ? "#f07178" : "#e64553",
            string,
            number,
            property,
            constant,
            type,
            appearance == .dark ? "#ffffff" : background,
        ]

        var result: [String] = []
        result.reserveCapacity(16)
        for index in 0..<16 {
            if index < provided.count, let normalized = normalizeHex(provided[index]) {
                result.append(normalized)
            } else {
                result.append(defaults[index])
            }
        }
        return result
    }
}

public enum PhasmThemePresets {
    public static let ayuDark = PhasmColorPalette(
        id: "ayu-dark",
        name: "Ayu Dark",
        appearance: .dark,
        background: "#0b0e14",
        elevatedBackground: "#11151c",
        foreground: "#bfbdb6",
        secondaryForeground: "#8a8e96",
        tertiaryForeground: "#5c6773",
        accent: "#e6b450",
        selectionBackground: "#1b3a5b",
        cursor: "#e6b450",
        keyword: "#ff8f40",
        string: "#aad94c",
        comment: "#636a72",
        number: "#d2a6ff",
        type: "#59c2ff",
        function: "#ffb454",
        property: "#39bae6",
        constant: "#d2a6ff",
        punctuation: "#8a8e96",
        ansiPalette: [
            "#1e232b", "#ea6c73", "#7fd962", "#f9af4f",
            "#53bdfa", "#cda1fa", "#90e1c6", "#c7c7c7",
            "#686868", "#f07178", "#aad94c", "#ffb454",
            "#59c2ff", "#d2a6ff", "#95e6cb", "#ffffff",
        ]
    )

    public static let tokyoNight = PhasmColorPalette(
        id: "tokyo-night",
        name: "Tokyo Night",
        appearance: .dark,
        background: "#1a1b26",
        elevatedBackground: "#24283b",
        foreground: "#c0caf5",
        secondaryForeground: "#9aa5ce",
        tertiaryForeground: "#565f89",
        accent: "#7aa2f7",
        selectionBackground: "#33467c",
        cursor: "#c0caf5",
        keyword: "#bb9af7",
        string: "#9ece6a",
        comment: "#565f89",
        number: "#ff9e64",
        type: "#2ac3de",
        function: "#7aa2f7",
        property: "#73daca",
        constant: "#ff9e64",
        punctuation: "#89ddff",
        ansiPalette: [
            "#15161e", "#f7768e", "#9ece6a", "#e0af68",
            "#7aa2f7", "#bb9af7", "#7dcfff", "#a9b1d6",
            "#414868", "#f7768e", "#9ece6a", "#e0af68",
            "#7aa2f7", "#bb9af7", "#7dcfff", "#c0caf5",
        ]
    )

    public static let catppuccinMocha = PhasmColorPalette(
        id: "catppuccin-mocha",
        name: "Catppuccin Mocha",
        appearance: .dark,
        background: "#1e1e2e",
        elevatedBackground: "#262637",
        foreground: "#cdd6f4",
        secondaryForeground: "#a6adc8",
        tertiaryForeground: "#6c7086",
        accent: "#89b4fa",
        selectionBackground: "#45475a",
        cursor: "#f5e0dc",
        keyword: "#cba6f7",
        string: "#a6e3a1",
        comment: "#6c7086",
        number: "#fab387",
        type: "#f9e2af",
        function: "#89b4fa",
        property: "#89dceb",
        constant: "#fab387",
        punctuation: "#9399b2",
        ansiPalette: [
            "#45475a", "#f38ba8", "#a6e3a1", "#f9e2af",
            "#89b4fa", "#f5c2e7", "#94e2d5", "#bac2de",
            "#585b70", "#f38ba8", "#a6e3a1", "#f9e2af",
            "#89b4fa", "#f5c2e7", "#94e2d5", "#a6adc8",
        ]
    )

    public static let catppuccinLatte = PhasmColorPalette(
        id: "catppuccin-latte",
        name: "Catppuccin Latte",
        appearance: .light,
        background: "#eff1f5",
        elevatedBackground: "#e6e9ef",
        foreground: "#4c4f69",
        secondaryForeground: "#6c6f85",
        tertiaryForeground: "#8c8fa1",
        accent: "#1e66f5",
        selectionBackground: "#ccd0da",
        cursor: "#dc8a78",
        keyword: "#8839ef",
        string: "#40a02b",
        comment: "#8c8fa1",
        number: "#fe640b",
        type: "#df8e1d",
        function: "#1e66f5",
        property: "#04a5e5",
        constant: "#fe640b",
        punctuation: "#6c6f85",
        ansiPalette: [
            "#5c5f77", "#d20f39", "#40a02b", "#df8e1d",
            "#1e66f5", "#ea76cb", "#179299", "#acb0be",
            "#6c6f85", "#d20f39", "#40a02b", "#df8e1d",
            "#1e66f5", "#ea76cb", "#179299", "#bcc0cc",
        ]
    )

    public static let gruvboxDark = PhasmColorPalette(
        id: "gruvbox-dark",
        name: "Gruvbox Dark",
        appearance: .dark,
        background: "#282828",
        elevatedBackground: "#32302f",
        foreground: "#ebdbb2",
        secondaryForeground: "#bdae93",
        tertiaryForeground: "#928374",
        accent: "#d79921",
        selectionBackground: "#504945",
        cursor: "#ebdbb2",
        keyword: "#fb4934",
        string: "#b8bb26",
        comment: "#928374",
        number: "#d3869b",
        type: "#fabd2f",
        function: "#8ec07c",
        property: "#83a598",
        constant: "#d3869b",
        punctuation: "#a89984",
        ansiPalette: [
            "#282828", "#cc241d", "#98971a", "#d79921",
            "#458588", "#b16286", "#689d6a", "#a89984",
            "#928374", "#fb4934", "#b8bb26", "#fabd2f",
            "#83a598", "#d3869b", "#8ec07c", "#ebdbb2",
        ]
    )

    public static let nord = PhasmColorPalette(
        id: "nord",
        name: "Nord",
        appearance: .dark,
        background: "#2e3440",
        elevatedBackground: "#3b4252",
        foreground: "#d8dee9",
        secondaryForeground: "#aeb7c6",
        tertiaryForeground: "#616e88",
        accent: "#88c0d0",
        selectionBackground: "#434c5e",
        cursor: "#d8dee9",
        keyword: "#81a1c1",
        string: "#a3be8c",
        comment: "#616e88",
        number: "#b48ead",
        type: "#8fbcbb",
        function: "#88c0d0",
        property: "#81a1c1",
        constant: "#b48ead",
        punctuation: "#eceff4",
        ansiPalette: [
            "#3b4252", "#bf616a", "#a3be8c", "#ebcb8b",
            "#81a1c1", "#b48ead", "#88c0d0", "#e5e9f0",
            "#4c566a", "#bf616a", "#a3be8c", "#ebcb8b",
            "#81a1c1", "#b48ead", "#8fbcbb", "#eceff4",
        ]
    )

    public static let solarizedLight = PhasmColorPalette(
        id: "solarized-light",
        name: "Solarized Light",
        appearance: .light,
        background: "#fdf6e3",
        elevatedBackground: "#eee8d5",
        foreground: "#657b83",
        secondaryForeground: "#839496",
        tertiaryForeground: "#93a1a1",
        accent: "#268bd2",
        selectionBackground: "#eee8d5",
        cursor: "#657b83",
        keyword: "#859900",
        string: "#2aa198",
        comment: "#93a1a1",
        number: "#d33682",
        type: "#b58900",
        function: "#268bd2",
        property: "#268bd2",
        constant: "#cb4b16",
        punctuation: "#586e75",
        ansiPalette: [
            "#073642", "#dc322f", "#859900", "#b58900",
            "#268bd2", "#d33682", "#2aa198", "#eee8d5",
            "#002b36", "#cb4b16", "#586e75", "#657b83",
            "#839496", "#6c71c4", "#93a1a1", "#fdf6e3",
        ]
    )

    public static let all: [PhasmColorPalette] = [
        ayuDark,
        tokyoNight,
        catppuccinMocha,
        catppuccinLatte,
        gruvboxDark,
        nord,
        solarizedLight,
    ]
}

public enum GhosttyThemeParser {
    public static var defaultConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/ghostty/config")
    }

    public static var defaultThemesDirectories: [URL] {
        [
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/ghostty/themes", isDirectory: true),
            URL(fileURLWithPath: "/Applications/Ghostty.app/Contents/Resources/ghostty/themes", isDirectory: true),
        ]
    }

    private struct CacheKey: Hashable, Sendable {
        let configPath: String
        let themeDirectoryPaths: [String]
    }

    private struct FileStamp: Equatable, Sendable {
        let mtimeSec: Int
        let mtimeNsec: Int
        let size: Int64
        let inode: UInt64
    }

    private struct WatchedFile: Equatable, Sendable {
        let path: String
        let stamp: FileStamp?
    }

    private struct CachedPaletteEntry: Sendable {
        let watchedFiles: [WatchedFile]
        let palette: PhasmColorPalette?
    }

    private static let paletteCache = OSAllocatedUnfairLock<[CacheKey: CachedPaletteEntry]>(initialState: [:])

    private static func fileStamp(atPath path: String) -> FileStamp? {
        var st = Darwin.stat()
        guard stat(path, &st) == 0 else { return nil }
        return FileStamp(
            mtimeSec: Int(st.st_mtimespec.tv_sec),
            mtimeNsec: Int(st.st_mtimespec.tv_nsec),
            size: Int64(st.st_size),
            inode: UInt64(st.st_ino)
        )
    }

    public static func loadPalette(
        configURL: URL = defaultConfigURL,
        themesDirectories: [URL] = defaultThemesDirectories
    ) -> PhasmColorPalette? {
        let configPath = configURL.standardizedFileURL.path
        let key = CacheKey(
            configPath: configPath,
            themeDirectoryPaths: themesDirectories.map { $0.standardizedFileURL.path }
        )

        if let cached = paletteCache.withLock({ $0[key] }),
           cached.watchedFiles.allSatisfy({ fileStamp(atPath: $0.path) == $0.stamp }) {
            return cached.palette
        }

        let configStamp = fileStamp(atPath: configPath)
        guard configStamp != nil,
              let contents = try? String(contentsOf: configURL, encoding: .utf8) else {
            let entry = CachedPaletteEntry(
                watchedFiles: [WatchedFile(path: configPath, stamp: configStamp)],
                palette: nil
            )
            storeCacheEntry(entry, for: key)
            return nil
        }

        let parsed = parseWithWatchedThemes(configText: contents, themesDirectories: themesDirectories)
        var watchedFiles = [WatchedFile(path: configPath, stamp: configStamp)]
        watchedFiles.append(contentsOf: parsed.watchedFiles)
        storeCacheEntry(CachedPaletteEntry(watchedFiles: watchedFiles, palette: parsed.palette), for: key)
        return parsed.palette
    }

    private static func storeCacheEntry(_ entry: CachedPaletteEntry, for key: CacheKey) {
        paletteCache.withLock { cache in
            if cache.count >= 32, cache[key] == nil {
                cache.removeAll(keepingCapacity: true)
            }
            cache[key] = entry
        }
    }

    public static func parse(
        configText: String,
        themesDirectories: [URL] = defaultThemesDirectories
    ) -> PhasmColorPalette? {
        parseWithWatchedThemes(configText: configText, themesDirectories: themesDirectories).palette
    }

    private static func parseWithWatchedThemes(
        configText: String,
        themesDirectories: [URL]
    ) -> (palette: PhasmColorPalette?, watchedFiles: [WatchedFile]) {
        let directValues = parseKeyValues(from: configText)

        var merged = ParsedGhosttyColors()
        var themeDisplayName: String?
        var watchedThemeFiles: [WatchedFile] = []

        if let rawThemeName = directValues.themeName,
           let resolvedName = resolveThemeName(rawThemeName) {
            let loaded = loadThemeFile(named: resolvedName, in: themesDirectories)
            watchedThemeFiles = loaded.watchedFiles
            if let themeText = loaded.contents {
                let themeValues = parseKeyValues(from: themeText)
                merged.merge(themeValues.colors)
                themeDisplayName = resolvedName
            }
        }

        merged.merge(directValues.colors)
        guard merged.hasAnyColor else { return (nil, watchedThemeFiles) }

        let background = merged.background ?? "#0b0e14"
        let appearance = PhasmColorPalette.inferredAppearance(forBackgroundHex: background)
        let foreground = merged.foreground ?? (appearance == .dark ? "#e6e6eb" : "#1a1a1d")
        let elevated = PhasmColorPalette.blend(
            background,
            with: foreground,
            fraction: appearance == .dark ? 0.06 : 0.04
        )
        let secondaryForeground = PhasmColorPalette.blend(foreground, with: background, fraction: 0.35)
        let tertiaryForeground = PhasmColorPalette.blend(foreground, with: background, fraction: 0.55)

        let fallbackAnsi = appearance == .dark
            ? PhasmThemePresets.ayuDark.ansiPalette
            : PhasmThemePresets.catppuccinLatte.ansiPalette
        var ansi: [String] = []
        ansi.reserveCapacity(16)
        for idx in 0..<16 {
            ansi.append(merged.palette[idx] ?? fallbackAnsi[idx])
        }

        let accent = merged.palette[4] ?? merged.palette[12] ?? (appearance == .dark ? "#53bdfa" : "#1e66f5")
        let selectionBackground = merged.selectionBackground
            ?? PhasmColorPalette.blend(accent, with: background, fraction: 0.72)
        let cursor = merged.cursorColor ?? foreground

        let keyword = merged.palette[5] ?? ansi[5]
        let string = merged.palette[2] ?? ansi[2]
        let comment = merged.palette[8] ?? tertiaryForeground
        let number = merged.palette[3] ?? ansi[3]
        let type = merged.palette[6] ?? ansi[6]
        let function = merged.palette[4] ?? ansi[4]
        let property = merged.palette[12] ?? ansi[12]
        let constant = merged.palette[13] ?? ansi[13]
        let punctuation = secondaryForeground

        let displayName = themeDisplayName.map { "Ghostty (\($0))" } ?? "Ghostty"

        return (
            PhasmColorPalette(
                id: "ghostty",
                name: displayName,
                appearance: appearance,
                background: background,
                elevatedBackground: elevated,
                foreground: foreground,
                secondaryForeground: secondaryForeground,
                tertiaryForeground: tertiaryForeground,
                accent: accent,
                selectionBackground: selectionBackground,
                cursor: cursor,
                keyword: keyword,
                string: string,
                comment: comment,
                number: number,
                type: type,
                function: function,
                property: property,
                constant: constant,
                punctuation: punctuation,
                ansiPalette: ansi
            ),
            watchedThemeFiles
        )
    }

    private struct ParsedGhosttyColors {
        var background: String?
        var foreground: String?
        var selectionBackground: String?
        var cursorColor: String?
        var palette: [Int: String] = [:]

        var hasAnyColor: Bool {
            background != nil
                || foreground != nil
                || selectionBackground != nil
                || cursorColor != nil
                || !palette.isEmpty
        }

        mutating func merge(_ other: ParsedGhosttyColors) {
            if let v = other.background { background = v }
            if let v = other.foreground { foreground = v }
            if let v = other.selectionBackground { selectionBackground = v }
            if let v = other.cursorColor { cursorColor = v }
            for (k, v) in other.palette {
                palette[k] = v
            }
        }
    }

    private static func parseKeyValues(from text: String) -> (themeName: String?, colors: ParsedGhosttyColors) {
        var themeName: String?
        var colors = ParsedGhosttyColors()

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            guard let eqIdx = trimmed.firstIndex(of: "=") else { continue }

            let key = trimmed[..<eqIdx].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let rawValue = trimmed[trimmed.index(after: eqIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = unquote(rawValue)
            guard !value.isEmpty else { continue }

            switch key {
            case "theme":
                themeName = value
            case "background":
                if let hex = PhasmColorPalette.normalizeHex(value) {
                    colors.background = hex
                }
            case "foreground":
                if let hex = PhasmColorPalette.normalizeHex(value) {
                    colors.foreground = hex
                }
            case "selection-background":
                if let hex = PhasmColorPalette.normalizeHex(value) {
                    colors.selectionBackground = hex
                }
            case "cursor-color":
                if let hex = PhasmColorPalette.normalizeHex(value) {
                    colors.cursorColor = hex
                }
            case "palette":
                if let (index, hex) = parsePaletteEntry(value) {
                    colors.palette[index] = hex
                }
            default:
                break
            }
        }

        return (themeName, colors)
    }

    private static func parsePaletteEntry(_ raw: String) -> (Int, String)? {
        guard let eqIdx = raw.firstIndex(of: "=") else { return nil }
        let idxPart = raw[..<eqIdx].trimmingCharacters(in: .whitespacesAndNewlines)
        let colorPart = raw[raw.index(after: eqIdx)...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = Int(idxPart), (0...15).contains(index),
              let hex = PhasmColorPalette.normalizeHex(colorPart) else {
            return nil
        }
        return (index, hex)
    }

    private static func resolveThemeName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains(",") {
            let parts = trimmed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            for part in parts where part.lowercased().hasPrefix("dark:") {
                let name = String(part.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { return name }
            }
            if let first = parts.first {
                if let colonIdx = first.firstIndex(of: ":") {
                    let name = String(first[first.index(after: colonIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    return name.isEmpty ? nil : name
                }
                return first
            }
        }
        return trimmed
    }

    private static func loadThemeFile(
        named name: String,
        in directories: [URL]
    ) -> (contents: String?, watchedFiles: [WatchedFile]) {
        guard !name.isEmpty, !name.hasPrefix("/") else { return (nil, []) }
        var watchedFiles: [WatchedFile] = []
        for dir in directories {
            let standardizedDir = dir.standardizedFileURL
            let candidate = standardizedDir.appendingPathComponent(name).standardizedFileURL
            guard PathUtilities.isStrictlyInside(candidate, directory: standardizedDir) else {
                continue
            }
            let resolvedDir = standardizedDir.resolvingSymlinksInPath()
            let resolvedCandidate = candidate.resolvingSymlinksInPath()
            guard PathUtilities.isStrictlyInside(resolvedCandidate, directory: resolvedDir) else {
                continue
            }
            let path = resolvedCandidate.path
            let stamp = fileStamp(atPath: path)
            watchedFiles.append(WatchedFile(path: path, stamp: stamp))
            if stamp != nil, let contents = try? String(contentsOf: resolvedCandidate, encoding: .utf8) {
                return (contents, watchedFiles)
            }
        }
        return (nil, watchedFiles)
    }

    private static func unquote(_ value: String) -> String {
        guard value.count >= 2 else { return value }
        if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
            return String(value.dropFirst().dropLast())
        }
        return value
    }
}

public enum ColorField: CaseIterable, Hashable, Sendable {
    case background
    case elevatedBackground
    case foreground
    case secondaryForeground
    case tertiaryForeground
    case accent
    case selectionBackground
    case cursor
    case keyword
    case string
    case comment
    case number
    case type
    case function
    case property
    case constant
    case punctuation

    public static let uiFields: [ColorField] = [
        .background, .elevatedBackground, .foreground, .secondaryForeground,
        .tertiaryForeground, .accent, .selectionBackground, .cursor,
    ]

    public static let syntaxFields: [ColorField] = [
        .keyword, .string, .comment, .number,
        .type, .function, .property, .constant, .punctuation,
    ]

    public var label: String {
        switch self {
        case .background: return "Background"
        case .elevatedBackground: return "Elevated"
        case .foreground: return "Foreground"
        case .secondaryForeground: return "Secondary"
        case .tertiaryForeground: return "Tertiary"
        case .accent: return "Accent"
        case .selectionBackground: return "Selection"
        case .cursor: return "Cursor"
        case .keyword: return "Keyword"
        case .string: return "String"
        case .comment: return "Comment"
        case .number: return "Number"
        case .type: return "Type"
        case .function: return "Function"
        case .property: return "Property"
        case .constant: return "Constant"
        case .punctuation: return "Punctuation"
        }
    }

    public func value(in palette: PhasmColorPalette) -> String {
        switch self {
        case .background: return palette.background
        case .elevatedBackground: return palette.elevatedBackground
        case .foreground: return palette.foreground
        case .secondaryForeground: return palette.secondaryForeground
        case .tertiaryForeground: return palette.tertiaryForeground
        case .accent: return palette.accent
        case .selectionBackground: return palette.selectionBackground
        case .cursor: return palette.cursor
        case .keyword: return palette.keyword
        case .string: return palette.string
        case .comment: return palette.comment
        case .number: return palette.number
        case .type: return palette.type
        case .function: return palette.function
        case .property: return palette.property
        case .constant: return palette.constant
        case .punctuation: return palette.punctuation
        }
    }
}

public enum PhasmThemeDraftValidator {
    public static func sanitizedThemeName(_ raw: String) -> String {
        raw.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func resolveThemeID(
        name: String,
        initialName: String,
        existingCustomID: String?
    ) -> String {
        if let existingCustomID,
           name.caseInsensitiveCompare(initialName) == .orderedSame {
            return existingCustomID
        }
        var slug = AgentPreset.makeID(from: name)
        if slug.isEmpty {
            slug = "custom"
        }
        let reserved: Set<String> = ["system", "dark", "light", "ghostty"]
        if reserved.contains(slug) {
            slug = "\(slug)-custom"
        }
        return slug
    }

    public static func buildPalette(
        rawName: String,
        initialName: String,
        existingCustomID: String?,
        hexValues: [ColorField: String],
        invalidFields: Set<ColorField>
    ) -> PhasmColorPalette? {
        let trimmedName = sanitizedThemeName(rawName)
        guard !trimmedName.isEmpty, invalidFields.isEmpty else { return nil }

        let resolvedID = resolveThemeID(
            name: trimmedName,
            initialName: initialName,
            existingCustomID: existingCustomID
        )

        let bgHex = hexValues[.background] ?? "#141416"
        let appearance = PhasmColorPalette.inferredAppearance(forBackgroundHex: bgHex)

        return PhasmColorPalette(
            id: resolvedID,
            name: trimmedName,
            appearance: appearance,
            background: bgHex,
            elevatedBackground: hexValues[.elevatedBackground] ?? bgHex,
            foreground: hexValues[.foreground] ?? "#f2f2f5",
            secondaryForeground: hexValues[.secondaryForeground] ?? "#8e9098",
            tertiaryForeground: hexValues[.tertiaryForeground] ?? "#5e6068",
            accent: hexValues[.accent] ?? "#4e8ef7",
            selectionBackground: hexValues[.selectionBackground] ?? "#243655",
            cursor: hexValues[.cursor] ?? "#f2f2f5",
            keyword: hexValues[.keyword] ?? "#e06c75",
            string: hexValues[.string] ?? "#e5c07b",
            comment: hexValues[.comment] ?? "#676f7d",
            number: hexValues[.number] ?? "#c678dd",
            type: hexValues[.type] ?? "#56b6c2",
            function: hexValues[.function] ?? "#98c379",
            property: hexValues[.property] ?? "#61afef",
            constant: hexValues[.constant] ?? "#c678dd",
            punctuation: hexValues[.punctuation] ?? "#abb2bf"
        )
    }
}

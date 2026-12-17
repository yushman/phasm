import Foundation

public enum PaletteItem: Sendable {
    case openSettings
    case newWindow
    case navigateBack
    case navigateForward
    case gitConsole
    case gitBlameLine
    case gitHistoryForFile
    case action(PluginAction)
    case pluginView(PluginView)
    case theme(title: String, subtitle: String, theme: PhasmTheme, isActive: Bool)
    case browseCookbook
    case cookbookSection(CookbookSection)

    public var title: String {
        switch self {
        case .openSettings: return "Open Settings"
        case .newWindow: return "New Window"
        case .navigateBack: return "Navigate Back"
        case .navigateForward: return "Navigate Forward"
        case .gitConsole: return "Git Console"
        case .gitBlameLine: return "Git Blame Line"
        case .gitHistoryForFile: return "Git History for File"
        case .action(let action): return action.name
        case .pluginView(let view): return view.name
        case .theme(let title, _, _, _): return title
        case .browseCookbook: return "Browse Cookbook"
        case .cookbookSection(let section): return section.title
        }
    }

    public var subtitle: String {
        switch self {
        case .openSettings:
            return "Configure theme, editor, hooks, and CLI agents"
        case .newWindow:
            return "Open a new independent Phasm window"
        case .navigateBack:
            return "Jump to previous focused workspace, tab, or terminal"
        case .navigateForward:
            return "Jump to next focused workspace, tab, or terminal"
        case .gitConsole:
            return "Inspect recent Git command output and errors"
        case .gitBlameLine:
            return "Show commit blame for the current editor line"
        case .gitHistoryForFile:
            return "Show commit history for the active file"
        case .action(let action):
            return ([action.command] + action.args).joined(separator: " ")
        case .pluginView(let view):
            return "Plugin View — \(view.pluginID)"
        case .theme(_, let subtitle, _, _):
            return subtitle
        case .browseCookbook:
            return "Open built-in guides and recipes (prefix with ? to search docs)"
        case .cookbookSection(let section):
            if section.snippet.isEmpty {
                return section.pageTitle
            }
            return "\(section.pageTitle) — \(section.snippet)"
        }
    }

    public var badge: String? {
        switch self {
        case .openSettings:
            return "⌘,"
        case .newWindow:
            return "⇧⌘N"
        case .navigateBack:
            return "⌘["
        case .navigateForward:
            return "⌘]"
        case .gitConsole:
            return nil
        case .gitBlameLine:
            return "⌥⌘B"
        case .gitHistoryForFile:
            return nil
        case .action(let action):
            return action.inTerminal ? "Terminal" : nil
        case .pluginView:
            return "Plugin"
        case .theme(_, _, _, let isActive):
            return isActive ? "Active" : "Theme"
        case .browseCookbook, .cookbookSection:
            return "Cookbook"
        }
    }

    public func matches(query: String) -> Bool {
        switch self {
        case .openSettings:
            return "open settings preferences config theme editor font hooks agents".contains(query)
        case .newWindow:
            return "new window open independent".contains(query)
        case .navigateBack:
            return "navigate back previous focus history".contains(query)
        case .navigateForward:
            return "navigate forward next focus history".contains(query)
        case .gitConsole:
            return "git console log output errors diagnostics".contains(query)
        case .gitBlameLine:
            return "git blame line commit author history who wrote".contains(query)
        case .gitHistoryForFile:
            return "git history for file log commits".contains(query)
        case .action(let action):
            return action.name.lowercased().contains(query)
                || action.id.lowercased().contains(query)
                || action.command.lowercased().contains(query)
        case .pluginView(let view):
            return view.name.lowercased().contains(query)
                || view.id.lowercased().contains(query)
                || view.pluginID.lowercased().contains(query)
                || "plugin view".contains(query)
        case .theme(let title, let subtitle, let theme, _):
            return title.lowercased().contains(query)
                || subtitle.lowercased().contains(query)
                || theme.rawValue.lowercased().contains(query)
        case .browseCookbook:
            return "browse open cookbook docs documentation help guide recipes".contains(query)
        case .cookbookSection:
            return false
        }
    }
}

public struct CommandPaletteFilterResult: Sendable {
    public let items: [PaletteItem]
    public let emptyMessage: String

    public init(items: [PaletteItem], emptyMessage: String) {
        self.items = items
        self.emptyMessage = emptyMessage
    }
}

public enum CommandPaletteCatalog {
    public static func buildItems(
        actions: [PluginAction],
        pluginViews: [PluginView] = [],
        themes: [PhasmColorPalette] = PhasmThemePresets.all,
        activeTheme: PhasmTheme = .system,
        includeGitFileCommands: Bool = false,
        canNavigateBack: Bool = false,
        canNavigateForward: Bool = false
    ) -> [PaletteItem] {
        var items: [PaletteItem] = [.openSettings, .newWindow]
        if canNavigateBack {
            items.append(.navigateBack)
        }
        if canNavigateForward {
            items.append(.navigateForward)
        }
        items.append(.gitConsole)
        if includeGitFileCommands {
            items.append(.gitBlameLine)
            items.append(.gitHistoryForFile)
        }
        items.append(contentsOf: pluginViews.map { .pluginView($0) })
        items.append(contentsOf: actions.map { .action($0) })

        let builtInModes: [(title: String, subtitle: String, theme: PhasmTheme)] = [
            ("Theme: System", "Follow macOS appearance", .system),
            ("Theme: Dark", "Default dark appearance", .dark),
            ("Theme: Light", "Default light appearance", .light),
            ("Theme: Ghostty (Auto)", "Sync colors from ~/.config/ghostty/config", .ghostty),
        ]
        for mode in builtInModes {
            items.append(.theme(
                title: mode.title,
                subtitle: mode.subtitle,
                theme: mode.theme,
                isActive: activeTheme == mode.theme
            ))
        }

        for palette in themes where palette.id.caseInsensitiveCompare("ghostty") != .orderedSame {
            let theme = PhasmTheme.preset(palette.id)
            let appearanceLabel = palette.appearance == .dark ? "Dark theme" : "Light theme"
            items.append(.theme(
                title: "Theme: \(palette.name)",
                subtitle: "\(appearanceLabel) (\(palette.id))",
                theme: theme,
                isActive: activeTheme == theme
            ))
        }

        return items
    }

    public static func filter(
        items allItems: [PaletteItem],
        rawQuery: String,
        cookbookIndex: CookbookIndex? = nil
    ) -> CommandPaletteFilterResult {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.hasPrefix("?") {
            let docQuery = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            let displayed: [PaletteItem]
            if let cookbookIndex, !cookbookIndex.isEmpty {
                displayed = cookbookIndex.search(docQuery, limit: 20).map { .cookbookSection($0.section) }
            } else {
                displayed = []
            }
            return CommandPaletteFilterResult(items: displayed, emptyMessage: "No matching cookbook topics")
        }

        let query = trimmed.lowercased()
        let displayed: [PaletteItem]
        if query.isEmpty {
            var items = allItems
            items.append(.browseCookbook)
            displayed = items
        } else {
            var matches = allItems
                .filter { $0.matches(query: query) }
                .sorted { lhs, rhs in
                    let lPrefix = lhs.title.lowercased().hasPrefix(query)
                    let rPrefix = rhs.title.lowercased().hasPrefix(query)
                    if lPrefix != rPrefix { return lPrefix }
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                }

            if PaletteItem.browseCookbook.matches(query: query) {
                matches.append(.browseCookbook)
            }

            if let cookbookIndex, !cookbookIndex.isEmpty {
                let docMatches = cookbookIndex.search(trimmed, limit: 3)
                matches.append(contentsOf: docMatches.map { .cookbookSection($0.section) })
            }

            displayed = matches
        }

        let emptyMessage = allItems.isEmpty ? "No commands available" : "No matching commands"
        return CommandPaletteFilterResult(items: displayed, emptyMessage: emptyMessage)
    }
}

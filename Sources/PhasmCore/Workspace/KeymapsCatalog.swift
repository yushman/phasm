import Foundation

public struct ShortcutItem: Equatable, Sendable {
    public let action: String
    public let keys: [String]
    public let keywords: String

    public init(action: String, keys: [String], keywords: String = "") {
        self.action = action
        self.keys = keys
        self.keywords = keywords
    }
}

public struct ShortcutCategory: Equatable, Sendable {
    public let title: String
    public let lucideName: String
    public let fallbackSymbol: String
    public let items: [ShortcutItem]

    public init(title: String, lucideName: String, fallbackSymbol: String, items: [ShortcutItem]) {
        self.title = title
        self.lucideName = lucideName
        self.fallbackSymbol = fallbackSymbol
        self.items = items
    }
}

public enum KeymapsCatalog {
    public static let categories: [ShortcutCategory] = [
        ShortcutCategory(
            title: "File & Navigation",
            lucideName: "folder-open",
            fallbackSymbol: "doc",
            items: [
                ShortcutItem(action: "New File", keys: ["⌘N"]),
                ShortcutItem(action: "New Window", keys: ["⌘⇧N"], keywords: "window"),
                ShortcutItem(action: "Open Workspace / File", keys: ["⌘O"]),
                ShortcutItem(action: "Quick Open", keys: ["⌘⇧O"], keywords: "fuzzy file finder"),
                ShortcutItem(action: "Search Everywhere", keys: ["⇧⇧"], keywords: "classes types symbols files shift"),
                ShortcutItem(action: "Recent & Agent Files", keys: ["⌘E"], keywords: "history touched"),
                ShortcutItem(action: "Navigate Back", keys: ["⌘["], keywords: "focus history previous"),
                ShortcutItem(action: "Navigate Forward", keys: ["⌘]"], keywords: "focus history next"),
                ShortcutItem(action: "Save", keys: ["⌘S"]),
                ShortcutItem(action: "Close Tab", keys: ["⌘W"]),
                ShortcutItem(action: "Settings", keys: ["⌘,"], keywords: "preferences config theme hooks"),
                ShortcutItem(action: "Quit Phasm", keys: ["⌘Q"]),
            ]
        ),
        ShortcutCategory(
            title: "Editing & Search",
            lucideName: "file-text",
            fallbackSymbol: "pencil",
            items: [
                ShortcutItem(action: "Undo", keys: ["⌘Z"]),
                ShortcutItem(action: "Redo", keys: ["⌘⇧Z"]),
                ShortcutItem(action: "Cut / Copy / Paste", keys: ["⌘X", "⌘C", "⌘V"]),
                ShortcutItem(action: "Select All", keys: ["⌘A"]),
                ShortcutItem(action: "Find", keys: ["⌘F"]),
                ShortcutItem(action: "Find and Replace", keys: ["⌘⌥F"]),
                ShortcutItem(action: "Find Next", keys: ["⌘G"]),
                ShortcutItem(action: "Find Previous", keys: ["⌘⇧G"]),
                ShortcutItem(action: "Find in Files", keys: ["⌘⇧F"], keywords: "ripgrep search project"),
                ShortcutItem(action: "Go to Line", keys: ["⌘L"], keywords: "jump line column"),
                ShortcutItem(action: "Smart Home", keys: ["Home", "⌘←"], keywords: "beginning line indent"),
                ShortcutItem(action: "Toggle Comment", keys: ["⌘/"], keywords: "line comment"),
                ShortcutItem(action: "Move Line Up", keys: ["⌥↑"]),
                ShortcutItem(action: "Move Line Down", keys: ["⌥↓"]),
                ShortcutItem(action: "Format Document", keys: ["⌥⇧F"], keywords: "prettier swiftformat"),
                ShortcutItem(action: "Send Selection to Agent", keys: ["⌘⇧L"], keywords: "terminal context"),
                ShortcutItem(action: "Add Next Occurrence", keys: ["⌘D"], keywords: "multi-cursor select next"),
                ShortcutItem(action: "Add Cursor Above", keys: ["⌥⌘↑"], keywords: "multi-cursor"),
                ShortcutItem(action: "Add Cursor Below", keys: ["⌥⌘↓"], keywords: "multi-cursor"),
                ShortcutItem(action: "Add Cursor (Multi-cursor)", keys: ["⌥Click", "⌘Click", "⌥⇧Click"]),
                ShortcutItem(action: "Collapse Multiple Cursors", keys: ["Esc"], keywords: "multi-cursor single"),
                ShortcutItem(action: "Fold", keys: ["⌘⌥["], keywords: "code folding collapse block"),
                ShortcutItem(action: "Unfold", keys: ["⌘⌥]"], keywords: "code folding expand block"),
                ShortcutItem(action: "Fold All", keys: ["⌘⌥⇧["], keywords: "code folding collapse all"),
                ShortcutItem(action: "Unfold All", keys: ["⌘⌥⇧]"], keywords: "code folding expand all"),
            ]
        ),
        ShortcutCategory(
            title: "View & Layout",
            lucideName: "layers",
            fallbackSymbol: "rectangle.split.2x1",
            items: [
                ShortcutItem(action: "Command Palette", keys: ["⌘⇧P"], keywords: "actions commands"),
                ShortcutItem(action: "Project Files", keys: ["⌘1"], keywords: "tree explorer"),
                ShortcutItem(action: "Workspaces Sidebar", keys: ["⌘2", "⌥F12"], keywords: "terminals agents"),
                ShortcutItem(action: "Git Sidebar", keys: ["⌘9"], keywords: "branches changes history"),
                ShortcutItem(action: "Split Pane Right", keys: ["⌘\\"]),
                ShortcutItem(action: "Split Pane Down", keys: ["⌘⇧\\"]),
            ]
        ),
        ShortcutCategory(
            title: "Git",
            lucideName: "git-branch",
            fallbackSymbol: "arrow.triangle.branch",
            items: [
                ShortcutItem(action: "Commit", keys: ["⌘K"]),
                ShortcutItem(action: "Git Blame Line", keys: ["⌥⌘B"], keywords: "blame commit author history"),
                ShortcutItem(action: "Next Change", keys: ["F7"], keywords: "diff hunk"),
                ShortcutItem(action: "Previous Change", keys: ["⇧F7"], keywords: "diff hunk"),
            ]
        ),
        ShortcutCategory(
            title: "Terminal & Agents",
            lucideName: "terminal",
            fallbackSymbol: "terminal",
            items: [
                ShortcutItem(action: "New Terminal Tab", keys: ["⌘T"]),
                ShortcutItem(action: "Split Terminal Vertically", keys: ["⌘D"]),
                ShortcutItem(action: "Split Terminal Horizontally", keys: ["⌘⇧D"]),
                ShortcutItem(action: "Next Attention Terminal", keys: ["⌘J"], keywords: "needs input agent bell"),
                ShortcutItem(action: "Toggle Prompt Editor", keys: ["⌘⇧E"], keywords: "agent prompt composer overlay"),
            ]
        ),
        ShortcutCategory(
            title: "Project Files Tree",
            lucideName: "folder",
            fallbackSymbol: "folder",
            items: [
                ShortcutItem(action: "Duplicate", keys: ["⌘D"]),
                ShortcutItem(action: "Rename", keys: ["⇧F6"]),
                ShortcutItem(action: "Delete", keys: ["⌘⌫"]),
                ShortcutItem(action: "Copy Absolute Path", keys: ["⌘⇧C"]),
                ShortcutItem(action: "Copy Relative Path", keys: ["⌘⌥⇧C"]),
            ]
        ),
    ]

    public static func filter(
        query rawQuery: String,
        categories: [ShortcutCategory] = Self.categories
    ) -> [ShortcutCategory] {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerQuery = trimmed.lowercased()
        let normalizedQuery = normalizeSearchText(trimmed)

        return categories.compactMap { category in
            if lowerQuery.isEmpty {
                return category
            }
            if category.title.lowercased().contains(lowerQuery) {
                return category
            }
            let matchingItems = category.items.filter { item in
                let textSearchable = "\(item.action) \(item.keywords)".lowercased()
                if textSearchable.contains(lowerQuery) {
                    return true
                }
                let keysSearchable = normalizeSearchText(item.keys.joined(separator: " "))
                return keysSearchable.contains(normalizedQuery)
            }
            guard !matchingItems.isEmpty else { return nil }
            return ShortcutCategory(
                title: category.title,
                lucideName: category.lucideName,
                fallbackSymbol: category.fallbackSymbol,
                items: matchingItems
            )
        }
    }

    public static func normalizeSearchText(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "command", with: "⌘")
            .replacingOccurrences(of: "cmd", with: "⌘")
            .replacingOccurrences(of: "shift", with: "⇧")
            .replacingOccurrences(of: "option", with: "⌥")
            .replacingOccurrences(of: "opt", with: "⌥")
            .replacingOccurrences(of: "alt", with: "⌥")
            .replacingOccurrences(of: "control", with: "⌃")
            .replacingOccurrences(of: "ctrl", with: "⌃")
            .replacingOccurrences(of: "+", with: "")
    }
}

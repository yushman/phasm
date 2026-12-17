import Foundation

public struct FileTypeGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let extensions: [String]

    public init(id: String, title: String, extensions: [String]) {
        self.id = id
        self.title = title
        self.extensions = extensions
    }
}

public struct FileTypeGroupStatus: Sendable, Equatable {
    public let matched: Int
    public let total: Int
    public let otherAppName: String?

    public init(matched: Int, total: Int, otherAppName: String?) {
        self.matched = matched
        self.total = total
        self.otherAppName = otherAppName
    }

    public var isAllDefault: Bool {
        total > 0 && matched == total
    }
}

public enum FileAssociationError: LocalizedError, Equatable, Sendable {
    case notAppBundle
    case invalidExtension(String)

    public var errorDescription: String? {
        switch self {
        case .notAppBundle:
            return "File associations require running the bundled Phasm.app."
        case .invalidExtension(let ext):
            return "Unable to resolve a file type for .\(ext)."
        }
    }
}

public enum FileTypeCatalog {
    public static let groups: [FileTypeGroup] = [
        FileTypeGroup(
            id: "markdown-text",
            title: "Markdown & Text",
            extensions: ["md", "txt", "log"]
        ),
        FileTypeGroup(
            id: "config-data",
            title: "Config & Data",
            extensions: ["json", "yaml", "yml", "toml", "xml"]
        ),
        FileTypeGroup(
            id: "web",
            title: "Web",
            extensions: ["html", "css", "js", "ts", "tsx", "jsx"]
        ),
        FileTypeGroup(
            id: "systems-mobile",
            title: "Systems & Mobile",
            extensions: ["swift", "c", "h", "cpp", "rs", "go"]
        ),
        FileTypeGroup(
            id: "scripting-shell",
            title: "Scripting & Shell",
            extensions: ["py", "rb", "sh", "zsh"]
        ),
    ]

    public static func normalizeExtension(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasPrefix(".") {
            value.removeFirst()
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func stripAppSuffix(_ name: String) -> String {
        if name.lowercased().hasSuffix(".app") {
            return String(name.dropLast(4))
        }
        return name
    }
}

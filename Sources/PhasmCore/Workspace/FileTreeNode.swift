import Foundation

public struct FileTreeNode: Sendable, Equatable {
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public var children: [FileTreeNode]?

    public init(
        url: URL,
        name: String? = nil,
        isDirectory: Bool,
        children: [FileTreeNode]? = nil
    ) {
        let standardized = url.standardizedFileURL
        self.url = standardized
        self.name = name ?? standardized.lastPathComponent
        self.isDirectory = isDirectory
        self.children = children
    }
}

public enum FileTreeScanner {
    public static let defaultIgnoredNames: Set<String> = [
        ".git",
        ".DS_Store",
        ".build",
        ".swiftpm",
        "node_modules",
    ]

    public static func rootNode(
        at url: URL,
        ignoredNames: Set<String> = defaultIgnoredNames
    ) -> FileTreeNode {
        let standardized = url.standardizedFileURL
        let children = scanDirectory(at: standardized, ignoredNames: ignoredNames)
        return FileTreeNode(
            url: standardized,
            name: standardized.lastPathComponent,
            isDirectory: true,
            children: children
        )
    }

    public static func scanDirectory(
        at directoryURL: URL,
        ignoredNames: Set<String> = defaultIgnoredNames
    ) -> [FileTreeNode] {
        let standardized = directoryURL.standardizedFileURL
        let keys: [URLResourceKey] = [.isDirectoryKey, .nameKey]
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: standardized,
            includingPropertiesForKeys: keys,
            options: []
        ) else {
            return []
        }

        var nodes: [FileTreeNode] = []
        nodes.reserveCapacity(contents.count)

        for itemURL in contents {
            let values = try? itemURL.resourceValues(forKeys: Set(keys))
            let name = values?.name ?? itemURL.lastPathComponent
            if ignoredNames.contains(name) {
                continue
            }
            let isDirectory = values?.isDirectory ?? false
            nodes.append(
                FileTreeNode(
                    url: itemURL,
                    name: name,
                    isDirectory: isDirectory,
                    children: nil
                )
            )
        }

        return sortNodes(nodes)
    }

    private static func sortNodes(_ nodes: [FileTreeNode]) -> [FileTreeNode] {
        nodes.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory
            }
            let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return lhs.name < rhs.name
        }
    }
}

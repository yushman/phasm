import Foundation

public enum GitFileTreeRow: Sendable, Equatable {
    case directory(
        key: String,
        displayName: String,
        fullPath: String,
        depth: Int,
        fileCount: Int,
        isCollapsed: Bool
    )
    case file(
        entry: GitStatusEntry,
        displayName: String,
        depth: Int
    )
}

public enum GitFileTreeBuilder {
    public static func filter(
        _ entries: [GitStatusEntry],
        query: String
    ) -> [GitStatusEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return entries }
        return entries.filter { entry in
            entry.path.localizedCaseInsensitiveContains(trimmed)
        }
    }

    public static func buildRows(
        from entries: [GitStatusEntry],
        sectionKey: String,
        collapsedDirectoryKeys: Set<String> = []
    ) -> [GitFileTreeRow] {
        let root = DirectoryNode(name: "", fullPath: "")

        for entry in entries {
            let components = entry.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard let fileName = components.last else {
                root.files.append((name: entry.path, entry: entry))
                continue
            }

            if components.count == 1 {
                root.files.append((name: fileName, entry: entry))
            } else {
                var current = root
                var prefix = ""
                for dirName in components.dropLast() {
                    prefix = prefix.isEmpty ? dirName : "\(prefix)/\(dirName)"
                    if let existing = current.subdirectories[dirName] {
                        current = existing
                    } else {
                        let child = DirectoryNode(name: dirName, fullPath: prefix)
                        current.subdirectories[dirName] = child
                        current = child
                    }
                }
                current.files.append((name: fileName, entry: entry))
            }
        }

        var rows: [GitFileTreeRow] = []
        emitChildren(
            of: root,
            depth: 0,
            sectionKey: sectionKey,
            collapsedDirectoryKeys: collapsedDirectoryKeys,
            into: &rows
        )
        return rows
    }

    private final class DirectoryNode {
        var name: String
        var fullPath: String
        var subdirectories: [String: DirectoryNode] = [:]
        var files: [(name: String, entry: GitStatusEntry)] = []

        init(name: String, fullPath: String) {
            self.name = name
            self.fullPath = fullPath
        }

        var totalFileCount: Int {
            files.count + subdirectories.values.reduce(0) { $0 + $1.totalFileCount }
        }

        func compacted() -> DirectoryNode {
            var displayName = name
            var node = self
            while node.files.isEmpty && node.subdirectories.count == 1,
                  let onlyChild = node.subdirectories.values.first
            {
                displayName = displayName.isEmpty ? onlyChild.name : "\(displayName)/\(onlyChild.name)"
                node = onlyChild
            }
            let result = DirectoryNode(name: displayName, fullPath: node.fullPath)
            result.subdirectories = node.subdirectories
            result.files = node.files
            return result
        }
    }

    private static func emitChildren(
        of parent: DirectoryNode,
        depth: Int,
        sectionKey: String,
        collapsedDirectoryKeys: Set<String>,
        into rows: inout [GitFileTreeRow]
    ) {
        let sortedDirs = parent.subdirectories.values
            .map { $0.compacted() }
            .sorted { lhs, rhs in
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.fullPath < rhs.fullPath
            }

        for dir in sortedDirs {
            let key = "\(sectionKey)::\(dir.fullPath)"
            let isCollapsed = collapsedDirectoryKeys.contains(key)
            rows.append(
                .directory(
                    key: key,
                    displayName: dir.name,
                    fullPath: dir.fullPath,
                    depth: depth,
                    fileCount: dir.totalFileCount,
                    isCollapsed: isCollapsed
                )
            )
            if !isCollapsed {
                emitChildren(
                    of: dir,
                    depth: depth + 1,
                    sectionKey: sectionKey,
                    collapsedDirectoryKeys: collapsedDirectoryKeys,
                    into: &rows
                )
            }
        }

        let sortedFiles = parent.files.sorted { lhs, rhs in
            let cmp = lhs.name.localizedStandardCompare(rhs.name)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return lhs.entry.path < rhs.entry.path
        }

        for file in sortedFiles {
            rows.append(
                .file(
                    entry: file.entry,
                    displayName: file.name,
                    depth: depth
                )
            )
        }
    }
}

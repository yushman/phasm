import Foundation

public enum GitCheckState: Sendable, Equatable {
    case unchecked
    case checked
    case mixed
}

public struct GitDiscardTarget: Sendable, Equatable {
    public let path: String
    public let isUntracked: Bool

    public init(path: String, isUntracked: Bool) {
        self.path = path
        self.isUntracked = isUntracked
    }
}

public struct GitDirectoryActions: Sendable, Equatable {
    public let stageablePaths: [String]
    public let unstageablePaths: [String]
    public let discardableEntries: [GitDiscardTarget]
    public let hasTrackedFiles: Bool

    public init(
        stageablePaths: [String] = [],
        unstageablePaths: [String] = [],
        discardableEntries: [GitDiscardTarget] = [],
        hasTrackedFiles: Bool = false
    ) {
        self.stageablePaths = stageablePaths
        self.unstageablePaths = unstageablePaths
        self.discardableEntries = discardableEntries
        self.hasTrackedFiles = hasTrackedFiles
    }
}

public struct GitUnifiedChangeEntry: Sendable, Equatable {
    public let path: String
    public let originalPath: String?
    public let indexStatus: GitFileChangeKind?
    public let worktreeStatus: GitFileChangeKind?
    public let isUntracked: Bool

    public init(
        path: String,
        originalPath: String? = nil,
        indexStatus: GitFileChangeKind? = nil,
        worktreeStatus: GitFileChangeKind? = nil,
        isUntracked: Bool = false
    ) {
        self.path = path
        self.originalPath = originalPath
        self.indexStatus = indexStatus
        self.worktreeStatus = worktreeStatus
        self.isUntracked = isUntracked || worktreeStatus == .untracked
    }

    public var hasStagedChanges: Bool {
        indexStatus != nil
    }

    public var hasUnstagedChanges: Bool {
        isUntracked || worktreeStatus != nil
    }

    public var checkState: GitCheckState {
        if hasStagedChanges && !hasUnstagedChanges {
            return .checked
        }
        if hasStagedChanges && hasUnstagedChanges {
            return .mixed
        }
        return .unchecked
    }

    public var preferredDiffStaged: Bool {
        !hasUnstagedChanges
    }

    public var primaryStatus: GitFileChangeKind? {
        if indexStatus == .unmerged || worktreeStatus == .unmerged {
            return .unmerged
        }
        if isUntracked {
            return .untracked
        }
        return worktreeStatus ?? indexStatus
    }

    public var statusBadge: String {
        switch primaryStatus {
        case .modified: return "M"
        case .added: return "A"
        case .deleted: return "D"
        case .renamed: return "R"
        case .copied: return "C"
        case .typeChanged: return "T"
        case .unmerged: return "U"
        case .untracked: return "?"
        case nil: return " "
        }
    }
}

public enum GitUnifiedTreeRow: Sendable, Equatable {
    case directory(
        key: String,
        displayName: String,
        fullPath: String,
        depth: Int,
        fileCount: Int,
        checkState: GitCheckState,
        filePaths: [String],
        isCollapsed: Bool
    )
    case file(
        entry: GitUnifiedChangeEntry,
        displayName: String,
        depth: Int
    )
}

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

    public static func filter(
        _ entries: [GitUnifiedChangeEntry],
        query: String
    ) -> [GitUnifiedChangeEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return entries }
        return entries.filter { entry in
            entry.path.localizedCaseInsensitiveContains(trimmed)
        }
    }

    public static func unifiedEntries(from status: GitRepositoryStatus) -> [GitUnifiedChangeEntry] {
        var orderedPaths: [String] = []
        var mergedByPath: [String: GitUnifiedChangeEntry] = [:]

        for entry in status.entries {
            let incomingIndex = entry.stagedStatus
            let incomingWorktree = entry.unstagedStatus
            let incomingUntracked = entry.isUntracked

            if let existing = mergedByPath[entry.path] {
                let indexStatus = existing.indexStatus ?? incomingIndex
                let worktreeStatus = existing.worktreeStatus ?? incomingWorktree
                let isUntracked = (existing.isUntracked || incomingUntracked) && indexStatus == nil
                mergedByPath[entry.path] = GitUnifiedChangeEntry(
                    path: entry.path,
                    originalPath: existing.originalPath ?? entry.originalPath,
                    indexStatus: indexStatus,
                    worktreeStatus: worktreeStatus,
                    isUntracked: isUntracked
                )
            } else {
                orderedPaths.append(entry.path)
                mergedByPath[entry.path] = GitUnifiedChangeEntry(
                    path: entry.path,
                    originalPath: entry.originalPath,
                    indexStatus: incomingIndex,
                    worktreeStatus: incomingWorktree,
                    isUntracked: incomingUntracked
                )
            }
        }

        return orderedPaths.compactMap { mergedByPath[$0] }
    }

    public static func aggregatedCheckState(for entries: [GitUnifiedChangeEntry]) -> GitCheckState {
        guard let first = entries.first else { return .unchecked }
        var allChecked = first.checkState == .checked
        var allUnchecked = first.checkState == .unchecked

        for entry in entries.dropFirst() {
            switch entry.checkState {
            case .checked:
                allUnchecked = false
            case .unchecked:
                allChecked = false
            case .mixed:
                return .mixed
            }
            if !allChecked && !allUnchecked {
                return .mixed
            }
        }

        if allChecked { return .checked }
        if allUnchecked { return .unchecked }
        return .mixed
    }

    public static func buildUnifiedRows(
        from entries: [GitUnifiedChangeEntry],
        collapsedDirectoryKeys: Set<String> = []
    ) -> [GitUnifiedTreeRow] {
        let root = UnifiedDirectoryNode(name: "", fullPath: "")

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
                        let child = UnifiedDirectoryNode(name: dirName, fullPath: prefix)
                        current.subdirectories[dirName] = child
                        current = child
                    }
                }
                current.files.append((name: fileName, entry: entry))
            }
        }

        var rows: [GitUnifiedTreeRow] = []
        emitUnifiedChildren(
            of: root,
            depth: 0,
            collapsedDirectoryKeys: collapsedDirectoryKeys,
            into: &rows
        )
        return rows
    }

    private final class UnifiedDirectoryNode {
        var name: String
        var fullPath: String
        var subdirectories: [String: UnifiedDirectoryNode] = [:]
        var files: [(name: String, entry: GitUnifiedChangeEntry)] = []

        init(name: String, fullPath: String) {
            self.name = name
            self.fullPath = fullPath
        }

        func collectAllEntries(into result: inout [GitUnifiedChangeEntry]) {
            let sortedDirs = subdirectories.values.sorted { lhs, rhs in
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.fullPath < rhs.fullPath
            }
            for dir in sortedDirs {
                dir.collectAllEntries(into: &result)
            }
            let sortedFiles = files.sorted { lhs, rhs in
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.entry.path < rhs.entry.path
            }
            for file in sortedFiles {
                result.append(file.entry)
            }
        }

        func compacted() -> UnifiedDirectoryNode {
            var displayName = name
            var node = self
            while node.files.isEmpty && node.subdirectories.count == 1,
                  let onlyChild = node.subdirectories.values.first
            {
                displayName = displayName.isEmpty ? onlyChild.name : "\(displayName)/\(onlyChild.name)"
                node = onlyChild
            }
            let result = UnifiedDirectoryNode(name: displayName, fullPath: node.fullPath)
            result.subdirectories = node.subdirectories
            result.files = node.files
            return result
        }
    }

    private static func emitUnifiedChildren(
        of parent: UnifiedDirectoryNode,
        depth: Int,
        collapsedDirectoryKeys: Set<String>,
        into rows: inout [GitUnifiedTreeRow]
    ) {
        let sortedDirs = parent.subdirectories.values
            .map { $0.compacted() }
            .sorted { lhs, rhs in
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.fullPath < rhs.fullPath
            }

        for dir in sortedDirs {
            let key = dir.fullPath
            let isCollapsed = collapsedDirectoryKeys.contains(key)
            var allEntries: [GitUnifiedChangeEntry] = []
            dir.collectAllEntries(into: &allEntries)
            rows.append(
                .directory(
                    key: key,
                    displayName: dir.name,
                    fullPath: dir.fullPath,
                    depth: depth,
                    fileCount: allEntries.count,
                    checkState: aggregatedCheckState(for: allEntries),
                    filePaths: allEntries.map(\.path),
                    isCollapsed: isCollapsed
                )
            )
            if !isCollapsed {
                emitUnifiedChildren(
                    of: dir,
                    depth: depth + 1,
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

    public static func directoryActions(
        for entries: [GitUnifiedChangeEntry],
        directoryPath: String
    ) -> GitDirectoryActions {
        guard !directoryPath.isEmpty else { return GitDirectoryActions() }
        let prefix = directoryPath.hasSuffix("/") ? directoryPath : "\(directoryPath)/"
        let matching = entries.filter { $0.path.hasPrefix(prefix) }
        return GitDirectoryActions(
            stageablePaths: matching.filter { $0.checkState != .checked }.map(\.path),
            unstageablePaths: matching.filter(\.hasStagedChanges).map(\.path),
            discardableEntries: matching.filter(\.hasUnstagedChanges).map {
                GitDiscardTarget(path: $0.path, isUntracked: $0.isUntracked)
            },
            hasTrackedFiles: matching.contains { !$0.isUntracked }
        )
    }

    public static func directoryActions(
        for entries: [GitStatusEntry],
        directoryPath: String,
        staged: Bool
    ) -> GitDirectoryActions {
        guard !directoryPath.isEmpty else { return GitDirectoryActions() }
        let prefix = directoryPath.hasSuffix("/") ? directoryPath : "\(directoryPath)/"
        let matching = entries.filter { $0.path.hasPrefix(prefix) }
        let hasTrackedFiles = matching.contains { !$0.isUntracked }
        if staged {
            return GitDirectoryActions(
                stageablePaths: [],
                unstageablePaths: matching.map(\.path),
                discardableEntries: [],
                hasTrackedFiles: hasTrackedFiles
            )
        }
        return GitDirectoryActions(
            stageablePaths: matching.map(\.path),
            unstageablePaths: [],
            discardableEntries: matching.map {
                GitDiscardTarget(path: $0.path, isUntracked: $0.isUntracked)
            },
            hasTrackedFiles: hasTrackedFiles
        )
    }

    public static func computeDirectoryStatuses(from entries: [GitStatusEntry]) -> [String: GitFileChangeKind] {
        var result: [String: GitFileChangeKind] = [:]
        for entry in entries {
            guard let kind = entry.unstagedStatus ?? entry.stagedStatus else { continue }
            let parts = entry.path.split(separator: "/", omittingEmptySubsequences: true)
            guard parts.count > 1 else { continue }
            var current = ""
            for part in parts.dropLast() {
                current = current.isEmpty ? String(part) : "\(current)/\(part)"
                if let existing = result[current] {
                    if statusPriority(kind) > statusPriority(existing) {
                        result[current] = kind
                    }
                } else {
                    result[current] = kind
                }
            }
        }
        return result
    }

    public static func statusPriority(_ kind: GitFileChangeKind) -> Int {
        switch kind {
        case .unmerged: return 5
        case .modified, .typeChanged: return 4
        case .deleted: return 3
        case .renamed, .copied: return 2
        case .added, .untracked: return 1
        }
    }
}

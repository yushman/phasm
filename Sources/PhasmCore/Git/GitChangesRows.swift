import Foundation

public struct GitChangesRowsInput: Equatable, Sendable {
    public let entries: [GitStatusEntry]
    public let stashes: [GitStashEntry]
    public let lastTurnSnapshot: GitTurnSnapshot?
    public let filterQuery: String
    public let isTreeMode: Bool
    public let collapsedDirectoryKeys: Set<String>
    public let isLastTurnCollapsed: Bool
    public let isStashesCollapsed: Bool
    public let stagingMode: GitStagingMode

    public init(
        entries: [GitStatusEntry],
        stashes: [GitStashEntry],
        lastTurnSnapshot: GitTurnSnapshot?,
        filterQuery: String,
        isTreeMode: Bool,
        collapsedDirectoryKeys: Set<String>,
        isLastTurnCollapsed: Bool,
        isStashesCollapsed: Bool,
        stagingMode: GitStagingMode
    ) {
        self.entries = entries
        self.stashes = stashes
        self.lastTurnSnapshot = lastTurnSnapshot
        self.filterQuery = filterQuery
        self.isTreeMode = isTreeMode
        self.collapsedDirectoryKeys = collapsedDirectoryKeys
        self.isLastTurnCollapsed = isLastTurnCollapsed
        self.isStashesCollapsed = isStashesCollapsed
        self.stagingMode = stagingMode
    }
}

public enum GitChangesRow: Equatable, Sendable {
    case header(String)
    case changesHeader(title: String, checkState: GitCheckState, paths: [String], isFiltered: Bool)
    case lastTurnHeader(title: String, additions: Int, deletions: Int, isCollapsed: Bool)
    case lastTurnFile(GitTurnDiffFile)
    case stashesHeader(count: Int, isCollapsed: Bool)
    case directory(
        key: String,
        displayName: String,
        fullPath: String,
        depth: Int,
        fileCount: Int,
        checkState: GitCheckState?,
        filePaths: [String],
        isCollapsed: Bool,
        actions: GitDirectoryActions
    )
    case entry(GitUnifiedChangeEntry, displayName: String, depth: Int)
    case classicEntry(GitStatusEntry, staged: Bool, displayName: String, depth: Int)
    case stash(GitStashEntry)
}

public enum GitChangesRowBuilder {
    public static func buildRows(for input: GitChangesRowsInput) -> [GitChangesRow] {
        var result: [GitChangesRow] = []
        let isFiltering = !input.filterQuery.isEmpty

        if let snapshot = input.lastTurnSnapshot, !snapshot.isEmpty {
            let filteredTurnFiles: [GitTurnDiffFile]
            if isFiltering {
                let needle = input.filterQuery.lowercased()
                filteredTurnFiles = snapshot.files.filter { $0.path.lowercased().contains(needle) }
            } else {
                filteredTurnFiles = snapshot.files
            }
            if !isFiltering || !filteredTurnFiles.isEmpty {
                let turnTitle = isFiltering
                    ? "Last Turn (\(filteredTurnFiles.count)/\(snapshot.files.count))"
                    : "Last Turn (\(snapshot.files.count))"
                let turnAdditions = filteredTurnFiles.reduce(0) { $0 + $1.additions }
                let turnDeletions = filteredTurnFiles.reduce(0) { $0 + $1.deletions }
                result.append(
                    .lastTurnHeader(
                        title: turnTitle,
                        additions: turnAdditions,
                        deletions: turnDeletions,
                        isCollapsed: input.isLastTurnCollapsed
                    )
                )
                if !input.isLastTurnCollapsed {
                    result.append(contentsOf: filteredTurnFiles.map { .lastTurnFile($0) })
                }
            }
        }

        switch input.stagingMode {
        case .multiFile:
            let allUnified = GitFileTreeBuilder.unifiedEntries(
                from: GitRepositoryStatus(branch: GitBranchStatus(), entries: input.entries)
            )
            let filtered = GitFileTreeBuilder.filter(allUnified, query: input.filterQuery)

            if allUnified.isEmpty {
                result.append(.header("Working tree clean"))
            } else if filtered.isEmpty {
                result.append(.header("No matching files"))
            } else {
                let stagedCount = allUnified.filter(\.hasStagedChanges).count
                let title = isFiltering
                    ? "Changes (\(filtered.count)/\(allUnified.count))"
                    : "Changes (\(stagedCount)/\(allUnified.count))"
                let headerCheckState = GitFileTreeBuilder.aggregatedCheckState(for: filtered)
                result.append(
                    .changesHeader(
                        title: title,
                        checkState: headerCheckState,
                        paths: filtered.map(\.path),
                        isFiltered: isFiltering
                    )
                )
                appendUnifiedFileRows(
                    from: filtered,
                    isTreeMode: input.isTreeMode,
                    collapsedDirectoryKeys: input.collapsedDirectoryKeys,
                    into: &result
                )
            }

        case .singleFile:
            let allStaged = input.entries.filter(\.isStaged)
            let allChanges = input.entries.filter { $0.isUnstaged || $0.isUntracked }
            let filteredStaged = GitFileTreeBuilder.filter(allStaged, query: input.filterQuery)
            let filteredChanges = GitFileTreeBuilder.filter(allChanges, query: input.filterQuery)

            if allStaged.isEmpty && allChanges.isEmpty {
                result.append(.header("Working tree clean"))
            } else if filteredStaged.isEmpty && filteredChanges.isEmpty {
                result.append(.header("No matching files"))
            } else {
                if !filteredStaged.isEmpty {
                    let stagedTitle = isFiltering
                        ? "Staged (\(filteredStaged.count)/\(allStaged.count))"
                        : "Staged (\(allStaged.count))"
                    result.append(.header(stagedTitle))
                    appendClassicFileRows(
                        from: filteredStaged,
                        staged: true,
                        sectionKey: "staged",
                        isTreeMode: input.isTreeMode,
                        collapsedDirectoryKeys: input.collapsedDirectoryKeys,
                        into: &result
                    )
                }
                if !filteredChanges.isEmpty {
                    let changesTitle = isFiltering
                        ? "Changes (\(filteredChanges.count)/\(allChanges.count))"
                        : "Changes (\(allChanges.count))"
                    result.append(.header(changesTitle))
                    appendClassicFileRows(
                        from: filteredChanges,
                        staged: false,
                        sectionKey: "changes",
                        isTreeMode: input.isTreeMode,
                        collapsedDirectoryKeys: input.collapsedDirectoryKeys,
                        into: &result
                    )
                }
            }
        }

        if !input.stashes.isEmpty {
            result.append(.stashesHeader(count: input.stashes.count, isCollapsed: input.isStashesCollapsed))
            if !input.isStashesCollapsed {
                result.append(contentsOf: input.stashes.map { .stash($0) })
            }
        }
        return result
    }

    public static func appendUnifiedFileRows(
        from entries: [GitUnifiedChangeEntry],
        isTreeMode: Bool,
        collapsedDirectoryKeys: Set<String>,
        into rows: inout [GitChangesRow]
    ) {
        if isTreeMode {
            let treeRows = GitFileTreeBuilder.buildUnifiedRows(
                from: entries,
                collapsedDirectoryKeys: collapsedDirectoryKeys
            )
            for treeRow in treeRows {
                switch treeRow {
                case .directory(
                    let key,
                    let displayName,
                    let fullPath,
                    let depth,
                    let fileCount,
                    let checkState,
                    let filePaths,
                    let isCollapsed
                ):
                    rows.append(
                        .directory(
                            key: key,
                            displayName: displayName,
                            fullPath: fullPath,
                            depth: depth,
                            fileCount: fileCount,
                            checkState: checkState,
                            filePaths: filePaths,
                            isCollapsed: isCollapsed,
                            actions: GitFileTreeBuilder.directoryActions(for: entries, directoryPath: fullPath)
                        )
                    )
                case .file(let entry, let displayName, let depth):
                    rows.append(.entry(entry, displayName: displayName, depth: depth))
                }
            }
        } else {
            rows.append(contentsOf: entries.map { .entry($0, displayName: $0.path, depth: 0) })
        }
    }

    public static func appendClassicFileRows(
        from entries: [GitStatusEntry],
        staged: Bool,
        sectionKey: String,
        isTreeMode: Bool,
        collapsedDirectoryKeys: Set<String>,
        into rows: inout [GitChangesRow]
    ) {
        if isTreeMode {
            let treeRows = GitFileTreeBuilder.buildRows(
                from: entries,
                sectionKey: sectionKey,
                collapsedDirectoryKeys: collapsedDirectoryKeys
            )
            for treeRow in treeRows {
                switch treeRow {
                case .directory(
                    let key,
                    let displayName,
                    let fullPath,
                    let depth,
                    let fileCount,
                    let isCollapsed
                ):
                    rows.append(
                        .directory(
                            key: key,
                            displayName: displayName,
                            fullPath: fullPath,
                            depth: depth,
                            fileCount: fileCount,
                            checkState: nil,
                            filePaths: [],
                            isCollapsed: isCollapsed,
                            actions: GitFileTreeBuilder.directoryActions(
                                for: entries,
                                directoryPath: fullPath,
                                staged: staged
                            )
                        )
                    )
                case .file(let entry, let displayName, let depth):
                    rows.append(.classicEntry(entry, staged: staged, displayName: displayName, depth: depth))
                }
            }
        } else {
            rows.append(contentsOf: entries.map { .classicEntry($0, staged: staged, displayName: $0.path, depth: 0) })
        }
    }

    public static func resolveBatchStagingToggle(
        rows: [GitChangesRow],
        selectedRowIndexes: IndexSet
    ) -> GitChangesBatchStagingAction? {
        var selectedUnified: [GitUnifiedChangeEntry] = []
        var selectedClassic: [(entry: GitStatusEntry, staged: Bool)] = []
        for row in selectedRowIndexes where rows.indices.contains(row) {
            switch rows[row] {
            case .entry(let entry, _, _):
                selectedUnified.append(entry)
            case .classicEntry(let entry, let staged, _, _):
                selectedClassic.append((entry, staged))
            case .header, .changesHeader, .lastTurnHeader, .stashesHeader, .directory, .lastTurnFile, .stash:
                break
            }
        }

        if !selectedUnified.isEmpty {
            let paths = selectedUnified.map(\.path)
            let state = GitFileTreeBuilder.aggregatedCheckState(for: selectedUnified)
            return state == .checked ? .unstage(paths) : .stage(paths)
        }
        if let first = selectedClassic.first {
            return first.staged ? .unstage([first.entry.path]) : .stage([first.entry.path])
        }
        return nil
    }
}

public enum GitChangesBatchStagingAction: Equatable, Sendable {
    case stage([String])
    case unstage([String])
}

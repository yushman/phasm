import Foundation

public enum GitBranchScope: String, Sendable, Equatable, Hashable {
    case recent
    case local
    case remote
}

public enum GitBranchSectionKind: String, Sendable, Equatable, Hashable {
    case recent
    case local
    case remote
}

public enum GitBranchRow: Sendable, Equatable {
    case section(
        key: String,
        kind: GitBranchSectionKind,
        title: String,
        count: Int,
        isCollapsed: Bool
    )
    case folder(
        key: String,
        scope: GitBranchScope,
        displayName: String,
        fullPath: String,
        depth: Int,
        leafCount: Int,
        isCollapsed: Bool
    )
    case branch(
        fullName: String,
        displayName: String,
        scope: GitBranchScope,
        depth: Int,
        isCurrent: Bool,
        matchRanges: [NSRange]
    )
    case createBranch(
        name: String,
        baseBranch: String?
    )
}

public enum GitBranchTreeBuilder {
    public static func matchRanges(in text: String, query: String) -> [NSRange] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let nsText = text as NSString
        var ranges: [NSRange] = []
        var searchLocation = 0
        let length = nsText.length
        while searchLocation < length {
            let searchRange = NSRange(location: searchLocation, length: length - searchLocation)
            let found = nsText.range(of: trimmed, options: [.caseInsensitive], range: searchRange)
            guard found.location != NSNotFound, found.length > 0 else { break }
            ranges.append(found)
            searchLocation = found.location + found.length
        }
        return ranges
    }

    public static func buildRows(
        localBranches: [String],
        remoteBranches: [String],
        recentBranches: [String],
        currentBranch: String?,
        query: String = "",
        collapsedKeys: Set<String> = [],
        recentLimit: Int = 5
    ) -> [GitBranchRow] {
        let uniqueLocal = deduplicated(localBranches)
        let uniqueRemote = deduplicated(remoteBranches).filter { name in
            name.contains("/") && !name.hasSuffix("/HEAD")
        }

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            return buildSearchRows(
                localBranches: uniqueLocal,
                remoteBranches: uniqueRemote,
                currentBranch: currentBranch,
                query: trimmedQuery
            )
        }

        var rows: [GitBranchRow] = []

        // 1. Recent section
        let localSet = Set(uniqueLocal)
        let limit = max(0, recentLimit)
        if limit > 0 {
            let recent = deduplicated(recentBranches)
                .filter { localSet.contains($0) }
                .prefix(limit)
            if !recent.isEmpty {
                let sectionKey = "section::recent"
                let isCollapsed = collapsedKeys.contains(sectionKey)
                rows.append(
                    .section(
                        key: sectionKey,
                        kind: .recent,
                        title: "Recent",
                        count: recent.count,
                        isCollapsed: isCollapsed
                    )
                )
                if !isCollapsed {
                    for name in recent {
                        rows.append(
                            .branch(
                                fullName: name,
                                displayName: name,
                                scope: .recent,
                                depth: 0,
                                isCurrent: name == currentBranch,
                                matchRanges: []
                            )
                        )
                    }
                }
            }
        }

        // 2. Local section
        if !uniqueLocal.isEmpty {
            let sectionKey = "section::local"
            let isCollapsed = collapsedKeys.contains(sectionKey)
            rows.append(
                .section(
                    key: sectionKey,
                    kind: .local,
                    title: "Local",
                    count: uniqueLocal.count,
                    isCollapsed: isCollapsed
                )
            )
            if !isCollapsed {
                let root = buildFolderTree(
                    items: uniqueLocal.map { (fullName: $0, relativePath: $0) },
                    fullPathPrefix: ""
                )
                emitChildren(
                    of: root,
                    scope: .local,
                    keyPrefix: "local",
                    depth: 0,
                    currentBranch: currentBranch,
                    collapsedKeys: collapsedKeys,
                    into: &rows
                )
            }
        }

        // 3. Remote section
        if !uniqueRemote.isEmpty {
            let sectionKey = "section::remote"
            let isCollapsed = collapsedKeys.contains(sectionKey)
            rows.append(
                .section(
                    key: sectionKey,
                    kind: .remote,
                    title: "Remote",
                    count: uniqueRemote.count,
                    isCollapsed: isCollapsed
                )
            )
            if !isCollapsed {
                var groupedByRemote: [String: [(fullName: String, relativePath: String)]] = [:]
                for fullName in uniqueRemote {
                    guard let slashIndex = fullName.firstIndex(of: "/") else { continue }
                    let remoteName = String(fullName[..<slashIndex])
                    let branchPath = String(fullName[fullName.index(after: slashIndex)...])
                    guard !remoteName.isEmpty, !branchPath.isEmpty else { continue }
                    groupedByRemote[remoteName, default: []].append((fullName: fullName, relativePath: branchPath))
                }

                let sortedRemotes = groupedByRemote.keys.sorted { lhs, rhs in
                    if lhs == "origin", rhs != "origin" { return true }
                    if rhs == "origin", lhs != "origin" { return false }
                    let cmp = lhs.localizedStandardCompare(rhs)
                    if cmp != .orderedSame { return cmp == .orderedAscending }
                    return lhs < rhs
                }

                for remoteName in sortedRemotes {
                    guard let items = groupedByRemote[remoteName] else { continue }
                    let remoteKey = "remote::\(remoteName)"
                    let remoteCollapsed = collapsedKeys.contains(remoteKey)
                    rows.append(
                        .folder(
                            key: remoteKey,
                            scope: .remote,
                            displayName: remoteName,
                            fullPath: remoteName,
                            depth: 0,
                            leafCount: items.count,
                            isCollapsed: remoteCollapsed
                        )
                    )
                    if !remoteCollapsed {
                        let remoteRoot = buildFolderTree(items: items, fullPathPrefix: remoteName)
                        emitChildren(
                            of: remoteRoot,
                            scope: .remote,
                            keyPrefix: "remote",
                            depth: 1,
                            currentBranch: nil,
                            collapsedKeys: collapsedKeys,
                            into: &rows
                        )
                    }
                }
            }
        }

        return rows
    }

    private static func buildSearchRows(
        localBranches: [String],
        remoteBranches: [String],
        currentBranch: String?,
        query: String
    ) -> [GitBranchRow] {
        var rows: [GitBranchRow] = []

        for name in sortNames(localBranches) {
            let ranges = matchRanges(in: name, query: query)
            guard !ranges.isEmpty else { continue }
            rows.append(
                .branch(
                    fullName: name,
                    displayName: name,
                    scope: .local,
                    depth: 0,
                    isCurrent: name == currentBranch,
                    matchRanges: ranges
                )
            )
        }

        for name in sortNames(remoteBranches) {
            let ranges = matchRanges(in: name, query: query)
            guard !ranges.isEmpty else { continue }
            rows.append(
                .branch(
                    fullName: name,
                    displayName: name,
                    scope: .remote,
                    depth: 0,
                    isCurrent: false,
                    matchRanges: ranges
                )
            )
        }

        if rows.isEmpty {
            return [.createBranch(name: query, baseBranch: currentBranch)]
        }

        return rows
    }

    private final class FolderNode {
        var name: String
        var fullPath: String
        var subfolders: [String: FolderNode] = [:]
        var leaves: [(displayName: String, fullName: String)] = []

        init(name: String, fullPath: String) {
            self.name = name
            self.fullPath = fullPath
        }

        var totalLeafCount: Int {
            leaves.count + subfolders.values.reduce(0) { $0 + $1.totalLeafCount }
        }

        func compacted() -> FolderNode {
            var displayName = name
            var node = self
            while node.leaves.isEmpty && node.subfolders.count == 1,
                  let onlyChild = node.subfolders.values.first
            {
                displayName = displayName.isEmpty ? onlyChild.name : "\(displayName)/\(onlyChild.name)"
                node = onlyChild
            }
            let result = FolderNode(name: displayName, fullPath: node.fullPath)
            result.subfolders = node.subfolders
            result.leaves = node.leaves
            return result
        }
    }

    private static func buildFolderTree(
        items: [(fullName: String, relativePath: String)],
        fullPathPrefix: String
    ) -> FolderNode {
        let root = FolderNode(name: "", fullPath: fullPathPrefix)
        for item in items {
            let components = item.relativePath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard let leafName = components.last else {
                root.leaves.append((displayName: item.relativePath, fullName: item.fullName))
                continue
            }
            if components.count == 1 {
                root.leaves.append((displayName: leafName, fullName: item.fullName))
            } else {
                var current = root
                var prefix = fullPathPrefix
                for dirName in components.dropLast() {
                    prefix = prefix.isEmpty ? dirName : "\(prefix)/\(dirName)"
                    if let existing = current.subfolders[dirName] {
                        current = existing
                    } else {
                        let child = FolderNode(name: dirName, fullPath: prefix)
                        current.subfolders[dirName] = child
                        current = child
                    }
                }
                current.leaves.append((displayName: leafName, fullName: item.fullName))
            }
        }
        return root
    }

    private static func emitChildren(
        of parent: FolderNode,
        scope: GitBranchScope,
        keyPrefix: String,
        depth: Int,
        currentBranch: String?,
        collapsedKeys: Set<String>,
        into rows: inout [GitBranchRow]
    ) {
        let sortedLeaves = parent.leaves.sorted { lhs, rhs in
            let cmp = lhs.displayName.localizedStandardCompare(rhs.displayName)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return lhs.fullName < rhs.fullName
        }
        for leaf in sortedLeaves {
            rows.append(
                .branch(
                    fullName: leaf.fullName,
                    displayName: leaf.displayName,
                    scope: scope,
                    depth: depth,
                    isCurrent: scope == .local && leaf.fullName == currentBranch,
                    matchRanges: []
                )
            )
        }

        let sortedFolders = parent.subfolders.values
            .map { $0.compacted() }
            .sorted { lhs, rhs in
                let cmp = lhs.name.localizedStandardCompare(rhs.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.fullPath < rhs.fullPath
            }
        for folder in sortedFolders {
            let key = "\(keyPrefix)::\(folder.fullPath)"
            let isCollapsed = collapsedKeys.contains(key)
            rows.append(
                .folder(
                    key: key,
                    scope: scope,
                    displayName: folder.name,
                    fullPath: folder.fullPath,
                    depth: depth,
                    leafCount: folder.totalLeafCount,
                    isCollapsed: isCollapsed
                )
            )
            if !isCollapsed {
                emitChildren(
                    of: folder,
                    scope: scope,
                    keyPrefix: keyPrefix,
                    depth: depth + 1,
                    currentBranch: currentBranch,
                    collapsedKeys: collapsedKeys,
                    into: &rows
                )
            }
        }
    }

    private static func deduplicated(_ names: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        result.reserveCapacity(names.count)
        for name in names {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    private static func sortNames(_ names: [String]) -> [String] {
        names.sorted { lhs, rhs in
            let cmp = lhs.localizedStandardCompare(rhs)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return lhs < rhs
        }
    }
}

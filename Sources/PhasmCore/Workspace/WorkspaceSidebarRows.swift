import Foundation

public struct WorkspaceRowSnapshot: Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let rootPath: String
    public let isActive: Bool
    public let isCollapsed: Bool
    public let hasChildren: Bool

    public init(
        id: UUID,
        name: String,
        rootPath: String,
        isActive: Bool,
        isCollapsed: Bool = false,
        hasChildren: Bool = false
    ) {
        self.id = id
        self.name = name
        self.rootPath = rootPath
        self.isActive = isActive
        self.isCollapsed = isCollapsed
        self.hasChildren = hasChildren
    }
}

public struct SidebarTreeGuideState: Sendable, Equatable {
    public let depth: Int
    public let isLastSibling: Bool
    public let ancestorContinuations: [Bool]

    public init(depth: Int, isLastSibling: Bool, ancestorContinuations: [Bool]) {
        self.depth = depth
        self.isLastSibling = isLastSibling
        self.ancestorContinuations = ancestorContinuations
    }
}

public struct WorktreeRowSnapshot: Sendable, Equatable {
    public let parentWorkspaceID: UUID
    public let workspaceID: UUID?
    public let rootPath: String
    public let displayName: String
    public let branch: String?
    public let dirtyCount: Int
    public let ahead: Int
    public let behind: Int
    public let isLocked: Bool
    public let isPrunable: Bool
    public let isActive: Bool

    public var isOpen: Bool { workspaceID != nil }
    public var rootURL: URL { URL(fileURLWithPath: rootPath, isDirectory: true) }

    public init(
        parentWorkspaceID: UUID,
        workspaceID: UUID? = nil,
        rootPath: String,
        displayName: String,
        branch: String? = nil,
        dirtyCount: Int = 0,
        ahead: Int = 0,
        behind: Int = 0,
        isLocked: Bool = false,
        isPrunable: Bool = false,
        isActive: Bool = false
    ) {
        self.parentWorkspaceID = parentWorkspaceID
        self.workspaceID = workspaceID
        self.rootPath = rootPath
        self.displayName = displayName
        self.branch = branch
        self.dirtyCount = dirtyCount
        self.ahead = ahead
        self.behind = behind
        self.isLocked = isLocked
        self.isPrunable = isPrunable
        self.isActive = isActive
    }
}

public struct WorktreeContextMenuModel: Sendable, Equatable {
    public let canOpenTerminal: Bool
    public let canLaunchAgent: Bool
    public let canMergeAndRemove: Bool
    public let mergeMenuTitle: String
    public let canRemove: Bool
    public let requiresForceRemovalConfirmation: Bool
    public let canRevealInFinder: Bool

    public init(worktree: WorktreeRowSnapshot, parentBranch: String?) {
        let trimmedBranch = worktree.branch?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasWorktreeBranch = trimmedBranch.map { !$0.isEmpty } ?? false
        let trimmedParentBranch = parentBranch?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasParentBranch = trimmedParentBranch.map { !$0.isEmpty && $0 != "HEAD" && $0 != "(detached)" } ?? false
        let isSameBranch = hasWorktreeBranch && hasParentBranch && trimmedBranch == trimmedParentBranch

        self.canOpenTerminal = !worktree.isPrunable
        self.canLaunchAgent = !worktree.isPrunable
        self.canMergeAndRemove = !worktree.isPrunable
            && hasWorktreeBranch
            && hasParentBranch
            && !isSameBranch
            && worktree.dirtyCount == 0
        if let parent = trimmedParentBranch, hasParentBranch {
            self.mergeMenuTitle = "Merge into \(parent) & Remove"
        } else {
            self.mergeMenuTitle = "Merge & Remove"
        }
        self.canRemove = true
        self.requiresForceRemovalConfirmation = worktree.dirtyCount > 0 || worktree.isLocked
        self.canRevealInFinder = !worktree.isPrunable
    }
}

public enum WorkspaceSidebarRow: Sendable, Equatable {
    case workspace(WorkspaceRowSnapshot)
    case worktree(WorktreeRowSnapshot)
    case terminal(TerminalWorkItem, isExpanded: Bool)
    case subagent(parentTabID: UUID, workspaceID: UUID, subagent: AgentSubagentState)
}

public enum WorkspaceSidebarBuilder {
    public static func canonicalPath(for url: URL) -> String {
        let standardized = url.standardizedFileURL
        if FileManager.default.fileExists(atPath: standardized.path) {
            return standardized.resolvingSymlinksInPath().path
        }

        var probe = standardized
        var missingComponents: [String] = []
        while !FileManager.default.fileExists(atPath: probe.path) {
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path {
                break
            }
            missingComponents.append(probe.lastPathComponent)
            probe = parent
        }

        var resolved = probe.resolvingSymlinksInPath()
        for component in missingComponents.reversed() {
            resolved.appendPathComponent(component)
        }
        return resolved.standardizedFileURL.path
    }

    public static func buildRows(
        workspaces: [WorkspaceContext],
        activeWorkspaceID: UUID?,
        terminalWorks: [TerminalWorkItem],
        showAgentStatus: Bool = false,
        collapsedTerminalTabIDs: Set<UUID> = [],
        worktreesByWorkspace: [UUID: [WorkspaceWorktreeSummary]] = [:],
        collapsedWorkspaceIDs: Set<UUID> = [],
        showNonAgentTerminals: Bool = true
    ) -> [WorkspaceSidebarRow] {
        var terminalsByWorkspace: [UUID: [TerminalWorkItem]] = [:]
        for item in terminalWorks {
            if !showNonAgentTerminals && !item.session.isAgentSession(showAgentStatus: showAgentStatus) {
                continue
            }
            terminalsByWorkspace[item.workspaceID, default: []].append(item)
        }

        let workspaceIDs = Set(workspaces.map(\.id))
        var topLevelWorkspaces: [WorkspaceContext] = []
        var linkedChildrenByParent: [UUID: [WorkspaceContext]] = [:]
        topLevelWorkspaces.reserveCapacity(workspaces.count)

        for workspace in workspaces {
            if let parentID = workspace.parentWorkspaceID, workspaceIDs.contains(parentID) {
                linkedChildrenByParent[parentID, default: []].append(workspace)
            } else {
                topLevelWorkspaces.append(workspace)
            }
        }

        func appendTerminals(for workspaceID: UUID, into rows: inout [WorkspaceSidebarRow]) {
            for item in terminalsByWorkspace[workspaceID] ?? [] {
                if item.session.agentState.shouldShowStatusChrome(agentControlEnabled: showAgentStatus) {
                    let subagents = item.session.agentState.subagents
                    let isExpanded = !subagents.isEmpty && !collapsedTerminalTabIDs.contains(item.tabID)
                    rows.append(.terminal(item, isExpanded: isExpanded))
                    if isExpanded {
                        for subagent in subagents {
                            rows.append(.subagent(parentTabID: item.tabID, workspaceID: item.workspaceID, subagent: subagent))
                        }
                    }
                } else {
                    rows.append(.terminal(item, isExpanded: false))
                }
            }
        }

        var rows: [WorkspaceSidebarRow] = []
        rows.reserveCapacity(workspaces.count + terminalWorks.count)

        for workspace in topLevelWorkspaces {
            var childRows: [WorkspaceSidebarRow] = []
            appendTerminals(for: workspace.id, into: &childRows)

            let linkedChildren = linkedChildrenByParent[workspace.id] ?? []
            var consumedChildIDs: Set<UUID> = []
            var seenResolvedPaths: Set<String> = [
                workspace.resolvedRootPath,
                canonicalPath(for: workspace.rootURL),
            ]

            for summary in worktreesByWorkspace[workspace.id] ?? [] {
                let resolvedSummaryPath = canonicalPath(for: summary.path)
                guard seenResolvedPaths.insert(resolvedSummaryPath).inserted else { continue }

                let openChild = linkedChildren.first { child in
                    !consumedChildIDs.contains(child.id)
                        && (child.resolvedRootPath == resolvedSummaryPath
                            || canonicalPath(for: child.rootURL) == resolvedSummaryPath
                            || child.rootURL.standardizedFileURL.path == summary.path.standardizedFileURL.path)
                }
                if let openChild {
                    consumedChildIDs.insert(openChild.id)
                }

                let worktreeSnapshot = WorktreeRowSnapshot(
                    parentWorkspaceID: workspace.id,
                    workspaceID: openChild?.id,
                    rootPath: openChild?.rootURL.path ?? summary.path.path,
                    displayName: summary.displayName,
                    branch: summary.branch,
                    dirtyCount: summary.dirtyCount,
                    ahead: summary.ahead,
                    behind: summary.behind,
                    isLocked: summary.isLocked,
                    isPrunable: summary.isPrunable,
                    isActive: openChild != nil && openChild?.id == activeWorkspaceID
                )
                childRows.append(.worktree(worktreeSnapshot))

                if let openChild {
                    appendTerminals(for: openChild.id, into: &childRows)
                }
            }

            for child in linkedChildren where !consumedChildIDs.contains(child.id) {
                let worktreeSnapshot = WorktreeRowSnapshot(
                    parentWorkspaceID: workspace.id,
                    workspaceID: child.id,
                    rootPath: child.rootURL.path,
                    displayName: child.name,
                    branch: nil,
                    dirtyCount: 0,
                    ahead: 0,
                    behind: 0,
                    isLocked: false,
                    isPrunable: false,
                    isActive: child.id == activeWorkspaceID
                )
                childRows.append(.worktree(worktreeSnapshot))
                appendTerminals(for: child.id, into: &childRows)
            }

            let hasChildren = !childRows.isEmpty
            let isCollapsed = collapsedWorkspaceIDs.contains(workspace.id)
            let snapshot = WorkspaceRowSnapshot(
                id: workspace.id,
                name: workspace.name,
                rootPath: workspace.rootURL.path,
                isActive: workspace.id == activeWorkspaceID,
                isCollapsed: isCollapsed,
                hasChildren: hasChildren
            )
            rows.append(.workspace(snapshot))
            if !isCollapsed {
                rows.append(contentsOf: childRows)
            }
        }

        return rows
    }

    public static func terminalLocationDetail(for item: TerminalWorkItem) -> String? {
        let folder = item.session.workingDirectory.lastPathComponent
        guard !folder.isEmpty, folder != "/", folder != item.workspaceName else {
            return nil
        }
        return folder
    }

    public static func selectedRowIndex(
        in rows: [WorkspaceSidebarRow],
        activeWorkspaceID: UUID?,
        activeTabID: UUID?
    ) -> Int? {
        guard let activeWorkspaceID else { return nil }

        if let activeTabID,
           let terminalIndex = rows.firstIndex(where: { row in
               if case .terminal(let item, _) = row {
                   return item.workspaceID == activeWorkspaceID && item.tabID == activeTabID
               }
               return false
           }) {
            return terminalIndex
        }

        return rows.firstIndex { row in
            switch row {
            case .workspace(let snapshot):
                return snapshot.id == activeWorkspaceID
            case .worktree(let snapshot):
                return snapshot.workspaceID == activeWorkspaceID
            case .terminal, .subagent:
                return false
            }
        }
    }

    public static func rowDepth(
        at index: Int,
        in rows: [WorkspaceSidebarRow]
    ) -> Int {
        guard rows.indices.contains(index) else { return 0 }
        switch rows[index] {
        case .workspace:
            return 0
        case .worktree:
            return 1
        case .terminal:
            return isNestedUnderWorktree(at: index, in: rows) ? 2 : 1
        case .subagent:
            return isNestedUnderWorktree(at: index, in: rows) ? 3 : 2
        }
    }

    public static func treeGuideState(
        at index: Int,
        in rows: [WorkspaceSidebarRow]
    ) -> SidebarTreeGuideState? {
        let depth = rowDepth(at: index, in: rows)
        guard depth > 0 else { return nil }

        func hasFollowingSibling(atDepth targetDepth: Int) -> Bool {
            var cursor = index + 1
            while cursor < rows.count {
                let candidateDepth = rowDepth(at: cursor, in: rows)
                if candidateDepth < targetDepth {
                    return false
                }
                if candidateDepth == targetDepth {
                    return true
                }
                cursor += 1
            }
            return false
        }

        var ancestorContinuations: [Bool] = []
        if depth > 1 {
            ancestorContinuations.reserveCapacity(depth - 1)
            for ancestorDepth in 1..<depth {
                ancestorContinuations.append(hasFollowingSibling(atDepth: ancestorDepth))
            }
        }
        let isLastSibling = !hasFollowingSibling(atDepth: depth)
        return SidebarTreeGuideState(
            depth: depth,
            isLastSibling: isLastSibling,
            ancestorContinuations: ancestorContinuations
        )
    }

    public static func isNestedUnderWorktree(
        at index: Int,
        in rows: [WorkspaceSidebarRow]
    ) -> Bool {
        guard rows.indices.contains(index) else { return false }
        switch rows[index] {
        case .terminal, .subagent:
            break
        case .workspace, .worktree:
            return false
        }

        var cursor = index - 1
        while cursor >= 0 {
            switch rows[cursor] {
            case .worktree:
                return true
            case .workspace:
                return false
            case .terminal, .subagent:
                cursor -= 1
            }
        }
        return false
    }

    public static func isInActiveWorkspace(
        at index: Int,
        in rows: [WorkspaceSidebarRow],
        activeWorkspaceID: UUID?
    ) -> Bool {
        guard let activeWorkspaceID, rows.indices.contains(index) else { return false }

        var blockStart = index
        while blockStart >= 0 {
            if case .workspace = rows[blockStart] {
                break
            }
            blockStart -= 1
        }
        guard blockStart >= 0 else { return false }

        var blockEnd = blockStart
        while blockEnd + 1 < rows.count {
            if case .workspace = rows[blockEnd + 1] {
                break
            }
            blockEnd += 1
        }

        for cursor in blockStart...blockEnd {
            switch rows[cursor] {
            case .workspace(let snapshot):
                if snapshot.id == activeWorkspaceID {
                    return true
                }
            case .worktree(let snapshot):
                if snapshot.workspaceID == activeWorkspaceID {
                    return true
                }
            case .terminal(let item, _):
                if item.workspaceID == activeWorkspaceID {
                    return true
                }
            case .subagent(_, let workspaceID, _):
                if workspaceID == activeWorkspaceID {
                    return true
                }
            }
        }
        return false
    }
}

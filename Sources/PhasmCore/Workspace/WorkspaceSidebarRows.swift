import Foundation

public struct WorkspaceRowSnapshot: Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let rootPath: String
    public let isActive: Bool

    public init(id: UUID, name: String, rootPath: String, isActive: Bool) {
        self.id = id
        self.name = name
        self.rootPath = rootPath
        self.isActive = isActive
    }
}

public enum WorkspaceSidebarRow: Sendable, Equatable {
    case workspace(WorkspaceRowSnapshot)
    case terminal(TerminalWorkItem, isExpanded: Bool)
    case subagent(parentTabID: UUID, workspaceID: UUID, subagent: AgentSubagentState)
}

public enum WorkspaceSidebarBuilder {
    public static func buildRows(
        workspaces: [WorkspaceContext],
        activeWorkspaceID: UUID?,
        terminalWorks: [TerminalWorkItem],
        showAgentStatus: Bool = false,
        collapsedTerminalTabIDs: Set<UUID> = []
    ) -> [WorkspaceSidebarRow] {
        var terminalsByWorkspace: [UUID: [TerminalWorkItem]] = [:]
        for item in terminalWorks {
            terminalsByWorkspace[item.workspaceID, default: []].append(item)
        }

        var rows: [WorkspaceSidebarRow] = []
        rows.reserveCapacity(workspaces.count + terminalWorks.count)

        for workspace in workspaces {
            let snapshot = WorkspaceRowSnapshot(
                id: workspace.id,
                name: workspace.name,
                rootPath: workspace.rootURL.path,
                isActive: workspace.id == activeWorkspaceID
            )
            rows.append(.workspace(snapshot))

            for item in terminalsByWorkspace[workspace.id] ?? [] {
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
            if case .workspace(let snapshot) = row {
                return snapshot.id == activeWorkspaceID
            }
            return false
        }
    }
}

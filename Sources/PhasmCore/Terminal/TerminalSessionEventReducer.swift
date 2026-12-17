import Foundation

public enum TerminalSessionEventReducer {
    @discardableResult
    public static func updateTitle(
        tabID: UUID,
        title: String,
        in appState: inout AppWorkspaceState
    ) -> Bool {
        var didChange = false
        updateTabAcrossWorkspaces(tabID: tabID, in: &appState) { context in
            _ = context.updateTerminalSession(tabID: tabID) { session in
                if session.title != title {
                    session.title = title
                    didChange = true
                }
            }
        }
        return didChange
    }

    @discardableResult
    public static func updateDirectory(
        tabID: UUID,
        url: URL,
        in appState: inout AppWorkspaceState
    ) -> Bool {
        let normalized = url.standardizedFileURL
        var didChange = false
        updateTabAcrossWorkspaces(tabID: tabID, in: &appState) { context in
            _ = context.updateTerminalSession(tabID: tabID) { session in
                if session.workingDirectory != normalized {
                    session.workingDirectory = normalized
                    didChange = true
                }
            }
        }
        return didChange
    }

    @discardableResult
    public static func markBell(
        tabID: UUID,
        in appState: inout AppWorkspaceState
    ) -> Bool {
        var didChange = false
        updateTabAcrossWorkspaces(tabID: tabID, in: &appState) { context in
            _ = context.updateTerminalSession(tabID: tabID) { session in
                if session.activity != .bell {
                    session.activity = .bell
                    didChange = true
                }
            }
        }
        return didChange
    }

    @discardableResult
    public static func clearBell(
        tabID: UUID,
        in appState: inout AppWorkspaceState
    ) -> Bool {
        var didChange = false
        updateTabAcrossWorkspaces(tabID: tabID, in: &appState) { context in
            _ = context.updateTerminalSession(tabID: tabID) { session in
                if session.activity == .bell {
                    session.activity = .idle
                    didChange = true
                }
            }
        }
        return didChange
    }

    @discardableResult
    public static func updateActivity(
        tabID: UUID,
        activity: TerminalActivityState,
        in appState: inout AppWorkspaceState
    ) -> Bool {
        var didChange = false
        updateTabAcrossWorkspaces(tabID: tabID, in: &appState) { context in
            _ = context.updateTerminalSession(tabID: tabID) { session in
                if session.activity != .bell, session.activity != activity {
                    session.activity = activity
                    didChange = true
                }
            }
        }
        return didChange
    }

    @discardableResult
    public static func updateCommandFinished(
        tabID: UUID,
        exitCode: Int?,
        durationNanos: UInt64,
        in appState: inout AppWorkspaceState
    ) -> Bool {
        var found = false
        updateTabAcrossWorkspaces(tabID: tabID, in: &appState) { context in
            found = context.updateTerminalSession(tabID: tabID) { session in
                session.lastExitCode = exitCode
                session.lastCommandDurationNanos = durationNanos
                if session.activity != .bell {
                    session.activity = .idle
                }
                if session.persistedInitialCommand == nil {
                    session.agentState = AgentSessionState()
                    session.externalSessionID = nil
                    session.externalAgentKind = nil
                }
            }
        }
        return found
    }

    private static func updateTabAcrossWorkspaces(
        tabID: UUID,
        in appState: inout AppWorkspaceState,
        _ operation: (inout WorkspaceContext) -> Void
    ) {
        guard let wsIndex = appState.workspaces.firstIndex(where: { $0.mainPaneRoot.tab(withID: tabID) != nil }) else {
            return
        }
        operation(&appState.workspaces[wsIndex])
    }
}

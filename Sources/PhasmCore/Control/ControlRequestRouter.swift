import Foundation

@MainActor
public protocol ControlRequestWindowTarget: AnyObject {
    func containsTerminalSession(id sessionID: UUID) -> Bool
    func containsWorkspace(containingFileURL fileURL: URL) -> Bool
    func terminalLocation(forSessionID sessionID: UUID) -> (workspaceID: UUID, tabID: UUID)?
    func handleControlEvent(_ event: ControlAgentEvent) -> Bool
    func handleControlOpen(path: String, line: Int?, column: Int?, sessionID: UUID?) -> ControlResponse
    func handleControlDiff(path: String, sessionID: UUID?) -> ControlResponse
}

public struct AgentStatusTransition: Sendable, Equatable {
    public let workspaceID: UUID
    public let tabID: UUID
    public let previousStatus: AgentSessionStatus
    public let newStatus: AgentSessionStatus

    public init(
        workspaceID: UUID,
        tabID: UUID,
        previousStatus: AgentSessionStatus,
        newStatus: AgentSessionStatus
    ) {
        self.workspaceID = workspaceID
        self.tabID = tabID
        self.previousStatus = previousStatus
        self.newStatus = newStatus
    }
}

public struct AgentStatusNotification: Sendable, Equatable {
    public let title: String
    public let body: String?
    public let workspaceID: UUID
    public let tabID: UUID

    public init(title: String, body: String?, workspaceID: UUID, tabID: UUID) {
        self.title = title
        self.body = body
        self.workspaceID = workspaceID
        self.tabID = tabID
    }
}

public struct ControlDiffResult: Sendable, Equatable {
    public let response: ControlResponse
    public let workspaceID: UUID?
    public let createdTab: MainTabItem?

    public init(response: ControlResponse, workspaceID: UUID? = nil, createdTab: MainTabItem? = nil) {
        self.response = response
        self.workspaceID = workspaceID
        self.createdTab = createdTab
    }
}

public enum ControlRequestRouter {
    @MainActor
    public static func resolveTargetWindow<Window: ControlRequestWindowTarget>(
        sessionID: UUID?,
        fileURL: URL,
        windows: [Window],
        activeWindow: Window?
    ) -> Window? {
        if let sessionID,
           let owner = windows.first(where: { $0.containsTerminalSession(id: sessionID) }) {
            return owner
        }
        if let activeWindow, activeWindow.containsWorkspace(containingFileURL: fileURL) {
            return activeWindow
        }
        if let owner = windows.first(where: { $0.containsWorkspace(containingFileURL: fileURL) }) {
            return owner
        }
        return activeWindow
    }

    @MainActor
    public static func handleRequest<Window: ControlRequestWindowTarget>(
        _ request: ControlRequest,
        windows: [Window],
        activeWindow: Window?,
        ensureActiveWindow: () -> Window,
        postNotification: (_ title: String, _ body: String?, _ workspaceID: UUID?, _ tabID: UUID?) -> Void
    ) -> ControlResponse {
        switch request {
        case .event(let event):
            if let sessionID = event.sessionID {
                if let owner = windows.first(where: { $0.containsTerminalSession(id: sessionID) }),
                   owner.handleControlEvent(event) {
                    return .success
                }
                return .failure("unknown session_id")
            }
            if event.cwd != nil {
                var ordered: [Window] = []
                if let activeWindow {
                    ordered.append(activeWindow)
                }
                for controller in windows where !ordered.contains(where: { $0 === controller }) {
                    ordered.append(controller)
                }
                for controller in ordered where controller.handleControlEvent(event) {
                    return .success
                }
            }
            return .failure("unknown session_id")

        case .open(let path, let line, let column, let sessionID):
            let fileURL = URL(fileURLWithPath: path).standardizedFileURL
            let target = resolveTargetWindow(
                sessionID: sessionID,
                fileURL: fileURL,
                windows: windows,
                activeWindow: activeWindow
            ) ?? ensureActiveWindow()
            return target.handleControlOpen(path: path, line: line, column: column, sessionID: sessionID)

        case .diff(let path, let sessionID):
            let fileURL = URL(fileURLWithPath: path).standardizedFileURL
            let target = resolveTargetWindow(
                sessionID: sessionID,
                fileURL: fileURL,
                windows: windows,
                activeWindow: activeWindow
            ) ?? ensureActiveWindow()
            return target.handleControlDiff(path: path, sessionID: sessionID)

        case .notify(let sessionID, let title, let body):
            var workspaceID: UUID?
            var tabID: UUID?
            if let sessionID {
                for controller in windows {
                    if let match = controller.terminalLocation(forSessionID: sessionID) {
                        workspaceID = match.workspaceID
                        tabID = match.tabID
                        break
                    }
                }
            }
            postNotification(title, body, workspaceID, tabID)
            return .success
        }
    }

    public static func applyControlEvent(
        _ event: ControlAgentEvent,
        to appState: inout AppWorkspaceState,
        isTerminating: Bool = false
    ) -> AgentStatusTransition? {
        guard !isTerminating else {
            return nil
        }
        let transition: (workspaceID: UUID, tabID: UUID, previousStatus: AgentSessionStatus, newStatus: AgentSessionStatus)?
        if let sessionID = event.sessionID {
            transition = appState.applyAgentEvent(event, matchingSessionID: sessionID)
        } else if let cwd = event.cwd {
            transition = appState.applyAgentEvent(
                event,
                matchingCWD: cwd,
                preferredAgentHint: event.externalAgentKind?.rawValue ?? "codex"
            )
        } else {
            transition = nil
        }
        guard let transition else {
            return nil
        }
        return AgentStatusTransition(
            workspaceID: transition.workspaceID,
            tabID: transition.tabID,
            previousStatus: transition.previousStatus,
            newStatus: transition.newStatus
        )
    }

    public static func applyProgramStatus(
        _ report: ProgramStatusReport,
        tabID: UUID,
        to appState: inout AppWorkspaceState,
        isTerminating: Bool = false
    ) -> AgentStatusTransition? {
        guard !isTerminating else {
            return nil
        }
        guard let transition = appState.applyProgramStatus(report, matchingSessionID: tabID) else {
            return nil
        }
        return AgentStatusTransition(
            workspaceID: transition.workspaceID,
            tabID: transition.tabID,
            previousStatus: transition.previousStatus,
            newStatus: transition.newStatus
        )
    }

    public static func agentStatusNotificationIfNeeded(
        transition: AgentStatusTransition,
        in appState: AppWorkspaceState,
        isAppActive: Bool,
        isWindowKey: Bool
    ) -> AgentStatusNotification? {
        let isFocused = isAppActive
            && isWindowKey
            && appState.activeWorkspaceID == transition.workspaceID
            && appState.activeWorkspace?.activeTab?.id == transition.tabID

        guard !isFocused,
              transition.previousStatus != transition.newStatus else {
            return nil
        }

        let work = appState.allTerminalWorks().first { $0.tabID == transition.tabID }
        let terminalTitle = work?.session.title ?? "Agent"
        guard let content = work?.session.agentState.notificationContent(terminalTitle: terminalTitle) else {
            return nil
        }
        return AgentStatusNotification(
            title: content.title,
            body: content.body,
            workspaceID: transition.workspaceID,
            tabID: transition.tabID
        )
    }

    public static func applyControlOpen(
        path: String,
        line: Int?,
        column: Int?,
        sessionID: UUID?,
        to appState: inout AppWorkspaceState
    ) -> ControlResponse {
        let fileURL = URL(fileURLWithPath: path).standardizedFileURL
        guard let workspaceID = TerminalControlEnvironment.resolveWorkspaceID(
            forFileURL: fileURL,
            sessionID: sessionID,
            in: appState
        ) else {
            return .failure("no workspace available")
        }
        appState.selectWorkspace(id: workspaceID)
        appState.updateWorkspace(id: workspaceID) { context in
            _ = context.openFile(fileURL, line: line, column: column)
        }
        return .success
    }

    public static func applyControlDiff(
        path: String,
        sessionID: UUID?,
        to appState: inout AppWorkspaceState
    ) -> ControlDiffResult {
        let fileURL = URL(fileURLWithPath: path).standardizedFileURL
        guard let workspaceID = TerminalControlEnvironment.resolveWorkspaceID(
            forFileURL: fileURL,
            sessionID: sessionID,
            in: appState
        ) else {
            return ControlDiffResult(response: .failure("no workspace available"))
        }
        appState.selectWorkspace(id: workspaceID)
        var createdTab: MainTabItem?
        appState.updateWorkspace(id: workspaceID) { context in
            createdTab = context.openDiff(fileURL, staged: false)
        }
        return ControlDiffResult(
            response: .success,
            workspaceID: workspaceID,
            createdTab: createdTab
        )
    }

    public static func nextAttentionTarget(
        in appState: AppWorkspaceState,
        includeHookStatuses: Bool
    ) -> (workspaceID: UUID, tabID: UUID)? {
        let currentTabID = appState.activeWorkspace?.activeTab?.id
        guard let next = appState.nextAttentionTerminal(
            after: currentTabID,
            includeHookStatuses: includeHookStatuses
        ) else {
            return nil
        }
        return (next.workspaceID, next.tabID)
    }
}

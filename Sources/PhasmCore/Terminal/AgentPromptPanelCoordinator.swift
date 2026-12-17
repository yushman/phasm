import Foundation

public struct PromptSubmissionResult: Sendable, Equatable {
    public let leafID: UUID
    public let text: String
    public let shouldSendEnter: Bool

    public init(leafID: UUID, text: String, shouldSendEnter: Bool) {
        self.leafID = leafID
        self.text = text
        self.shouldSendEnter = shouldSendEnter
    }
}

@MainActor
public final class AgentPromptPanelCoordinator {
    public typealias ListSessions = @Sendable (AgentResumeKind, AgentPreset?, String?, Bool) -> [AgentDiscoveredSession]
    public typealias LoadThread = @Sendable (AgentResumeKind, String, URL?, AgentPreset?, URL?) -> [AgentThreadMessage]
    public typealias IsAgySubagentSession = @Sendable (String, AgentPreset?) -> Bool
    public typealias LoadCapabilities = @Sendable (AgentResumeKind, AgentPreset?, URL?, URL?, String?) -> AgentCapabilitiesSnapshot

    private let listSessionsOp: ListSessions
    private let loadThreadOp: LoadThread
    private let isAgySubagentSessionOp: IsAgySubagentSession
    private let loadCapabilitiesOp: LoadCapabilities

    private var sessionsLoadTask: Task<Void, Never>?
    private var activeThreadLoadTask: Task<Void, Never>?
    private var detailThreadLoadTask: Task<Void, Never>?
    private var capabilitiesLoadTask: Task<Void, Never>?

    public private(set) var loadedActiveThreadSessionID: String?

    public init(
        listSessions: @escaping ListSessions = { agentKind, preset, cwd, includeAll in
            AgentSessionDiscovery.listSessions(
                agentKind: agentKind,
                preset: preset,
                currentWorkingDirectory: cwd,
                includeAllProjects: includeAll
            )
        },
        loadThread: @escaping LoadThread = { agentKind, sessionID, sourcePath, preset, cwdURL in
            AgentSessionThreadLoader.loadThread(
                agentKind: agentKind,
                sessionID: sessionID,
                sourcePath: sourcePath,
                preset: preset,
                currentWorkingDirectory: cwdURL
            )
        },
        isAgySubagentSession: @escaping IsAgySubagentSession = { sessionID, preset in
            AgentSessionThreadLoader.isAgySubagentSession(
                sessionID: sessionID,
                preset: preset
            )
        },
        loadCapabilities: @escaping LoadCapabilities = { agentKind, preset, cwdURL, repoRoot, externalSessionID in
            AgentCapabilitiesLoader.load(
                agentKind: agentKind,
                preset: preset,
                workingDirectory: cwdURL,
                repositoryRoot: repoRoot,
                externalSessionID: externalSessionID
            )
        }
    ) {
        self.listSessionsOp = listSessions
        self.loadThreadOp = loadThread
        self.isAgySubagentSessionOp = isAgySubagentSession
        self.loadCapabilitiesOp = loadCapabilities
    }

    deinit {
        sessionsLoadTask?.cancel()
        activeThreadLoadTask?.cancel()
        detailThreadLoadTask?.cancel()
        capabilitiesLoadTask?.cancel()
    }

    public func cancelAllTasks() {
        sessionsLoadTask?.cancel()
        sessionsLoadTask = nil
        activeThreadLoadTask?.cancel()
        activeThreadLoadTask = nil
        detailThreadLoadTask?.cancel()
        detailThreadLoadTask = nil
        capabilitiesLoadTask?.cancel()
        capabilitiesLoadTask = nil
    }

    public func cancelSessionsAndDetailTasks() {
        sessionsLoadTask?.cancel()
        sessionsLoadTask = nil
        detailThreadLoadTask?.cancel()
        detailThreadLoadTask = nil
    }

    public func reset() {
        loadedActiveThreadSessionID = nil
        cancelAllTasks()
    }

    public func loadSessions(
        agentKind: AgentResumeKind?,
        preset: AgentPreset?,
        workingDirectory: String?,
        includeAllProjects: Bool,
        onLoading: (Bool) -> Void,
        onLoaded: @escaping ([AgentDiscoveredSession]) -> Void
    ) {
        sessionsLoadTask?.cancel()
        sessionsLoadTask = nil

        guard let agentKind else {
            onLoaded([])
            return
        }

        onLoading(true)
        let listSessions = listSessionsOp
        sessionsLoadTask = Task {
            let sessions = await Task.detached(priority: .userInitiated) {
                listSessions(agentKind, preset, workingDirectory, includeAllProjects)
            }.value
            guard !Task.isCancelled else { return }
            onLoaded(sessions)
        }
    }

    public func loadActiveThread(
        agentKind: AgentResumeKind?,
        externalSessionID: String?,
        preset: AgentPreset?,
        workingDirectory: URL?,
        hasExistingMessages: @escaping () -> Bool,
        onLoading: @escaping (Bool) -> Void,
        onLoaded: @escaping ([AgentThreadMessage], String?) -> Void
    ) {
        activeThreadLoadTask?.cancel()
        activeThreadLoadTask = nil

        guard let agentKind,
              let sessionID = externalSessionID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !sessionID.isEmpty
        else {
            loadedActiveThreadSessionID = nil
            onLoaded([], nil)
            return
        }

        let existingLoadedSessionID = loadedActiveThreadSessionID
        let shouldShowLoading = !hasExistingMessages()
            || (agentKind != .agy && sessionID != existingLoadedSessionID)
        if shouldShowLoading {
            onLoading(true)
        }

        let loadThread = loadThreadOp
        let isAgySubagent = isAgySubagentSessionOp

        activeThreadLoadTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> (resolvedSessionID: String, messages: [AgentThreadMessage], isSubagentOnly: Bool) in
                if agentKind == .agy, isAgySubagent(sessionID, preset) {
                    if let fallbackSessionID = existingLoadedSessionID,
                       fallbackSessionID != sessionID,
                       !isAgySubagent(fallbackSessionID, preset)
                    {
                        let fallbackMessages = loadThread(
                            agentKind,
                            fallbackSessionID,
                            nil,
                            preset,
                            workingDirectory
                        )
                        return (fallbackSessionID, fallbackMessages, false)
                    }
                    return (sessionID, [], true)
                }
                let messages = loadThread(
                    agentKind,
                    sessionID,
                    nil,
                    preset,
                    workingDirectory
                )
                return (sessionID, messages, false)
            }.value
            guard !Task.isCancelled, let self else { return }
            if result.isSubagentOnly {
                onLoading(false)
                return
            }
            if result.messages.isEmpty,
               result.resolvedSessionID == self.loadedActiveThreadSessionID,
               hasExistingMessages()
            {
                onLoading(false)
                return
            }
            self.loadedActiveThreadSessionID = result.resolvedSessionID
            onLoaded(result.messages, result.resolvedSessionID)
        }
    }

    public func loadDetailThread(
        for session: AgentDiscoveredSession,
        preset: AgentPreset?,
        workingDirectory: URL?,
        onLoading: (Bool) -> Void,
        onLoaded: @escaping ([AgentThreadMessage]) -> Void
    ) {
        detailThreadLoadTask?.cancel()
        detailThreadLoadTask = nil

        let agentKind = session.agentKind
        let sessionID = session.id
        let sourcePath = session.sourcePath
        onLoading(true)

        let loadThread = loadThreadOp
        detailThreadLoadTask = Task {
            let messages = await Task.detached(priority: .userInitiated) {
                loadThread(agentKind, sessionID, sourcePath, preset, workingDirectory)
            }.value
            guard !Task.isCancelled else { return }
            onLoaded(messages)
        }
    }

    public func loadCapabilities(
        agentKind: AgentResumeKind?,
        preset: AgentPreset?,
        workingDirectory: URL?,
        repositoryRoot: URL?,
        externalSessionID: String?,
        onLoading: (Bool) -> Void,
        onLoaded: @escaping (AgentCapabilitiesSnapshot) -> Void
    ) {
        capabilitiesLoadTask?.cancel()
        capabilitiesLoadTask = nil

        guard let agentKind else {
            onLoaded(.empty)
            return
        }

        onLoading(true)
        let loadCaps = loadCapabilitiesOp
        capabilitiesLoadTask = Task {
            let snapshot = await Task.detached(priority: .userInitiated) {
                loadCaps(agentKind, preset, workingDirectory, repositoryRoot, externalSessionID)
            }.value
            guard !Task.isCancelled else { return }
            onLoaded(snapshot)
        }
    }

    public static func submitPrompt(
        _ rawText: String,
        leafID: UUID?,
        sendEnter: Bool,
        promptState: inout TerminalPromptState
    ) -> PromptSubmissionResult? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let leafID else {
            return nil
        }
        promptState.recordSubmission(trimmed, for: leafID)
        return PromptSubmissionResult(
            leafID: leafID,
            text: trimmed,
            shouldSendEnter: sendEnter
        )
    }
}

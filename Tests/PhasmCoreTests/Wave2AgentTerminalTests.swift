import Foundation
import Testing
@testable import PhasmCore

@MainActor
private final class MockControlWindow: ControlRequestWindowTarget {
    let id = UUID()
    var sessionIDs: Set<UUID> = []
    var workspaceRoots: [URL] = []
    var terminalLocations: [UUID: (workspaceID: UUID, tabID: UUID)] = [:]
    var acceptEvent = true
    var receivedEvents: [ControlAgentEvent] = []
    var receivedOpens: [(path: String, line: Int?, column: Int?, sessionID: UUID?)] = []
    var receivedDiffs: [(path: String, sessionID: UUID?)] = []

    func containsTerminalSession(id sessionID: UUID) -> Bool {
        sessionIDs.contains(sessionID)
    }

    func containsWorkspace(containingFileURL fileURL: URL) -> Bool {
        let resolved = fileURL.standardizedFileURL.path
        return workspaceRoots.contains { root in
            let rootPath = root.standardizedFileURL.path
            let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            return resolved == rootPath || resolved.hasPrefix(prefix)
        }
    }

    func terminalLocation(forSessionID sessionID: UUID) -> (workspaceID: UUID, tabID: UUID)? {
        terminalLocations[sessionID]
    }

    func handleControlEvent(_ event: ControlAgentEvent) -> Bool {
        receivedEvents.append(event)
        return acceptEvent
    }

    func handleControlOpen(path: String, line: Int?, column: Int?, sessionID: UUID?) -> ControlResponse {
        receivedOpens.append((path, line, column, sessionID))
        return .success
    }

    func handleControlDiff(path: String, sessionID: UUID?) -> ControlResponse {
        receivedDiffs.append((path, sessionID))
        return .success
    }
}

@Suite("Wave 2 Agent Sessions, Terminal Routing & Control/OSC 7501")
struct Wave2AgentTerminalTests {
    private func waitUntil(
        timeoutNanoseconds: UInt64 = 2_000_000_000,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        let start = DispatchTime.now().uptimeNanoseconds
        while DispatchTime.now().uptimeNanoseconds - start < timeoutNanoseconds {
            if await MainActor.run(body: condition) {
                return true
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return await MainActor.run(body: condition)
    }

    private func makeWorkspaceStateWithTerminal(
        rootURL: URL = URL(fileURLWithPath: "/tmp/repo", isDirectory: true),
        sessionTitle: String = "Claude Code",
        persistedInitialCommand: String? = "claude"
    ) -> (state: AppWorkspaceState, workspaceID: UUID, tabID: UUID, sessionID: UUID) {
        var workspace = WorkspaceContext(rootURL: rootURL)
        let session = TerminalSession(
            title: sessionTitle,
            workingDirectory: rootURL,
            foregroundProcess: sessionTitle,
            activity: .running,
            initialCommand: persistedInitialCommand,
            persistedInitialCommand: persistedInitialCommand
        )
        let tab = workspace.openTerminal(session)
        let state = AppWorkspaceState(workspaces: [workspace], activeWorkspaceID: workspace.id)
        return (state, workspace.id, tab.id, session.id)
    }

    @Test("ControlRequestRouter resolves target window and routes event, open, diff, and notify")
    @MainActor
    func controlRequestRouterMultiWindowRouting() {
        let win1 = MockControlWindow()
        let win2 = MockControlWindow()
        let sessionID = UUID()
        let wsID = UUID()
        let tabID = UUID()
        win1.workspaceRoots = [URL(fileURLWithPath: "/tmp/proj-a", isDirectory: true)]
        win2.workspaceRoots = [URL(fileURLWithPath: "/tmp/proj-b", isDirectory: true)]
        win2.sessionIDs = [sessionID]
        win2.terminalLocations[sessionID] = (wsID, tabID)

        let openTarget = ControlRequestRouter.resolveTargetWindow(
            sessionID: nil,
            fileURL: URL(fileURLWithPath: "/tmp/proj-b/file.swift"),
            windows: [win1, win2],
            activeWindow: win1
        )
        #expect(openTarget === win2)

        let sessionTarget = ControlRequestRouter.resolveTargetWindow(
            sessionID: sessionID,
            fileURL: URL(fileURLWithPath: "/tmp/proj-a/file.swift"),
            windows: [win1, win2],
            activeWindow: win1
        )
        #expect(sessionTarget === win2)

        var notifications: [(String, String?, UUID?, UUID?)] = []
        let notifyResp = ControlRequestRouter.handleRequest(
            .notify(sessionID: sessionID, title: "Done", body: "Finished"),
            windows: [win1, win2],
            activeWindow: win1,
            ensureActiveWindow: { win1 },
            postNotification: { title, body, workspaceID, tID in
                notifications.append((title, body, workspaceID, tID))
            }
        )
        #expect(notifyResp == .success)
        #expect(notifications.count == 1)
        #expect(notifications[0].0 == "Done")
        #expect(notifications[0].1 == "Finished")
        #expect(notifications[0].2 == wsID)
        #expect(notifications[0].3 == tabID)

        let unknownEventResp = ControlRequestRouter.handleRequest(
            .event(ControlAgentEvent(sessionID: UUID(), event: .taskStart)),
            windows: [win1, win2],
            activeWindow: win1,
            ensureActiveWindow: { win1 },
            postNotification: { _, _, _, _ in }
        )
        #expect(unknownEventResp == .failure("unknown session_id"))

        let knownEventResp = ControlRequestRouter.handleRequest(
            .event(ControlAgentEvent(sessionID: sessionID, event: .taskStart)),
            windows: [win1, win2],
            activeWindow: win1,
            ensureActiveWindow: { win1 },
            postNotification: { _, _, _, _ in }
        )
        #expect(knownEventResp == .success)
        #expect(win2.receivedEvents.count == 1)

        let openResp = ControlRequestRouter.handleRequest(
            .open(path: "/tmp/proj-b/main.swift", line: 12, column: 4, sessionID: nil),
            windows: [win1, win2],
            activeWindow: win1,
            ensureActiveWindow: { win1 },
            postNotification: { _, _, _, _ in }
        )
        #expect(openResp == .success)
        #expect(win2.receivedOpens.count == 1)
        #expect(win2.receivedOpens[0].line == 12)

        let diffResp = ControlRequestRouter.handleRequest(
            .diff(path: "/tmp/proj-a/diff.swift", sessionID: nil),
            windows: [win1, win2],
            activeWindow: win1,
            ensureActiveWindow: { win1 },
            postNotification: { _, _, _, _ in }
        )
        #expect(diffResp == .success)
        #expect(win1.receivedDiffs.count == 1)
    }

    @Test("ControlRequestRouter handles OSC 7501, hook events, notification gating, and attention jump")
    func controlRequestRouterOSC7501AndNotificationGating() {
        var fixture = makeWorkspaceStateWithTerminal()
        let report = ProgramStatusReport(
            state: .blocked,
            blockKind: .permission,
            title: "Allow tool?",
            message: "Needs approval"
        )
        let transition = ControlRequestRouter.applyProgramStatus(
            report,
            tabID: fixture.tabID,
            to: &fixture.state,
            isTerminating: false
        )
        #expect(transition != nil)
        #expect(transition?.newStatus == .needsInput)

        let focusedNotification = ControlRequestRouter.agentStatusNotificationIfNeeded(
            transition: transition!,
            in: fixture.state,
            isAppActive: true,
            isWindowKey: true
        )
        #expect(focusedNotification == nil)

        let unfocusedNotification = ControlRequestRouter.agentStatusNotificationIfNeeded(
            transition: transition!,
            in: fixture.state,
            isAppActive: false,
            isWindowKey: false
        )
        #expect(unfocusedNotification != nil)
        #expect(unfocusedNotification?.workspaceID == fixture.workspaceID)
        #expect(unfocusedNotification?.tabID == fixture.tabID)

        let terminatingTransition = ControlRequestRouter.applyProgramStatus(
            ProgramStatusReport(state: .done),
            tabID: fixture.tabID,
            to: &fixture.state,
            isTerminating: true
        )
        #expect(terminatingTransition == nil)

        var ws2 = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/repo-2", isDirectory: true))
        let secondSession = TerminalSession(
            title: "Second",
            workingDirectory: ws2.rootURL,
            foregroundProcess: "claude",
            activity: .running
        )
        let secondTab = ws2.openTerminal(secondSession)
        fixture.state.workspaces.append(ws2)

        _ = ControlRequestRouter.applyProgramStatus(
            ProgramStatusReport(state: .done, message: "All set"),
            tabID: secondTab.id,
            to: &fixture.state
        )

        let next = ControlRequestRouter.nextAttentionTarget(
            in: fixture.state,
            includeHookStatuses: false
        )
        #expect(next?.workspaceID == ws2.id)
        #expect(next?.tabID == secondTab.id)
    }

    @Test("ControlRequestRouter applies open and diff commands to workspace state")
    func controlRequestRouterOpenAndDiff() {
        var fixture = makeWorkspaceStateWithTerminal()
        let openResponse = ControlRequestRouter.applyControlOpen(
            path: "/tmp/repo/README.md",
            line: 5,
            column: 2,
            sessionID: fixture.sessionID,
            to: &fixture.state
        )
        #expect(openResponse == .success)

        let diffResult = ControlRequestRouter.applyControlDiff(
            path: "/tmp/repo/README.md",
            sessionID: fixture.sessionID,
            to: &fixture.state
        )
        #expect(diffResult.response == .success)
        #expect(diffResult.workspaceID == fixture.workspaceID)
        #expect(diffResult.createdTab != nil)

        var emptyState = AppWorkspaceState(workspaces: [], activeWorkspaceID: nil)
        let missingResp = ControlRequestRouter.applyControlOpen(
            path: "/tmp/repo/README.md",
            line: nil,
            column: nil,
            sessionID: nil,
            to: &emptyState
        )
        #expect(missingResp == .failure("no workspace available"))
    }

    @Test("AgentSessionLauncher creates numbered terminals, launches agents, resumes sessions, and cleans up temp hooks")
    @MainActor
    func agentSessionLauncherLifecycle() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-wave2-launcher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let repoURL = tempDir.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repoURL, withIntermediateDirectories: true)

        var workspace = WorkspaceContext(rootURL: repoURL)
        let first = AgentSessionLauncher.makeTerminalSession(in: workspace)
        #expect(first.title == "zsh 1")
        #expect(first.workingDirectory == repoURL)
        #expect(first.foregroundProcess == "zsh")
        #expect(first.activity == .idle)

        _ = workspace.openTerminal(first)
        let customDir = tempDir.appendingPathComponent("sub", isDirectory: true)
        let second = AgentSessionLauncher.makeTerminalSession(in: workspace, workingDirectory: customDir)
        #expect(second.title == "zsh 2")
        #expect(second.workingDirectory == customDir)

        let launcher = AgentSessionLauncher(
            claudeHooksInstalledCheck: { _ in false },
            writeClaudeHookSettings: { sessionID, _, _ in
                let url = tempDir.appendingPathComponent("hooks-\(sessionID.uuidString).json")
                try? Data("{}".utf8).write(to: url)
                return url
            },
            directoryExists: { url in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
            }
        )

        let claudePreset = AgentPreset(id: "claude", name: "Claude Code", command: "claude")
        let launched = launcher.makeAgentSession(
            preset: claudePreset,
            workingDirectory: repoURL,
            isAgentControlEnabled: true,
            phasmPath: "/usr/local/bin/phasm",
            socketPath: "/tmp/phasm.sock"
        )
        #expect(launched.title == "Claude Code")
        #expect(launched.persistedInitialCommand == "claude")
        #expect(launched.initialCommand?.contains("--settings") == true)
        #expect(launcher.temporaryHookSettingsURLs.count == 1)

        let discovered = AgentDiscoveredSession(
            id: "sess-123",
            agentKind: .claude,
            title: "Previous",
            workingDirectory: repoURL.path,
            updatedAt: Date(),
            sourcePath: repoURL.appendingPathComponent("sess-123.jsonl")
        )
        let resumed = launcher.makeResumedAgentSession(
            discovered: discovered,
            config: PhasmConfig(),
            fallbackWorkingDirectory: tempDir,
            isAgentControlEnabled: true,
            phasmPath: "/usr/local/bin/phasm",
            socketPath: "/tmp/phasm.sock"
        )
        #expect(resumed.workingDirectory == repoURL)
        #expect(resumed.externalSessionID == "sess-123")
        #expect(resumed.externalAgentKind == .claude)
        #expect(resumed.initialCommand?.contains("--resume") == true)
        #expect(resumed.initialCommand?.contains("--settings") == true)
        #expect(launcher.temporaryHookSettingsURLs.count == 2)

        var restoredWS = WorkspaceContext(rootURL: repoURL)
        let restoredSession = TerminalSession(
            title: "Claude Code",
            workingDirectory: repoURL,
            foregroundProcess: "Claude Code",
            activity: .idle,
            initialCommand: nil,
            persistedInitialCommand: "claude",
            externalSessionID: "ext-999",
            externalAgentKind: .claude
        )
        let restoredTab = restoredWS.openTerminal(restoredSession)
        var restoredState = AppWorkspaceState(workspaces: [restoredWS], activeWorkspaceID: restoredWS.id)
        launcher.prepareRestoredTerminals(
            in: &restoredState,
            isAgentControlEnabled: true,
            phasmPath: "/usr/local/bin/phasm",
            socketPath: "/tmp/phasm.sock"
        )
        if case .terminal(let updated) = restoredState.workspaces[0].mainPaneRoot.tab(withID: restoredTab.id)?.kind {
            #expect(updated.initialCommand?.contains("ext-999") == true)
            #expect(updated.initialCommand?.contains("--settings") == true)
        } else {
            Issue.record("Expected terminal tab")
        }

        let createdURLs = launcher.temporaryHookSettingsURLs
        #expect(createdURLs.count == 3)
        launcher.cleanupTemporaryHookSettings()
        #expect(launcher.temporaryHookSettingsURLs.isEmpty)
        for url in createdURLs {
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test("TerminalSessionEventReducer applies title, directory, bell, activity, and command-finished transitions")
    func terminalSessionEventReducerTransitions() {
        var fixture = makeWorkspaceStateWithTerminal(persistedInitialCommand: nil)

        #expect(TerminalSessionEventReducer.updateTitle(tabID: fixture.tabID, title: "vim", in: &fixture.state))
        #expect(!TerminalSessionEventReducer.updateTitle(tabID: fixture.tabID, title: "vim", in: &fixture.state))

        let newDir = URL(fileURLWithPath: "/tmp/repo/Sources", isDirectory: true)
        #expect(TerminalSessionEventReducer.updateDirectory(tabID: fixture.tabID, url: newDir, in: &fixture.state))
        #expect(!TerminalSessionEventReducer.updateDirectory(tabID: fixture.tabID, url: newDir, in: &fixture.state))

        #expect(TerminalSessionEventReducer.markBell(tabID: fixture.tabID, in: &fixture.state))
        #expect(!TerminalSessionEventReducer.updateActivity(tabID: fixture.tabID, activity: .idle, in: &fixture.state))
        #expect(TerminalSessionEventReducer.clearBell(tabID: fixture.tabID, in: &fixture.state))
        #expect(TerminalSessionEventReducer.updateActivity(tabID: fixture.tabID, activity: .running, in: &fixture.state))

        _ = fixture.state.applyProgramStatus(
            ProgramStatusReport(state: .working),
            matchingSessionID: fixture.tabID
        )
        #expect(TerminalSessionEventReducer.updateCommandFinished(
            tabID: fixture.tabID,
            exitCode: 0,
            durationNanos: 123_456,
            in: &fixture.state
        ))

        if case .terminal(let session) = fixture.state.workspaces[0].mainPaneRoot.tab(withID: fixture.tabID)?.kind {
            #expect(session.title == "vim")
            #expect(session.workingDirectory == newDir.standardizedFileURL)
            #expect(session.activity == .idle)
            #expect(session.lastExitCode == 0)
            #expect(session.lastCommandDurationNanos == 123_456)
            #expect(session.agentState.status == .idle)
            #expect(session.externalSessionID == nil)
        } else {
            Issue.record("Expected terminal tab")
        }
    }

    @Test("TerminalLinkDetector resolves open URL targets and parses working directory paths")
    func terminalLinkDetectorResolveOpenURLAndWorkingDirectory() {
        let cwd = URL(fileURLWithPath: "/workspace/sub", isDirectory: true)
        let repo = URL(fileURLWithPath: "/workspace", isDirectory: true)
        let existingFiles: Set<String> = [
            "/workspace/Sources/App.swift",
            "/workspace/sub/README.md",
            "/abs/file.txt",
        ]

        let fileURLTarget = TerminalLinkDetector.resolveOpenURLTarget(
            "file:///abs/file.txt#L10:4",
            workingDirectory: cwd,
            repositoryRoot: repo,
            fileExists: { existingFiles.contains($0.path) },
            isRegularFile: { existingFiles.contains($0.path) }
        )
        #expect(fileURLTarget == .file(url: URL(fileURLWithPath: "/abs/file.txt"), line: 10, column: 4))

        let externalTarget = TerminalLinkDetector.resolveOpenURLTarget(
            "https://example.com/docs",
            workingDirectory: cwd,
            repositoryRoot: repo,
            fileExists: { _ in false },
            isRegularFile: { _ in false }
        )
        #expect(externalTarget == .external(URL(string: "https://example.com/docs")!))

        let linkTarget = TerminalLinkDetector.resolveOpenURLTarget(
            "Sources/App.swift:42:7",
            workingDirectory: cwd,
            repositoryRoot: repo,
            fileExists: { existingFiles.contains($0.path) },
            isRegularFile: { existingFiles.contains($0.path) }
        )
        #expect(linkTarget == .file(url: URL(fileURLWithPath: "/workspace/Sources/App.swift"), line: 42, column: 7))

        let bareTarget = TerminalLinkDetector.resolveOpenURLTarget(
            "README.md",
            workingDirectory: cwd,
            repositoryRoot: repo,
            fileExists: { existingFiles.contains($0.path) },
            isRegularFile: { existingFiles.contains($0.path) }
        )
        #expect(bareTarget == .file(url: URL(fileURLWithPath: "/workspace/sub/README.md"), line: nil, column: nil))

        #expect(
            TerminalLinkDetector.parseWorkingDirectoryPath("file:///tmp/my%20dir")
                == URL(fileURLWithPath: "/tmp/my dir").standardizedFileURL
        )
        #expect(
            TerminalLinkDetector.parseWorkingDirectoryPath("/tmp/plain")
                == URL(fileURLWithPath: "/tmp/plain").standardizedFileURL
        )
    }

    @Test("AgentPromptPanelCoordinator handles agy subagent fallback and prompt submission")
    @MainActor
    func agentPromptPanelCoordinatorActiveThreadAndSubmission() async {
        let parentMsg = AgentThreadMessage(id: "m1", role: .assistant, text: "Parent reply", timestamp: Date())
        let coordinator = AgentPromptPanelCoordinator(
            loadThread: { _, sessionID, _, _, _ in
                sessionID == "parent-1" ? [parentMsg] : []
            },
            isAgySubagentSession: { sessionID, _ in
                sessionID == "subagent-1"
            }
        )

        var loadedSessionID: String?
        var loadedMessages: [AgentThreadMessage] = []
        var loadingFinished = false

        coordinator.loadActiveThread(
            agentKind: .agy,
            externalSessionID: "parent-1",
            preset: nil,
            workingDirectory: nil,
            hasExistingMessages: { !loadedMessages.isEmpty },
            onLoading: { _ in },
            onLoaded: { messages, sid in
                loadedMessages = messages
                loadedSessionID = sid
            }
        )

        let firstLoaded = await waitUntil { loadedSessionID == "parent-1" }
        #expect(firstLoaded)
        #expect(loadedMessages.count == 1)

        loadedSessionID = nil
        coordinator.loadActiveThread(
            agentKind: .agy,
            externalSessionID: "subagent-1",
            preset: nil,
            workingDirectory: nil,
            hasExistingMessages: { !loadedMessages.isEmpty },
            onLoading: { loading in
                if !loading { loadingFinished = true }
            },
            onLoaded: { messages, sid in
                loadedMessages = messages
                loadedSessionID = sid
            }
        )

        let fallbackLoaded = await waitUntil { loadedSessionID == "parent-1" || loadingFinished }
        #expect(fallbackLoaded)
        #expect(loadedSessionID == "parent-1")
        #expect(loadedMessages.count == 1)

        var promptState = TerminalPromptState()
        let leafID = UUID()
        let emptyResult = AgentPromptPanelCoordinator.submitPrompt(
            "   \n ",
            leafID: leafID,
            sendEnter: true,
            promptState: &promptState
        )
        #expect(emptyResult == nil)

        let result = AgentPromptPanelCoordinator.submitPrompt(
            "  hello world  ",
            leafID: leafID,
            sendEnter: true,
            promptState: &promptState
        )
        #expect(result == PromptSubmissionResult(leafID: leafID, text: "hello world", shouldSendEnter: true))
        #expect(promptState.history(for: leafID).last?.text == "hello world")
    }

    @Test("AgentPromptComposerState manages upper modes, @-mention math, attachments, and scope badges")
    func agentPromptComposerStateTransitions() {
        var state = AgentPromptComposerState()

        #expect(state.upperMode == .journal)
        let toggleResult = state.toggleSkillsMode()
        #expect(toggleResult == .enteredSkills(needsLoad: true))
        #expect(state.upperMode == .skills)
        let firstEscape = state.handleEscape()
        #expect(firstEscape == .returnToJournal)
        #expect(state.upperMode == .journal)
        let secondEscape = state.handleEscape()
        #expect(secondEscape == .dismissPanel)

        let files = [
            ProjectFileEntry(url: URL(fileURLWithPath: "/repo/Sources/App.swift"), relativePath: "Sources/App.swift"),
            ProjectFileEntry(url: URL(fileURLWithPath: "/repo/README.md"), relativePath: "README.md"),
        ]
        state.showMentionList(
            range: NSRange(location: 4, length: 4),
            query: "App",
            cachedFiles: files,
            isLoading: false
        )
        #expect(state.upperMode == .files)
        #expect(state.mentionEntries.first?.relativePath == "Sources/App.swift")
        #expect(state.nextMentionSelectionIndex(current: -1, delta: 1) == 0)
        #expect(state.nextMentionSelectionIndex(current: 0, delta: 5) == state.mentionEntries.count - 1)

        let replacement = state.mentionReplacement(
            for: files[0],
            fallbackSelection: NSRange(location: 0, length: 0)
        )
        #expect(replacement.range == NSRange(location: 4, length: 4))
        #expect(replacement.text == "@Sources/App.swift ")
        #expect(state.upperMode == .journal)
        #expect(state.activeMentionRange == nil)

        #expect(AgentPromptComposerState.mentionButtonPrefix(in: "hello", cursorLocation: 5) == " @")
        #expect(AgentPromptComposerState.mentionButtonPrefix(in: "hello ", cursorLocation: 6) == "@")
        #expect(AgentPromptComposerState.mentionButtonPrefix(in: "", cursorLocation: 0) == "@")

        let a1 = PromptImageAttachment(fileURL: URL(fileURLWithPath: "/tmp/a.png"))
        let a2 = PromptImageAttachment(fileURL: URL(fileURLWithPath: "/tmp/b.png"))
        let didAppend = state.appendAttachments([a1, a2])
        #expect(didAppend)
        #expect(state.attachments.count == 2)
        let didRemove = state.removeAttachment(id: a1.id)
        #expect(didRemove)
        #expect(state.attachments == [a2])
        let didChangeSet = state.setAttachments([a2])
        #expect(!didChangeSet)

        #expect(AgentCapabilityScope.project.displayLabel == "Project")
        #expect(AgentCapabilityScope.project.badgeTone == .accent)
        #expect(AgentCapabilityScope.global.displayLabel == "Global")
        #expect(AgentCapabilityScope.global.badgeTone == .neutral)
        #expect(AgentCapabilityScope.plugin.displayLabel == "Plugin")
        #expect(AgentCapabilityScope.plugin.badgeTone == .neutral)
        #expect(AgentCapabilityScope.session.displayLabel == "Session")
        #expect(AgentCapabilityScope.session.badgeTone == .accent)
    }
}

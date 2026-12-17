import Darwin
import Foundation
import Testing
@testable import PhasmCore

@Suite("AgentControl")
struct AgentControlTests {
    @Test("PhasmConfig defaults enableAgentControl to false and parses TOML variants")
    func configFeatureFlagParsing() {
        let defaultConfig = PhasmConfig()
        #expect(!defaultConfig.enableAgentControl)

        let topLevel = PhasmConfigLoader.parse("enable_agent_control = true\n")
        #expect(topLevel.enableAgentControl)

        let featuresSection = PhasmConfigLoader.parse("""
        [features]
        agent_control = true
        """)
        #expect(featuresSection.enableAgentControl)

        let experimentalSection = PhasmConfigLoader.parse("""
        [experimental]
        agent_control = true
        """)
        #expect(experimentalSection.enableAgentControl)

        let disabled = PhasmConfigLoader.parse("""
        enable_agent_control = true
        [features]
        agent_control = false
        """)
        #expect(!disabled.enableAgentControl)
    }

    @Test("AgentSessionState transitions across full task and subagent lifecycle")
    func agentSessionStateLifecycle() {
        var state = AgentSessionState()
        #expect(state.status == .idle)
        #expect(!state.isActiveOrAnnotated)

        state.applyAgentEvent(ControlAgentEvent(
            event: .taskStart,
            title: "  Refactor\n   auth   middleware  "
        ))
        #expect(state.status == .working)
        #expect(state.currentTask == "Refactor auth middleware")
        #expect(state.attentionReason == nil)

        state.applyAgentEvent(ControlAgentEvent(
            event: .subagentStart,
            title: "Explore codebase",
            agentID: "sub-1"
        ))
        state.applyAgentEvent(ControlAgentEvent(
            event: .subagentStart,
            title: "Run tests",
            agentID: "sub-2"
        ))
        #expect(state.subagents.count == 2)
        #expect(state.subagents[0].status == .working)
        #expect(state.subagents[1].status == .working)

        state.applyAgentEvent(ControlAgentEvent(
            event: .subagentEnd,
            agentID: "sub-1"
        ))
        #expect(state.subagents[0].status == .done)
        #expect(state.subagents[1].status == .working)

        state.applyAgentEvent(ControlAgentEvent(
            event: .needsInput,
            reason: "Approve bash command"
        ))
        #expect(state.status == .needsInput)
        #expect(state.attentionReason == "Approve bash command")
        #expect(state.displaySubtitle == "Approve bash command")

        state.applyAgentEvent(ControlAgentEvent(event: .taskEnd))
        #expect(state.status == .needsInput)
        #expect(state.attentionReason == "Approve bash command")
        #expect(state.subagents.allSatisfy { $0.status == .done })

        state.applyAgentEvent(ControlAgentEvent(event: .taskStart))
        #expect(state.status == .working)
        #expect(state.attentionReason == nil)

        state.applyAgentEvent(ControlAgentEvent(event: .taskEnd))
        #expect(state.status == .done)
        #expect(state.attentionReason == nil)

        state.applyAgentEvent(ControlAgentEvent(
            event: .error,
            reason: "Tool execution failed"
        ))
        #expect(state.status == .error)
        #expect(state.attentionReason == "Tool execution failed")

        state.applyAgentEvent(ControlAgentEvent(event: .idle))
        #expect(state.status == .idle)
        #expect(state.attentionReason == nil)

        // Starting a new task cleans up completed subagents
        state.applyAgentEvent(ControlAgentEvent(event: .taskStart, title: "Next task"))
        #expect(state.subagents.isEmpty)
        #expect(state.currentTask == "Next task")
    }

    @Test("AppWorkspaceState nextAttentionTerminal prioritizes urgent over done and focus clears done")
    func attentionQueueAndFocusClearing() {
        let root = URL(fileURLWithPath: "/tmp/ws")
        var ws = WorkspaceContext(rootURL: root)

        let sessionIdle = TerminalSession(title: "Idle", workingDirectory: root)
        let sessionDone = TerminalSession(title: "Done", workingDirectory: root)
        let sessionNeedsInput = TerminalSession(title: "NeedsInput", workingDirectory: root)
        let sessionError = TerminalSession(title: "Error", workingDirectory: root)

        let tabIdle = ws.openTerminal(sessionIdle)
        let tabDone = ws.openTerminal(sessionDone)
        let tabNeedsInput = ws.openTerminal(sessionNeedsInput)
        let tabError = ws.openTerminal(sessionError)

        var appState = AppWorkspaceState(workspaces: [ws], activeWorkspaceID: ws.id)

        _ = appState.applyAgentEvent(ControlAgentEvent(event: .taskEnd), matchingSessionID: sessionDone.id)
        _ = appState.applyAgentEvent(ControlAgentEvent(event: .needsInput, reason: "Confirm"), matchingSessionID: sessionNeedsInput.id)
        _ = appState.applyAgentEvent(ControlAgentEvent(event: .error, reason: "Crash"), matchingSessionID: sessionError.id)

        // Priority order: needsInput -> error -> done
        let first = appState.nextAttentionTerminal(after: tabIdle.id)
        #expect(first?.tabID == tabNeedsInput.id)

        let second = appState.nextAttentionTerminal(after: tabNeedsInput.id)
        #expect(second?.tabID == tabError.id)

        let third = appState.nextAttentionTerminal(after: tabError.id)
        #expect(third?.tabID == tabDone.id)

        let wrapped = appState.nextAttentionTerminal(after: tabDone.id)
        #expect(wrapped?.tabID == tabNeedsInput.id)

        // Focusing done terminal clears .done -> .idle
        appState.focusTerminal(tabID: tabDone.id, in: ws.id)
        let doneAfterFocus = appState.allTerminalWorks().first { $0.tabID == tabDone.id }
        #expect(doneAfterFocus?.session.agentState.status == .idle)
    }

    @Test("Focusing or clearing a needsInput terminal resets status to idle while working and error stay unchanged")
    func focusAndClearNeedsInputStatus() {
        let root = URL(fileURLWithPath: "/tmp/ws")
        var ws = WorkspaceContext(rootURL: root)

        let sessionNeedsInput = TerminalSession(title: "NeedsInput", workingDirectory: root)
        let sessionNeedsInputByFocus = TerminalSession(title: "NeedsInputFocus", workingDirectory: root)
        let sessionWorking = TerminalSession(title: "Working", workingDirectory: root)
        let sessionError = TerminalSession(title: "Error", workingDirectory: root)

        let tabNeedsInput = ws.openTerminal(sessionNeedsInput)
        let tabNeedsInputByFocus = ws.openTerminal(sessionNeedsInputByFocus)
        let tabWorking = ws.openTerminal(sessionWorking)
        let tabError = ws.openTerminal(sessionError)

        var appState = AppWorkspaceState(workspaces: [ws], activeWorkspaceID: ws.id)

        _ = appState.applyAgentEvent(
            ControlAgentEvent(event: .needsInput, reason: "Approve bash"),
            matchingSessionID: sessionNeedsInput.id
        )
        _ = appState.applyAgentEvent(
            ControlAgentEvent(event: .needsInput, reason: "Confirm prompt"),
            matchingSessionID: sessionNeedsInputByFocus.id
        )
        _ = appState.applyAgentEvent(
            ControlAgentEvent(event: .taskStart, title: "Running"),
            matchingSessionID: sessionWorking.id
        )
        _ = appState.applyAgentEvent(
            ControlAgentEvent(event: .error, reason: "Crash"),
            matchingSessionID: sessionError.id
        )

        #expect(appState.clearDoneAgentStatus(tabID: tabNeedsInput.id) == true)
        let cleared = appState.allTerminalWorks().first { $0.tabID == tabNeedsInput.id }
        #expect(cleared?.session.agentState.status == .idle)
        #expect(cleared?.session.agentState.attentionReason == nil)

        appState.focusTerminal(tabID: tabNeedsInputByFocus.id, in: ws.id)
        let focused = appState.allTerminalWorks().first { $0.tabID == tabNeedsInputByFocus.id }
        #expect(focused?.session.agentState.status == .idle)
        #expect(focused?.session.agentState.attentionReason == nil)

        #expect(appState.clearDoneAgentStatus(tabID: tabWorking.id) == false)
        appState.focusTerminal(tabID: tabWorking.id, in: ws.id)
        let working = appState.allTerminalWorks().first { $0.tabID == tabWorking.id }
        #expect(working?.session.agentState.status == .working)

        #expect(appState.clearDoneAgentStatus(tabID: tabError.id) == false)
        appState.focusTerminal(tabID: tabError.id, in: ws.id)
        let error = appState.allTerminalWorks().first { $0.tabID == tabError.id }
        #expect(error?.session.agentState.status == .error)
        #expect(error?.session.agentState.attentionReason == "Crash")
    }

    @Test("ControlRequest round-trips all NDJSON commands")
    func controlProtocolCodable() throws {
        let sessionID = UUID()
        let requests: [ControlRequest] = [
            .event(ControlAgentEvent(
                sessionID: sessionID,
                event: .subagentStart,
                title: "Search",
                agentID: "a1",
                parentAgentID: "p1",
                tool: "Grep",
                reason: nil,
                cwd: "/tmp/project"
            )),
            .open(path: "/tmp/file.swift", line: 42, column: 7, sessionID: sessionID),
            .diff(path: "/tmp/file.swift", sessionID: sessionID),
            .notify(sessionID: sessionID, title: "Build done", body: "0 errors"),
        ]

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for request in requests {
            let data = try encoder.encode(request)
            let decoded = try decoder.decode(ControlRequest.self, from: data)
            switch (request, decoded) {
            case (.event(let lhs), .event(let rhs)):
                #expect(lhs.sessionID == rhs.sessionID)
                #expect(lhs.event == rhs.event)
                #expect(lhs.title == rhs.title)
                #expect(lhs.agentID == rhs.agentID)
                #expect(lhs.parentAgentID == rhs.parentAgentID)
                #expect(lhs.tool == rhs.tool)
                #expect(lhs.cwd == rhs.cwd)
            default:
                #expect(request == decoded)
            }
        }
    }

    @Test("ControlAgentEvent and ControlRequest.event preserve timestamp across JSON encode/decode")
    func controlEventTimestampRoundTrip() throws {
        let fixedTimestamp = Date(timeIntervalSince1970: 1_700_000_123.5)
        let event = ControlAgentEvent(
            sessionID: UUID(),
            event: .taskStart,
            title: "Timestamp test",
            timestamp: fixedTimestamp
        )

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let eventData = try encoder.encode(event)
        let decodedEvent = try decoder.decode(ControlAgentEvent.self, from: eventData)
        #expect(decodedEvent == event)
        #expect(decodedEvent.timestamp == fixedTimestamp)

        let request = ControlRequest.event(event)
        let requestData = try encoder.encode(request)
        let decodedRequest = try decoder.decode(ControlRequest.self, from: requestData)
        #expect(decodedRequest == request)
        if case .event(let decodedReqEvent) = decodedRequest {
            #expect(decodedReqEvent.timestamp == fixedTimestamp)
        } else {
            Issue.record("Expected .event request")
        }
    }

    @Test("ControlSocketServer and ControlSocketClient round-trip over Unix socket")
    func controlSocketRoundTrip() throws {
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("phasm-sock-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let sockURL = dir.appendingPathComponent("c.sock")
        let linkURL = dir.appendingPathComponent("control.sock")
        defer { try? FileManager.default.removeItem(at: dir) }

        let received = LockedBox<[ControlRequest]>([])
        let server = ControlSocketServer(socketURL: sockURL, symlinkURL: linkURL) { request in
            received.withLock { $0.append(request) }
            return .success
        }

        try server.start()
        #expect(FileManager.default.fileExists(atPath: sockURL.path))
        #expect(FileManager.default.fileExists(atPath: linkURL.path))

        let sessionID = UUID()
        let req = ControlRequest.open(path: "/tmp/test.swift", line: 10, column: 2, sessionID: sessionID)
        let response = try ControlSocketClient.send(req, socketPath: linkURL.path, timeoutSeconds: 1.0)
        #expect(response == .success)

        let captured = received.withLock { $0 }
        #expect(captured == [req])

        server.stop()
        #expect(!FileManager.default.fileExists(atPath: sockURL.path))
        #expect(!FileManager.default.fileExists(atPath: linkURL.path))
    }

    @Test("ControlSocketServer waits for delayed client payload instead of failing with EAGAIN")
    func controlSocketDelayedPayload() throws {
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("phasm-sock-delay-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let sockURL = dir.appendingPathComponent("c.sock")
        defer { try? FileManager.default.removeItem(at: dir) }

        let server = ControlSocketServer(socketURL: sockURL, symlinkURL: nil) { _ in
            .success
        }
        try server.start()
        defer { server.stop() }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(fd >= 0)
        defer { Darwin.close(fd) }

        ControlSocketServer.setSocketTimeout(fd, seconds: 2.0)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(sockURL.path.utf8)
        let maxPathLen = MemoryLayout.size(ofValue: addr.sun_path)
        withUnsafeMutablePointer(to: &addr.sun_path) { sunPathPtr in
            sunPathPtr.withMemoryRebound(to: CChar.self, capacity: maxPathLen) { cStr in
                for (index, byte) in pathBytes.enumerated() {
                    cStr[index] = CChar(bitPattern: byte)
                }
                cStr[pathBytes.count] = 0
            }
        }
        let addrLen = socklen_t(MemoryLayout.offset(of: \sockaddr_un.sun_path)! + pathBytes.count + 1)
        let connectResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }
        #expect(connectResult == 0)

        Thread.sleep(forTimeInterval: 0.05)

        let req = ControlRequest.open(path: "/tmp/delayed.swift", line: 1, column: 1, sessionID: UUID())
        var payload = try JSONEncoder().encode(req)
        payload.append(UInt8(ascii: "\n"))
        let written = payload.withUnsafeBytes { rawBuffer -> Int in
            guard let base = rawBuffer.baseAddress else { return -1 }
            return Darwin.write(fd, base, payload.count)
        }
        #expect(written == payload.count)

        var responseData = Data()
        var chunk = [UInt8](repeating: 0, count: 1024)
        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { break }
            if let newlineIdx = chunk[0..<n].firstIndex(of: UInt8(ascii: "\n")) {
                responseData.append(contentsOf: chunk[0..<newlineIdx])
                break
            }
            responseData.append(contentsOf: chunk[0..<n])
        }

        #expect(String(data: responseData, encoding: .utf8) == #"{"ok":true}"#)
    }

    @Test("ControlSocketServer creates socket directory with 0o700 permissions and accepts same-UID peer")
    func controlSocketDirectoryPermissionsAndPeerUID() throws {
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("phasm-sock-perm-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let sockURL = dir.appendingPathComponent("c.sock")
        defer { try? FileManager.default.removeItem(at: dir) }

        let server = ControlSocketServer(socketURL: sockURL, symlinkURL: nil) { _ in .success }
        try server.start()
        defer { server.stop() }

        let attrs = try FileManager.default.attributesOfItem(atPath: dir.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.uint16Value
        #expect(perms == 0o700)

        var fds: [Int32] = [-1, -1]
        #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer {
            Darwin.close(fds[0])
            Darwin.close(fds[1])
        }

        let myUID = geteuid()
        #expect(ControlSocketServer.isAuthorizedPeer(fds[0], expectedUID: myUID))
        #expect(!ControlSocketServer.isAuthorizedPeer(fds[0], expectedUID: myUID &+ 1))
        #expect(!ControlSocketServer.isAuthorizedPeer(-1, expectedUID: myUID))
    }

    @Test("ControlSocketServer bounds concurrent client connections without blocking Swift cooperative pool on response writes")
    func controlSocketConcurrencyAndWriteQueue() throws {
        let activeCounts = LockedBox<(current: Int, peak: Int)>((0, 0))
        let wroteOnIOQueue = LockedBox<[Bool]>([])

        let server = ControlSocketServer(
            socketURL: URL(fileURLWithPath: "/tmp/unused.sock"),
            symlinkURL: nil,
            maxConcurrentConnections: 2
        ) { _ in
            activeCounts.withLock {
                $0.current += 1
                $0.peak = max($0.peak, $0.current)
            }
            try? await Task.sleep(for: .milliseconds(60))
            activeCounts.withLock { $0.current -= 1 }
            return .success
        }
        server.onBeforeWriteResponse = {
            wroteOnIOQueue.withLock { $0.append(ControlSocketServer.isOnIOQueue) }
        }

        let req = ControlRequest.open(path: "/tmp/test.swift", line: 1, column: 1, sessionID: UUID())
        var payload = try JSONEncoder().encode(req)
        payload.append(UInt8(ascii: "\n"))

        let clientCount = 6
        var clientFDs: [Int32] = []
        var serverFDs: [Int32] = []
        defer {
            for fd in clientFDs where fd >= 0 { Darwin.close(fd) }
        }

        for _ in 0..<clientCount {
            var fds: [Int32] = [-1, -1]
            #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
            ControlSocketServer.setSocketTimeout(fds[1], seconds: 3.0)
            let written = payload.withUnsafeBytes { rawBuffer -> Int in
                guard let base = rawBuffer.baseAddress else { return -1 }
                return Darwin.write(fds[1], base, payload.count)
            }
            #expect(written == payload.count)
            serverFDs.append(fds[0])
            clientFDs.append(fds[1])
        }

        let feederQueue = DispatchQueue(label: "test.control.feeder")
        let capturedServerFDs = serverFDs
        feederQueue.async {
            for fd in capturedServerFDs {
                server.enqueueAcceptedClient(fd)
            }
        }

        for fd in clientFDs {
            var responseData = Data()
            var chunk = [UInt8](repeating: 0, count: 1024)
            while true {
                let n = Darwin.read(fd, &chunk, chunk.count)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { break }
                if let newlineIdx = chunk[0..<n].firstIndex(of: UInt8(ascii: "\n")) {
                    responseData.append(contentsOf: chunk[0..<newlineIdx])
                    break
                }
                responseData.append(contentsOf: chunk[0..<n])
            }
            #expect(String(data: responseData, encoding: .utf8) == #"{"ok":true}"#)
        }

        let peak = activeCounts.withLock { $0.peak }
        #expect(peak <= 2)
        let writeQueueResults = wroteOnIOQueue.withLock { $0 }
        #expect(writeQueueResults.count == clientCount)
        #expect(writeQueueResults.allSatisfy { $0 })
    }

    @Test("ClaudeHookMapper maps Claude Code hook payloads")
    func claudeHookMapping() {
        let sessionID = UUID()

        let promptData = Data(#"{"hook_event_name":"UserPromptSubmit","prompt":"Fix login bug"}"#.utf8)
        let promptEvent = ClaudeHookMapper.mapHookPayload(promptData, sessionID: sessionID)
        #expect(promptEvent?.event == .taskStart)
        #expect(promptEvent?.title == "Fix login bug")
        #expect(promptEvent?.sessionID == sessionID)

        let subStartData = Data(#"{"hook_event_name":"SubagentStart","agent_id":"s1","agent_type":"Explore"}"#.utf8)
        let subStartEvent = ClaudeHookMapper.mapHookPayload(subStartData, sessionID: sessionID)
        #expect(subStartEvent?.event == .subagentStart)
        #expect(subStartEvent?.agentID == "s1")
        #expect(subStartEvent?.title == "Explore")

        let subStopData = Data(#"{"hook_event_name":"SubagentStop","agent_id":"s1"}"#.utf8)
        let subStopEvent = ClaudeHookMapper.mapHookPayload(subStopData, sessionID: sessionID)
        #expect(subStopEvent?.event == .subagentEnd)
        #expect(subStopEvent?.agentID == "s1")

        let notifData = Data(#"{"hook_event_name":"Notification","message":"Permission needed"}"#.utf8)
        let notifEvent = ClaudeHookMapper.mapHookPayload(notifData, sessionID: sessionID)
        #expect(notifEvent?.event == .needsInput)
        #expect(notifEvent?.reason == "Permission needed")

        let stopData = Data(#"{"hook_event_name":"Stop"}"#.utf8)
        let stopEvent = ClaudeHookMapper.mapHookPayload(stopData, sessionID: sessionID)
        #expect(stopEvent?.event == .taskEnd)

        let unknownData = Data(#"{"hook_event_name":"UnknownEvent"}"#.utf8)
        #expect(ClaudeHookMapper.mapHookPayload(unknownData, sessionID: sessionID) == nil)
        #expect(ClaudeHookMapper.mapHookPayload(Data("not json".utf8), sessionID: sessionID) == nil)
    }

    @Test("ClaudeHooksConfig and ClaudeHooksInstaller merge and uninstall idempotently")
    func claudeHooksInstallAndUninstall() throws {
        #expect(ClaudeHooksConfig.isClaudePreset(id: "claude-code", command: "claude"))
        #expect(ClaudeHooksConfig.isClaudePreset(id: "custom", command: "/opt/homebrew/bin/claude --model opus"))
        #expect(!ClaudeHooksConfig.isClaudePreset(id: "codex", command: "codex"))

        let withSettings = ClaudeHooksConfig.commandWithSettings("claude", settingsFilePath: "/tmp/hooks.json")
        #expect(withSettings == "claude --settings /tmp/hooks.json")
        let withQuotedSettings = ClaudeHooksConfig.commandWithSettings("claude", settingsFilePath: "/tmp/my hooks.json")
        #expect(withQuotedSettings == "claude --settings '/tmp/my hooks.json'")
        let alreadyHasSettings = ClaudeHooksConfig.commandWithSettings("claude --settings /user.json", settingsFilePath: "/tmp/hooks.json")
        #expect(alreadyHasSettings == "claude --settings /user.json")

        let sessionID = UUID()
        let explicitHookCmd = ClaudeHooksConfig.hookCommand(
            phasmExecutablePath: "/Applications/Phasm.app/Contents/MacOS/phasm",
            sessionID: sessionID,
            socketPath: "/tmp/phasm control.sock"
        )
        #expect(explicitHookCmd == "/Applications/Phasm.app/Contents/MacOS/phasm hook claude --session \(sessionID.uuidString) --socket '/tmp/phasm control.sock'")

        let generatedData = try ClaudeHooksConfig.settingsJSONData(
            phasmExecutablePath: "/usr/local/bin/phasm",
            sessionID: sessionID,
            socketPath: "/tmp/phasm.sock"
        )
        let generatedRoot = try JSONSerialization.jsonObject(with: generatedData) as? [String: Any]
        let generatedHooks = generatedRoot?["hooks"] as? [String: Any]
        for event in ClaudeHooksConfig.supportedEvents {
            let entries = generatedHooks?[event] as? [[String: Any]]
            #expect(entries?.count == 1)
            #expect(entries?.first?["matcher"] as? String == "")
            let innerHooks = entries?.first?["hooks"] as? [[String: Any]]
            #expect(innerHooks?.first?["type"] as? String == "command")
            #expect(innerHooks?.first?["command"] as? String == "/usr/local/bin/phasm hook claude --session \(sessionID.uuidString) --socket /tmp/phasm.sock")
        }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-claude-hooks-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let settingsURL = dir.appendingPathComponent("settings.json")
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(!ClaudeHooksInstaller.isInstalled(settingsURL: settingsURL))

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let existingJSON = """
        {
          "theme": "dark",
          "hooks": {
            "Stop": [
              {
                "hooks": [
                  { "type": "command", "command": "/usr/local/bin/my-user-hook" }
                ]
              }
            ]
          }
        }
        """
        try Data(existingJSON.utf8).write(to: settingsURL)
        #expect(!ClaudeHooksInstaller.isInstalled(settingsURL: settingsURL))

        try ClaudeHooksInstaller.install(settingsURL: settingsURL, phasmExecutablePath: "/Applications/Phasm.app/Contents/MacOS/phasm")
        // Install twice to verify idempotency
        try ClaudeHooksInstaller.install(settingsURL: settingsURL, phasmExecutablePath: "/Applications/Phasm.app/Contents/MacOS/phasm")
        #expect(ClaudeHooksInstaller.isInstalled(settingsURL: settingsURL))

        let installedRoot = try JSONSerialization.jsonObject(with: Data(contentsOf: settingsURL)) as? [String: Any]
        #expect(installedRoot?["theme"] as? String == "dark")
        let hooks = installedRoot?["hooks"] as? [String: Any]
        let stopEntries = hooks?["Stop"] as? [[String: Any]]
        #expect(stopEntries?.count == 2)
        #expect(stopEntries?.last?["matcher"] as? String == "")
        for event in ClaudeHooksConfig.supportedEvents where event != "Stop" {
            let entries = hooks?[event] as? [[String: Any]]
            #expect(entries?.count == 1)
            #expect(entries?.first?["matcher"] as? String == "")
        }

        try ClaudeHooksInstaller.uninstall(settingsURL: settingsURL)
        #expect(!ClaudeHooksInstaller.isInstalled(settingsURL: settingsURL))
        let uninstalledRoot = try JSONSerialization.jsonObject(with: Data(contentsOf: settingsURL)) as? [String: Any]
        #expect(uninstalledRoot?["theme"] as? String == "dark")
        let remainingHooks = uninstalledRoot?["hooks"] as? [String: Any]
        let remainingStop = remainingHooks?["Stop"] as? [[String: Any]]
        #expect(remainingStop?.count == 1)
        #expect(remainingHooks?["UserPromptSubmit"] == nil)
    }

    @Test("AgyHookMapper maps Antigravity hook payloads and stdout responses")
    func agyHookMapping() {
        let sessionID = UUID()

        let preInvocationData = Data(#"{"hookEventName":"PreInvocation","lastUserInput":"Implement agy hooks"}"#.utf8)
        let preInvocationEvent = AgyHookMapper.mapHookPayload(preInvocationData, sessionID: sessionID)
        #expect(preInvocationEvent?.event == .taskStart)
        #expect(preInvocationEvent?.title == "Implement agy hooks")
        #expect(preInvocationEvent?.sessionID == sessionID)
        #expect(AgyHookMapper.stdoutResponse(for: preInvocationData) == "{}")

        let askQuestionPreData = Data(#"{"hookEventName":"PreToolUse","toolCall":{"id":"tc-1","name":"ask_question","args":{"questions":[{"question":"Proceed with deploy?"},{"question":"Second question?"}]}}}"#.utf8)
        let askQuestionPreEvent = AgyHookMapper.mapHookPayload(askQuestionPreData, sessionID: sessionID)
        #expect(askQuestionPreEvent?.event == .needsInput)
        #expect(askQuestionPreEvent?.reason == "Proceed with deploy?")
        #expect(askQuestionPreEvent?.tool == "ask_question")
        #expect(askQuestionPreEvent?.sessionID == sessionID)
        #expect(AgyHookMapper.stdoutResponse(for: askQuestionPreData) == #"{"decision":"allow"}"#)

        let askQuestionPostData = Data(#"{"hookEventName":"PostToolUse","toolCall":{"id":"tc-1","name":"ask_question"}}"#.utf8)
        let askQuestionPostEvent = AgyHookMapper.mapHookPayload(askQuestionPostData, sessionID: sessionID)
        #expect(askQuestionPostEvent?.event == .taskStart)
        #expect(askQuestionPostEvent?.tool == "ask_question")
        #expect(askQuestionPostEvent?.sessionID == sessionID)
        #expect(AgyHookMapper.stdoutResponse(for: askQuestionPostData) == "{}")

        let subagentPreData = Data(#"{"hookEventName":"PreToolUse","toolCall":{"id":"tc-sub-1","name":"invoke_subagent","args":{"Role":"slimspec-implementer"}}}"#.utf8)
        let subagentPreEvent = AgyHookMapper.mapHookPayload(subagentPreData, sessionID: sessionID)
        #expect(subagentPreEvent?.event == .subagentStart)
        #expect(subagentPreEvent?.title == "slimspec-implementer")
        #expect(subagentPreEvent?.agentID == "tc-sub-1")
        #expect(subagentPreEvent?.tool == "invoke_subagent")
        #expect(AgyHookMapper.stdoutResponse(for: subagentPreData) == #"{"decision":"allow"}"#)

        let otherPreToolData = Data(#"{"hookEventName":"PreToolUse","toolCall":{"id":"tc-2","name":"run_command"}}"#.utf8)
        #expect(AgyHookMapper.mapHookPayload(otherPreToolData, sessionID: sessionID) == nil)
        #expect(AgyHookMapper.stdoutResponse(for: otherPreToolData) == #"{"decision":"allow"}"#)

        let stopErrorData = Data(#"{"hookEventName":"Stop","terminationReason":"ERROR","error":"Model request failed","fullyIdle":true}"#.utf8)
        let stopErrorEvent = AgyHookMapper.mapHookPayload(stopErrorData, sessionID: sessionID)
        #expect(stopErrorEvent?.event == .error)
        #expect(stopErrorEvent?.reason == "Model request failed")
        #expect(AgyHookMapper.stdoutResponse(for: stopErrorData) == "{}")

        let stopErrorFallbackData = Data(#"{"hookEventName":"Stop","terminationReason":"ERROR","fullyIdle":true}"#.utf8)
        let stopErrorFallbackEvent = AgyHookMapper.mapHookPayload(stopErrorFallbackData, sessionID: sessionID)
        #expect(stopErrorFallbackEvent?.event == .error)
        #expect(stopErrorFallbackEvent?.reason == "ERROR")

        let stopIdleData = Data(#"{"hookEventName":"Stop","terminationReason":"STOP","fullyIdle":true}"#.utf8)
        let stopIdleEvent = AgyHookMapper.mapHookPayload(stopIdleData, sessionID: sessionID)
        #expect(stopIdleEvent?.event == .taskEnd)

        let stopDefaultIdleData = Data(#"{"hookEventName":"Stop"}"#.utf8)
        let stopDefaultIdleEvent = AgyHookMapper.mapHookPayload(stopDefaultIdleData, sessionID: sessionID)
        #expect(stopDefaultIdleEvent?.event == .taskEnd)

        let stopNotIdleData = Data(#"{"hookEventName":"Stop","terminationReason":"STOP","fullyIdle":false}"#.utf8)
        #expect(AgyHookMapper.mapHookPayload(stopNotIdleData, sessionID: sessionID) == nil)

        let stopTerminalStepData = Data(#"{"hookEventName":"Stop","terminationReason":"TERMINAL_STEP_TYPE","fullyIdle":true}"#.utf8)
        #expect(AgyHookMapper.mapHookPayload(stopTerminalStepData, sessionID: sessionID) == nil)

        let malformed = Data("not json".utf8)
        #expect(AgyHookMapper.mapHookPayload(malformed, sessionID: sessionID) == nil)
        #expect(AgyHookMapper.stdoutResponse(for: malformed) == "{}")
        #expect(AgyHookMapper.stdoutResponse(for: Data()) == "{}")
    }

    @Test("AgyHooksConfig and AgyHooksInstaller install and uninstall phasm entry idempotently")
    func agyHooksInstallAndUninstall() throws {
        let sessionID = UUID()
        let explicitCmd = AgyHooksConfig.hookCommand(
            phasmExecutablePath: "/Applications/Phasm.app/Contents/MacOS/phasm",
            sessionID: sessionID,
            socketPath: "/tmp/phasm control.sock"
        )
        #expect(explicitCmd == "/Applications/Phasm.app/Contents/MacOS/phasm hook agy --session \(sessionID.uuidString) --socket '/tmp/phasm control.sock'")

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-agy-hooks-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let hooksURL = dir.appendingPathComponent("hooks.json")
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(!AgyHooksInstaller.isInstalled(hooksURL: hooksURL))

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let existingJSON = """
        {
          "other-tool": {
            "Stop": [
              {
                "hooks": [
                  { "type": "command", "command": "/usr/local/bin/other-hook" }
                ]
              }
            ]
          }
        }
        """
        try Data(existingJSON.utf8).write(to: hooksURL)
        #expect(!AgyHooksInstaller.isInstalled(hooksURL: hooksURL))

        try AgyHooksInstaller.install(hooksURL: hooksURL, phasmExecutablePath: "/Applications/Phasm.app/Contents/MacOS/phasm")
        // Install twice to verify idempotency
        try AgyHooksInstaller.install(hooksURL: hooksURL, phasmExecutablePath: "/Applications/Phasm.app/Contents/MacOS/phasm")
        #expect(AgyHooksInstaller.isInstalled(hooksURL: hooksURL))

        let rawData = try Data(contentsOf: hooksURL)
        let rawText = String(data: rawData, encoding: .utf8)
        #expect(rawText?.contains(#"\/"#) == false)
        #expect(rawText?.contains("/Applications/Phasm.app/Contents/MacOS/phasm hook agy") == true)

        let installedRoot = try JSONSerialization.jsonObject(with: rawData) as? [String: Any]
        #expect(installedRoot?["other-tool"] != nil)
        let phasmEntry = installedRoot?["phasm"] as? [String: Any]
        #expect(phasmEntry != nil)

        for event in ["PreInvocation", "Stop"] {
            let handlers = phasmEntry?[event] as? [[String: Any]]
            #expect(handlers?.count == 1)
            #expect(handlers?.first?["hooks"] == nil)
            #expect(handlers?.first?["matcher"] == nil)
            #expect(handlers?.first?["type"] as? String == "command")
            #expect(handlers?.first?["command"] as? String == "/Applications/Phasm.app/Contents/MacOS/phasm hook agy")
            #expect(handlers?.first?["timeout"] as? Int == 5)
        }

        for event in AgyHooksConfig.groupedEvents {
            let groups = phasmEntry?[event] as? [[String: Any]]
            #expect(groups?.count == 1)
            #expect(groups?.first?["matcher"] as? String == "ask_question|invoke_subagent")
            let innerHooks = groups?.first?["hooks"] as? [[String: Any]]
            #expect(innerHooks?.count == 1)
            #expect(innerHooks?.first?["type"] as? String == "command")
            #expect(innerHooks?.first?["command"] as? String == "/Applications/Phasm.app/Contents/MacOS/phasm hook agy")
            #expect(innerHooks?.first?["timeout"] as? Int == 5)
        }

        // Wrapped PreInvocation/Stop entries must fail isInstalled validation
        let wrappedFlatHooksURL = dir.appendingPathComponent("wrapped-hooks.json")
        let wrappedFlatJSON = """
        {
          "phasm": {
            "PreInvocation": [
              {
                "hooks": [
                  { "type": "command", "command": "/Applications/Phasm.app/Contents/MacOS/phasm hook agy", "timeout": 5 }
                ]
              }
            ],
            "PreToolUse": [
              {
                "matcher": "ask_question|invoke_subagent",
                "hooks": [
                  { "type": "command", "command": "/Applications/Phasm.app/Contents/MacOS/phasm hook agy", "timeout": 5 }
                ]
              }
            ],
            "PostToolUse": [
              {
                "matcher": "ask_question|invoke_subagent",
                "hooks": [
                  { "type": "command", "command": "/Applications/Phasm.app/Contents/MacOS/phasm hook agy", "timeout": 5 }
                ]
              }
            ],
            "Stop": [
              {
                "hooks": [
                  { "type": "command", "command": "/Applications/Phasm.app/Contents/MacOS/phasm hook agy", "timeout": 5 }
                ]
              }
            ]
          }
        }
        """
        try Data(wrappedFlatJSON.utf8).write(to: wrappedFlatHooksURL)
        #expect(!AgyHooksInstaller.isInstalled(hooksURL: wrappedFlatHooksURL))

        try AgyHooksInstaller.uninstall(hooksURL: hooksURL)
        #expect(!AgyHooksInstaller.isInstalled(hooksURL: hooksURL))
        let uninstalledRoot = try JSONSerialization.jsonObject(with: Data(contentsOf: hooksURL)) as? [String: Any]
        #expect(uninstalledRoot?["phasm"] == nil)
        #expect(uninstalledRoot?["other-tool"] != nil)
    }

    @Test("CodexHookMapper maps Codex CLI hook payloads")
    func codexHookMapping() {
        let sessionID = UUID()

        let promptData = Data(#"{"hook_event_name":"UserPromptSubmit","prompt":"Fix codex hooks","cwd":"/tmp/codex-repo"}"#.utf8)
        let promptEvent = CodexHookMapper.mapHookPayload(promptData, sessionID: sessionID)
        #expect(promptEvent?.event == .taskStart)
        #expect(promptEvent?.title == "Fix codex hooks")
        #expect(promptEvent?.sessionID == sessionID)
        #expect(promptEvent?.cwd == "/tmp/codex-repo")

        let subStartData = Data(#"{"hook_event_name":"SubagentStart","subagent_id":"sub-42","subagent_type":"reviewer","parent_agent_id":"root-1"}"#.utf8)
        let subStartEvent = CodexHookMapper.mapHookPayload(subStartData, sessionID: sessionID)
        #expect(subStartEvent?.event == .subagentStart)
        #expect(subStartEvent?.agentID == "sub-42")
        #expect(subStartEvent?.title == "reviewer")
        #expect(subStartEvent?.parentAgentID == "root-1")
        #expect(subStartEvent?.sessionID == sessionID)

        let subStopData = Data(#"{"hook_event_name":"SubagentStop","tool_use_id":"tu-7","description":"Run tests"}"#.utf8)
        let subStopEvent = CodexHookMapper.mapHookPayload(subStopData, sessionID: sessionID)
        #expect(subStopEvent?.event == .subagentEnd)
        #expect(subStopEvent?.agentID == "tu-7")
        #expect(subStopEvent?.title == "Run tests")

        let permData = Data(#"{"hook_event_name":"PermissionRequest","tool_name":"shell","reason":"Approve git push"}"#.utf8)
        let permEvent = CodexHookMapper.mapHookPayload(permData, sessionID: sessionID)
        #expect(permEvent?.event == .needsInput)
        #expect(permEvent?.tool == "shell")
        #expect(permEvent?.reason == "Approve git push")

        let permToolFallbackData = Data(#"{"hook_event_name":"PermissionRequest","tool_name":"exec_command"}"#.utf8)
        let permToolFallbackEvent = CodexHookMapper.mapHookPayload(permToolFallbackData, sessionID: sessionID)
        #expect(permToolFallbackEvent?.event == .needsInput)
        #expect(permToolFallbackEvent?.reason == "exec_command")

        let notifData = Data(#"{"hook_event_name":"Notification","message":"Waiting for confirmation"}"#.utf8)
        let notifEvent = CodexHookMapper.mapHookPayload(notifData, sessionID: sessionID)
        #expect(notifEvent?.event == .needsInput)
        #expect(notifEvent?.reason == "Waiting for confirmation")

        let preUserInputData = Data(#"{"hook_event_name":"PreToolUse","tool_name":"request_user_input","cwd":"/tmp/codex-repo","tool_input":{"questions":[{"header":"Auth","question":"Which auth flow?"}]}}"#.utf8)
        let preUserInputEvent = CodexHookMapper.mapHookPayload(preUserInputData, sessionID: sessionID)
        #expect(preUserInputEvent?.event == .needsInput)
        #expect(preUserInputEvent?.tool == "request_user_input")
        #expect(preUserInputEvent?.cwd == "/tmp/codex-repo")
        #expect(preUserInputEvent?.reason == "Which auth flow?")
        #expect(preUserInputEvent?.sessionID == sessionID)

        let preUserInputHeaderData = Data(#"{"hook_event_name":"PreToolUse","tool_name":"request_user_input","tool_input":{"questions":[{"header":"Scope"}]}}"#.utf8)
        let preUserInputHeaderEvent = CodexHookMapper.mapHookPayload(preUserInputHeaderData, sessionID: sessionID)
        #expect(preUserInputHeaderEvent?.event == .needsInput)
        #expect(preUserInputHeaderEvent?.reason == "Scope")

        let preUserInputFlatData = Data(#"{"hook_event_name":"PreToolUse","tool_name":"request_user_input","tool_input":{"question":"Continue migration?"}}"#.utf8)
        let preUserInputFlatEvent = CodexHookMapper.mapHookPayload(preUserInputFlatData, sessionID: sessionID)
        #expect(preUserInputFlatEvent?.event == .needsInput)
        #expect(preUserInputFlatEvent?.reason == "Continue migration?")

        let preUserInputFallbackData = Data(#"{"hook_event_name":"PreToolUse","tool_name":"request_user_input"}"#.utf8)
        let preUserInputFallbackEvent = CodexHookMapper.mapHookPayload(preUserInputFallbackData, sessionID: sessionID)
        #expect(preUserInputFallbackEvent?.event == .needsInput)
        #expect(preUserInputFallbackEvent?.reason == "Waiting for user input")

        let preOtherToolData = Data(#"{"hook_event_name":"PreToolUse","tool_name":"shell"}"#.utf8)
        #expect(CodexHookMapper.mapHookPayload(preOtherToolData, sessionID: sessionID) == nil)

        let postUserInputData = Data(#"{"hook_event_name":"PostToolUse","tool_name":"request_user_input","cwd":"/tmp/codex-repo"}"#.utf8)
        let postUserInputEvent = CodexHookMapper.mapHookPayload(postUserInputData, sessionID: sessionID)
        #expect(postUserInputEvent?.event == .taskStart)
        #expect(postUserInputEvent?.tool == "request_user_input")
        #expect(postUserInputEvent?.cwd == "/tmp/codex-repo")
        #expect(postUserInputEvent?.sessionID == sessionID)

        let postOtherToolData = Data(#"{"hook_event_name":"PostToolUse","tool_name":"shell"}"#.utf8)
        #expect(CodexHookMapper.mapHookPayload(postOtherToolData, sessionID: sessionID) == nil)

        let stopData = Data(#"{"hook_event_name":"Stop","cwd":"/tmp/codex-repo"}"#.utf8)
        let stopEvent = CodexHookMapper.mapHookPayload(stopData, sessionID: sessionID)
        #expect(stopEvent?.event == .taskEnd)
        #expect(stopEvent?.cwd == "/tmp/codex-repo")

        let unknownData = Data(#"{"hook_event_name":"PreToolUse"}"#.utf8)
        #expect(CodexHookMapper.mapHookPayload(unknownData, sessionID: sessionID) == nil)
        #expect(CodexHookMapper.mapHookPayload(Data("not json".utf8), sessionID: sessionID) == nil)
        #expect(CodexHookMapper.mapHookPayload(Data(), sessionID: sessionID) == nil)
    }

    @Test("AppWorkspaceState matches Codex terminal by cwd when sessionID is absent")
    func applyAgentEventMatchingCWD() {
        let repoA = URL(fileURLWithPath: "/tmp/codex-ws-a")
        let repoB = URL(fileURLWithPath: "/tmp/codex-ws-b")
        var wsA = WorkspaceContext(rootURL: repoA)
        var wsB = WorkspaceContext(rootURL: repoB)

        let zshSession = TerminalSession(
            title: "zsh 1",
            workingDirectory: repoA,
            foregroundProcess: "zsh"
        )
        let codexSession = TerminalSession(
            title: "Codex",
            workingDirectory: repoA,
            foregroundProcess: "Codex",
            initialCommand: "codex"
        )
        let otherSession = TerminalSession(
            title: "Codex",
            workingDirectory: repoB,
            foregroundProcess: "Codex",
            initialCommand: "codex"
        )

        let zshTab = wsA.openTerminal(zshSession)
        let codexTab = wsA.openTerminal(codexSession)
        _ = wsA.selectTab(id: zshTab.id)
        _ = wsB.openTerminal(otherSession)

        var appState = AppWorkspaceState(workspaces: [wsA, wsB], activeWorkspaceID: wsA.id)

        let startEvent = ControlAgentEvent(
            sessionID: nil,
            event: .taskStart,
            title: "Fix tests",
            cwd: repoA.appendingPathComponent("Sources").path
        )
        let transition = appState.applyAgentEvent(
            startEvent,
            matchingCWD: repoA.appendingPathComponent("Sources").path,
            preferredAgentHint: "codex"
        )

        #expect(transition?.workspaceID == wsA.id)
        #expect(transition?.tabID == codexTab.id)
        #expect(transition?.previousStatus == .idle)
        #expect(transition?.newStatus == .working)

        let works = appState.allTerminalWorks()
        #expect(works.first { $0.tabID == codexTab.id }?.session.agentState.status == .working)
        #expect(works.first { $0.tabID == zshTab.id }?.session.agentState.status == .idle)

        let unmatched = appState.applyAgentEvent(
            ControlAgentEvent(event: .taskEnd, cwd: "/tmp/unrelated-repo"),
            matchingCWD: "/tmp/unrelated-repo",
            preferredAgentHint: "codex"
        )
        #expect(unmatched == nil)
    }

    @Test("CodexHooksConfig and CodexHooksInstaller merge and uninstall idempotently")
    func codexHooksInstallAndUninstall() throws {
        let sessionID = UUID()
        let explicitCmd = CodexHooksConfig.hookCommand(
            phasmExecutablePath: "/Applications/Phasm.app/Contents/MacOS/phasm",
            sessionID: sessionID,
            socketPath: "/tmp/phasm control.sock"
        )
        #expect(explicitCmd == "/Applications/Phasm.app/Contents/MacOS/phasm hook codex --session \(sessionID.uuidString) --socket '/tmp/phasm control.sock'")

        let customHomeURL = CodexHooksInstaller.hooksURL(environment: ["CODEX_HOME": "/tmp/custom-codex"])
        #expect(customHomeURL.path == "/tmp/custom-codex/hooks.json")

        let defaultHomeURL = CodexHooksInstaller.hooksURL(environment: [:])
        #expect(defaultHomeURL.path == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/hooks.json").path)

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-codex-hooks-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let hooksURL = dir.appendingPathComponent("hooks.json")
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(!CodexHooksInstaller.isInstalled(hooksURL: hooksURL))

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let existingJSON = """
        {
          "version": 1,
          "hooks": {
            "PreToolUse": [
              {
                "matcher": "Bash",
                "hooks": [
                  { "type": "command", "command": "/usr/local/bin/user-pretool-hook" }
                ]
              }
            ],
            "Stop": [
              {
                "matcher": "",
                "hooks": [
                  { "type": "command", "command": "/usr/local/bin/user-codex-hook" }
                ]
              }
            ]
          }
        }
        """
        try Data(existingJSON.utf8).write(to: hooksURL)
        #expect(!CodexHooksInstaller.isInstalled(hooksURL: hooksURL))

        try CodexHooksInstaller.install(hooksURL: hooksURL, phasmExecutablePath: "/Applications/Phasm.app/Contents/MacOS/phasm")
        // Install twice to verify idempotency
        try CodexHooksInstaller.install(hooksURL: hooksURL, phasmExecutablePath: "/Applications/Phasm.app/Contents/MacOS/phasm")
        #expect(CodexHooksInstaller.isInstalled(hooksURL: hooksURL))

        let rawData = try Data(contentsOf: hooksURL)
        let rawText = String(data: rawData, encoding: .utf8)
        #expect(rawText?.contains(#"\/"#) == false)
        #expect(rawText?.contains("/Applications/Phasm.app/Contents/MacOS/phasm hook codex") == true)

        let installedRoot = try JSONSerialization.jsonObject(with: rawData) as? [String: Any]
        #expect(installedRoot?["version"] as? Int == 1)
        let hooks = installedRoot?["hooks"] as? [String: Any]
        let stopEntries = hooks?["Stop"] as? [[String: Any]]
        #expect(stopEntries?.count == 2)
        #expect(stopEntries?.last?["matcher"] as? String == "")
        let stopInner = stopEntries?.last?["hooks"] as? [[String: Any]]
        #expect(stopInner?.first?["type"] as? String == "command")
        #expect(stopInner?.first?["command"] as? String == "/Applications/Phasm.app/Contents/MacOS/phasm hook codex")
        #expect(stopInner?.first?["timeout"] as? Int == 5)

        let preToolEntries = hooks?["PreToolUse"] as? [[String: Any]]
        #expect(preToolEntries?.count == 2)
        #expect(preToolEntries?.first?["matcher"] as? String == "Bash")
        #expect(preToolEntries?.last?["matcher"] as? String == "request_user_input")
        let preToolInner = preToolEntries?.last?["hooks"] as? [[String: Any]]
        #expect(preToolInner?.first?["type"] as? String == "command")
        #expect(preToolInner?.first?["command"] as? String == "/Applications/Phasm.app/Contents/MacOS/phasm hook codex")
        #expect(preToolInner?.first?["timeout"] as? Int == 5)

        let postToolEntries = hooks?["PostToolUse"] as? [[String: Any]]
        #expect(postToolEntries?.count == 1)
        #expect(postToolEntries?.first?["matcher"] as? String == "request_user_input")

        let notificationEntries = hooks?["Notification"] as? [[String: Any]]
        #expect(notificationEntries?.count == 1)
        #expect(notificationEntries?.first?["matcher"] as? String == "")

        for event in CodexHooksConfig.supportedEvents where event != "Stop" && event != "PreToolUse" {
            let entries = hooks?[event] as? [[String: Any]]
            #expect(entries?.count == 1)
            #expect(entries?.first?["matcher"] as? String == CodexHooksConfig.matcher(for: event))
            let inner = entries?.first?["hooks"] as? [[String: Any]]
            #expect(inner?.first?["type"] as? String == "command")
            #expect(inner?.first?["command"] as? String == "/Applications/Phasm.app/Contents/MacOS/phasm hook codex")
            #expect(inner?.first?["timeout"] as? Int == 5)
        }

        try CodexHooksInstaller.uninstall(hooksURL: hooksURL)
        #expect(!CodexHooksInstaller.isInstalled(hooksURL: hooksURL))
        let uninstalledRoot = try JSONSerialization.jsonObject(with: Data(contentsOf: hooksURL)) as? [String: Any]
        #expect(uninstalledRoot?["version"] as? Int == 1)
        let remainingHooks = uninstalledRoot?["hooks"] as? [String: Any]
        let remainingStop = remainingHooks?["Stop"] as? [[String: Any]]
        #expect(remainingStop?.count == 1)
        let remainingPreTool = remainingHooks?["PreToolUse"] as? [[String: Any]]
        #expect(remainingPreTool?.count == 1)
        #expect(remainingPreTool?.first?["matcher"] as? String == "Bash")
        #expect(remainingHooks?["PostToolUse"] == nil)
        #expect(remainingHooks?["Notification"] == nil)
        #expect(remainingHooks?["UserPromptSubmit"] == nil)
    }

    @Test("PhasmCLIParser parses all subcommands and path locations")
    func cliParserTests() throws {
        let sessionID = UUID()
        let env = ["PHASM_SESSION_ID": sessionID.uuidString]

        let openCmd = try PhasmCLIParser.parse(
            arguments: ["open", "Sources/App.swift:42:5"],
            environment: env,
            currentDirectory: "/repo"
        )
        #expect(openCmd == .open(path: "/repo/Sources/App.swift", line: 42, column: 5, sessionID: sessionID))

        let diffCmd = try PhasmCLIParser.parse(
            arguments: ["diff", "README.md"],
            environment: env,
            currentDirectory: "/repo"
        )
        #expect(diffCmd == .diff(path: "/repo/README.md", sessionID: sessionID))

        let notifyCmd = try PhasmCLIParser.parse(
            arguments: ["notify", "Done", "All", "tests", "passed"],
            environment: env,
            currentDirectory: "/repo"
        )
        #expect(notifyCmd == .notify(sessionID: sessionID, title: "Done", body: "All tests passed"))

        let hookCmd = try PhasmCLIParser.parse(
            arguments: ["hook", "claude"],
            environment: env,
            currentDirectory: "/repo"
        )
        #expect(hookCmd == .hookClaude(sessionID: sessionID, socketPath: nil))

        let hookEnvSocketCmd = try PhasmCLIParser.parse(
            arguments: ["hook", "claude"],
            environment: [
                "PHASM_SESSION_ID": sessionID.uuidString,
                "PHASM_SOCKET": "/tmp/env.sock",
            ],
            currentDirectory: "/repo"
        )
        #expect(hookEnvSocketCmd == .hookClaude(sessionID: sessionID, socketPath: "/tmp/env.sock"))

        let explicitSessionID = UUID()
        let hookExplicitCmd = try PhasmCLIParser.parse(
            arguments: ["hook", "claude", "--session", explicitSessionID.uuidString, "--socket", "/tmp/explicit.sock"],
            environment: [
                "PHASM_SESSION_ID": sessionID.uuidString,
                "PHASM_SOCKET": "/tmp/env.sock",
            ],
            currentDirectory: "/repo"
        )
        #expect(hookExplicitCmd == .hookClaude(sessionID: explicitSessionID, socketPath: "/tmp/explicit.sock"))

        let installCmd = try PhasmCLIParser.parse(
            arguments: ["install-hooks", "claude", "--uninstall"],
            environment: env,
            currentDirectory: "/repo"
        )
        #expect(installCmd == .installHooksClaude(uninstall: true))

        let hookAgyCmd = try PhasmCLIParser.parse(
            arguments: ["hook", "agy"],
            environment: [
                "PHASM_SESSION_ID": sessionID.uuidString,
                "PHASM_SOCKET": "/tmp/env.sock",
            ],
            currentDirectory: "/repo"
        )
        #expect(hookAgyCmd == .hookAgy(sessionID: sessionID, socketPath: "/tmp/env.sock"))

        let hookAgyExplicitCmd = try PhasmCLIParser.parse(
            arguments: ["hook", "agy", "--session", explicitSessionID.uuidString, "--socket", "/tmp/agy.sock"],
            environment: env,
            currentDirectory: "/repo"
        )
        #expect(hookAgyExplicitCmd == .hookAgy(sessionID: explicitSessionID, socketPath: "/tmp/agy.sock"))

        let installAgyCmd = try PhasmCLIParser.parse(
            arguments: ["install-hooks", "agy"],
            environment: env,
            currentDirectory: "/repo"
        )
        #expect(installAgyCmd == .installHooksAgy(uninstall: false))

        let uninstallAgyCmd = try PhasmCLIParser.parse(
            arguments: ["install-hooks", "agy", "--uninstall"],
            environment: env,
            currentDirectory: "/repo"
        )
        #expect(uninstallAgyCmd == .installHooksAgy(uninstall: true))

        let hookCodexCmd = try PhasmCLIParser.parse(
            arguments: ["hook", "codex"],
            environment: [
                "PHASM_SESSION_ID": sessionID.uuidString,
                "PHASM_SOCKET": "/tmp/env.sock",
            ],
            currentDirectory: "/repo"
        )
        #expect(hookCodexCmd == .hookCodex(sessionID: sessionID, socketPath: "/tmp/env.sock"))

        let hookCodexExplicitCmd = try PhasmCLIParser.parse(
            arguments: ["hook", "codex", "--session", explicitSessionID.uuidString, "--socket", "/tmp/codex.sock"],
            environment: env,
            currentDirectory: "/repo"
        )
        #expect(hookCodexExplicitCmd == .hookCodex(sessionID: explicitSessionID, socketPath: "/tmp/codex.sock"))

        let installCodexCmd = try PhasmCLIParser.parse(
            arguments: ["install-hooks", "codex"],
            environment: env,
            currentDirectory: "/repo"
        )
        #expect(installCodexCmd == .installHooksCodex(uninstall: false))

        let uninstallCodexCmd = try PhasmCLIParser.parse(
            arguments: ["install-hooks", "codex", "--uninstall"],
            environment: env,
            currentDirectory: "/repo"
        )
        #expect(uninstallCodexCmd == .installHooksCodex(uninstall: true))

        let eventCmd = try PhasmCLIParser.parse(
            arguments: ["event", "needs_input", "--reason", "Approve edit"],
            environment: env,
            currentDirectory: "/repo"
        )
        if case .event(let ev) = eventCmd {
            #expect(ev.sessionID == sessionID)
            #expect(ev.event == .needsInput)
            #expect(ev.reason == "Approve edit")
        } else {
            Issue.record("Expected .event command")
        }
    }

    @Test("PhasmCLIParser.resolveSocketPath skips default symlink fallback for hook codex")
    func cliParserResolveSocketPath() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-cli-sock-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fallbackURL = dir.appendingPathComponent("control.sock")
        try Data().write(to: fallbackURL)

        // Hooks and events must not fall back to default symlink when outside Phasm
        #expect(PhasmCLIParser.resolveSocketPath(
            for: .hookCodex(sessionID: nil, socketPath: nil),
            environment: [:],
            defaultSymlinkURL: fallbackURL
        ) == nil)
        #expect(PhasmCLIParser.resolveSocketPath(
            for: .hookClaude(sessionID: nil, socketPath: nil),
            environment: [:],
            defaultSymlinkURL: fallbackURL
        ) == nil)
        #expect(PhasmCLIParser.resolveSocketPath(
            for: .hookAgy(sessionID: nil, socketPath: nil),
            environment: [:],
            defaultSymlinkURL: fallbackURL
        ) == nil)
        #expect(PhasmCLIParser.resolveSocketPath(
            for: .event(ControlAgentEvent(event: .taskStart)),
            environment: [:],
            defaultSymlinkURL: fallbackURL
        ) == nil)

        // Explicit socketPath or PHASM_SOCKET works for hook codex
        #expect(PhasmCLIParser.resolveSocketPath(
            for: .hookCodex(sessionID: nil, socketPath: "/tmp/explicit.sock"),
            environment: ["PHASM_SOCKET": "/tmp/env.sock"],
            defaultSymlinkURL: fallbackURL
        ) == "/tmp/explicit.sock")
        #expect(PhasmCLIParser.resolveSocketPath(
            for: .hookCodex(sessionID: nil, socketPath: nil),
            environment: ["PHASM_SOCKET": "  /tmp/env.sock  "],
            defaultSymlinkURL: fallbackURL
        ) == "/tmp/env.sock")

        // User-invoked workspace commands still fall back to default symlink
        #expect(PhasmCLIParser.resolveSocketPath(
            for: .open(path: "/tmp/a.swift", line: nil, column: nil, sessionID: nil),
            environment: [:],
            defaultSymlinkURL: fallbackURL
        ) == fallbackURL.path)
        #expect(PhasmCLIParser.resolveSocketPath(
            for: .diff(path: "/tmp/a.swift", sessionID: nil),
            environment: [:],
            defaultSymlinkURL: fallbackURL
        ) == fallbackURL.path)
        #expect(PhasmCLIParser.resolveSocketPath(
            for: .notify(sessionID: nil, title: "Done", body: nil),
            environment: [:],
            defaultSymlinkURL: fallbackURL
        ) == fallbackURL.path)
    }

    @Test("PhasmCLIParser.resolveSocketPath returns nil for all hook commands when PHASM_HEADLESS is enabled")
    func cliParserResolveSocketPathSkipsHooksInHeadlessSubprocess() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-cli-headless-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fallbackURL = dir.appendingPathComponent("control.sock")
        try Data().write(to: fallbackURL)

        let hookCommands: [PhasmCLICommand] = [
            .hookClaude(sessionID: UUID(), socketPath: "/tmp/explicit.sock"),
            .hookAgy(sessionID: UUID(), socketPath: "/tmp/explicit.sock"),
            .hookCodex(sessionID: UUID(), socketPath: "/tmp/explicit.sock"),
            .hookOpenCode(sessionID: UUID(), socketPath: "/tmp/explicit.sock"),
        ]

        for headlessValue in ["1", "true"] {
            let env = [
                "PHASM_HEADLESS": headlessValue,
                "PHASM_SOCKET": "/tmp/env.sock",
            ]
            for command in hookCommands {
                #expect(PhasmCLIParser.resolveSocketPath(
                    for: command,
                    environment: env,
                    defaultSymlinkURL: fallbackURL
                ) == nil)
            }
        }
    }

    @Test("HookCommandParser extracts unquoted and POSIX-quoted executable paths")
    func hookCommandParserExecutablePaths() {
        #expect(
            HookCommandParser.executablePath(from: "/Applications/Phasm.app/Contents/MacOS/phasm hook claude")
                == "/Applications/Phasm.app/Contents/MacOS/phasm"
        )
        #expect(
            HookCommandParser.executablePath(from: "  '/Applications/Phasm Beta.app/Contents/MacOS/phasm' hook agy")
                == "/Applications/Phasm Beta.app/Contents/MacOS/phasm"
        )
        let singleQuotedPath = "/Users/o'brien/My Apps/Phasm.app/Contents/MacOS/phasm"
        let cmd = CodexHooksConfig.hookCommand(phasmExecutablePath: singleQuotedPath)
        #expect(HookCommandParser.executablePath(from: cmd) == singleQuotedPath)
        #expect(
            HookCommandParser.executablePath(from: "/tmp/with\\ space/phasm hook claude")
                == "/tmp/with space/phasm"
        )
        #expect(HookCommandParser.executablePath(from: "   ") == nil)
        #expect(HookCommandParser.executablePath(from: "'/unterminated/phasm hook claude") == nil)
    }

    @Test("Hook installers validate expected executable path and executability")
    func hookInstallersExecutableValidation() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-hook-exec-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let installedPath = "/Users/o'brien/My Apps/Phasm.app/Contents/MacOS/phasm"
        let movedPath = "/Applications/Phasm.app/Contents/MacOS/phasm"
        let nonStandardPath = "/Users/o'brien/My Apps/./Phasm.app/Contents/MacOS/phasm"

        let claudeURL = dir.appendingPathComponent("claude-settings.json")
        try ClaudeHooksInstaller.install(settingsURL: claudeURL, phasmExecutablePath: installedPath)
        #expect(ClaudeHooksInstaller.isInstalled(
            settingsURL: claudeURL,
            expectedExecutablePath: nonStandardPath,
            isExecutable: { $0 == installedPath }
        ))
        #expect(!ClaudeHooksInstaller.isInstalled(
            settingsURL: claudeURL,
            expectedExecutablePath: movedPath,
            isExecutable: { _ in true }
        ))
        #expect(!ClaudeHooksInstaller.isInstalled(
            settingsURL: claudeURL,
            expectedExecutablePath: installedPath,
            isExecutable: { _ in false }
        ))

        let agyURL = dir.appendingPathComponent("agy-hooks.json")
        try AgyHooksInstaller.install(hooksURL: agyURL, phasmExecutablePath: installedPath)
        #expect(AgyHooksInstaller.isInstalled(
            hooksURL: agyURL,
            expectedExecutablePath: nonStandardPath,
            isExecutable: { $0 == installedPath }
        ))
        #expect(!AgyHooksInstaller.isInstalled(
            hooksURL: agyURL,
            expectedExecutablePath: movedPath,
            isExecutable: { _ in true }
        ))
        #expect(!AgyHooksInstaller.isInstalled(
            hooksURL: agyURL,
            expectedExecutablePath: installedPath,
            isExecutable: { _ in false }
        ))

        let codexURL = dir.appendingPathComponent("codex-hooks.json")
        try CodexHooksInstaller.install(hooksURL: codexURL, phasmExecutablePath: installedPath)
        #expect(CodexHooksInstaller.isInstalled(
            hooksURL: codexURL,
            expectedExecutablePath: nonStandardPath,
            isExecutable: { $0 == installedPath }
        ))
        #expect(!CodexHooksInstaller.isInstalled(
            hooksURL: codexURL,
            expectedExecutablePath: movedPath,
            isExecutable: { _ in true }
        ))
        #expect(!CodexHooksInstaller.isInstalled(
            hooksURL: codexURL,
            expectedExecutablePath: installedPath,
            isExecutable: { _ in false }
        ))
    }

    @Test("Hook installers detect existing Phasm hooks and refresh only when needed")
    func hookInstallersHasPhasmHooksAndRefresh() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-hook-refresh-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let oldPath = "/Volumes/Phasm/Phasm.app/Contents/MacOS/phasm"
        let newPath = "/Applications/Phasm.app/Contents/MacOS/phasm"

        // Missing files: no-op and never creates files
        let missingClaude = dir.appendingPathComponent("missing-claude.json")
        let missingAgy = dir.appendingPathComponent("missing-agy.json")
        let missingCodex = dir.appendingPathComponent("missing-codex.json")
        #expect(!ClaudeHooksInstaller.hasPhasmHooks(settingsURL: missingClaude))
        #expect(!AgyHooksInstaller.hasPhasmHooks(hooksURL: missingAgy))
        #expect(!CodexHooksInstaller.hasPhasmHooks(hooksURL: missingCodex))
        #expect(try !ClaudeHooksInstaller.refreshIfInstalled(settingsURL: missingClaude, phasmExecutablePath: newPath, isExecutable: { _ in true }))
        #expect(try !AgyHooksInstaller.refreshIfInstalled(hooksURL: missingAgy, phasmExecutablePath: newPath, isExecutable: { _ in true }))
        #expect(try !CodexHooksInstaller.refreshIfInstalled(hooksURL: missingCodex, phasmExecutablePath: newPath, isExecutable: { _ in true }))
        #expect(!FileManager.default.fileExists(atPath: missingClaude.path))
        #expect(!FileManager.default.fileExists(atPath: missingAgy.path))
        #expect(!FileManager.default.fileExists(atPath: missingCodex.path))

        // Claude: path change + incomplete events refresh, then no-op when up to date
        let claudeURL = dir.appendingPathComponent("claude.json")
        let outdatedClaudeJSON = """
        {
          "theme": "dark",
          "hooks": {
            "Stop": [
              {
                "matcher": "",
                "hooks": [
                  { "type": "command", "command": "\(oldPath) hook claude" }
                ]
              }
            ]
          }
        }
        """
        try Data(outdatedClaudeJSON.utf8).write(to: claudeURL)
        #expect(ClaudeHooksInstaller.hasPhasmHooks(settingsURL: claudeURL))
        #expect(!ClaudeHooksInstaller.isInstalled(settingsURL: claudeURL, expectedExecutablePath: newPath, isExecutable: { _ in true }))
        #expect(try ClaudeHooksInstaller.refreshIfInstalled(settingsURL: claudeURL, phasmExecutablePath: newPath, isExecutable: { _ in true }))
        #expect(ClaudeHooksInstaller.isInstalled(settingsURL: claudeURL, expectedExecutablePath: newPath, isExecutable: { _ in true }))
        #expect(try !ClaudeHooksInstaller.refreshIfInstalled(settingsURL: claudeURL, phasmExecutablePath: newPath, isExecutable: { _ in true }))

        // Agy: outdated wrapped schema & matcher refresh, then no-op when up to date
        let agyURL = dir.appendingPathComponent("agy.json")
        let outdatedAgyJSON = """
        {
          "other-tool": { "Stop": [] },
          "phasm": {
            "PreInvocation": [
              {
                "hooks": [
                  { "type": "command", "command": "\(oldPath) hook agy", "timeout": 5 }
                ]
              }
            ],
            "PreToolUse": [
              {
                "matcher": "ask_question",
                "hooks": [
                  { "type": "command", "command": "\(oldPath) hook agy", "timeout": 5 }
                ]
              }
            ]
          }
        }
        """
        try Data(outdatedAgyJSON.utf8).write(to: agyURL)
        #expect(AgyHooksInstaller.hasPhasmHooks(hooksURL: agyURL))
        #expect(!AgyHooksInstaller.isInstalled(hooksURL: agyURL, expectedExecutablePath: newPath, isExecutable: { _ in true }))
        #expect(try AgyHooksInstaller.refreshIfInstalled(hooksURL: agyURL, phasmExecutablePath: newPath, isExecutable: { _ in true }))
        #expect(AgyHooksInstaller.isInstalled(hooksURL: agyURL, expectedExecutablePath: newPath, isExecutable: { _ in true }))
        #expect(try !AgyHooksInstaller.refreshIfInstalled(hooksURL: agyURL, phasmExecutablePath: newPath, isExecutable: { _ in true }))

        // Codex: outdated matcher & old path refresh, then no-op when up to date
        let codexURL = dir.appendingPathComponent("codex.json")
        try CodexHooksInstaller.install(hooksURL: codexURL, phasmExecutablePath: oldPath)
        #expect(CodexHooksInstaller.hasPhasmHooks(hooksURL: codexURL))
        #expect(!CodexHooksInstaller.isInstalled(hooksURL: codexURL, expectedExecutablePath: newPath, isExecutable: { _ in true }))
        #expect(try CodexHooksInstaller.refreshIfInstalled(hooksURL: codexURL, phasmExecutablePath: newPath, isExecutable: { _ in true }))
        #expect(CodexHooksInstaller.isInstalled(hooksURL: codexURL, expectedExecutablePath: newPath, isExecutable: { _ in true }))
        #expect(try !CodexHooksInstaller.refreshIfInstalled(hooksURL: codexURL, phasmExecutablePath: newPath, isExecutable: { _ in true }))

        // Codex: outdated matcher on PreToolUse also triggers refresh
        var codexRoot = try JSONSerialization.jsonObject(with: Data(contentsOf: codexURL)) as? [String: Any] ?? [:]
        var codexHooks = codexRoot["hooks"] as? [String: Any] ?? [:]
        codexHooks["PreToolUse"] = [
            [
                "matcher": "old_matcher",
                "hooks": [
                    ["type": "command", "command": "\(newPath) hook codex", "timeout": 5]
                ],
            ]
        ]
        codexRoot["hooks"] = codexHooks
        try JSONSerialization.data(withJSONObject: codexRoot, options: [.prettyPrinted, .sortedKeys]).write(to: codexURL)
        #expect(CodexHooksInstaller.hasPhasmHooks(hooksURL: codexURL))
        #expect(!CodexHooksInstaller.isInstalled(hooksURL: codexURL, expectedExecutablePath: newPath, isExecutable: { _ in true }))
        #expect(try CodexHooksInstaller.refreshIfInstalled(hooksURL: codexURL, phasmExecutablePath: newPath, isExecutable: { _ in true }))
        #expect(CodexHooksInstaller.isInstalled(hooksURL: codexURL, expectedExecutablePath: newPath, isExecutable: { _ in true }))
    }

    @Test("ControlAgentEvent and hook mappers round-trip externalSessionID, externalAgentKind, and sessionExit")
    func externalSessionAndSessionExitProtocolAndHookMappers() throws {
        let sessionID = UUID()
        let fixedTimestamp = Date(timeIntervalSince1970: 1_700_000_500)
        let event = ControlAgentEvent(
            sessionID: sessionID,
            event: .taskStart,
            title: "Resume test",
            externalSessionID: "sess-abc-123",
            externalAgentKind: .claude,
            timestamp: fixedTimestamp
        )

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let decodedEvent = try decoder.decode(ControlAgentEvent.self, from: try encoder.encode(event))
        #expect(decodedEvent.externalSessionID == "sess-abc-123")
        #expect(decodedEvent.externalAgentKind == .claude)

        let request = ControlRequest.event(event)
        let decodedRequest = try decoder.decode(ControlRequest.self, from: try encoder.encode(request))
        if case .event(let reqEvent) = decodedRequest {
            #expect(reqEvent.externalSessionID == "sess-abc-123")
            #expect(reqEvent.externalAgentKind == .claude)
        } else {
            Issue.record("Expected .event request")
        }

        let exitRequest = ControlRequest.event(ControlAgentEvent(
            sessionID: sessionID,
            event: .sessionExit,
            timestamp: fixedTimestamp
        ))
        let decodedExit = try decoder.decode(ControlRequest.self, from: try encoder.encode(exitRequest))
        if case .event(let exitEvent) = decodedExit {
            #expect(exitEvent.event == .sessionExit)
        } else {
            Issue.record("Expected .event request for sessionExit")
        }

        // Backward compatibility: legacy JSON without external fields decodes cleanly
        let legacyJSON = Data(#"{"cmd":"event","event":"task_start","title":"Old"}"#.utf8)
        let decodedLegacy = try decoder.decode(ControlRequest.self, from: legacyJSON)
        if case .event(let legacyEvent) = decodedLegacy {
            #expect(legacyEvent.event == .taskStart)
            #expect(legacyEvent.externalSessionID == nil)
            #expect(legacyEvent.externalAgentKind == nil)
        } else {
            Issue.record("Expected legacy .event request")
        }

        // Claude hook mapper extracts session_id and sets .claude
        let claudeData = Data(#"{"hook_event_name":"UserPromptSubmit","prompt":"Hi","session_id":"claude-sess-1"}"#.utf8)
        let claudeEvent = ClaudeHookMapper.mapHookPayload(claudeData, sessionID: sessionID)
        #expect(claudeEvent?.externalSessionID == "claude-sess-1")
        #expect(claudeEvent?.externalAgentKind == .claude)

        // Codex hook mapper extracts thread_id / session_id and sets .codex
        let codexData = Data(#"{"hook_event_name":"Stop","thread_id":"codex-thread-9"}"#.utf8)
        let codexEvent = CodexHookMapper.mapHookPayload(codexData, sessionID: sessionID)
        #expect(codexEvent?.externalSessionID == "codex-thread-9")
        #expect(codexEvent?.externalAgentKind == .codex)

        // Agy hook mapper extracts conversationId and sets .agy
        let agyData = Data(#"{"hookEventName":"PreInvocation","lastUserInput":"Hello","conversationId":"agy-conv-7"}"#.utf8)
        let agyEvent = AgyHookMapper.mapHookPayload(agyData, sessionID: sessionID)
        #expect(agyEvent?.externalSessionID == "agy-conv-7")
        #expect(agyEvent?.externalAgentKind == .agy)
    }

    @Test("AgentSessionResume builds resume commands preserving custom wrappers, env prefixes, and flags")
    func agentSessionResumeCommandBuilding() {
        // Custom wrapper binary + user flags with explicit agentKind
        #expect(
            AgentSessionResume.resumeCommand(
                for: "claude-mm --skip-permissions",
                externalSessionID: "sess-123",
                agentKind: .claude
            ) == "claude-mm --skip-permissions --resume sess-123"
        )

        // Fallback detection from executable name when agentKind is nil
        #expect(
            AgentSessionResume.resumeCommand(
                for: "ENV_A=1 /opt/homebrew/bin/claude --model opus",
                externalSessionID: "sess-456",
                agentKind: nil
            ) == "ENV_A=1 /opt/homebrew/bin/claude --model opus --resume sess-456"
        )

        // Codex inserts `resume <id>` after executable while preserving env prefixes and flags
        #expect(
            AgentSessionResume.resumeCommand(
                for: "CODEX_HOME=/tmp/c codex --model o3 --full-auto",
                externalSessionID: "thread-789",
                agentKind: .codex
            ) == "CODEX_HOME=/tmp/c codex resume thread-789 --model o3 --full-auto"
        )
        #expect(
            AgentSessionResume.resumeCommand(
                for: "codex-custom --sandbox read-only",
                externalSessionID: "thread-999",
                agentKind: .codex
            ) == "codex-custom resume thread-999 --sandbox read-only"
        )

        // Antigravity (agy) uses --resume <id>
        #expect(
            AgentSessionResume.resumeCommand(
                for: "agy --model gemini",
                externalSessionID: "conv-42",
                agentKind: .agy
            ) == "agy --model gemini --resume conv-42"
        )

        // Idempotency: does not duplicate resume flags/subcommands
        #expect(
            AgentSessionResume.resumeCommand(
                for: "claude --resume existing-id",
                externalSessionID: "sess-123",
                agentKind: .claude
            ) == "claude --resume existing-id"
        )
        #expect(
            AgentSessionResume.resumeCommand(
                for: "codex resume existing-id --full-auto",
                externalSessionID: "thread-789",
                agentKind: .codex
            ) == "codex resume existing-id --full-auto"
        )
        #expect(
            AgentSessionResume.resumeCommand(
                for: "agy --resume=existing-id",
                externalSessionID: "conv-42",
                agentKind: .agy
            ) == "agy --resume=existing-id"
        )

        // Shell quoting when session ID contains spaces or special characters
        #expect(
            AgentSessionResume.resumeCommand(
                for: "claude",
                externalSessionID: "sess id's",
                agentKind: .claude
            ) == "claude --resume 'sess id'\\''s'"
        )

        // Unknown command with nil agentKind or empty session ID is returned unchanged
        #expect(
            AgentSessionResume.resumeCommand(
                for: "aider --flag",
                externalSessionID: "sess-1",
                agentKind: nil
            ) == "aider --flag"
        )
        #expect(
            AgentSessionResume.resumeCommand(
                for: "claude",
                externalSessionID: "   ",
                agentKind: .claude
            ) == "claude"
        )
    }

    @Test("OpenCodeHookMapper maps session, permission, question, and task subagent payloads with externalAgentKind .opencode")
    func openCodeHookMapperPayloads() {
        let sessionID = UUID()

        // session.status with object { type: "busy" }
        let busyObj = Data(#"""
        {
          "hook_event": "session.status",
          "directory": "/tmp/project",
          "properties": {
            "sessionID": "oc-sess-1",
            "status": { "type": "busy", "message": "Implementing feature" }
          }
        }
        """#.utf8)
        let busyEvent = OpenCodeHookMapper.mapHookPayload(busyObj, sessionID: sessionID)
        #expect(busyEvent?.event == .taskStart)
        #expect(busyEvent?.sessionID == sessionID)
        #expect(busyEvent?.title == "Implementing feature")
        #expect(busyEvent?.cwd == "/tmp/project")
        #expect(busyEvent?.externalSessionID == "oc-sess-1")
        #expect(busyEvent?.externalAgentKind == .opencode)

        // session.status with string "busy" and "idle"
        let busyStr = Data(#"{"type":"session.status","properties":{"session_id":"oc-sess-2","status":"busy"}}"#.utf8)
        let busyStrEvent = OpenCodeHookMapper.mapHookPayload(busyStr, sessionID: sessionID)
        #expect(busyStrEvent?.event == .taskStart)
        #expect(busyStrEvent?.externalSessionID == "oc-sess-2")
        #expect(busyStrEvent?.externalAgentKind == .opencode)

        let idleStr = Data(#"{"hook_event":"session.status","properties":{"sessionID":"oc-sess-2","status":"idle"}}"#.utf8)
        let idleStrEvent = OpenCodeHookMapper.mapHookPayload(idleStr, sessionID: sessionID)
        #expect(idleStrEvent?.event == .taskEnd)
        #expect(idleStrEvent?.externalAgentKind == .opencode)

        // session.status with v2 "active" and "error"
        let activeStatus = Data(#"{"hook_event":"session.status","data":{"sessionID":"oc-sess-2","status":{"type":"active","message":"Working on v2"}}}"#.utf8)
        let activeStatusEvent = OpenCodeHookMapper.mapHookPayload(activeStatus, sessionID: sessionID)
        #expect(activeStatusEvent?.event == .taskStart)
        #expect(activeStatusEvent?.title == "Working on v2")
        #expect(activeStatusEvent?.externalSessionID == "oc-sess-2")
        #expect(activeStatusEvent?.externalAgentKind == .opencode)

        let errorStatus = Data(#"{"hook_event":"session.status","data":{"sessionID":"oc-sess-2","status":{"type":"error","message":"Execution crashed"}}}"#.utf8)
        let errorStatusEvent = OpenCodeHookMapper.mapHookPayload(errorStatus, sessionID: sessionID)
        #expect(errorStatusEvent?.event == .error)
        #expect(errorStatusEvent?.reason == "Execution crashed")
        #expect(errorStatusEvent?.externalSessionID == "oc-sess-2")
        #expect(errorStatusEvent?.externalAgentKind == .opencode)

        // v2 session.prompt and session.execution.* events with data container
        let promptPayload = Data(#"{"hook_event":"session.prompt","sessionID":"oc-sess-v2","title":"Fix OpenCode v2","directory":"/tmp/v2"}"#.utf8)
        let promptEvent = OpenCodeHookMapper.mapHookPayload(promptPayload, sessionID: sessionID)
        #expect(promptEvent?.event == .taskStart)
        #expect(promptEvent?.title == "Fix OpenCode v2")
        #expect(promptEvent?.cwd == "/tmp/v2")
        #expect(promptEvent?.externalSessionID == "oc-sess-v2")
        #expect(promptEvent?.externalAgentKind == .opencode)

        let execStarted = Data(#"{"type":"session.execution.started","data":{"sessionID":"oc-sess-v2","prompt":"Run tests"}}"#.utf8)
        let execStartedEvent = OpenCodeHookMapper.mapHookPayload(execStarted, sessionID: sessionID)
        #expect(execStartedEvent?.event == .taskStart)
        #expect(execStartedEvent?.title == "Run tests")
        #expect(execStartedEvent?.externalSessionID == "oc-sess-v2")
        #expect(execStartedEvent?.externalAgentKind == .opencode)

        let execSucceeded = Data(#"{"type":"session.execution.succeeded","data":{"sessionID":"oc-sess-v2"}}"#.utf8)
        let execSucceededEvent = OpenCodeHookMapper.mapHookPayload(execSucceeded, sessionID: sessionID)
        #expect(execSucceededEvent?.event == .taskEnd)
        #expect(execSucceededEvent?.externalSessionID == "oc-sess-v2")
        #expect(execSucceededEvent?.externalAgentKind == .opencode)

        let execInterrupted = Data(#"{"type":"session.execution.interrupted","data":{"sessionID":"oc-sess-v2"}}"#.utf8)
        let execInterruptedEvent = OpenCodeHookMapper.mapHookPayload(execInterrupted, sessionID: sessionID)
        #expect(execInterruptedEvent?.event == .taskEnd)
        #expect(execInterruptedEvent?.externalSessionID == "oc-sess-v2")
        #expect(execInterruptedEvent?.externalAgentKind == .opencode)

        let execFailed = Data(#"{"type":"session.execution.failed","data":{"sessionID":"oc-sess-v2","error":{"message":"Provider timeout"}}}"#.utf8)
        let execFailedEvent = OpenCodeHookMapper.mapHookPayload(execFailed, sessionID: sessionID)
        #expect(execFailedEvent?.event == .error)
        #expect(execFailedEvent?.reason == "Provider timeout")
        #expect(execFailedEvent?.externalSessionID == "oc-sess-v2")
        #expect(execFailedEvent?.externalAgentKind == .opencode)

        // session.idle
        let idle = Data(#"{"hook_event":"session.idle","properties":{"sessionID":"oc-sess-3"}}"#.utf8)
        let idleEvent = OpenCodeHookMapper.mapHookPayload(idle, sessionID: sessionID)
        #expect(idleEvent?.event == .taskEnd)
        #expect(idleEvent?.externalSessionID == "oc-sess-3")
        #expect(idleEvent?.externalAgentKind == .opencode)

        // session.error (object and string)
        let errObj = Data(#"{"hook_event":"session.error","properties":{"sessionID":"oc-sess-4","error":{"name":"APIError","data":{"message":"Rate limit exceeded"}}}}"#.utf8)
        let errEvent = OpenCodeHookMapper.mapHookPayload(errObj, sessionID: sessionID)
        #expect(errEvent?.event == .error)
        #expect(errEvent?.reason == "Rate limit exceeded")
        #expect(errEvent?.externalSessionID == "oc-sess-4")
        #expect(errEvent?.externalAgentKind == .opencode)

        // permission.asked and permission.updated -> needsInput, permission.replied -> taskStart
        let permAsked = Data(#"{"hook_event":"permission.asked","properties":{"sessionID":"oc-sess-5","permission":"bash","title":"Run git status"}}"#.utf8)
        let permAskedEvent = OpenCodeHookMapper.mapHookPayload(permAsked, sessionID: sessionID)
        #expect(permAskedEvent?.event == .needsInput)
        #expect(permAskedEvent?.tool == "bash")
        #expect(permAskedEvent?.reason == "Run git status")
        #expect(permAskedEvent?.externalAgentKind == .opencode)

        let permUpdated = Data(#"{"hook_event":"permission.updated","properties":{"sessionID":"oc-sess-5","type":"edit","message":"Allow file edit?"}}"#.utf8)
        let permUpdatedEvent = OpenCodeHookMapper.mapHookPayload(permUpdated, sessionID: sessionID)
        #expect(permUpdatedEvent?.event == .needsInput)
        #expect(permUpdatedEvent?.tool == "edit")
        #expect(permUpdatedEvent?.reason == "Allow file edit?")
        #expect(permUpdatedEvent?.externalAgentKind == .opencode)

        let permReplied = Data(#"{"hook_event":"permission.replied","properties":{"sessionID":"oc-sess-5"}}"#.utf8)
        let permRepliedEvent = OpenCodeHookMapper.mapHookPayload(permReplied, sessionID: sessionID)
        #expect(permRepliedEvent?.event == .taskStart)
        #expect(permRepliedEvent?.externalAgentKind == .opencode)

        // question.asked / replied / rejected
        let qAsked = Data(#"{"hook_event":"question.asked","properties":{"sessionID":"oc-sess-6","questions":[{"question":"Which database?"}]}}"#.utf8)
        let qAskedEvent = OpenCodeHookMapper.mapHookPayload(qAsked, sessionID: sessionID)
        #expect(qAskedEvent?.event == .needsInput)
        #expect(qAskedEvent?.tool == "question")
        #expect(qAskedEvent?.reason == "Which database?")
        #expect(qAskedEvent?.externalAgentKind == .opencode)

        let qReplied = Data(#"{"hook_event":"question.replied","properties":{"sessionID":"oc-sess-6"}}"#.utf8)
        #expect(OpenCodeHookMapper.mapHookPayload(qReplied, sessionID: sessionID)?.event == .taskStart)

        let qRejected = Data(#"{"hook_event":"question.rejected","properties":{"sessionID":"oc-sess-6"}}"#.utf8)
        #expect(OpenCodeHookMapper.mapHookPayload(qRejected, sessionID: sessionID)?.event == .taskStart)

        // tool.execute.before/after for task -> subagentStart / subagentEnd
        let taskBefore = Data(#"""
        {
          "hook_event": "tool.execute.before",
          "tool": "task",
          "sessionID": "oc-sess-7",
          "callID": "call-sub-1",
          "directory": "/tmp/ws",
          "args": { "description": "Explore codebase", "subagent_type": "explore" }
        }
        """#.utf8)
        let taskBeforeEvent = OpenCodeHookMapper.mapHookPayload(taskBefore, sessionID: sessionID)
        #expect(taskBeforeEvent?.event == .subagentStart)
        #expect(taskBeforeEvent?.agentID == "call-sub-1")
        #expect(taskBeforeEvent?.title == "Explore codebase")
        #expect(taskBeforeEvent?.tool == "task")
        #expect(taskBeforeEvent?.externalSessionID == "oc-sess-7")
        #expect(taskBeforeEvent?.externalAgentKind == .opencode)

        let taskAfter = Data(#"""
        {
          "hook_event": "tool.execute.after",
          "tool": "task",
          "sessionID": "oc-sess-7",
          "callID": "call-sub-1",
          "title": "Explore codebase"
        }
        """#.utf8)
        let taskAfterEvent = OpenCodeHookMapper.mapHookPayload(taskAfter, sessionID: sessionID)
        #expect(taskAfterEvent?.event == .subagentEnd)
        #expect(taskAfterEvent?.agentID == "call-sub-1")
        #expect(taskAfterEvent?.title == "Explore codebase")
        #expect(taskAfterEvent?.tool == "task")
        #expect(taskAfterEvent?.externalAgentKind == .opencode)

        // tool.execute.before/after for question
        let qBefore = Data(#"{"hook_event":"tool.execute.before","tool":"question","sessionID":"oc-sess-7","callID":"call-q-1","args":{"questions":[{"header":"Target","question":"Pick target?"}]}}"#.utf8)
        let qBeforeEvent = OpenCodeHookMapper.mapHookPayload(qBefore, sessionID: sessionID)
        #expect(qBeforeEvent?.event == .needsInput)
        #expect(qBeforeEvent?.tool == "question")
        #expect(qBeforeEvent?.reason == "Pick target?")

        let qAfter = Data(#"{"hook_event":"tool.execute.after","tool":"question","sessionID":"oc-sess-7","callID":"call-q-1"}"#.utf8)
        let qAfterEvent = OpenCodeHookMapper.mapHookPayload(qAfter, sessionID: sessionID)
        #expect(qAfterEvent?.event == .taskStart)
        #expect(qAfterEvent?.tool == "question")

        // tool.execute.before/after with v2 `input` args
        let taskBeforeInput = Data(#"""
        {
          "hook_event": "tool.execute.before",
          "tool": "task",
          "sessionID": "oc-sess-8",
          "callID": "call-sub-2",
          "input": { "description": "Audit hooks" }
        }
        """#.utf8)
        let taskBeforeInputEvent = OpenCodeHookMapper.mapHookPayload(taskBeforeInput, sessionID: sessionID)
        #expect(taskBeforeInputEvent?.event == .subagentStart)
        #expect(taskBeforeInputEvent?.agentID == "call-sub-2")
        #expect(taskBeforeInputEvent?.title == "Audit hooks")
        #expect(taskBeforeInputEvent?.externalSessionID == "oc-sess-8")

        let taskAfterInput = Data(#"""
        {
          "hook_event": "tool.execute.after",
          "tool": "task",
          "sessionID": "oc-sess-8",
          "callID": "call-sub-2",
          "input": { "description": "Audit hooks" }
        }
        """#.utf8)
        let taskAfterInputEvent = OpenCodeHookMapper.mapHookPayload(taskAfterInput, sessionID: sessionID)
        #expect(taskAfterInputEvent?.event == .subagentEnd)
        #expect(taskAfterInputEvent?.agentID == "call-sub-2")
        #expect(taskAfterInputEvent?.title == "Audit hooks")

        // Ignored tools, unknown events, empty/malformed payloads return nil
        let bashBefore = Data(#"{"hook_event":"tool.execute.before","tool":"bash","callID":"c1"}"#.utf8)
        #expect(OpenCodeHookMapper.mapHookPayload(bashBefore, sessionID: sessionID) == nil)
        let unknown = Data(#"{"hook_event":"message.part.updated","properties":{}}"#.utf8)
        #expect(OpenCodeHookMapper.mapHookPayload(unknown, sessionID: sessionID) == nil)
        #expect(OpenCodeHookMapper.mapHookPayload(Data(), sessionID: sessionID) == nil)
        #expect(OpenCodeHookMapper.mapHookPayload(Data("not json".utf8), sessionID: sessionID) == nil)
    }

    @Test("OpenCodeHooksInstaller manages plugin lifecycle, env path precedence, and refreshIfInstalled")
    func openCodeHooksInstallerLifecycleAndPathPrecedence() throws {
        // Env path precedence: OPENCODE_CONFIG_DIR > XDG_CONFIG_HOME > ~/.config/opencode
        let customDirURL = OpenCodeHooksInstaller.pluginURL(environment: [
            "OPENCODE_CONFIG_DIR": "/tmp/custom-opencode",
            "XDG_CONFIG_HOME": "/tmp/xdg",
        ])
        #expect(customDirURL.path == "/tmp/custom-opencode/plugins/phasm.js")

        let xdgURL = OpenCodeHooksInstaller.pluginURL(environment: [
            "OPENCODE_CONFIG_DIR": "   ",
            "XDG_CONFIG_HOME": "/tmp/xdg-config",
        ])
        #expect(xdgURL.path == "/tmp/xdg-config/opencode/plugins/phasm.js")

        let defaultURL = OpenCodeHooksInstaller.pluginURL(environment: [:])
        #expect(defaultURL.path.hasSuffix("/.config/opencode/plugins/phasm.js"))

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-opencode-hooks-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pluginURL = dir.appendingPathComponent("plugins/phasm.js")
        let oldBin = "/Applications/Phasm Old.app/Contents/MacOS/phasm"
        let newBin = "/Applications/Phasm.app/Contents/MacOS/phasm"

        #expect(!OpenCodeHooksInstaller.hasPhasmPlugin(pluginURL: pluginURL))
        #expect(!OpenCodeHooksInstaller.isInstalled(pluginURL: pluginURL))

        try OpenCodeHooksInstaller.install(pluginURL: pluginURL, phasmExecutablePath: oldBin)
        #expect(OpenCodeHooksInstaller.hasPhasmPlugin(pluginURL: pluginURL))
        #expect(OpenCodeHooksInstaller.isInstalled(pluginURL: pluginURL))
        #expect(OpenCodeHooksInstaller.isInstalled(pluginURL: pluginURL, expectedExecutablePath: oldBin, isExecutable: { _ in true }))
        #expect(!OpenCodeHooksInstaller.isInstalled(pluginURL: pluginURL, expectedExecutablePath: newBin, isExecutable: { _ in true }))

        let source = try String(contentsOf: pluginURL, encoding: .utf8)
        #expect(source.contains(OpenCodeHooksConfig.pluginMarker))
        #expect(source.contains("// phasm-plugin-version: 4"))
        #expect(source.contains("export default {"))
        #expect(source.contains("id: \"phasm\""))
        #expect(source.contains("async setup(ctx = {})"))
        #expect(source.contains("ctx?.location?.directory"))
        #expect(source.contains("ctx.event.subscribe({ types: [...FORWARDED_EVENTS], signal: ac.signal })"))
        #expect(source.contains("ctx.tool.hook"))
        #expect(!source.contains("export const PhasmPlugin"))
        #expect(!source.contains("PHASM_SOCKET"))
        #expect(source.contains("\"hook\", \"opencode\""))
        #expect(!source.contains("\"session.error\""))
        #expect(!source.contains("\"permission.updated\""))
        #expect(!source.contains("\"question.asked\""))
        #expect(!source.contains("\"question.replied\""))
        #expect(!source.contains("\"question.rejected\""))

        // refreshIfInstalled updates stale executable path, then is a no-op
        #expect(try OpenCodeHooksInstaller.refreshIfInstalled(pluginURL: pluginURL, phasmExecutablePath: newBin, isExecutable: { _ in true }))
        #expect(OpenCodeHooksInstaller.isInstalled(pluginURL: pluginURL, expectedExecutablePath: newBin, isExecutable: { _ in true }))
        #expect(try !OpenCodeHooksInstaller.refreshIfInstalled(pluginURL: pluginURL, phasmExecutablePath: newBin, isExecutable: { _ in true }))

        // refreshIfInstalled upgrades a v3 plugin to v4 even when executable path is unchanged
        let v3Source = """
        // phasm-managed-opencode-plugin
        // phasm-plugin-version: 3
        const PHASM_BIN = "\(newBin)";
        export default { id: "phasm", async setup() {} };
        """
        try v3Source.write(to: pluginURL, atomically: true, encoding: .utf8)
        #expect(OpenCodeHooksInstaller.hasPhasmPlugin(pluginURL: pluginURL))
        #expect(!OpenCodeHooksInstaller.isInstalled(pluginURL: pluginURL, expectedExecutablePath: newBin, isExecutable: { _ in true }))
        #expect(try OpenCodeHooksInstaller.refreshIfInstalled(pluginURL: pluginURL, phasmExecutablePath: newBin, isExecutable: { _ in true }))
        #expect(OpenCodeHooksInstaller.isInstalled(pluginURL: pluginURL, expectedExecutablePath: newBin, isExecutable: { _ in true }))
        let upgradedSource = try String(contentsOf: pluginURL, encoding: .utf8)
        #expect(upgradedSource.contains("// phasm-plugin-version: 4"))
        #expect(upgradedSource.contains("ctx?.location?.directory"))
        #expect(upgradedSource.contains("types: [...FORWARDED_EVENTS]"))
        #expect(!upgradedSource.contains("PHASM_SOCKET"))

        // uninstall removes Phasm-managed plugin
        try OpenCodeHooksInstaller.uninstall(pluginURL: pluginURL)
        #expect(!FileManager.default.fileExists(atPath: pluginURL.path))
        #expect(!OpenCodeHooksInstaller.hasPhasmPlugin(pluginURL: pluginURL))

        // uninstall does not delete a user-authored non-Phasm file
        try FileManager.default.createDirectory(at: pluginURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "export default () => ({});\n".write(to: pluginURL, atomically: true, encoding: .utf8)
        #expect(!OpenCodeHooksInstaller.hasPhasmPlugin(pluginURL: pluginURL))
        try OpenCodeHooksInstaller.uninstall(pluginURL: pluginURL)
        #expect(FileManager.default.fileExists(atPath: pluginURL.path))
    }

    @Test("AgentSessionResume builds --session resume commands for OpenCode")
    func agentSessionResumeOpenCode() {
        #expect(
            AgentSessionResume.resumeCommand(
                for: "opencode --model sonnet",
                externalSessionID: "oc-123",
                agentKind: .opencode
            ) == "opencode --model sonnet --session oc-123"
        )
        #expect(
            AgentSessionResume.resumeCommand(
                for: "ENV=1 /opt/homebrew/bin/opencode",
                externalSessionID: "oc-456",
                agentKind: nil
            ) == "ENV=1 /opt/homebrew/bin/opencode --session oc-456"
        )
        #expect(
            AgentSessionResume.resumeCommand(
                for: "opencode --session existing",
                externalSessionID: "oc-123",
                agentKind: .opencode
            ) == "opencode --session existing"
        )
        #expect(
            AgentSessionResume.resumeCommand(
                for: "opencode --session=existing",
                externalSessionID: "oc-123",
                agentKind: .opencode
            ) == "opencode --session=existing"
        )
        #expect(
            AgentSessionResume.resumeCommand(
                for: "opencode -s existing",
                externalSessionID: "oc-123",
                agentKind: .opencode
            ) == "opencode -s existing"
        )
        #expect(
            AgentSessionResume.resumeCommand(
                for: "opencode -s=existing",
                externalSessionID: "oc-123",
                agentKind: .opencode
            ) == "opencode -s=existing"
        )
    }

    @Test("PhasmCLIParser parses hook opencode and install-hooks opencode and resolves socket with default symlink fallback")
    func cliParserOpenCodeHooksAndSocketResolution() throws {
        let sessionID = UUID()

        let hookFromEnv = try PhasmCLIParser.parse(
            arguments: ["hook", "opencode"],
            environment: [
                "PHASM_SESSION_ID": sessionID.uuidString,
                "PHASM_SOCKET": "/tmp/phasm-oc.sock",
            ]
        )
        #expect(hookFromEnv == .hookOpenCode(sessionID: sessionID, socketPath: "/tmp/phasm-oc.sock"))

        let explicitID = UUID()
        let hookExplicit = try PhasmCLIParser.parse(
            arguments: ["hook", "opencode", "--session", explicitID.uuidString, "--socket", "/tmp/explicit.sock"],
            environment: [:]
        )
        #expect(hookExplicit == .hookOpenCode(sessionID: explicitID, socketPath: "/tmp/explicit.sock"))

        let installCmd = try PhasmCLIParser.parse(arguments: ["install-hooks", "opencode"], environment: [:])
        #expect(installCmd == .installHooksOpenCode(uninstall: false))

        let uninstallCmd = try PhasmCLIParser.parse(arguments: ["install-hooks", "opencode", "--uninstall"], environment: [:])
        #expect(uninstallCmd == .installHooksOpenCode(uninstall: true))

        // Socket resolution: hook opencode falls back to defaultSymlinkURL when present on disk,
        // prefers explicit --socket and PHASM_SOCKET, and returns nil when the symlink does not exist.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-oc-sock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fakeSymlink = dir.appendingPathComponent("control.sock")
        let missingSymlink = dir.appendingPathComponent("missing.sock")
        try Data().write(to: fakeSymlink)

        #expect(
            PhasmCLIParser.resolveSocketPath(
                for: .hookOpenCode(sessionID: nil, socketPath: nil),
                environment: [:],
                defaultSymlinkURL: fakeSymlink
            ) == fakeSymlink.path
        )
        #expect(
            PhasmCLIParser.resolveSocketPath(
                for: .hookOpenCode(sessionID: nil, socketPath: nil),
                environment: [:],
                defaultSymlinkURL: missingSymlink
            ) == nil
        )
        #expect(
            PhasmCLIParser.resolveSocketPath(
                for: .hookOpenCode(sessionID: nil, socketPath: nil),
                environment: ["PHASM_SOCKET": "/tmp/env.sock"],
                defaultSymlinkURL: fakeSymlink
            ) == "/tmp/env.sock"
        )
        #expect(
            PhasmCLIParser.resolveSocketPath(
                for: .hookOpenCode(sessionID: nil, socketPath: "/tmp/explicit.sock"),
                environment: ["PHASM_SOCKET": "/tmp/env.sock"],
                defaultSymlinkURL: fakeSymlink
            ) == "/tmp/explicit.sock"
        )
        #expect(
            PhasmCLIParser.resolveSocketPath(
                for: .installHooksOpenCode(uninstall: false),
                environment: ["PHASM_SOCKET": "/tmp/env.sock"],
                defaultSymlinkURL: fakeSymlink
            ) == nil
        )
    }

    @Test("ControlSocketPath.defaultSymlinkURL selects dev or prod cache directory from executable path")
    func controlSocketPathDefaultSymlinkForExecutable() {
        let devURL = ControlSocketPath.defaultSymlinkURL(
            forExecutablePath: "/Users/dev/proj/phasm/.build/Phasm-Dev.app/Contents/MacOS/phasm"
        )
        #expect(devURL == ControlSocketPath.symlinkURL(directory: ControlSocketPath.devCacheDirectory))
        #expect(devURL.path.hasSuffix("/Library/Caches/Phasm-Dev/control.sock"))

        let prodURL = ControlSocketPath.defaultSymlinkURL(
            forExecutablePath: "/Applications/Phasm.app/Contents/MacOS/phasm"
        )
        #expect(prodURL == ControlSocketPath.symlinkURL(directory: ControlSocketPath.defaultCacheDirectory))
        #expect(prodURL.path.hasSuffix("/Library/Caches/Phasm/control.sock"))

        let arbitraryURL = ControlSocketPath.defaultSymlinkURL(
            forExecutablePath: "/usr/local/bin/phasm"
        )
        #expect(arbitraryURL == ControlSocketPath.symlinkURL(directory: ControlSocketPath.defaultCacheDirectory))
    }

    @Test("AppWorkspaceState routes CWD-matched OpenCode events to OpenCode terminal tab")
    func openCodeCwdRoutingPrefersOpenCodeTerminal() {
        let repoA = URL(fileURLWithPath: "/tmp/phasm-oc-repo-a")
        let repoB = URL(fileURLWithPath: "/tmp/phasm-oc-repo-b")
        var wsA = WorkspaceContext(rootURL: repoA)
        var wsB = WorkspaceContext(rootURL: repoB)

        let zshSession = TerminalSession(
            title: "Terminal",
            workingDirectory: repoA,
            foregroundProcess: "zsh"
        )
        let codexSession = TerminalSession(
            title: "Codex",
            workingDirectory: repoA,
            foregroundProcess: "Codex",
            initialCommand: "codex"
        )
        let openCodeSession = TerminalSession(
            title: "OpenCode",
            workingDirectory: repoA,
            foregroundProcess: "opencode",
            initialCommand: "opencode"
        )
        let otherSession = TerminalSession(
            title: "OpenCode",
            workingDirectory: repoB,
            foregroundProcess: "opencode",
            initialCommand: "opencode"
        )

        let zshTab = wsA.openTerminal(zshSession)
        let codexTab = wsA.openTerminal(codexSession)
        let openCodeTab = wsA.openTerminal(openCodeSession)
        _ = wsA.selectTab(id: zshTab.id)
        _ = wsB.openTerminal(otherSession)

        var appState = AppWorkspaceState(workspaces: [wsA, wsB], activeWorkspaceID: wsA.id)

        let startEvent = ControlAgentEvent(
            sessionID: nil,
            event: .taskStart,
            title: "Run OpenCode task",
            cwd: repoA.appendingPathComponent("Sources").path,
            externalSessionID: "oc-sess-cwd",
            externalAgentKind: .opencode
        )
        let transition = appState.applyAgentEvent(
            startEvent,
            matchingCWD: repoA.appendingPathComponent("Sources").path,
            preferredAgentHint: "opencode"
        )

        #expect(transition?.workspaceID == wsA.id)
        #expect(transition?.tabID == openCodeTab.id)
        #expect(transition?.previousStatus == .idle)
        #expect(transition?.newStatus == .working)

        let works = appState.allTerminalWorks()
        #expect(works.first { $0.tabID == openCodeTab.id }?.session.agentState.status == .working)
        #expect(works.first { $0.tabID == codexTab.id }?.session.agentState.status == .idle)
        #expect(works.first { $0.tabID == zshTab.id }?.session.agentState.status == .idle)
    }

    @Test("TerminalSession captures externalSessionID/kind and resets chrome and command on sessionExit")
    func terminalSessionCapturesExternalSessionAndResetsOnExit() {
        let root = URL(fileURLWithPath: "/tmp/ws")
        var session = TerminalSession(
            title: "Claude Code",
            workingDirectory: root,
            foregroundProcess: "Claude Code",
            activity: .running,
            initialCommand: "claude-mm --skip-permissions --settings /tmp/s.json",
            persistedInitialCommand: "claude-mm --skip-permissions"
        )

        session.applyAgentEvent(ControlAgentEvent(
            sessionID: session.id,
            event: .taskStart,
            title: "Fix bug",
            externalSessionID: "claude-sess-42",
            externalAgentKind: .claude
        ))
        #expect(session.agentState.status == .working)
        #expect(session.agentState.isActiveOrAnnotated)
        #expect(session.externalSessionID == "claude-sess-42")
        #expect(session.externalAgentKind == .claude)

        session.applyAgentEvent(ControlAgentEvent(
            sessionID: session.id,
            event: .sessionExit
        ))
        #expect(session.agentState == AgentSessionState())
        #expect(!session.agentState.isActiveOrAnnotated)
        #expect(session.persistedInitialCommand == nil)
        #expect(session.initialCommand == nil)
        #expect(session.externalSessionID == nil)
        #expect(session.externalAgentKind == nil)
        #expect(session.foregroundProcess == nil)
        #expect(session.activity == .idle)
        #expect(session.detectedAgentKind == nil)
    }

    @Test("AgentSessionResume.detectKind parses executables across paths, flags, and env assignments")
    func detectKindInCommand() {
        #expect(AgentSessionResume.detectKind(inCommand: "claude") == .claude)
        #expect(AgentSessionResume.detectKind(inCommand: "FOO=1 BAR=baz /opt/homebrew/bin/claude --dangerously-skip-permissions") == .claude)
        #expect(AgentSessionResume.detectKind(inCommand: "  '/usr/local/bin/codex' --model o3 ") == .codex)
        #expect(AgentSessionResume.detectKind(inCommand: "DEBUG=1 agy chat") == .agy)
        #expect(AgentSessionResume.detectKind(inCommand: "/usr/local/bin/opencode --session abc") == .opencode)
        #expect(AgentSessionResume.detectKind(inCommand: "zsh -l") == nil)
        #expect(AgentSessionResume.detectKind(inCommand: "aider --model sonnet") == nil)
        #expect(AgentSessionResume.detectKind(inCommand: "   ") == nil)
        #expect(AgentSessionResume.detectKind(inCommand: "FOO=1 BAR=2") == nil)
    }

    @Test("TerminalSession.detectedAgentKind resolves priority, foregroundProcess, sessionExit, and unknown agents")
    func terminalSessionDetectedAgentKind() {
        let root = URL(fileURLWithPath: "/tmp/ws")

        let externalWins = TerminalSession(
            title: "Codex",
            workingDirectory: root,
            foregroundProcess: "codex",
            initialCommand: "codex",
            persistedInitialCommand: "codex",
            externalAgentKind: .claude
        )
        #expect(externalWins.detectedAgentKind == .claude)

        let fromPersisted = TerminalSession(
            title: "Terminal",
            workingDirectory: root,
            foregroundProcess: "zsh",
            initialCommand: "aider",
            persistedInitialCommand: "ENV=1 /usr/local/bin/codex --full-auto"
        )
        #expect(fromPersisted.detectedAgentKind == .codex)

        let fromInitial = TerminalSession(
            title: "Terminal",
            workingDirectory: root,
            foregroundProcess: "zsh",
            initialCommand: "FOO=bar /opt/bin/opencode -s sess-1"
        )
        #expect(fromInitial.detectedAgentKind == .opencode)

        let processCases: [(String, AgentResumeKind?)] = [
            ("claude", .claude),
            ("  Claude Code  ", .claude),
            ("/opt/homebrew/bin/claude", .claude),
            ("CODEX", .codex),
            ("agy", .agy),
            ("Antigravity", .agy),
            ("opencode", .opencode),
            ("Open Code", .opencode),
            ("zsh", nil),
            ("/bin/zsh", nil),
            ("aider", nil),
            ("custom-agent", nil),
            ("   ", nil),
        ]
        for (process, expected) in processCases {
            let session = TerminalSession(
                title: "Claude Code",
                workingDirectory: root,
                foregroundProcess: process
            )
            #expect(session.detectedAgentKind == expected)
        }

        let titleOnly = TerminalSession(
            title: "Claude Code",
            workingDirectory: root,
            foregroundProcess: nil
        )
        #expect(titleOnly.detectedAgentKind == nil)

        var exitingSession = TerminalSession(
            title: "Claude Code",
            workingDirectory: root,
            foregroundProcess: "claude",
            activity: .running,
            initialCommand: "claude --continue",
            persistedInitialCommand: "claude",
            externalAgentKind: .claude
        )
        #expect(exitingSession.detectedAgentKind == .claude)
        exitingSession.applyAgentEvent(ControlAgentEvent(sessionID: exitingSession.id, event: .sessionExit))
        #expect(exitingSession.detectedAgentKind == nil)
    }

    @Test("AgentSessionState applies OSC 7501 states, block kinds, progress, clear, and fuses cleanly with hook events")
    func osc7501ProgramStatusAndHookFusion() throws {
        var state = AgentSessionState()
        let t1 = Date(timeIntervalSince1970: 1_700_000_001)
        let t2 = Date(timeIntervalSince1970: 1_700_000_002)
        let t3 = Date(timeIntervalSince1970: 1_700_000_003)

        // Working with progress + app + title/message
        state.applyProgramStatus(ProgramStatusReport(
            state: .working,
            progress: 42,
            app: "claude",
            title: "Build",
            message: "  Running\n  tests  ",
            timestamp: t1
        ))
        #expect(state.status == .working)
        #expect(state.progress == 42)
        #expect(state.blockKind == nil)
        #expect(state.appName == "claude")
        #expect(state.statusSource == .osc7501)
        #expect(state.currentTask == "Running tests")
        #expect(state.displaySubtitle == "Running tests")
        #expect(state.updatedAt == t1)
        #expect(state.statusBadgeText == "Working 42%")
        #expect(state.tabTooltip(sessionTitle: "Claude") == "Claude — Working 42%: Running tests")
        #expect(state.notificationContent(terminalTitle: "Claude") == nil)
        #expect(state.shouldShowStatusChrome(agentControlEnabled: false))
        #expect(state.shouldShowStatusChrome(agentControlEnabled: true))

        // Clamps out-of-range progress
        state.applyProgramStatus(ProgramStatusReport(state: .working, progress: 150, timestamp: t1))
        #expect(state.progress == 100)
        #expect(state.statusBadgeText == "Working 100%")

        // Blocked with permission, question, auth, and nil kinds
        state.applyProgramStatus(ProgramStatusReport(
            state: .blocked,
            blockKind: .permission,
            message: "Approve rm -rf",
            timestamp: t2
        ))
        #expect(state.status == .needsInput)
        #expect(state.blockKind == .permission)
        #expect(state.progress == nil)
        #expect(state.attentionReason == "Approve rm -rf")
        #expect(state.statusBadgeText == "Permission")
        #expect(state.tabTooltip(sessionTitle: "Claude") == "Claude — Permission: Approve rm -rf")
        let permNotif = state.notificationContent(terminalTitle: "Claude")
        #expect(permNotif?.title == "Claude needs permission")
        #expect(permNotif?.body == "Approve rm -rf")

        state.applyProgramStatus(ProgramStatusReport(state: .blocked, blockKind: .question, message: "Pick target"))
        #expect(state.statusBadgeText == "Question")
        #expect(state.notificationContent(terminalTitle: "Claude")?.title == "Claude has a question")

        state.applyProgramStatus(ProgramStatusReport(state: .blocked, blockKind: .auth))
        #expect(state.statusBadgeText == "Auth")
        #expect(state.attentionReason == "Authentication required")
        #expect(state.notificationContent(terminalTitle: "Claude")?.title == "Claude needs authentication")

        state.applyProgramStatus(ProgramStatusReport(state: .blocked, blockKind: nil))
        #expect(state.statusBadgeText == "Needs Input")
        #expect(state.notificationContent(terminalTitle: "Claude")?.title == "Claude needs input")

        // Done and Error
        state.applyProgramStatus(ProgramStatusReport(state: .done, title: "All green"))
        #expect(state.status == .done)
        #expect(state.blockKind == nil)
        #expect(state.progress == nil)
        #expect(state.statusBadgeText == "Done")
        #expect(state.notificationContent(terminalTitle: "Claude")?.title == "Claude finished")
        #expect(state.notificationContent(terminalTitle: "Claude")?.body == "All green")

        state.applyProgramStatus(ProgramStatusReport(state: .error, message: "Exit code 1"))
        #expect(state.status == .error)
        #expect(state.statusBadgeText == "Error")
        #expect(state.notificationContent(terminalTitle: "Claude")?.title == "Claude encountered an error")
        #expect(state.notificationContent(terminalTitle: "Claude")?.body == "Exit code 1")

        // Child records via id
        state.applyProgramStatus(ProgramStatusReport(state: .working, id: "worker-1", title: "Linting", timestamp: t2))
        #expect(state.status == .error)
        #expect(state.subagents.count == 1)
        #expect(state.subagents[0].id == "worker-1")
        #expect(state.subagents[0].name == "Linting")
        #expect(state.subagents[0].status == .working)

        state.applyProgramStatus(ProgramStatusReport(state: .done, id: "worker-1", timestamp: t3))
        #expect(state.subagents.count == 1)
        #expect(state.subagents[0].status == .done)
        #expect(state.subagents[0].name == "Linting")

        // state=clear resets main status fields while preserving subagents
        state.applyProgramStatus(ProgramStatusReport(state: .clear, timestamp: t3))
        #expect(state.status == .idle)
        #expect(state.blockKind == nil)
        #expect(state.progress == nil)
        #expect(state.attentionReason == nil)
        #expect(state.currentTask == nil)
        #expect(state.subagents.count == 1)

        // Child clear removes that child
        state.applyProgramStatus(ProgramStatusReport(state: .clear, id: "worker-1", timestamp: t3))
        #expect(state.subagents.isEmpty)
        #expect(!state.isActiveOrAnnotated)
        #expect(!state.shouldShowStatusChrome(agentControlEnabled: false))

        // Fusion with socket hooks: last-write-wins & subagents preserved
        state.applyAgentEvent(ControlAgentEvent(event: .subagentStart, title: "Explore", agentID: "hook-sub"))
        state.applyProgramStatus(ProgramStatusReport(state: .working, progress: 50, title: "OSC task"))
        #expect(state.status == .working)
        #expect(state.progress == 50)
        #expect(state.statusSource == .osc7501)
        #expect(state.subagents.count == 1)
        #expect(state.subagents[0].id == "hook-sub")

        // Hook event overwrites status (last-write-wins) and clears OSC progress/blockKind
        state.applyAgentEvent(ControlAgentEvent(event: .needsInput, reason: "Hook prompt"))
        #expect(state.status == .needsInput)
        #expect(state.blockKind == nil)
        #expect(state.progress == nil)
        #expect(state.statusSource == .hook)
        #expect(!state.shouldShowStatusChrome(agentControlEnabled: false))
        #expect(state.shouldShowStatusChrome(agentControlEnabled: true))

        // Codable backwards compatibility with legacy JSON missing new optional fields
        let legacyJSON = Data(#"{"status":"working","currentTask":"Legacy","subagents":[]}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(AgentSessionState.self, from: legacyJSON)
        #expect(decodedLegacy.status == .working)
        #expect(decodedLegacy.currentTask == "Legacy")
        #expect(decodedLegacy.blockKind == nil)
        #expect(decodedLegacy.progress == nil)
        #expect(decodedLegacy.appName == nil)
        #expect(decodedLegacy.statusSource == nil)
    }

    @Test("OSC 7501 blocked permission request is not overwritten by subsequent generic hook needsInput")
    func osc7501BlockedPreservedAcrossGenericHookNeedsInput() {
        var state = AgentSessionState()
        let t0 = Date(timeIntervalSince1970: 5_000)
        let t1 = t0.addingTimeInterval(0.2)

        state.applyProgramStatus(ProgramStatusReport(
            state: .blocked,
            blockKind: .permission,
            message: "Allow running swift test?",
            timestamp: t0
        ))
        #expect(state.status == .needsInput)
        #expect(state.statusSource == .osc7501)
        #expect(state.blockKind == .permission)
        #expect(state.attentionReason == "Allow running swift test?")
        #expect(state.updatedAt == t0)

        // Subsequent Claude Code Notification hook sends generic message — must not overwrite OSC 7501 state or bump updatedAt
        state.applyAgentEvent(ControlAgentEvent(
            event: .needsInput,
            reason: "Claude needs your permission",
            timestamp: t1
        ))
        #expect(state.status == .needsInput)
        #expect(state.statusSource == .osc7501)
        #expect(state.blockKind == .permission)
        #expect(state.attentionReason == "Allow running swift test?")
        #expect(state.updatedAt == t0)

        // When OSC 7501 only had the default generic fallback, hook may enrich attentionReason while preserving OSC 7501 metadata
        var fallbackState = AgentSessionState()
        fallbackState.applyProgramStatus(ProgramStatusReport(
            state: .blocked,
            blockKind: .permission,
            message: nil,
            timestamp: t0
        ))
        #expect(fallbackState.attentionReason == "Permission required")

        fallbackState.applyAgentEvent(ControlAgentEvent(
            event: .needsInput,
            reason: "Allow Bash tool",
            timestamp: t1
        ))
        #expect(fallbackState.status == .needsInput)
        #expect(fallbackState.statusSource == .osc7501)
        #expect(fallbackState.blockKind == .permission)
        #expect(fallbackState.attentionReason == "Allow Bash tool")
        #expect(fallbackState.updatedAt == t1)
    }

    @Test("AppWorkspaceState preserves resume metadata, clears blockKind/progress on focus, and routes Cmd+J for OSC 7501 with agent control disabled")
    func osc7501WorkspaceMetadataFocusAndRouting() {
        let root = URL(fileURLWithPath: "/tmp/ws-osc")
        var ws = WorkspaceContext(rootURL: root)

        let sessionHookUrgent = TerminalSession(title: "HookUrgent", workingDirectory: root)
        let sessionOSCDone = TerminalSession(title: "OSCDone", workingDirectory: root)
        let sessionOSCBlocked = TerminalSession(
            title: "OSCBlocked",
            workingDirectory: root,
            externalSessionID: "sess-123",
            externalAgentKind: .codex
        )
        let sessionOSCInferred = TerminalSession(title: "OSCInferred", workingDirectory: root)

        let tabHookUrgent = ws.openTerminal(sessionHookUrgent)
        let tabOSCDone = ws.openTerminal(sessionOSCDone)
        let tabOSCBlocked = ws.openTerminal(sessionOSCBlocked)
        let tabOSCInferred = ws.openTerminal(sessionOSCInferred)

        var appState = AppWorkspaceState(workspaces: [ws], activeWorkspaceID: ws.id)

        // Hook urgent terminal
        _ = appState.applyAgentEvent(
            ControlAgentEvent(event: .needsInput, reason: "Hook confirm"),
            matchingSessionID: sessionHookUrgent.id
        )

        // OSC 7501 done terminal
        let doneTransition = appState.applyProgramStatus(
            ProgramStatusReport(state: .done, app: "claude", title: "Finished"),
            matchingSessionID: sessionOSCDone.id
        )
        #expect(doneTransition?.workspaceID == ws.id)
        #expect(doneTransition?.tabID == tabOSCDone.id)
        #expect(doneTransition?.previousStatus == .idle)
        #expect(doneTransition?.newStatus == .done)

        // OSC 7501 blocked terminal preserves existing externalSessionID and externalAgentKind (does not overwrite .codex with "claude")
        let blockedTransition = appState.applyProgramStatus(
            ProgramStatusReport(state: .blocked, blockKind: .permission, app: "claude", message: "Allow write"),
            matchingSessionID: sessionOSCBlocked.id
        )
        #expect(blockedTransition?.previousStatus == .idle)
        #expect(blockedTransition?.newStatus == .needsInput)

        let blockedWork = appState.allTerminalWorks().first { $0.tabID == tabOSCBlocked.id }
        #expect(blockedWork?.session.externalSessionID == "sess-123")
        #expect(blockedWork?.session.externalAgentKind == .codex)
        #expect(blockedWork?.session.agentState.blockKind == .permission)

        // OSC 7501 infers externalAgentKind when unset
        _ = appState.applyProgramStatus(
            ProgramStatusReport(state: .error, app: "claude", message: "Crash"),
            matchingSessionID: sessionOSCInferred.id
        )
        let inferredWork = appState.allTerminalWorks().first { $0.tabID == tabOSCInferred.id }
        #expect(inferredWork?.session.externalAgentKind == .claude)

        // Cmd+J with includeHookStatuses: false excludes hook terminal and prioritizes OSC blocked/error over OSC done
        let firstOSC = appState.nextAttentionTerminal(after: nil, includeHookStatuses: false)
        #expect(firstOSC?.tabID == tabOSCBlocked.id)

        let secondOSC = appState.nextAttentionTerminal(after: tabOSCBlocked.id, includeHookStatuses: false)
        #expect(secondOSC?.tabID == tabOSCInferred.id)

        let thirdOSC = appState.nextAttentionTerminal(after: tabOSCInferred.id, includeHookStatuses: false)
        #expect(thirdOSC?.tabID == tabOSCDone.id)

        let wrappedOSC = appState.nextAttentionTerminal(after: tabOSCDone.id, includeHookStatuses: false)
        #expect(wrappedOSC?.tabID == tabOSCBlocked.id)

        // With includeHookStatuses: true, hook urgent terminal is included first
        let firstAll = appState.nextAttentionTerminal(after: nil, includeHookStatuses: true)
        #expect(firstAll?.tabID == tabHookUrgent.id)

        // Focusing blocked OSC terminal clears status, attentionReason, blockKind, and progress
        _ = appState.applyProgramStatus(
            ProgramStatusReport(state: .working, progress: 75),
            matchingSessionID: sessionOSCDone.id
        )
        _ = appState.applyProgramStatus(
            ProgramStatusReport(state: .done),
            matchingSessionID: sessionOSCDone.id
        )
        appState.focusTerminal(tabID: tabOSCBlocked.id, in: ws.id)
        let afterFocus = appState.allTerminalWorks().first { $0.tabID == tabOSCBlocked.id }
        #expect(afterFocus?.session.agentState.status == .idle)
        #expect(afterFocus?.session.agentState.attentionReason == nil)
        #expect(afterFocus?.session.agentState.blockKind == nil)
        #expect(afterFocus?.session.agentState.progress == nil)
        #expect(afterFocus?.session.externalSessionID == "sess-123")
        #expect(afterFocus?.session.externalAgentKind == .codex)

        // Direct clearDoneAgentStatus also clears blockKind and progress
        _ = appState.workspaces[0].updateTerminalSession(tabID: tabOSCDone.id) { session in
            session.agentState.status = .needsInput
            session.agentState.blockKind = .question
            session.agentState.progress = 55
        }
        #expect(appState.clearDoneAgentStatus(tabID: tabOSCDone.id) == true)
        let afterClear = appState.allTerminalWorks().first { $0.tabID == tabOSCDone.id }
        #expect(afterClear?.session.agentState.status == .idle)
        #expect(afterClear?.session.agentState.blockKind == nil)
        #expect(afterClear?.session.agentState.progress == nil)
    }

    @Test("AgyHookMapper and TerminalSession preserve parent externalSessionID on subagent events")
    func agySubagentDoesNotOverwriteExternalSessionID() {
        let sessionID = UUID()

        let subagentWithFlag = Data(
            #"{"hookEventName":"PreInvocation","conversationId":"sub-conv-1","isSubagent":true,"lastUserInput":"subtask"}"#.utf8
        )
        let flaggedEvent = AgyHookMapper.mapHookPayload(subagentWithFlag, sessionID: sessionID)
        #expect(flaggedEvent?.event == .taskStart)
        #expect(flaggedEvent?.externalSessionID == nil)

        let subagentWithParent = Data(
            #"{"hookEventName":"PreInvocation","conversationId":"sub-conv-2","parentConversationId":"parent-conv-1","lastUserInput":"subtask"}"#.utf8
        )
        let parentLinkedEvent = AgyHookMapper.mapHookPayload(subagentWithParent, sessionID: sessionID)
        #expect(parentLinkedEvent?.event == .taskStart)
        #expect(parentLinkedEvent?.externalSessionID == "parent-conv-1")

        let subagentByType = Data(
            #"{"hookEventName":"Stop","conversationId":"sub-conv-3","agentType":"subagent","fullyIdle":true}"#.utf8
        )
        let typeEvent = AgyHookMapper.mapHookPayload(subagentByType, sessionID: sessionID)
        #expect(typeEvent?.event == .taskEnd)
        #expect(typeEvent?.externalSessionID == nil)

        var session = TerminalSession(
            title: "Agy",
            workingDirectory: URL(fileURLWithPath: "/tmp/ws"),
            externalSessionID: "parent-conv-1",
            externalAgentKind: .agy
        )

        session.applyAgentEvent(ControlAgentEvent(
            sessionID: session.id,
            event: .subagentStart,
            title: "Worker",
            agentID: "sub-1",
            externalSessionID: "sub-conv-99",
            externalAgentKind: .agy
        ))
        #expect(session.externalSessionID == "parent-conv-1")

        session.applyAgentEvent(ControlAgentEvent(
            sessionID: session.id,
            event: .subagentEnd,
            agentID: "sub-1",
            externalSessionID: "sub-conv-99",
            externalAgentKind: .agy
        ))
        #expect(session.externalSessionID == "parent-conv-1")

        session.applyAgentEvent(ControlAgentEvent(
            sessionID: session.id,
            event: .taskStart,
            parentAgentID: "parent-agent",
            externalSessionID: "sub-conv-99",
            externalAgentKind: .agy
        ))
        #expect(session.externalSessionID == "parent-conv-1")

        // Legitimate switch to a new top-level conversation updates externalSessionID
        session.applyAgentEvent(ControlAgentEvent(
            sessionID: session.id,
            event: .taskStart,
            externalSessionID: "new-conv-2",
            externalAgentKind: .agy
        ))
        #expect(session.externalSessionID == "new-conv-2")
    }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ value: T) {
        self.value = value
    }

    func withLock<R>(_ body: (inout T) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

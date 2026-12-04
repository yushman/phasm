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
        #expect(state.needsAttention)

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

        for event in AgyHooksConfig.flatEvents {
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
                for: "opencode --flag",
                externalSessionID: "sess-1",
                agentKind: nil
            ) == "opencode --flag"
        )
        #expect(
            AgentSessionResume.resumeCommand(
                for: "claude",
                externalSessionID: "   ",
                agentKind: .claude
            ) == "claude"
        )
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

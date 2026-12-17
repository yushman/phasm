import Foundation
import SQLite3
import Testing
@testable import PhasmCore

@Suite("Agent Session Thread Loader")
struct AgentSessionThreadLoaderTests {
    @Test("splits markdown prose and fenced code blocks including unclosed fences")
    func markdownSplitter() {
        #expect(AgentThreadMarkdownSplitter.split("").isEmpty)

        let plain = AgentThreadMarkdownSplitter.split("Hello world\nSecond line")
        #expect(plain == [.text("Hello world\nSecond line")])

        let mixed = """
        Here is Swift code:
        ```swift
        let x = 1
        print(x)
        ```
        And a shell snippet:
        ```
        echo hi
        ```
        Done.
        """
        let segments = AgentThreadMarkdownSplitter.split(mixed)
        #expect(segments == [
            .text("Here is Swift code:"),
            .codeBlock(language: "swift", code: "let x = 1\nprint(x)"),
            .text("And a shell snippet:"),
            .codeBlock(language: nil, code: "echo hi"),
            .text("Done."),
        ])

        let unclosed = """
        Intro
        ```python
        def foo():
            return 42
        """
        let unclosedSegments = AgentThreadMarkdownSplitter.split(unclosed)
        #expect(unclosedSegments == [
            .text("Intro"),
            .codeBlock(language: "python", code: "def foo():\n    return 42"),
        ])
    }

    @Test("parses Claude Code JSONL with tool_use coalescing and skips isMeta and tool_result entries")
    func claudeThreadParsing() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let repoPath = "/Users/dev/my-app"
        let projectDir = root.appendingPathComponent("-Users-dev-my-app", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let jsonlURL = projectDir.appendingPathComponent("claude-123.jsonl")
        let content = """
        {"type":"user","isMeta":true,"uuid":"u0","timestamp":"2026-04-10T10:00:00Z","message":{"content":"bootstrap meta"}}
        {"type":"user","uuid":"u1","timestamp":"2026-04-10T10:00:01Z","message":{"content":"Fix the build"}}
        {"type":"assistant","uuid":"a1","timestamp":"2026-04-10T10:00:02Z","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"Package.swift"}}]}}
        {"type":"user","uuid":"u2","timestamp":"2026-04-10T10:00:03Z","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"file contents"}]}}
        {"type":"assistant","uuid":"a2","timestamp":"2026-04-10T10:00:04Z","message":{"content":[{"type":"text","text":"I updated Package.swift."},{"type":"tool_use","name":"Bash","input":{"command":"swift build"}}]}}
        {"type":"user","uuid":"u3","timestamp":"2026-04-10T10:00:05Z","message":{"content":[{"type":"text","text":"Thanks!"}]}}
        """
        try content.write(to: jsonlURL, atomically: true, encoding: .utf8)

        let preset = AgentPreset(name: "Claude", command: "claude", sessionsPath: root.path)
        let messages = AgentSessionThreadLoader.loadThread(
            agentKind: .claude,
            sessionID: "claude-123",
            preset: preset,
            currentWorkingDirectory: URL(fileURLWithPath: repoPath, isDirectory: true)
        )

        #expect(messages.count == 3)
        #expect(messages[0].role == .user)
        #expect(messages[0].text == "Fix the build")
        #expect(messages[0].timestamp != nil)

        #expect(messages[1].role == .assistant)
        #expect(messages[1].text == "I updated Package.swift.")
        #expect(messages[1].toolCalls == [
            AgentThreadToolCall(name: "Read", detail: "Package.swift"),
            AgentThreadToolCall(name: "Bash", detail: "swift build"),
        ])

        #expect(messages[2].role == .user)
        #expect(messages[2].text == "Thanks!")

        let limited = AgentSessionThreadLoader.loadThread(
            agentKind: .claude,
            sessionID: "claude-123",
            preset: preset,
            limit: 2
        )
        #expect(limited.count == 2)
        #expect(limited[0].role == .assistant)
        #expect(limited[1].text == "Thanks!")
    }

    @Test("parses Codex CLI JSONL with event_msg, response_item dedup, and tool calls")
    func codexThreadParsing() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let dayDir = root.appendingPathComponent("2026/04/10", isDirectory: true)
        try FileManager.default.createDirectory(at: dayDir, withIntermediateDirectories: true)

        let jsonlURL = dayDir.appendingPathComponent("rollout-2026-04-10-codex-abc.jsonl")
        let content = """
        {"type":"session_meta","payload":{"id":"codex-abc","cwd":"/Users/dev/app"}}
        {"type":"event_msg","timestamp":"2026-04-10T11:00:00Z","payload":{"type":"user_message","message":"Run tests"}}
        {"type":"response_item","timestamp":"2026-04-10T11:00:01Z","payload":{"type":"function_call","name":"shell","arguments":"{\\"command\\":\\"swift test\\"}"}}
        {"type":"event_msg","timestamp":"2026-04-10T11:00:02Z","payload":{"type":"exec_command_begin","command":["swift","test"]}}
        {"type":"event_msg","timestamp":"2026-04-10T11:00:03Z","payload":{"type":"agent_message","message":"All tests passed."}}
        {"type":"response_item","timestamp":"2026-04-10T11:00:03Z","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"All tests passed."}]}}
        {"type":"event_msg","timestamp":"2026-04-10T11:00:04Z","payload":{"type":"item_completed","item":{"type":"UserMessage","content":[{"type":"input_text","text":"Now lint"}]}}}
        {"type":"event_msg","timestamp":"2026-04-10T11:00:05Z","payload":{"type":"item_completed","item":{"type":"AgentMessage","content":[{"type":"output_text","text":"Lint is clean."}]}}}
        """
        try content.write(to: jsonlURL, atomically: true, encoding: .utf8)

        let preset = AgentPreset(name: "Codex", command: "codex", sessionsPath: root.path)
        let messages = AgentSessionThreadLoader.loadThread(
            agentKind: .codex,
            sessionID: "codex-abc",
            preset: preset
        )

        #expect(messages.count == 4)
        #expect(messages[0].role == .user)
        #expect(messages[0].text == "Run tests")

        #expect(messages[1].role == .assistant)
        #expect(messages[1].text == "All tests passed.")
        #expect(messages[1].toolCalls == [
            AgentThreadToolCall(name: "shell", detail: "swift test"),
            AgentThreadToolCall(name: "exec", detail: "swift test"),
        ])

        #expect(messages[2].role == .user)
        #expect(messages[2].text == "Now lint")

        #expect(messages[3].role == .assistant)
        #expect(messages[3].text == "Lint is clean.")
    }

    @Test("parses Agy transcript.jsonl with USER_REQUEST extraction and PLANNER_RESPONSE coalescing")
    func agyThreadParsing() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let logsDir = root
            .appendingPathComponent("conv-42", isDirectory: true)
            .appendingPathComponent(".system_generated", isDirectory: true)
            .appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

        let transcriptURL = logsDir.appendingPathComponent("transcript.jsonl")
        let content = """
        {"type":"USER_INPUT","source":"SYSTEM","content":"ignored system message"}
        {"type":"USER_INPUT","source":"USER_EXPLICIT","timestamp":"2026-04-10T12:00:00Z","content":"context\\n<USER_REQUEST>\\nAdd thread tab\\n</USER_REQUEST>"}
        {"type":"PLANNER_RESPONSE","timestamp":"2026-04-10T12:00:01Z","response":"","tool_calls":[{"name":"read_file","arguments":{"path":"Sources/App.swift"}}]}
        {"type":"PLANNER_RESPONSE","timestamp":"2026-04-10T12:00:02Z","response":"Implemented the thread tab.","tool_calls":[{"name":"run_command","arguments":{"command":"swift test"}}]}
        """
        try content.write(to: transcriptURL, atomically: true, encoding: .utf8)

        let preset = AgentPreset(name: "Agy", command: "agy", sessionsPath: root.path)
        let messages = AgentSessionThreadLoader.loadThread(
            agentKind: .agy,
            sessionID: "conv-42",
            preset: preset
        )

        #expect(messages.count == 2)
        #expect(messages[0].role == .user)
        #expect(messages[0].text == "Add thread tab")

        #expect(messages[1].role == .assistant)
        #expect(messages[1].text == "Implemented the thread tab.")
        #expect(messages[1].toolCalls == [
            AgentThreadToolCall(name: "read_file", detail: "Sources/App.swift"),
            AgentThreadToolCall(name: "run_command", detail: "swift test"),
        ])
    }

    @Test("Agy loader prefers transcript_full.jsonl over compact transcript.jsonl and falls back when full is absent")
    func agyPrefersFullTranscript() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let logsDir = root
            .appendingPathComponent("conv-full", isDirectory: true)
            .appendingPathComponent(".system_generated", isDirectory: true)
            .appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

        let compactURL = logsDir.appendingPathComponent("transcript.jsonl")
        let fullURL = logsDir.appendingPathComponent("transcript_full.jsonl")

        let compactContent = """
        {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"Show snippet"}
        {"type":"PLANNER_RESPONSE","response":"```swift\\nline1\\nline2... (truncated)","truncated_fields":["response"]}
        """
        let fullCode = (1...20).map { "let line\($0) = \($0)" }.joined(separator: "\n")
        let escapedFullCode = fullCode.replacingOccurrences(of: "\n", with: "\\n")
        let fullContent = """
        {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"Show snippet"}
        {"type":"PLANNER_RESPONSE","response":"```swift\\n\(escapedFullCode)\\n```"}
        """
        try compactContent.write(to: compactURL, atomically: true, encoding: .utf8)
        try fullContent.write(to: fullURL, atomically: true, encoding: .utf8)

        let preset = AgentPreset(name: "Agy", command: "agy", sessionsPath: root.path)
        let loaded = AgentSessionThreadLoader.loadThread(
            agentKind: .agy,
            sessionID: "conv-full",
            preset: preset
        )
        #expect(loaded.count == 2)
        #expect(loaded[1].text == "```swift\n\(fullCode)\n```")

        // Even when sourcePath points to compact transcript.jsonl, prefer sibling transcript_full.jsonl
        let loadedFromCompactSourcePath = AgentSessionThreadLoader.loadThread(
            agentKind: .agy,
            sessionID: "conv-full",
            sourcePath: compactURL,
            preset: preset
        )
        #expect(loadedFromCompactSourcePath.count == 2)
        #expect(loadedFromCompactSourcePath[1].text == "```swift\n\(fullCode)\n```")

        // Removing transcript_full.jsonl falls back to transcript.jsonl
        try FileManager.default.removeItem(at: fullURL)
        let fallback = AgentSessionThreadLoader.loadThread(
            agentKind: .agy,
            sessionID: "conv-full",
            preset: preset
        )
        #expect(fallback.count == 2)
        #expect(fallback[1].text.contains("truncated"))
    }

    @Test("detects Agy subagent transcripts without misclassifying user sessions")
    func agySubagentTranscriptDetection() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        func writeTranscript(sessionID: String, content: String) throws -> URL {
            let logsDir = root
                .appendingPathComponent(sessionID, isDirectory: true)
                .appendingPathComponent(".system_generated", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
            try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
            let url = logsDir.appendingPathComponent("transcript_full.jsonl")
            try content.write(to: url, atomically: true, encoding: .utf8)
            return url
        }

        let subagentURL = try writeTranscript(
            sessionID: "sub-1",
            content: """
            {"type":"SYSTEM_MESSAGE","source":"SYSTEM","content":"[Message] sender=parent content=Run task"}
            {"type":"PLANNER_RESPONSE","response":"","tool_calls":[{"name":"read_file","arguments":{"path":"Package.swift"}}]}
            """
        )
        let userURL = try writeTranscript(
            sessionID: "user-1",
            content: """
            {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"Hello"}
            {"type":"PLANNER_RESPONSE","response":"Hi!"}
            """
        )
        let systemThenUserURL = try writeTranscript(
            sessionID: "user-2",
            content: """
            {"type":"SYSTEM_MESSAGE","source":"SYSTEM","content":"System init"}
            {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"Actual user prompt"}
            """
        )

        let preset = AgentPreset(name: "Agy", command: "agy", sessionsPath: root.path)
        #expect(AgentSessionThreadLoader.isAgySubagentTranscript(at: subagentURL))
        #expect(AgentSessionThreadLoader.isAgySubagentSession(sessionID: "sub-1", preset: preset))

        #expect(!AgentSessionThreadLoader.isAgySubagentTranscript(at: userURL))
        #expect(!AgentSessionThreadLoader.isAgySubagentSession(sessionID: "user-1", preset: preset))

        #expect(!AgentSessionThreadLoader.isAgySubagentTranscript(at: systemThenUserURL))
        #expect(!AgentSessionThreadLoader.isAgySubagentSession(sessionID: "user-2", preset: preset))

        #expect(!AgentSessionThreadLoader.isAgySubagentSession(sessionID: "missing-id", preset: preset))
    }

    @Test("markdown splitter preserves full multi-line code blocks and nested backtick fences")
    func markdownSplitterPreservesFullBlocks() {
        let longCode = (1...25).map { "line \($0)" }.joined(separator: "\n")
        let markdown = """
        Intro text
        ````markdown
        # Example
        ```swift
        \(longCode)
        ```
        ````
        Outro text
        """
        let segments = AgentThreadMarkdownSplitter.split(markdown)
        #expect(segments == [
            .text("Intro text"),
            .codeBlock(language: "markdown", code: "# Example\n```swift\n\(longCode)\n```"),
            .text("Outro text"),
        ])
    }

    @Test("parses OpenCode SQLite DB thread with JSON data schema")
    func openCodeSQLiteThreadParsing() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let dbURL = root.appendingPathComponent("opencode.db")
        var db: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }

        let schemaSQL = """
        CREATE TABLE session (id TEXT PRIMARY KEY, title TEXT, directory TEXT, time_updated INTEGER);
        CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, data TEXT);
        CREATE TABLE part (id TEXT PRIMARY KEY, message_id TEXT, session_id TEXT, time_created INTEGER, data TEXT);
        INSERT INTO session VALUES ('oc-1', 'Fix bug', '/Users/dev/app', 1700000100000);
        INSERT INTO message VALUES ('m1', 'oc-1', 1700000001000, '{"role":"user"}');
        INSERT INTO message VALUES ('m2', 'oc-1', 1700000002000, '{"role":"assistant"}');
        INSERT INTO part VALUES ('p1', 'm1', 'oc-1', 1700000001001, '{"type":"text","text":"Explain this error"}');
        INSERT INTO part VALUES ('p2', 'm2', 'oc-1', 1700000002001, '{"type":"tool","tool":"grep","state":{"input":{"pattern":"fatalError"}}}');
        INSERT INTO part VALUES ('p3', 'm2', 'oc-1', 1700000002002, '{"type":"text","text":"Found the cause."}');
        """
        #expect(sqlite3_exec(db, schemaSQL, nil, nil, nil) == SQLITE_OK)

        let preset = AgentPreset(name: "OpenCode", command: "opencode", sessionsPath: root.path)
        let messages = AgentSessionThreadLoader.loadThread(
            agentKind: .opencode,
            sessionID: "oc-1",
            preset: preset
        )

        #expect(messages.count == 2)
        #expect(messages[0].role == .user)
        #expect(messages[0].text == "Explain this error")
        #expect(messages[0].timestamp != nil)

        #expect(messages[1].role == .assistant)
        #expect(messages[1].text == "Found the cause.")
        #expect(messages[1].toolCalls == [
            AgentThreadToolCall(name: "grep", detail: "fatalError"),
        ])
    }

    @Test("parses OpenCode legacy flat JSON thread")
    func openCodeLegacyJSONThreadParsing() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let storageDir = root.appendingPathComponent("storage", isDirectory: true)
        let msgDir = storageDir.appendingPathComponent("message/oc-legacy", isDirectory: true)
        let partDir1 = storageDir.appendingPathComponent("part/m1", isDirectory: true)
        let partDir2 = storageDir.appendingPathComponent("part/m2", isDirectory: true)
        try FileManager.default.createDirectory(at: msgDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: partDir1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: partDir2, withIntermediateDirectories: true)

        try """
        {"id":"m1","role":"user","time":{"created":1700000001000}}
        """.write(to: msgDir.appendingPathComponent("m1.json"), atomically: true, encoding: .utf8)
        try """
        {"id":"m2","role":"assistant","time":{"created":1700000002000}}
        """.write(to: msgDir.appendingPathComponent("m2.json"), atomically: true, encoding: .utf8)

        try """
        {"type":"text","text":"Hello legacy"}
        """.write(to: partDir1.appendingPathComponent("01.json"), atomically: true, encoding: .utf8)
        try """
        {"type":"tool-invocation","toolName":"read","args":{"path":"README.md"}}
        """.write(to: partDir2.appendingPathComponent("01.json"), atomically: true, encoding: .utf8)
        try """
        {"type":"text","text":"Read README.md successfully."}
        """.write(to: partDir2.appendingPathComponent("02.json"), atomically: true, encoding: .utf8)

        let preset = AgentPreset(name: "OpenCode", command: "opencode", sessionsPath: root.path)
        let messages = AgentSessionThreadLoader.loadThread(
            agentKind: .opencode,
            sessionID: "oc-legacy",
            preset: preset
        )

        #expect(messages.count == 2)
        #expect(messages[0].role == .user)
        #expect(messages[0].text == "Hello legacy")

        #expect(messages[1].role == .assistant)
        #expect(messages[1].text == "Read README.md successfully.")
        #expect(messages[1].toolCalls == [
            AgentThreadToolCall(name: "read", detail: "README.md"),
        ])
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-thread-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

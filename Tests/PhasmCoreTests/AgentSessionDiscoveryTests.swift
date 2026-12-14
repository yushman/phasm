import Foundation
import SQLite3
import Testing
@testable import PhasmCore

@Suite("Agent Session Discovery")
struct AgentSessionDiscoveryTests {
    @Test("resolves config and sessions URLs with precedence sessionsPath > configPath > env > default and tilde expansion")
    func pathResolutionPrecedence() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)

        // Default paths
        #expect(
            AgentSessionDiscovery.resolvedConfigURL(for: .claude, preset: nil, homeDirectory: home).path
                == "/Users/tester/.claude"
        )
        #expect(
            AgentSessionDiscovery.resolvedSessionsURL(for: .claude, preset: nil, homeDirectory: home).path
                == "/Users/tester/.claude/projects"
        )
        #expect(
            AgentSessionDiscovery.resolvedSessionsURL(for: .codex, preset: nil, homeDirectory: home).path
                == "/Users/tester/.codex/sessions"
        )
        #expect(
            AgentSessionDiscovery.resolvedSessionsURL(for: .agy, preset: nil, homeDirectory: home).path
                == "/Users/tester/.gemini/antigravity-cli/brain"
        )
        #expect(
            AgentSessionDiscovery.resolvedSessionsURL(for: .opencode, preset: nil, homeDirectory: home).path
                == "/Users/tester/.local/share/opencode"
        )

        // Env overrides default
        let envClaude = AgentPreset(
            name: "Claude",
            command: "claude",
            env: ["CLAUDE_CONFIG_DIR": "~/.claude-work"]
        )
        #expect(
            AgentSessionDiscovery.resolvedConfigURL(for: .claude, preset: envClaude, homeDirectory: home).path
                == "/Users/tester/.claude-work"
        )
        #expect(
            AgentSessionDiscovery.resolvedSessionsURL(for: .claude, preset: envClaude, homeDirectory: home).path
                == "/Users/tester/.claude-work/projects"
        )

        let envCodex = AgentPreset(
            name: "Codex",
            command: "codex",
            env: ["CODEX_HOME": "/opt/codex-home"]
        )
        #expect(
            AgentSessionDiscovery.resolvedConfigURL(for: .codex, preset: envCodex, homeDirectory: home).path
                == "/opt/codex-home"
        )
        #expect(
            AgentSessionDiscovery.resolvedSessionsURL(for: .codex, preset: envCodex, homeDirectory: home).path
                == "/opt/codex-home/sessions"
        )

        // configPath overrides env
        let configPathPreset = AgentPreset(
            name: "Claude",
            command: "claude",
            env: ["CLAUDE_CONFIG_DIR": "~/.claude-env"],
            configPath: "~/custom-claude"
        )
        #expect(
            AgentSessionDiscovery.resolvedConfigURL(for: .claude, preset: configPathPreset, homeDirectory: home).path
                == "/Users/tester/custom-claude"
        )
        #expect(
            AgentSessionDiscovery.resolvedSessionsURL(for: .claude, preset: configPathPreset, homeDirectory: home).path
                == "/Users/tester/custom-claude/projects"
        )

        // sessionsPath overrides configPath and env
        let sessionsPathPreset = AgentPreset(
            name: "Claude",
            command: "claude",
            env: ["CLAUDE_CONFIG_DIR": "~/.claude-env"],
            configPath: "~/custom-claude",
            sessionsPath: "~/my-sessions"
        )
        #expect(
            AgentSessionDiscovery.resolvedSessionsURL(for: .claude, preset: sessionsPathPreset, homeDirectory: home).path
                == "/Users/tester/my-sessions"
        )
    }

    @Test("discovers Claude Code sessions with cwd filtering, includeAllProjects, meta skipping, and index ignoring")
    func claudeDiscovery() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let projectsDir = root.appendingPathComponent("projects", isDirectory: true)
        let repoA = "/Users/dev/repo-a"
        let repoB = "/Users/dev/repo-b"
        let dirA = projectsDir.appendingPathComponent("-Users-dev-repo-a", isDirectory: true)
        let dirB = projectsDir.appendingPathComponent("-Users-dev-repo-b", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)

        // Non-session file should be skipped
        try "{}".write(to: dirA.appendingPathComponent("sessions-index.json"), atomically: true, encoding: .utf8)

        let sessionA1 = dirA.appendingPathComponent("sess-a1.jsonl")
        try """
        {"type":"user","isMeta":true,"cwd":"/Users/dev/repo-a","gitBranch":"feat/login","message":{"content":"meta bootstrap"}}
        {"type":"user","cwd":"/Users/dev/repo-a","gitBranch":"feat/login","message":{"content":"Fix login\\nbug"}}
        {"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"Auth.swift"}},{"type":"text","text":"Fixed the auth token refresh."}]}}
        """.write(to: sessionA1, atomically: true, encoding: .utf8)

        let sessionA2 = dirA.appendingPathComponent("sess-a2.jsonl")
        try """
        {"type":"user","cwd":"/Users/dev/repo-a","gitBranch":"main","message":{"content":[{"type":"image","source":{}},{"type":"text","text":"Add dark mode"}]}}
        """.write(to: sessionA2, atomically: true, encoding: .utf8)

        let sessionB1 = dirB.appendingPathComponent("sess-b1.jsonl")
        try """
        {"type":"user","cwd":"\(repoB)","message":{"content":"Refactor billing"}}
        """.write(to: sessionB1, atomically: true, encoding: .utf8)

        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)
        try setMTime(sessionA1, date: baseTime.addingTimeInterval(10))
        try setMTime(sessionA2, date: baseTime.addingTimeInterval(30))
        try setMTime(sessionB1, date: baseTime.addingTimeInterval(20))

        let preset = AgentPreset(name: "Claude", command: "claude", sessionsPath: projectsDir.path)

        let filtered = AgentSessionDiscovery.listSessions(
            agentKind: .claude,
            preset: preset,
            currentWorkingDirectory: repoA,
            includeAllProjects: false
        )
        #expect(filtered.map(\.id) == ["sess-a2", "sess-a1"])
        #expect(filtered[0].title == "Add dark mode")
        #expect(filtered[0].gitBranch == "main")
        #expect(filtered[0].lastMessagePreview == "You: Add dark mode")
        #expect(filtered[0].messageCount == 1)
        #expect(filtered[0].toolCount == nil)
        #expect(filtered[1].title == "Fix login bug")
        #expect(filtered[1].gitBranch == "feat/login")
        #expect(filtered[1].lastMessagePreview == "Claude: Fixed the auth token refresh.")
        #expect(filtered[1].messageCount == 2)
        #expect(filtered[1].toolCount == 1)
        #expect(filtered[0].workingDirectory == repoA)

        let all = AgentSessionDiscovery.listSessions(
            agentKind: .claude,
            preset: preset,
            currentWorkingDirectory: repoA,
            includeAllProjects: true
        )
        #expect(all.map(\.id) == ["sess-a2", "sess-b1", "sess-a1"])
        #expect(all[1].title == "Refactor billing")
    }

    @Test("decodes Cyrillic Claude JSONL cleanly when 64KB head boundary splits a 2-byte UTF-8 character")
    func claudeCyrillicBoundaryNoMojibake() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let projectsDir = root.appendingPathComponent("projects", isDirectory: true)
        let repo = "/Users/dev/cyrillic-repo"
        let projectDir = projectsDir.appendingPathComponent("-Users-dev-cyrillic-repo", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let titleText = "Исправить кодировку кириллицы в панели"
        let tailText = "Готово, кириллица отображается корректно."

        let firstLine = """
        {"type":"user","cwd":"\(repo)","gitBranch":"main","message":{"content":"\(titleText)"}}\n
        """
        let prefix = """
        {"type":"assistant","message":{"content":[{"type":"text","text":"
        """
        let suffix = """
        "}]}}\n
        """
        let tailLine = """
        {"type":"assistant","message":{"content":[{"type":"text","text":"\(tailText)"}]}}\n
        """

        let headLimit = 65_536
        let fixedBytes = firstLine.utf8.count + prefix.utf8.count
        let remaining = headLimit - fixedBytes
        // Position a 2-byte Cyrillic character ("я" = 0xD1 0x8F) so byte 65536 splits it in half.
        let asciiPadCount = remaining.isMultiple(of: 2) ? 1 : 0
        let cyrillicCount = (remaining - asciiPadCount) / 2 + 20
        let paddingText = String(repeating: "a", count: asciiPadCount) + String(repeating: "я", count: cyrillicCount)

        let fullContent = firstLine + prefix + paddingText + suffix + tailLine
        let fileData = Data(fullContent.utf8)
        #expect(fileData.count > headLimit)
        #expect(String(data: fileData.prefix(headLimit), encoding: .utf8) == nil)

        let sessionURL = projectDir.appendingPathComponent("sess-cyrillic.jsonl")
        try fileData.write(to: sessionURL)

        let preset = AgentPreset(name: "Claude", command: "claude", sessionsPath: projectsDir.path)
        let sessions = AgentSessionDiscovery.listSessions(
            agentKind: .claude,
            preset: preset,
            currentWorkingDirectory: repo,
            includeAllProjects: false
        )

        #expect(sessions.count == 1)
        #expect(sessions[0].title == titleText)
        #expect(sessions[0].lastMessagePreview == "Claude: \(tailText)")
    }

    @Test("discovers Codex CLI sessions across nested date folders with both user_message and item_completed formats")
    func codexDiscovery() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let day1 = root.appendingPathComponent("2026/04/10", isDirectory: true)
        let day2 = root.appendingPathComponent("2026/04/11", isDirectory: true)
        try FileManager.default.createDirectory(at: day1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: day2, withIntermediateDirectories: true)

        let file1 = day1.appendingPathComponent("rollout-2026-04-10-11111111-1111-1111-1111-111111111111.jsonl")
        try """
        {"type":"session_meta","payload":{"id":"codex-sess-1","cwd":"/Users/dev/app","git":{"branch":"feat/tests"}}}
        {"type":"event_msg","payload":{"type":"user_message","message":"Write unit tests"}}
        {"type":"response_item","payload":{"type":"function_call","name":"shell"}}
        {"type":"event_msg","payload":{"type":"agent_message","message":"All tests are passing."}}
        """.write(to: file1, atomically: true, encoding: .utf8)

        let file2 = day2.appendingPathComponent("rollout-2026-04-11-22222222-2222-2222-2222-222222222222.jsonl")
        try """
        {"type":"session_meta","payload":{"id":"codex-sess-2","cwd":"/Users/dev/app"}}
        {"type":"event_msg","payload":{"type":"item_completed","item":{"type":"UserMessage","content":[{"type":"input_text","text":"Optimize parser"}]}}}
        """.write(to: file2, atomically: true, encoding: .utf8)

        let fileOther = day2.appendingPathComponent("rollout-2026-04-11-33333333-3333-3333-3333-333333333333.jsonl")
        try """
        {"type":"session_meta","payload":{"id":"codex-sess-other","cwd":"/Users/dev/other"}}
        {"type":"event_msg","payload":{"type":"user_message","message":"Other project work"}}
        """.write(to: fileOther, atomically: true, encoding: .utf8)

        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)
        try setMTime(file1, date: baseTime.addingTimeInterval(10))
        try setMTime(file2, date: baseTime.addingTimeInterval(30))
        try setMTime(fileOther, date: baseTime.addingTimeInterval(20))

        let preset = AgentPreset(name: "Codex", command: "codex", sessionsPath: root.path)

        let filtered = AgentSessionDiscovery.listSessions(
            agentKind: .codex,
            preset: preset,
            currentWorkingDirectory: "/Users/dev/app",
            includeAllProjects: false
        )
        #expect(filtered.map(\.id) == ["codex-sess-2", "codex-sess-1"])
        #expect(filtered[0].title == "Optimize parser")
        #expect(filtered[1].title == "Write unit tests")
        #expect(filtered[1].gitBranch == "feat/tests")
        #expect(filtered[1].lastMessagePreview == "Codex: All tests are passing.")
        #expect(filtered[1].messageCount == 2)
        #expect(filtered[1].toolCount == 1)

        let all = AgentSessionDiscovery.listSessions(
            agentKind: .codex,
            preset: preset,
            currentWorkingDirectory: "/Users/dev/app",
            includeAllProjects: true
        )
        #expect(all.map(\.id) == ["codex-sess-2", "codex-sess-other", "codex-sess-1"])
    }

    @Test("discovers Agy sessions from transcript.jsonl and transcript_full.jsonl extracting USER_REQUEST")
    func agyDiscovery() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let logs1 = root
            .appendingPathComponent("conv-1/.system_generated/logs", isDirectory: true)
        let logs2 = root
            .appendingPathComponent("conv-2/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: logs2, withIntermediateDirectories: true)

        let t1 = logs1.appendingPathComponent("transcript.jsonl")
        try """
        {"type":"USER_INPUT","source":"SYSTEM","content":"ignored system prompt"}
        {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"Header\\n<USER_REQUEST>\\nBuild session browser\\n</USER_REQUEST>\\nFooter"}
        """.write(to: t1, atomically: true, encoding: .utf8)

        let t2 = logs2.appendingPathComponent("transcript_full.jsonl")
        try """
        {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"Plain user prompt"}
        """.write(to: t2, atomically: true, encoding: .utf8)

        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)
        try setMTime(t1, date: baseTime.addingTimeInterval(20))
        try setMTime(t2, date: baseTime.addingTimeInterval(10))

        let preset = AgentPreset(name: "Antigravity", command: "agy", sessionsPath: root.path)
        let sessions = AgentSessionDiscovery.listSessions(
            agentKind: .agy,
            preset: preset,
            currentWorkingDirectory: "/Users/dev/any-project",
            includeAllProjects: false
        )
        #expect(sessions.map(\.id) == ["conv-1", "conv-2"])
        #expect(sessions[0].title == "Build session browser")
        #expect(sessions[1].title == "Plain user prompt")
    }

    @Test("skips Agy subagent transcripts starting with SYSTEM_MESSAGE/SYSTEM without consuming limit")
    func agySkipsSubagentTranscripts() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let sub1Logs = root.appendingPathComponent("11111111-1111-1111-1111-111111111111/.system_generated/logs", isDirectory: true)
        let sub2Logs = root.appendingPathComponent("22222222-2222-2222-2222-222222222222/.system_generated/logs", isDirectory: true)
        let user1Logs = root.appendingPathComponent("user-conv-1/.system_generated/logs", isDirectory: true)
        let user2Logs = root.appendingPathComponent("user-conv-2/.system_generated/logs", isDirectory: true)
        for dir in [sub1Logs, sub2Logs, user1Logs, user2Logs] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let sub1File = sub1Logs.appendingPathComponent("transcript.jsonl")
        try """
        {"step_index":0,"source":"SYSTEM","type":"SYSTEM_MESSAGE","content":"<SYSTEM_MESSAGE>Delegated task</SYSTEM_MESSAGE>"}
        {"step_index":1,"type":"PLANNER_RESPONSE","content":"Investigating"}
        """.write(to: sub1File, atomically: true, encoding: .utf8)

        let sub2File = sub2Logs.appendingPathComponent("transcript_full.jsonl")
        try """
        {"step_index":0,"source":"SYSTEM","type":"SYSTEM_MESSAGE","content":"<SYSTEM_MESSAGE>Another subagent</SYSTEM_MESSAGE>"}
        """.write(to: sub2File, atomically: true, encoding: .utf8)

        let user1File = user1Logs.appendingPathComponent("transcript.jsonl")
        try """
        {"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","content":"Fix session picker"}
        """.write(to: user1File, atomically: true, encoding: .utf8)

        let user2File = user2Logs.appendingPathComponent("transcript.jsonl")
        try """
        {"step_index":0,"source":"SYSTEM","type":"USER_INPUT","content":"ignored system"}
        {"step_index":1,"source":"USER_EXPLICIT","type":"USER_INPUT","content":"Add tests"}
        """.write(to: user2File, atomically: true, encoding: .utf8)

        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)
        // Subagents have the newest mtimes so they would fill limit: 2 if not filtered out.
        try setMTime(sub1File, date: baseTime.addingTimeInterval(40))
        try setMTime(sub2File, date: baseTime.addingTimeInterval(30))
        try setMTime(user1File, date: baseTime.addingTimeInterval(20))
        try setMTime(user2File, date: baseTime.addingTimeInterval(10))

        let preset = AgentPreset(name: "Antigravity", command: "agy", sessionsPath: root.path)
        let sessions = AgentSessionDiscovery.listSessions(
            agentKind: .agy,
            preset: preset,
            limit: 2
        )

        #expect(sessions.map(\.id) == ["user-conv-1", "user-conv-2"])
        #expect(sessions.map(\.title) == ["Fix session picker", "Add tests"])
    }

    @Test("discovers OpenCode sessions from SQLite DB with directory filtering and falls back to legacy flat JSON")
    func openCodeDiscovery() throws {
        // 1. SQLite DB mode
        let sqliteRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: sqliteRoot) }
        let dbURL = sqliteRoot.appendingPathComponent("opencode.db")

        var db: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
        let unwrappedDB = try #require(db)
        defer { sqlite3_close(unwrappedDB) }

        let schemaSQL = """
        CREATE TABLE session (
            id TEXT PRIMARY KEY,
            title TEXT,
            directory TEXT,
            time_updated INTEGER
        );
        CREATE TABLE message (
            id TEXT PRIMARY KEY,
            session_id TEXT,
            role TEXT,
            time_created INTEGER
        );
        CREATE TABLE part (
            id TEXT PRIMARY KEY,
            message_id TEXT,
            type TEXT,
            text TEXT,
            time_created INTEGER
        );
        INSERT INTO session (id, title, directory, time_updated) VALUES
            ('oc-1', 'Fix routing', '/Users/dev/web', 1700000100000),
            ('oc-2', 'Add tests', '/Users/dev/web', 1700000300000),
            ('oc-3', 'Other repo', '/Users/dev/api', 1700000200000);
        INSERT INTO message (id, session_id, role, time_created) VALUES
            ('m-1', 'oc-2', 'user', 1700000290000),
            ('m-2', 'oc-2', 'assistant', 1700000300000);
        INSERT INTO part (id, message_id, type, text, time_created) VALUES
            ('p-1', 'm-1', 'text', 'Please add unit tests', 1700000290000),
            ('p-2', 'm-2', 'tool', NULL, 1700000295000),
            ('p-3', 'm-2', 'text', 'Added 12 unit tests.', 1700000300000);
        """
        #expect(sqlite3_exec(unwrappedDB, schemaSQL, nil, nil, nil) == SQLITE_OK)

        let sqlitePreset = AgentPreset(name: "OpenCode", command: "opencode", sessionsPath: sqliteRoot.path)
        let filteredSQLite = AgentSessionDiscovery.listSessions(
            agentKind: .opencode,
            preset: sqlitePreset,
            currentWorkingDirectory: "/Users/dev/web",
            includeAllProjects: false
        )
        #expect(filteredSQLite.map(\.id) == ["oc-2", "oc-1"])
        #expect(filteredSQLite[0].title == "Add tests")
        #expect(filteredSQLite[0].workingDirectory == "/Users/dev/web")
        #expect(filteredSQLite[0].lastMessagePreview == "OpenCode: Added 12 unit tests.")
        #expect(filteredSQLite[0].messageCount == 2)
        #expect(filteredSQLite[0].toolCount == 1)

        let allSQLite = AgentSessionDiscovery.listSessions(
            agentKind: .opencode,
            preset: sqlitePreset,
            currentWorkingDirectory: "/Users/dev/web",
            includeAllProjects: true
        )
        #expect(allSQLite.map(\.id) == ["oc-2", "oc-3", "oc-1"])

        // 2. Legacy flat JSON fallback
        let legacyRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: legacyRoot) }
        let storageDir = legacyRoot.appendingPathComponent("storage/session/proj1", isDirectory: true)
        try FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)

        let jsonA = storageDir.appendingPathComponent("ses_legacy_1.json")
        try """
        {"id":"ses_legacy_1","title":"Legacy task","directory":"/Users/dev/web","time":{"updated":1700000500000}}
        """.write(to: jsonA, atomically: true, encoding: .utf8)

        let jsonB = storageDir.appendingPathComponent("ses_legacy_2.json")
        try """
        {"id":"ses_legacy_2","title":"Other legacy","directory":"/Users/dev/other","time":{"updated":1700000600000}}
        """.write(to: jsonB, atomically: true, encoding: .utf8)

        let legacyPreset = AgentPreset(name: "OpenCode", command: "opencode", sessionsPath: legacyRoot.path)
        let filteredLegacy = AgentSessionDiscovery.listSessions(
            agentKind: .opencode,
            preset: legacyPreset,
            currentWorkingDirectory: "/Users/dev/web",
            includeAllProjects: false
        )
        #expect(filteredLegacy.map(\.id) == ["ses_legacy_1"])
        #expect(filteredLegacy[0].title == "Legacy task")

        let allLegacy = AgentSessionDiscovery.listSessions(
            agentKind: .opencode,
            preset: legacyPreset,
            currentWorkingDirectory: "/Users/dev/web",
            includeAllProjects: true
        )
        #expect(allLegacy.map(\.id) == ["ses_legacy_2", "ses_legacy_1"])
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-discovery-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func setMTime(_ url: URL, date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }
}

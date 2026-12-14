import Foundation
import SQLite3

public struct AgentDiscoveredSession: Identifiable, Sendable, Equatable {
    public let id: String
    public let agentKind: AgentResumeKind
    public let title: String
    public let workingDirectory: String?
    public let updatedAt: Date
    public let sourcePath: URL
    public let lastMessagePreview: String?
    public let gitBranch: String?
    public let messageCount: Int?
    public let toolCount: Int?

    public init(
        id: String,
        agentKind: AgentResumeKind,
        title: String,
        workingDirectory: String?,
        updatedAt: Date,
        sourcePath: URL,
        lastMessagePreview: String? = nil,
        gitBranch: String? = nil,
        messageCount: Int? = nil,
        toolCount: Int? = nil
    ) {
        self.id = id
        self.agentKind = agentKind
        self.title = title
        self.workingDirectory = workingDirectory
        self.updatedAt = updatedAt
        self.sourcePath = sourcePath
        self.lastMessagePreview = lastMessagePreview
        self.gitBranch = gitBranch
        self.messageCount = messageCount
        self.toolCount = toolCount
    }
}

public enum AgentSessionDiscovery: Sendable {
    private static let headReadBytes = 65_536
    private static let tailReadBytes = 32_768
    private static let maxHeadLines = 80

    public static func defaultConfigPath(for kind: AgentResumeKind) -> String {
        switch kind {
        case .claude:
            return "~/.claude"
        case .codex:
            return "~/.codex"
        case .agy:
            return "~/.gemini/antigravity-cli"
        case .opencode:
            return "~/.local/share/opencode"
        }
    }

    public static func defaultSessionsPath(for kind: AgentResumeKind) -> String {
        switch kind {
        case .claude:
            return "~/.claude/projects"
        case .codex:
            return "~/.codex/sessions"
        case .agy:
            return "~/.gemini/antigravity-cli/brain"
        case .opencode:
            return "~/.local/share/opencode"
        }
    }

    public static func resolvedConfigURL(
        for kind: AgentResumeKind,
        preset: AgentPreset?,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        if let rawConfigPath = nonEmptyTrimmed(preset?.configPath) {
            return expandTilde(rawConfigPath, homeDirectory: homeDirectory)
        }
        if let envPath = envConfigPath(for: kind, preset: preset) {
            return expandTilde(envPath, homeDirectory: homeDirectory)
        }
        return expandTilde(defaultConfigPath(for: kind), homeDirectory: homeDirectory)
    }

    public static func resolvedSessionsURL(
        for kind: AgentResumeKind,
        preset: AgentPreset?,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        if let rawSessionsPath = nonEmptyTrimmed(preset?.sessionsPath) {
            return expandTilde(rawSessionsPath, homeDirectory: homeDirectory)
        }
        let configURL = resolvedConfigURL(for: kind, preset: preset, homeDirectory: homeDirectory)
        switch kind {
        case .claude:
            return configURL.appendingPathComponent("projects", isDirectory: true)
        case .codex:
            return configURL.appendingPathComponent("sessions", isDirectory: true)
        case .agy:
            return configURL.appendingPathComponent("brain", isDirectory: true)
        case .opencode:
            return configURL
        }
    }

    public static func listSessions(
        agentKind: AgentResumeKind,
        preset: AgentPreset? = nil,
        currentWorkingDirectory: String? = nil,
        includeAllProjects: Bool = false,
        limit: Int = 50,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [AgentDiscoveredSession] {
        guard limit > 0 else { return [] }
        let sessionsURL = resolvedSessionsURL(for: agentKind, preset: preset, homeDirectory: homeDirectory)
        let normalizedTargetCWD = nonEmptyTrimmed(currentWorkingDirectory).map(normalizePath)

        let sessions: [AgentDiscoveredSession]
        switch agentKind {
        case .claude:
            sessions = discoverClaudeSessions(
                in: sessionsURL,
                targetCWD: normalizedTargetCWD,
                includeAllProjects: includeAllProjects,
                limit: limit
            )
        case .codex:
            sessions = discoverCodexSessions(
                in: sessionsURL,
                targetCWD: normalizedTargetCWD,
                includeAllProjects: includeAllProjects,
                limit: limit
            )
        case .agy:
            sessions = discoverAgySessions(
                in: sessionsURL,
                targetCWD: normalizedTargetCWD,
                includeAllProjects: includeAllProjects,
                limit: limit
            )
        case .opencode:
            sessions = discoverOpenCodeSessions(
                in: sessionsURL,
                targetCWD: normalizedTargetCWD,
                includeAllProjects: includeAllProjects,
                limit: limit
            )
        }

        return Array(
            sessions
                .sorted { lhs, rhs in
                    if lhs.updatedAt != rhs.updatedAt {
                        return lhs.updatedAt > rhs.updatedAt
                    }
                    return lhs.id < rhs.id
                }
                .prefix(limit)
        )
    }

    // MARK: - Claude Code

    private static func discoverClaudeSessions(
        in sessionsURL: URL,
        targetCWD: String?,
        includeAllProjects: Bool,
        limit: Int
    ) -> [AgentDiscoveredSession] {
        let fm = FileManager.default
        guard directoryExists(at: sessionsURL, fileManager: fm) else { return [] }

        var candidates: [(url: URL, mtime: Date, fromEncodedDir: Bool)] = []
        var matchedDirectFolder = false

        if !includeAllProjects, let targetCWD {
            let encodedName = encodeClaudeProjectDirName(targetCWD)
            let directFolder = sessionsURL.appendingPathComponent(encodedName, isDirectory: true)
            if directoryExists(at: directFolder, fileManager: fm) {
                matchedDirectFolder = true
                candidates = claudeJSONLFiles(in: directFolder, fileManager: fm).map { ($0.url, $0.mtime, true) }
            }
        }

        if includeAllProjects || targetCWD == nil || !matchedDirectFolder {
            let subdirs = (try? fm.contentsOfDirectory(
                at: sessionsURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for subdir in subdirs {
                let values = try? subdir.resourceValues(forKeys: [.isDirectoryKey])
                guard values?.isDirectory == true else { continue }
                for file in claudeJSONLFiles(in: subdir, fileManager: fm) {
                    candidates.append((file.url, file.mtime, false))
                }
            }
        }

        candidates.sort { $0.mtime > $1.mtime }

        var results: [AgentDiscoveredSession] = []
        results.reserveCapacity(min(limit, candidates.count))

        for candidate in candidates {
            if results.count >= limit { break }
            let sessionID = candidate.url.deletingPathExtension().lastPathComponent
            guard !sessionID.isEmpty else { continue }

            let meta = parseClaudeMetadata(at: candidate.url)
            let resolvedCWD = meta.cwd

            if !includeAllProjects, let targetCWD {
                if let resolvedCWD {
                    guard normalizePath(resolvedCWD) == targetCWD else { continue }
                } else if !candidate.fromEncodedDir {
                    continue
                }
            }

            let title = meta.title.flatMap(collapseTitle) ?? sessionID
            results.append(AgentDiscoveredSession(
                id: sessionID,
                agentKind: .claude,
                title: title,
                workingDirectory: resolvedCWD ?? (candidate.fromEncodedDir ? targetCWD : nil),
                updatedAt: candidate.mtime,
                sourcePath: candidate.url,
                lastMessagePreview: meta.lastMessagePreview,
                gitBranch: meta.gitBranch,
                messageCount: meta.messageCount,
                toolCount: meta.toolCount
            ))
        }

        return results
    }

    private static func claudeJSONLFiles(
        in directory: URL,
        fileManager: FileManager
    ) -> [(url: URL, mtime: Date)] {
        let items = (try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        var result: [(url: URL, mtime: Date)] = []
        for url in items {
            guard url.pathExtension.lowercased() == "jsonl" else { continue }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
            guard values?.isRegularFile == true else { continue }
            result.append((url, values?.contentModificationDate ?? .distantPast))
        }
        return result
    }

    private static func encodeClaudeProjectDirName(_ path: String) -> String {
        path.replacingOccurrences(of: "/", with: "-")
    }

    private struct JSONLSessionMetadata {
        var id: String?
        var cwd: String?
        var title: String?
        var gitBranch: String?
        var lastMessagePreview: String?
        var messageCount: Int?
        var toolCount: Int?
        var isSubagent = false
    }

    private static func parseClaudeMetadata(at url: URL) -> JSONLSessionMetadata {
        let slices = readHeadAndTailLines(at: url)
        var meta = JSONLSessionMetadata()
        var msgCount = 0
        var tools = 0
        var lastPreview: String?

        for line in slices.headLines {
            guard let obj = parseJSONObject(line) else { continue }
            if meta.cwd == nil, let rawCWD = nonEmptyTrimmed(obj["cwd"] as? String) {
                meta.cwd = rawCWD
            }
            if meta.gitBranch == nil, let rawBranch = nonEmptyTrimmed(obj["gitBranch"] as? String) {
                meta.gitBranch = rawBranch
            }

            let type = obj["type"] as? String
            if type == "user", (obj["isMeta"] as? Bool) != true,
               let message = obj["message"] as? [String: Any],
               let extracted = extractClaudeMessageText(message["content"])
            {
                if meta.title == nil {
                    meta.title = extracted
                }
                if slices.isCompleteFile {
                    msgCount += 1
                    lastPreview = collapsePreview(extracted, prefix: "You")
                }
            } else if slices.isCompleteFile,
                      type == "assistant",
                      let message = obj["message"] as? [String: Any]
            {
                let toolCountInLine = countClaudeToolUses(message["content"])
                tools += toolCountInLine
                if let extracted = extractClaudeMessageText(message["content"]) {
                    msgCount += 1
                    lastPreview = collapsePreview(extracted, prefix: "Claude")
                } else if toolCountInLine > 0 {
                    msgCount += 1
                }
            }

            if !slices.isCompleteFile, meta.cwd != nil, meta.title != nil, meta.gitBranch != nil {
                break
            }
        }

        if slices.isCompleteFile {
            meta.lastMessagePreview = lastPreview
            if msgCount > 0 {
                meta.messageCount = msgCount
            }
            if tools > 0 {
                meta.toolCount = tools
            }
        } else {
            for line in slices.tailLines.reversed() {
                guard let obj = parseJSONObject(line) else { continue }
                let type = obj["type"] as? String
                if type == "user", (obj["isMeta"] as? Bool) != true,
                   let message = obj["message"] as? [String: Any],
                   let extracted = extractClaudeMessageText(message["content"])
                {
                    meta.lastMessagePreview = collapsePreview(extracted, prefix: "You")
                    break
                }
                if type == "assistant",
                   let message = obj["message"] as? [String: Any],
                   let extracted = extractClaudeMessageText(message["content"])
                {
                    meta.lastMessagePreview = collapsePreview(extracted, prefix: "Claude")
                    break
                }
            }
        }

        return meta
    }

    private static func countClaudeToolUses(_ content: Any?) -> Int {
        guard let blocks = content as? [[String: Any]] else { return 0 }
        var count = 0
        for block in blocks where (block["type"] as? String) == "tool_use" {
            count += 1
        }
        return count
    }

    private static func extractClaudeMessageText(_ content: Any?) -> String? {
        if let str = nonEmptyTrimmed(content as? String) {
            return str
        }
        if let blocks = content as? [[String: Any]] {
            for block in blocks {
                if (block["type"] as? String) == "text",
                   let text = nonEmptyTrimmed(block["text"] as? String) {
                    return text
                }
            }
        }
        return nil
    }

    // MARK: - Codex CLI

    private static func discoverCodexSessions(
        in sessionsURL: URL,
        targetCWD: String?,
        includeAllProjects: Bool,
        limit: Int
    ) -> [AgentDiscoveredSession] {
        let fm = FileManager.default
        guard directoryExists(at: sessionsURL, fileManager: fm) else { return [] }

        var candidates: [(url: URL, mtime: Date)] = []
        if let enumerator = fm.enumerator(
            at: sessionsURL,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                guard url.pathExtension.lowercased() == "jsonl" else { continue }
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
                guard values?.isRegularFile == true else { continue }
                candidates.append((url, values?.contentModificationDate ?? .distantPast))
            }
        }

        candidates.sort { $0.mtime > $1.mtime }

        var results: [AgentDiscoveredSession] = []
        results.reserveCapacity(min(limit, candidates.count))

        for candidate in candidates {
            if results.count >= limit { break }
            let meta = parseCodexMetadata(at: candidate.url)
            let sessionID = meta.id ?? extractCodexFallbackID(from: candidate.url)
            guard !sessionID.isEmpty else { continue }

            if !includeAllProjects, let targetCWD {
                guard let cwd = meta.cwd, normalizePath(cwd) == targetCWD else { continue }
            }

            let title = meta.title.flatMap(collapseTitle) ?? sessionID
            results.append(AgentDiscoveredSession(
                id: sessionID,
                agentKind: .codex,
                title: title,
                workingDirectory: meta.cwd,
                updatedAt: candidate.mtime,
                sourcePath: candidate.url,
                lastMessagePreview: meta.lastMessagePreview,
                gitBranch: meta.gitBranch,
                messageCount: meta.messageCount,
                toolCount: meta.toolCount
            ))
        }

        return results
    }

    private static func parseCodexMetadata(at url: URL) -> JSONLSessionMetadata {
        let slices = readHeadAndTailLines(at: url)
        var meta = JSONLSessionMetadata()
        var msgCount = 0
        var tools = 0
        var lastPreview: String?

        for line in slices.headLines {
            guard let obj = parseJSONObject(line) else { continue }
            let type = obj["type"] as? String
            let payload = obj["payload"] as? [String: Any]

            if type == "session_meta", let payload {
                if meta.id == nil, let rawID = nonEmptyTrimmed(payload["id"] as? String) {
                    meta.id = rawID
                }
                if meta.cwd == nil, let rawCWD = nonEmptyTrimmed(payload["cwd"] as? String) {
                    meta.cwd = rawCWD
                }
                if meta.gitBranch == nil,
                   let git = payload["git"] as? [String: Any],
                   let branch = nonEmptyTrimmed(git["branch"] as? String)
                {
                    meta.gitBranch = branch
                }
            } else if let preview = extractCodexMessage(type: type, payload: payload) {
                if meta.title == nil, preview.isUser {
                    meta.title = preview.text
                }
                if slices.isCompleteFile {
                    msgCount += 1
                    lastPreview = collapsePreview(preview.text, prefix: preview.isUser ? "You" : "Codex")
                }
            } else if slices.isCompleteFile, isCodexToolCall(type: type, payload: payload) {
                tools += 1
            }

            if !slices.isCompleteFile, meta.id != nil, meta.cwd != nil, meta.title != nil, meta.gitBranch != nil {
                break
            }
        }

        if slices.isCompleteFile {
            meta.lastMessagePreview = lastPreview
            if msgCount > 0 {
                meta.messageCount = msgCount
            }
            if tools > 0 {
                meta.toolCount = tools
            }
        } else {
            for line in slices.tailLines.reversed() {
                guard let obj = parseJSONObject(line) else { continue }
                let type = obj["type"] as? String
                let payload = obj["payload"] as? [String: Any]
                if let preview = extractCodexMessage(type: type, payload: payload) {
                    meta.lastMessagePreview = collapsePreview(preview.text, prefix: preview.isUser ? "You" : "Codex")
                    break
                }
            }
        }

        return meta
    }

    private static func extractCodexMessage(
        type: String?,
        payload: [String: Any]?
    ) -> (isUser: Bool, text: String)? {
        guard let payload else { return nil }
        if type == "event_msg" {
            let payloadType = payload["type"] as? String
            if payloadType == "user_message",
               let msg = nonEmptyTrimmed(payload["message"] as? String)
            {
                return (true, msg)
            }
            if payloadType == "agent_message",
               let msg = nonEmptyTrimmed(payload["message"] as? String)
            {
                return (false, msg)
            }
            if payloadType == "item_completed",
               let item = payload["item"] as? [String: Any],
               let itemType = item["type"] as? String
            {
                if itemType == "UserMessage",
                   let text = extractCodexUserMessageText(item["content"])
                {
                    return (true, text)
                }
                if itemType == "AgentMessage",
                   let text = extractCodexUserMessageText(item["content"])
                {
                    return (false, text)
                }
            }
        } else if type == "response_item",
                  (payload["type"] as? String) == "message",
                  let role = payload["role"] as? String,
                  role == "user" || role == "assistant",
                  let text = extractCodexUserMessageText(payload["content"])
        {
            return (role == "user", text)
        }
        return nil
    }

    private static func isCodexToolCall(type: String?, payload: [String: Any]?) -> Bool {
        guard let payload else { return false }
        if type == "response_item" {
            let payloadType = payload["type"] as? String
            return payloadType == "function_call" || payloadType == "custom_tool_call"
        }
        if type == "event_msg" {
            return (payload["type"] as? String) == "exec_command_begin"
        }
        return false
    }

    private static func extractCodexUserMessageText(_ content: Any?) -> String? {
        if let str = nonEmptyTrimmed(content as? String) {
            return str
        }
        if let blocks = content as? [[String: Any]] {
            for block in blocks {
                if let text = nonEmptyTrimmed(block["text"] as? String) {
                    return text
                }
            }
        }
        return nil
    }

    private static func extractCodexFallbackID(from url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        if stem.count >= 36 {
            let suffix = String(stem.suffix(36))
            if UUID(uuidString: suffix) != nil {
                return suffix
            }
        }
        return stem
    }

    // MARK: - Agy

    private static func discoverAgySessions(
        in sessionsURL: URL,
        targetCWD: String?,
        includeAllProjects: Bool,
        limit: Int
    ) -> [AgentDiscoveredSession] {
        let fm = FileManager.default
        guard directoryExists(at: sessionsURL, fileManager: fm) else { return [] }

        let folders = (try? fm.contentsOfDirectory(
            at: sessionsURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        var candidates: [(id: String, url: URL, mtime: Date)] = []
        for folder in folders {
            let values = try? folder.resourceValues(forKeys: [.isDirectoryKey])
            guard values?.isDirectory == true else { continue }
            let logsDir = folder
                .appendingPathComponent(".system_generated", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
            let compact = logsDir.appendingPathComponent("transcript.jsonl")
            let full = logsDir.appendingPathComponent("transcript_full.jsonl")
            let transcriptURL: URL
            if fm.fileExists(atPath: compact.path) {
                transcriptURL = compact
            } else if fm.fileExists(atPath: full.path) {
                transcriptURL = full
            } else {
                continue
            }
            let fileValues = try? transcriptURL.resourceValues(forKeys: [.contentModificationDateKey])
            candidates.append((
                id: folder.lastPathComponent,
                url: transcriptURL,
                mtime: fileValues?.contentModificationDate ?? .distantPast
            ))
        }

        candidates.sort { $0.mtime > $1.mtime }

        var results: [AgentDiscoveredSession] = []
        results.reserveCapacity(min(limit, candidates.count))

        for candidate in candidates {
            if results.count >= limit { break }
            let meta = parseAgyMetadata(at: candidate.url)
            if meta.isSubagent { continue }
            if !includeAllProjects, let targetCWD, let cwd = meta.cwd {
                guard normalizePath(cwd) == targetCWD else { continue }
            }
            let title = meta.title.flatMap(collapseTitle) ?? candidate.id
            results.append(AgentDiscoveredSession(
                id: candidate.id,
                agentKind: .agy,
                title: title,
                workingDirectory: meta.cwd,
                updatedAt: candidate.mtime,
                sourcePath: candidate.url,
                lastMessagePreview: meta.lastMessagePreview,
                gitBranch: meta.gitBranch,
                messageCount: meta.messageCount,
                toolCount: meta.toolCount
            ))
        }

        return results
    }

    private static func parseAgyMetadata(at url: URL) -> JSONLSessionMetadata {
        let slices = readHeadAndTailLines(at: url)
        var meta = JSONLSessionMetadata()
        var msgCount = 0
        var tools = 0
        var lastPreview: String?
        var sawFirstJSONLine = false
        var startsWithSystemMessage = false
        var hasExplicitUserInput = false

        for line in slices.headLines {
            guard let obj = parseJSONObject(line) else { continue }
            let type = obj["type"] as? String
            let source = obj["source"] as? String
            if !sawFirstJSONLine {
                sawFirstJSONLine = true
                startsWithSystemMessage = type == "SYSTEM_MESSAGE" && source == "SYSTEM"
            }
            if type == "USER_INPUT", source == "USER_EXPLICIT" {
                hasExplicitUserInput = true
            }

            if meta.cwd == nil, let rawCWD = nonEmptyTrimmed(obj["cwd"] as? String) {
                meta.cwd = rawCWD
            }
            if meta.gitBranch == nil,
               let rawBranch = nonEmptyTrimmed(obj["gitBranch"] as? String)
                   ?? nonEmptyTrimmed(obj["git_branch"] as? String)
            {
                meta.gitBranch = rawBranch
            }

            if let extracted = extractAgyUserMessage(from: obj) {
                if meta.title == nil {
                    meta.title = extracted
                }
                if slices.isCompleteFile {
                    msgCount += 1
                    lastPreview = collapsePreview(extracted, prefix: "You")
                }
            } else if slices.isCompleteFile, let planner = extractAgyPlannerMessage(from: obj) {
                tools += planner.toolCount
                if let text = planner.text {
                    msgCount += 1
                    lastPreview = collapsePreview(text, prefix: "Agy")
                } else if planner.toolCount > 0 {
                    msgCount += 1
                }
            }

            if !slices.isCompleteFile, meta.title != nil, meta.cwd != nil {
                break
            }
        }

        if startsWithSystemMessage, !hasExplicitUserInput {
            meta.isSubagent = true
            return meta
        }

        if slices.isCompleteFile {
            meta.lastMessagePreview = lastPreview
            if msgCount > 0 {
                meta.messageCount = msgCount
            }
            if tools > 0 {
                meta.toolCount = tools
            }
        } else {
            for line in slices.tailLines.reversed() {
                guard let obj = parseJSONObject(line) else { continue }
                if let extracted = extractAgyUserMessage(from: obj) {
                    meta.lastMessagePreview = collapsePreview(extracted, prefix: "You")
                    break
                }
                if let planner = extractAgyPlannerMessage(from: obj), let text = planner.text {
                    meta.lastMessagePreview = collapsePreview(text, prefix: "Agy")
                    break
                }
            }
        }

        return meta
    }

    private static func extractAgyUserMessage(from obj: [String: Any]) -> String? {
        guard (obj["type"] as? String) == "USER_INPUT",
              (obj["source"] as? String) == "USER_EXPLICIT"
        else { return nil }
        let rawText = nonEmptyTrimmed(obj["content"] as? String)
            ?? nonEmptyTrimmed(obj["text"] as? String)
            ?? (obj["payload"] as? [String: Any]).flatMap {
                nonEmptyTrimmed($0["content"] as? String) ?? nonEmptyTrimmed($0["text"] as? String)
            }
        guard let rawText else { return nil }
        return extractUserRequestTag(from: rawText) ?? rawText
    }

    private static func extractAgyPlannerMessage(from obj: [String: Any]) -> (text: String?, toolCount: Int)? {
        guard (obj["type"] as? String) == "PLANNER_RESPONSE" else { return nil }
        let payload = obj["payload"] as? [String: Any]
        let text = nonEmptyTrimmed(obj["response"] as? String)
            ?? nonEmptyTrimmed(obj["text"] as? String)
            ?? nonEmptyTrimmed(obj["content"] as? String)
            ?? payload.flatMap {
                nonEmptyTrimmed($0["response"] as? String)
                    ?? nonEmptyTrimmed($0["text"] as? String)
                    ?? nonEmptyTrimmed($0["content"] as? String)
            }
        let rawToolCalls = (obj["tool_calls"] as? [[String: Any]])
            ?? (payload?["tool_calls"] as? [[String: Any]])
            ?? []
        return (text, rawToolCalls.count)
    }

    private static func extractUserRequestTag(from text: String) -> String? {
        let openTag = "<USER_REQUEST>"
        let closeTag = "</USER_REQUEST>"
        guard let startRange = text.range(of: openTag) else { return nil }
        let afterOpen = startRange.upperBound
        if let endRange = text.range(of: closeTag, range: afterOpen..<text.endIndex) {
            return nonEmptyTrimmed(String(text[afterOpen..<endRange.lowerBound]))
        }
        return nonEmptyTrimmed(String(text[afterOpen...]))
    }

    // MARK: - OpenCode

    private static func discoverOpenCodeSessions(
        in sessionsURL: URL,
        targetCWD: String?,
        includeAllProjects: Bool,
        limit: Int
    ) -> [AgentDiscoveredSession] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        let dbURL: URL?
        if fm.fileExists(atPath: sessionsURL.path, isDirectory: &isDir), !isDir.boolValue,
           sessionsURL.pathExtension.lowercased() == "db" {
            dbURL = sessionsURL
        } else {
            let candidateDB = sessionsURL.appendingPathComponent("opencode.db")
            if fm.fileExists(atPath: candidateDB.path, isDirectory: &isDir), !isDir.boolValue {
                dbURL = candidateDB
            } else {
                dbURL = nil
            }
        }

        if let dbURL {
            return discoverOpenCodeSQLiteSessions(
                at: dbURL,
                targetCWD: targetCWD,
                includeAllProjects: includeAllProjects,
                limit: limit
            )
        }

        let storageDir = sessionsURL
            .appendingPathComponent("storage", isDirectory: true)
            .appendingPathComponent("session", isDirectory: true)
        if directoryExists(at: storageDir, fileManager: fm) {
            return discoverOpenCodeLegacyJSONSessions(
                in: storageDir,
                targetCWD: targetCWD,
                includeAllProjects: includeAllProjects,
                limit: limit
            )
        }

        let directSessionDir = sessionsURL.appendingPathComponent("session", isDirectory: true)
        if directoryExists(at: directSessionDir, fileManager: fm) {
            return discoverOpenCodeLegacyJSONSessions(
                in: directSessionDir,
                targetCWD: targetCWD,
                includeAllProjects: includeAllProjects,
                limit: limit
            )
        }

        return []
    }

    private static func discoverOpenCodeSQLiteSessions(
        at dbURL: URL,
        targetCWD: String?,
        includeAllProjects: Bool,
        limit: Int
    ) -> [AgentDiscoveredSession] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return []
        }
        defer { sqlite3_close(db) }

        let columns = sqliteTableColumns(db: db, table: "session")
        guard columns.contains("id") else { return [] }

        let titleCol = columns.contains("title") ? "title" : "NULL"
        let dirCol = columns.contains("directory") ? "directory" : "NULL"
        let timeCol: String
        if columns.contains("time_updated") {
            timeCol = "time_updated"
        } else if columns.contains("time_created") {
            timeCol = "time_created"
        } else {
            timeCol = "NULL"
        }

        let orderClause = timeCol == "NULL" ? "" : " ORDER BY \(timeCol) DESC"
        let fetchLimit = includeAllProjects || targetCWD == nil ? limit : max(limit * 10, 500)
        let query = "SELECT id, \(titleCol), \(dirCol), \(timeCol) FROM session\(orderClause) LIMIT \(fetchLimit)"

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        let messageCols = sqliteTableColumns(db: db, table: "message")
        let partCols = sqliteTableColumns(db: db, table: "part")
        let hasMessageTable = messageCols.contains("id") && messageCols.contains("session_id")
        let hasPartTable = partCols.contains("message_id")

        var results: [AgentDiscoveredSession] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if results.count >= limit { break }
            guard let id = sqliteColumnString(stmt, index: 0).flatMap(nonEmptyTrimmed) else { continue }
            let rawTitle = sqliteColumnString(stmt, index: 1)
            let rawDir = sqliteColumnString(stmt, index: 2).flatMap(nonEmptyTrimmed)
            let updatedAt = sqliteColumnDate(stmt, index: 3) ?? .distantPast

            if !includeAllProjects, let targetCWD {
                guard let rawDir, normalizePath(rawDir) == targetCWD else { continue }
            }

            let title = rawTitle.flatMap(collapseTitle) ?? id
            let stats = queryOpenCodeSessionStats(
                db: db,
                sessionID: id,
                messageCols: hasMessageTable ? messageCols : [],
                partCols: hasPartTable ? partCols : []
            )
            results.append(AgentDiscoveredSession(
                id: id,
                agentKind: .opencode,
                title: title,
                workingDirectory: rawDir,
                updatedAt: updatedAt,
                sourcePath: dbURL,
                lastMessagePreview: stats.lastMessagePreview,
                messageCount: stats.messageCount,
                toolCount: stats.toolCount
            ))
        }

        return results
    }

    private static func queryOpenCodeSessionStats(
        db: OpaquePointer,
        sessionID: String,
        messageCols: Set<String>,
        partCols: Set<String>
    ) -> (lastMessagePreview: String?, messageCount: Int?, toolCount: Int?) {
        guard !messageCols.isEmpty else { return (nil, nil, nil) }
        let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

        var messageCount: Int?
        var countStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM message WHERE session_id = ?", -1, &countStmt, nil) == SQLITE_OK,
           let countStmt
        {
            defer { sqlite3_finalize(countStmt) }
            sqlite3_bind_text(countStmt, 1, sessionID, -1, sqliteTransient)
            if sqlite3_step(countStmt) == SQLITE_ROW {
                let count = Int(sqlite3_column_int64(countStmt, 0))
                if count > 0 {
                    messageCount = count
                }
            }
        }

        guard !partCols.isEmpty else {
            return (nil, messageCount, nil)
        }

        let typeExpr: String
        if partCols.contains("type") {
            typeExpr = "p.type"
        } else if partCols.contains("data") {
            typeExpr = "json_extract(p.data, '$.type')"
        } else {
            typeExpr = "NULL"
        }

        let textExpr: String
        if partCols.contains("text") {
            textExpr = "p.text"
        } else if partCols.contains("data") {
            textExpr = "json_extract(p.data, '$.text')"
        } else {
            textExpr = "NULL"
        }

        let roleExpr: String
        if messageCols.contains("role") {
            roleExpr = "m.role"
        } else if messageCols.contains("data") {
            roleExpr = "json_extract(m.data, '$.role')"
        } else {
            roleExpr = "NULL"
        }

        var toolCount: Int?
        if typeExpr != "NULL" {
            let toolQuery = """
            SELECT COUNT(*) FROM part p
            JOIN message m ON p.message_id = m.id
            WHERE m.session_id = ? AND lower(\(typeExpr)) IN ('tool', 'tool-invocation', 'tool_invocation')
            """
            var toolStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, toolQuery, -1, &toolStmt, nil) == SQLITE_OK, let toolStmt {
                defer { sqlite3_finalize(toolStmt) }
                sqlite3_bind_text(toolStmt, 1, sessionID, -1, sqliteTransient)
                if sqlite3_step(toolStmt) == SQLITE_ROW {
                    let count = Int(sqlite3_column_int64(toolStmt, 0))
                    if count > 0 {
                        toolCount = count
                    }
                }
            }
        }

        var lastPreview: String?
        if typeExpr != "NULL", textExpr != "NULL" {
            let orderExpr = partCols.contains("time_created")
                ? "p.time_created DESC, p.rowid DESC"
                : "p.rowid DESC"
            let previewQuery = """
            SELECT \(roleExpr), \(textExpr) FROM part p
            JOIN message m ON p.message_id = m.id
            WHERE m.session_id = ?
              AND lower(\(typeExpr)) = 'text'
              AND \(textExpr) IS NOT NULL
              AND trim(\(textExpr)) != ''
            ORDER BY \(orderExpr)
            LIMIT 1
            """
            var previewStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, previewQuery, -1, &previewStmt, nil) == SQLITE_OK, let previewStmt {
                defer { sqlite3_finalize(previewStmt) }
                sqlite3_bind_text(previewStmt, 1, sessionID, -1, sqliteTransient)
                if sqlite3_step(previewStmt) == SQLITE_ROW,
                   let rawText = sqliteColumnString(previewStmt, index: 1).flatMap(nonEmptyTrimmed)
                {
                    let role = sqliteColumnString(previewStmt, index: 0)?.lowercased()
                    let prefix: String? = if role == "user" {
                        "You"
                    } else if role == "assistant" {
                        "OpenCode"
                    } else {
                        nil
                    }
                    lastPreview = collapsePreview(rawText, prefix: prefix)
                }
            }
        }

        return (lastPreview, messageCount, toolCount)
    }

    private static func sqliteTableColumns(db: OpaquePointer, table: String) -> Set<String> {
        var stmt: OpaquePointer?
        let query = "PRAGMA table_info(\(table))"
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        var cols = Set<String>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let name = sqliteColumnString(stmt, index: 1) {
                cols.insert(name)
            }
        }
        return cols
    }

    private static func sqliteColumnString(_ stmt: OpaquePointer, index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let cStr = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: cStr)
    }

    private static func sqliteColumnDate(_ stmt: OpaquePointer, index: Int32) -> Date? {
        let colType = sqlite3_column_type(stmt, index)
        switch colType {
        case SQLITE_INTEGER, SQLITE_FLOAT:
            let raw = sqlite3_column_double(stmt, index)
            return dateFromEpoch(raw)
        case SQLITE_TEXT:
            if let text = sqliteColumnString(stmt, index: index), let raw = Double(text) {
                return dateFromEpoch(raw)
            }
            return nil
        default:
            return nil
        }
    }

    private static func discoverOpenCodeLegacyJSONSessions(
        in directory: URL,
        targetCWD: String?,
        includeAllProjects: Bool,
        limit: Int
    ) -> [AgentDiscoveredSession] {
        let fm = FileManager.default
        var candidates: [(url: URL, mtime: Date)] = []
        if let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                guard url.pathExtension.lowercased() == "json" else { continue }
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
                guard values?.isRegularFile == true else { continue }
                candidates.append((url, values?.contentModificationDate ?? .distantPast))
            }
        }

        candidates.sort { $0.mtime > $1.mtime }

        var results: [AgentDiscoveredSession] = []
        results.reserveCapacity(min(limit, candidates.count))

        for candidate in candidates {
            if results.count >= limit { break }
            guard let data = readHeadData(at: candidate.url),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                continue
            }
            let sessionID = nonEmptyTrimmed(obj["id"] as? String)
                ?? candidate.url.deletingPathExtension().lastPathComponent
            guard !sessionID.isEmpty else { continue }

            let directoryPath = nonEmptyTrimmed(obj["directory"] as? String)
                ?? nonEmptyTrimmed(obj["cwd"] as? String)
            if !includeAllProjects, let targetCWD {
                guard let directoryPath, normalizePath(directoryPath) == targetCWD else { continue }
            }

            let updatedAt: Date = {
                if let timeObj = obj["time"] as? [String: Any] {
                    if let updated = (timeObj["updated"] as? NSNumber)?.doubleValue,
                       let date = dateFromEpoch(updated) {
                        return date
                    }
                    if let created = (timeObj["created"] as? NSNumber)?.doubleValue,
                       let date = dateFromEpoch(created) {
                        return date
                    }
                }
                if let updated = (obj["time_updated"] as? NSNumber)?.doubleValue,
                   let date = dateFromEpoch(updated) {
                    return date
                }
                return candidate.mtime
            }()

            let title = (obj["title"] as? String).flatMap(collapseTitle) ?? sessionID
            results.append(AgentDiscoveredSession(
                id: sessionID,
                agentKind: .opencode,
                title: title,
                workingDirectory: directoryPath,
                updatedAt: updatedAt,
                sourcePath: candidate.url
            ))
        }

        return results
    }

    // MARK: - Helpers

    private static func envConfigPath(for kind: AgentResumeKind, preset: AgentPreset?) -> String? {
        guard let env = preset?.env else { return nil }
        switch kind {
        case .claude:
            return nonEmptyTrimmed(env["CLAUDE_CONFIG_DIR"])
        case .codex:
            return nonEmptyTrimmed(env["CODEX_HOME"])
        case .agy, .opencode:
            return nil
        }
    }

    private static func expandTilde(_ path: String, homeDirectory: URL) -> URL {
        if path == "~" {
            return homeDirectory.standardizedFileURL
        }
        if path.hasPrefix("~/") {
            let relative = String(path.dropFirst(2))
            return homeDirectory.appendingPathComponent(relative).standardizedFileURL
        }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    private static func normalizePath(_ path: String) -> String {
        var resolved = URL(fileURLWithPath: path)
            .standardizedFileURL
            .resolvingSymlinksInPath()
            .path
        while resolved.count > 1 && resolved.hasSuffix("/") {
            resolved.removeLast()
        }
        return resolved
    }

    private static func directoryExists(at url: URL, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private static func readHeadData(at url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: headReadBytes)
    }

    private struct HeadTailLines {
        let headLines: [String]
        let tailLines: [String]
        let isCompleteFile: Bool
    }

    private static func readHeadAndTailLines(at url: URL) -> HeadTailLines {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return HeadTailLines(headLines: [], tailLines: [], isCompleteFile: true)
        }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: 0)

        var headData = (try? handle.read(upToCount: headReadBytes)) ?? Data()
        let isComplete = fileSize <= UInt64(headReadBytes)
        if !isComplete, let lastNewline = headData.lastIndex(of: 0x0A) {
            headData = headData.subdata(in: 0..<lastNewline)
        }
        let headLines = splitNonEmptyLines(from: headData, maxLines: isComplete ? nil : maxHeadLines)

        if isComplete {
            return HeadTailLines(headLines: headLines, tailLines: [], isCompleteFile: true)
        }

        let tailOffset = fileSize > UInt64(tailReadBytes) ? fileSize - UInt64(tailReadBytes) : 0
        try? handle.seek(toOffset: tailOffset)
        var tailData = (try? handle.read(upToCount: tailReadBytes)) ?? Data()
        if tailOffset > 0, let newlineIndex = tailData.firstIndex(of: 0x0A) {
            let nextIndex = tailData.index(after: newlineIndex)
            tailData = tailData.subdata(in: nextIndex..<tailData.endIndex)
        }
        let tailLines = splitNonEmptyLines(from: tailData, maxLines: nil)
        return HeadTailLines(headLines: headLines, tailLines: tailLines, isCompleteFile: false)
    }

    private static func splitNonEmptyLines(from data: Data, maxLines: Int?) -> [String] {
        guard !data.isEmpty else {
            return []
        }
        // swiftlint:disable:next optional_data_string_conversion
        let text = String(decoding: data, as: UTF8.self)
        var lines: [String] = []
        lines.reserveCapacity(min(maxLines ?? 64, 64))
        text.enumerateLines { line, stop in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                lines.append(trimmed)
                if let maxLines, lines.count >= maxLines {
                    stop = true
                }
            }
        }
        return lines
    }

    private static func parseJSONObject(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    private static func nonEmptyTrimmed(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func collapseTitle(_ raw: String) -> String? {
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        if collapsed.count > 200 {
            return String(collapsed.prefix(200))
        }
        return collapsed
    }

    private static func collapsePreview(_ raw: String, prefix: String?) -> String? {
        guard let collapsed = collapseTitle(raw) else { return nil }
        let body = collapsed.count > 180 ? String(collapsed.prefix(179)) + "…" : collapsed
        if let prefix, !prefix.isEmpty {
            return "\(prefix): \(body)"
        }
        return body
    }

    private static func dateFromEpoch(_ value: Double) -> Date? {
        guard value.isFinite, value > 0 else { return nil }
        let seconds = value > 10_000_000_000 ? value / 1000.0 : value
        return Date(timeIntervalSince1970: seconds)
    }
}

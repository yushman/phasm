import Foundation
import SQLite3

public enum AgentThreadRole: String, Sendable, Equatable {
    case user
    case assistant
}

public struct AgentThreadToolCall: Sendable, Equatable {
    public let name: String
    public let detail: String?

    public init(name: String, detail: String? = nil) {
        self.name = name
        self.detail = detail
    }
}

public struct AgentThreadMessage: Identifiable, Sendable, Equatable {
    public let id: String
    public let role: AgentThreadRole
    public let text: String
    public let timestamp: Date?
    public let toolCalls: [AgentThreadToolCall]

    public init(
        id: String,
        role: AgentThreadRole,
        text: String,
        timestamp: Date? = nil,
        toolCalls: [AgentThreadToolCall] = []
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.timestamp = timestamp
        self.toolCalls = toolCalls
    }
}

public enum AgentThreadContentSegment: Sendable, Equatable {
    case text(String)
    case codeBlock(language: String?, code: String)
}

public enum AgentThreadMarkdownSplitter: Sendable {
    public static func split(_ text: String) -> [AgentThreadContentSegment] {
        guard !text.isEmpty else { return [] }

        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        var segments: [AgentThreadContentSegment] = []
        var textLines: [String] = []
        var codeLines: [String] = []
        var inFence = false
        var fenceTickCount = 0
        var fenceLanguage: String?

        func flushText() {
            guard !textLines.isEmpty else { return }
            let joined = textLines.joined(separator: "\n")
            textLines.removeAll(keepingCapacity: true)
            let trimmed = joined.trimmingCharacters(in: .newlines)
            if !trimmed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                segments.append(.text(trimmed))
            }
        }

        func flushCode() {
            let code = codeLines.joined(separator: "\n")
            codeLines.removeAll(keepingCapacity: true)
            segments.append(.codeBlock(language: fenceLanguage, code: code))
            fenceLanguage = nil
            fenceTickCount = 0
            inFence = false
        }

        for line in lines {
            if !inFence {
                if let opening = parseOpeningFence(line) {
                    flushText()
                    inFence = true
                    fenceTickCount = opening.tickCount
                    fenceLanguage = opening.language
                } else {
                    textLines.append(line)
                }
            } else if isClosingFence(line, minTicks: fenceTickCount) {
                flushCode()
            } else {
                codeLines.append(line)
            }
        }

        if inFence {
            flushCode()
        } else {
            flushText()
        }

        return segments
    }

    private static func parseOpeningFence(_ line: String) -> (tickCount: Int, language: String?)? {
        var idx = line.startIndex
        var leadingSpaces = 0
        while idx < line.endIndex && line[idx] == " " && leadingSpaces < 3 {
            leadingSpaces += 1
            idx = line.index(after: idx)
        }
        var ticks = 0
        while idx < line.endIndex && line[idx] == "`" {
            ticks += 1
            idx = line.index(after: idx)
        }
        guard ticks >= 3 else { return nil }
        let rest = String(line[idx...]).trimmingCharacters(in: .whitespaces)
        if rest.contains("`") {
            return nil
        }
        let language = rest.isEmpty ? nil : rest
        return (ticks, language)
    }

    private static func isClosingFence(_ line: String, minTicks: Int) -> Bool {
        var idx = line.startIndex
        var leadingSpaces = 0
        while idx < line.endIndex && line[idx] == " " && leadingSpaces < 3 {
            leadingSpaces += 1
            idx = line.index(after: idx)
        }
        var ticks = 0
        while idx < line.endIndex && line[idx] == "`" {
            ticks += 1
            idx = line.index(after: idx)
        }
        guard ticks >= minTicks else { return false }
        let rest = line[idx...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty
    }
}

public enum AgentSessionThreadLoader: Sendable {
    public static func loadThread(
        agentKind: AgentResumeKind,
        sessionID: String,
        sourcePath: URL? = nil,
        preset: AgentPreset? = nil,
        currentWorkingDirectory: URL? = nil,
        limit: Int = 200,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [AgentThreadMessage] {
        let trimmedID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard limit > 0, !trimmedID.isEmpty else { return [] }

        let sessionsURL = AgentSessionDiscovery.resolvedSessionsURL(
            for: agentKind,
            preset: preset,
            homeDirectory: homeDirectory
        )

        let messages: [AgentThreadMessage]
        switch agentKind {
        case .claude:
            messages = loadClaudeThread(
                sessionID: trimmedID,
                sourcePath: sourcePath,
                sessionsURL: sessionsURL,
                currentWorkingDirectory: currentWorkingDirectory
            )
        case .codex:
            messages = loadCodexThread(
                sessionID: trimmedID,
                sourcePath: sourcePath,
                sessionsURL: sessionsURL
            )
        case .agy:
            messages = loadAgyThread(
                sessionID: trimmedID,
                sourcePath: sourcePath,
                sessionsURL: sessionsURL
            )
        case .opencode:
            messages = loadOpenCodeThread(
                sessionID: trimmedID,
                sourcePath: sourcePath,
                sessionsURL: sessionsURL
            )
        }

        if messages.count > limit {
            return Array(messages.suffix(limit))
        }
        return messages
    }

    // MARK: - Claude Code

    private static func loadClaudeThread(
        sessionID: String,
        sourcePath: URL?,
        sessionsURL: URL,
        currentWorkingDirectory: URL?
    ) -> [AgentThreadMessage] {
        guard let fileURL = locateClaudeFile(
            sessionID: sessionID,
            sourcePath: sourcePath,
            sessionsURL: sessionsURL,
            currentWorkingDirectory: currentWorkingDirectory
        ) else {
            return []
        }

        let lines = readLines(at: fileURL)
        let dateParser = ThreadDateParser()
        var builder = ThreadBuilder()

        for line in lines {
            guard let obj = parseJSONObject(line) else { continue }
            guard let type = obj["type"] as? String else { continue }
            let timestamp = dateParser.parse(obj["timestamp"])
            let messageID = nonEmptyTrimmed(obj["uuid"] as? String)
                ?? (obj["message"] as? [String: Any]).flatMap { nonEmptyTrimmed($0["id"] as? String) }

            if type == "user" {
                guard (obj["isMeta"] as? Bool) != true else { continue }
                guard let message = obj["message"] as? [String: Any] else { continue }
                if let text = extractClaudeUserText(message["content"]) {
                    builder.appendUser(id: messageID, text: text, timestamp: timestamp)
                }
            } else if type == "assistant" {
                guard let message = obj["message"] as? [String: Any] else { continue }
                let parsed = extractClaudeAssistantContent(message["content"])
                if !parsed.text.isEmpty || !parsed.toolCalls.isEmpty {
                    builder.appendAssistant(
                        id: messageID,
                        text: parsed.text,
                        toolCalls: parsed.toolCalls,
                        timestamp: timestamp
                    )
                }
            }
        }

        return builder.messages
    }

    private static func locateClaudeFile(
        sessionID: String,
        sourcePath: URL?,
        sessionsURL: URL,
        currentWorkingDirectory: URL?
    ) -> URL? {
        let fm = FileManager.default
        if let sourcePath, regularFileExists(at: sourcePath, fileManager: fm) {
            return sourcePath
        }

        let fileName = sessionID.hasSuffix(".jsonl") ? sessionID : "\(sessionID).jsonl"

        if let cwd = currentWorkingDirectory {
            let encoded = normalizePath(cwd.path).replacingOccurrences(of: "/", with: "-")
            let direct = sessionsURL
                .appendingPathComponent(encoded, isDirectory: true)
                .appendingPathComponent(fileName)
            if regularFileExists(at: direct, fileManager: fm) {
                return direct
            }
        }

        guard directoryExists(at: sessionsURL, fileManager: fm) else { return nil }
        let directInRoot = sessionsURL.appendingPathComponent(fileName)
        if regularFileExists(at: directInRoot, fileManager: fm) {
            return directInRoot
        }

        let subdirs = (try? fm.contentsOfDirectory(
            at: sessionsURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for subdir in subdirs {
            let candidate = subdir.appendingPathComponent(fileName)
            if regularFileExists(at: candidate, fileManager: fm) {
                return candidate
            }
        }
        return nil
    }

    private static func extractClaudeUserText(_ content: Any?) -> String? {
        if let str = nonEmptyTrimmed(content as? String) {
            return str
        }
        if let blocks = content as? [[String: Any]] {
            var texts: [String] = []
            for block in blocks {
                guard (block["type"] as? String) == "text" else { continue }
                if let text = nonEmptyTrimmed(block["text"] as? String) {
                    texts.append(text)
                }
            }
            if !texts.isEmpty {
                return texts.joined(separator: "\n")
            }
        }
        return nil
    }

    private static func extractClaudeAssistantContent(
        _ content: Any?
    ) -> (text: String, toolCalls: [AgentThreadToolCall]) {
        if let str = nonEmptyTrimmed(content as? String) {
            return (str, [])
        }
        guard let blocks = content as? [[String: Any]] else {
            return ("", [])
        }

        var texts: [String] = []
        var toolCalls: [AgentThreadToolCall] = []
        for block in blocks {
            let blockType = block["type"] as? String
            if blockType == "text", let text = nonEmptyTrimmed(block["text"] as? String) {
                texts.append(text)
            } else if blockType == "tool_use", let name = nonEmptyTrimmed(block["name"] as? String) {
                let detail = extractToolDetail(from: block["input"])
                toolCalls.append(AgentThreadToolCall(name: name, detail: detail))
            }
        }
        return (texts.joined(separator: "\n"), toolCalls)
    }

    // MARK: - Codex CLI

    private static func loadCodexThread(
        sessionID: String,
        sourcePath: URL?,
        sessionsURL: URL
    ) -> [AgentThreadMessage] {
        guard let fileURL = locateCodexFile(
            sessionID: sessionID,
            sourcePath: sourcePath,
            sessionsURL: sessionsURL
        ) else {
            return []
        }

        let lines = readLines(at: fileURL)
        let dateParser = ThreadDateParser()
        var builder = ThreadBuilder()
        var lastUserText: String?
        var lastAssistantText: String?

        for line in lines {
            guard let obj = parseJSONObject(line) else { continue }
            guard let type = obj["type"] as? String,
                  let payload = obj["payload"] as? [String: Any] else { continue }
            let timestamp = dateParser.parse(obj["timestamp"] ?? payload["timestamp"])
            let payloadType = payload["type"] as? String

            if type == "event_msg" {
                if payloadType == "user_message" {
                    if let text = nonEmptyTrimmed(payload["message"] as? String), text != lastUserText {
                        lastUserText = text
                        lastAssistantText = nil
                        builder.appendUser(id: nil, text: text, timestamp: timestamp)
                    }
                } else if payloadType == "agent_message" {
                    if let text = nonEmptyTrimmed(payload["message"] as? String), text != lastAssistantText {
                        lastAssistantText = text
                        lastUserText = nil
                        builder.appendAssistant(id: nil, text: text, toolCalls: [], timestamp: timestamp)
                    }
                } else if payloadType == "item_completed",
                          let item = payload["item"] as? [String: Any] {
                    let itemType = item["type"] as? String
                    let itemID = nonEmptyTrimmed(item["id"] as? String)
                    if itemType == "UserMessage" {
                        if let text = extractCodexContentText(item["content"]), text != lastUserText {
                            lastUserText = text
                            lastAssistantText = nil
                            builder.appendUser(id: itemID, text: text, timestamp: timestamp)
                        }
                    } else if itemType == "AgentMessage" {
                        if let text = extractCodexContentText(item["content"]), text != lastAssistantText {
                            lastAssistantText = text
                            lastUserText = nil
                            builder.appendAssistant(id: itemID, text: text, toolCalls: [], timestamp: timestamp)
                        }
                    }
                } else if payloadType == "exec_command_begin" {
                    let detail = extractCodexExecDetail(payload["command"])
                    lastUserText = nil
                    builder.appendAssistant(
                        id: nil,
                        text: "",
                        toolCalls: [AgentThreadToolCall(name: "exec", detail: detail)],
                        timestamp: timestamp
                    )
                }
            } else if type == "response_item" {
                if payloadType == "message", (payload["role"] as? String) == "assistant" {
                    if let text = extractCodexContentText(payload["content"]), text != lastAssistantText {
                        lastAssistantText = text
                        lastUserText = nil
                        let itemID = nonEmptyTrimmed(payload["id"] as? String)
                        builder.appendAssistant(id: itemID, text: text, toolCalls: [], timestamp: timestamp)
                    }
                } else if payloadType == "function_call" || payloadType == "custom_tool_call" {
                    if let name = nonEmptyTrimmed(payload["name"] as? String) {
                        let detail = extractToolDetail(from: payload["arguments"] ?? payload["input"])
                        lastUserText = nil
                        builder.appendAssistant(
                            id: nonEmptyTrimmed(payload["call_id"] as? String),
                            text: "",
                            toolCalls: [AgentThreadToolCall(name: name, detail: detail)],
                            timestamp: timestamp
                        )
                    }
                }
            }
        }

        return builder.messages
    }

    private static func locateCodexFile(
        sessionID: String,
        sourcePath: URL?,
        sessionsURL: URL
    ) -> URL? {
        let fm = FileManager.default
        if let sourcePath, regularFileExists(at: sourcePath, fileManager: fm) {
            return sourcePath
        }
        guard directoryExists(at: sessionsURL, fileManager: fm) else { return nil }

        if let enumerator = fm.enumerator(
            at: sessionsURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                guard url.pathExtension.lowercased() == "jsonl" else { continue }
                if url.lastPathComponent.contains(sessionID) {
                    return url
                }
            }
        }
        return nil
    }

    private static func extractCodexContentText(_ content: Any?) -> String? {
        if let str = nonEmptyTrimmed(content as? String) {
            return str
        }
        guard let blocks = content as? [[String: Any]] else { return nil }
        var texts: [String] = []
        for block in blocks {
            let blockType = block["type"] as? String
            if blockType == nil || blockType == "text" || blockType == "output_text" || blockType == "input_text" {
                if let text = nonEmptyTrimmed(block["text"] as? String) {
                    texts.append(text)
                }
            }
        }
        return texts.isEmpty ? nil : texts.joined(separator: "\n")
    }

    private static func extractCodexExecDetail(_ command: Any?) -> String? {
        if let str = nonEmptyTrimmed(command as? String) {
            return truncateDetail(str)
        }
        if let arr = command as? [String], !arr.isEmpty {
            return truncateDetail(arr.joined(separator: " "))
        }
        return nil
    }

    // MARK: - Agy

    private static func loadAgyThread(
        sessionID: String,
        sourcePath: URL?,
        sessionsURL: URL
    ) -> [AgentThreadMessage] {
        guard let fileURL = locateAgyFile(
            sessionID: sessionID,
            sourcePath: sourcePath,
            sessionsURL: sessionsURL
        ) else {
            return []
        }

        let lines = readLines(at: fileURL)
        let dateParser = ThreadDateParser()
        var builder = ThreadBuilder()

        for line in lines {
            guard let obj = parseJSONObject(line) else { continue }
            guard let type = obj["type"] as? String else { continue }
            let timestamp = dateParser.parse(obj["timestamp"] ?? obj["created_at"])
            let entryID = nonEmptyTrimmed(obj["id"] as? String)

            if type == "USER_INPUT", (obj["source"] as? String) == "USER_EXPLICIT" {
                let rawText = nonEmptyTrimmed(obj["content"] as? String)
                    ?? nonEmptyTrimmed(obj["text"] as? String)
                    ?? (obj["payload"] as? [String: Any]).flatMap {
                        nonEmptyTrimmed($0["content"] as? String) ?? nonEmptyTrimmed($0["text"] as? String)
                    }
                if let rawText {
                    let extracted = extractUserRequestTag(from: rawText) ?? rawText
                    if !extracted.isEmpty {
                        builder.appendUser(id: entryID, text: extracted, timestamp: timestamp)
                    }
                }
            } else if type == "PLANNER_RESPONSE" {
                let payload = obj["payload"] as? [String: Any]
                let text = nonEmptyTrimmed(obj["response"] as? String)
                    ?? nonEmptyTrimmed(obj["text"] as? String)
                    ?? nonEmptyTrimmed(obj["content"] as? String)
                    ?? payload.flatMap {
                        nonEmptyTrimmed($0["response"] as? String)
                            ?? nonEmptyTrimmed($0["text"] as? String)
                            ?? nonEmptyTrimmed($0["content"] as? String)
                    }
                    ?? ""
                let rawToolCalls = (obj["tool_calls"] as? [[String: Any]])
                    ?? (payload?["tool_calls"] as? [[String: Any]])
                    ?? []
                var toolCalls: [AgentThreadToolCall] = []
                for call in rawToolCalls {
                    let fn = call["function"] as? [String: Any]
                    if let name = nonEmptyTrimmed(call["name"] as? String)
                        ?? nonEmptyTrimmed(fn?["name"] as? String)
                    {
                        let detail = extractToolDetail(
                            from: call["arguments"] ?? call["args"] ?? call["input"] ?? fn?["arguments"]
                        )
                        toolCalls.append(AgentThreadToolCall(name: name, detail: detail))
                    }
                }
                if !text.isEmpty || !toolCalls.isEmpty {
                    builder.appendAssistant(
                        id: entryID,
                        text: text,
                        toolCalls: toolCalls,
                        timestamp: timestamp
                    )
                }
            }
        }

        return builder.messages
    }

    public static func isAgySubagentTranscript(at url: URL) -> Bool {
        let lines = readLines(at: url)
        var sawFirstJSONLine = false
        for line in lines {
            guard let obj = parseJSONObject(line) else { continue }
            let type = obj["type"] as? String
            let source = obj["source"] as? String
            if !sawFirstJSONLine {
                sawFirstJSONLine = true
                guard type == "SYSTEM_MESSAGE", source == "SYSTEM" else {
                    return false
                }
            }
            if type == "USER_INPUT", source == "USER_EXPLICIT" {
                return false
            }
        }
        return sawFirstJSONLine
    }

    public static func isAgySubagentSession(
        sessionID: String,
        sourcePath: URL? = nil,
        preset: AgentPreset? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        let trimmedID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { return false }
        let sessionsURL = AgentSessionDiscovery.resolvedSessionsURL(
            for: .agy,
            preset: preset,
            homeDirectory: homeDirectory
        )
        guard let fileURL = locateAgyFile(
            sessionID: trimmedID,
            sourcePath: sourcePath,
            sessionsURL: sessionsURL
        ) else {
            return false
        }
        return isAgySubagentTranscript(at: fileURL)
    }

    private static func locateAgyFile(
        sessionID: String,
        sourcePath: URL?,
        sessionsURL: URL
    ) -> URL? {
        let fm = FileManager.default
        if let sourcePath, regularFileExists(at: sourcePath, fileManager: fm) {
            if sourcePath.lastPathComponent == "transcript.jsonl" {
                let siblingFull = sourcePath
                    .deletingLastPathComponent()
                    .appendingPathComponent("transcript_full.jsonl")
                if regularFileExists(at: siblingFull, fileManager: fm) {
                    return siblingFull
                }
            }
            return sourcePath
        }
        let logsDir = sessionsURL
            .appendingPathComponent(sessionID, isDirectory: true)
            .appendingPathComponent(".system_generated", isDirectory: true)
            .appendingPathComponent("logs", isDirectory: true)
        let full = logsDir.appendingPathComponent("transcript_full.jsonl")
        if regularFileExists(at: full, fileManager: fm) {
            return full
        }
        let compact = logsDir.appendingPathComponent("transcript.jsonl")
        if regularFileExists(at: compact, fileManager: fm) {
            return compact
        }
        return nil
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

    private static func loadOpenCodeThread(
        sessionID: String,
        sourcePath: URL?,
        sessionsURL: URL
    ) -> [AgentThreadMessage] {
        let fm = FileManager.default
        if let sourcePath,
           regularFileExists(at: sourcePath, fileManager: fm),
           sourcePath.pathExtension.lowercased() == "db"
        {
            return loadOpenCodeSQLiteThread(sessionID: sessionID, dbURL: sourcePath)
        }

        if regularFileExists(at: sessionsURL, fileManager: fm),
           sessionsURL.pathExtension.lowercased() == "db"
        {
            return loadOpenCodeSQLiteThread(sessionID: sessionID, dbURL: sessionsURL)
        }

        let candidateDB = sessionsURL.appendingPathComponent("opencode.db")
        if regularFileExists(at: candidateDB, fileManager: fm) {
            return loadOpenCodeSQLiteThread(sessionID: sessionID, dbURL: candidateDB)
        }

        return loadOpenCodeLegacyJSONThread(
            sessionID: sessionID,
            sourcePath: sourcePath,
            sessionsURL: sessionsURL
        )
    }

    private static func loadOpenCodeSQLiteThread(
        sessionID: String,
        dbURL: URL
    ) -> [AgentThreadMessage] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return []
        }
        defer { sqlite3_close(db) }

        let messageCols = sqliteTableColumns(db: db, table: "message")
        let partCols = sqliteTableColumns(db: db, table: "part")
        guard messageCols.contains("id"), messageCols.contains("session_id") else {
            return []
        }

        let roleExpr: String
        if messageCols.contains("role") {
            roleExpr = "role"
        } else if messageCols.contains("data") {
            roleExpr = "json_extract(data, '$.role')"
        } else {
            return []
        }

        let msgTimeExpr: String
        if messageCols.contains("time_created") {
            msgTimeExpr = "time_created"
        } else if messageCols.contains("data") {
            msgTimeExpr = "json_extract(data, '$.time.created')"
        } else {
            msgTimeExpr = "NULL"
        }

        let orderClause = msgTimeExpr == "NULL" ? "ORDER BY rowid ASC" : "ORDER BY \(msgTimeExpr) ASC, rowid ASC"
        let msgQuery = "SELECT id, \(roleExpr), \(msgTimeExpr) FROM message WHERE session_id = ? \(orderClause)"

        var msgStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, msgQuery, -1, &msgStmt, nil) == SQLITE_OK, let msgStmt else {
            return []
        }
        defer { sqlite3_finalize(msgStmt) }

        let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(msgStmt, 1, sessionID, -1, sqliteTransient)

        struct RawOpenCodeMessage {
            let id: String
            let role: AgentThreadRole
            let timestamp: Date?
        }

        var rawMessages: [RawOpenCodeMessage] = []
        while sqlite3_step(msgStmt) == SQLITE_ROW {
            guard let id = sqliteColumnString(msgStmt, index: 0).flatMap(nonEmptyTrimmed),
                  let roleStr = sqliteColumnString(msgStmt, index: 1)?.lowercased() else {
                continue
            }
            let role: AgentThreadRole
            if roleStr == "user" {
                role = .user
            } else if roleStr == "assistant" {
                role = .assistant
            } else {
                continue
            }
            let timestamp = sqliteColumnDate(msgStmt, index: 2)
            rawMessages.append(RawOpenCodeMessage(id: id, role: role, timestamp: timestamp))
        }

        guard !rawMessages.isEmpty else { return [] }

        var textsByMessageID: [String: [String]] = [:]
        var toolsByMessageID: [String: [AgentThreadToolCall]] = [:]

        if partCols.contains("message_id") {
            let typeExpr: String
            if partCols.contains("type") {
                typeExpr = "type"
            } else if partCols.contains("data") {
                typeExpr = "json_extract(data, '$.type')"
            } else {
                typeExpr = "NULL"
            }

            let textExpr: String
            if partCols.contains("text") {
                textExpr = "text"
            } else if partCols.contains("data") {
                textExpr = "json_extract(data, '$.text')"
            } else {
                textExpr = "NULL"
            }

            let toolExpr: String
            if partCols.contains("tool") {
                toolExpr = "tool"
            } else if partCols.contains("name") {
                toolExpr = "name"
            } else if partCols.contains("data") {
                toolExpr = "COALESCE(json_extract(data, '$.tool'), json_extract(data, '$.toolName'), json_extract(data, '$.name'))"
            } else {
                toolExpr = "NULL"
            }

            let dataExpr = partCols.contains("data") ? "data" : "NULL"
            let partOrder = partCols.contains("time_created") ? "ORDER BY time_created ASC, rowid ASC" : "ORDER BY rowid ASC"
            let whereClause = partCols.contains("session_id")
                ? "WHERE session_id = ?"
                : "WHERE message_id IN (SELECT id FROM message WHERE session_id = ?)"

            let partQuery = "SELECT message_id, \(typeExpr), \(textExpr), \(toolExpr), \(dataExpr) FROM part \(whereClause) \(partOrder)"
            var partStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, partQuery, -1, &partStmt, nil) == SQLITE_OK, let partStmt {
                defer { sqlite3_finalize(partStmt) }
                sqlite3_bind_text(partStmt, 1, sessionID, -1, sqliteTransient)

                while sqlite3_step(partStmt) == SQLITE_ROW {
                    guard let msgID = sqliteColumnString(partStmt, index: 0).flatMap(nonEmptyTrimmed),
                          let partType = sqliteColumnString(partStmt, index: 1)?.lowercased() else {
                        continue
                    }
                    if partType == "text" {
                        if let text = sqliteColumnString(partStmt, index: 2).flatMap(nonEmptyTrimmed) {
                            textsByMessageID[msgID, default: []].append(text)
                        }
                    } else if partType == "tool" || partType == "tool-invocation" || partType == "tool_invocation" {
                        let rawData = sqliteColumnString(partStmt, index: 4).flatMap(parseJSONObject)
                        let toolName = sqliteColumnString(partStmt, index: 3).flatMap(nonEmptyTrimmed)
                            ?? rawData.flatMap { extractOpenCodeToolName(from: $0) }
                        if let toolName {
                            let detail = rawData.flatMap { extractOpenCodeToolDetail(from: $0) }
                            toolsByMessageID[msgID, default: []].append(
                                AgentThreadToolCall(name: toolName, detail: detail)
                            )
                        }
                    }
                }
            }
        }

        var builder = ThreadBuilder()
        for raw in rawMessages {
            let text = (textsByMessageID[raw.id] ?? []).joined(separator: "\n")
            let tools = toolsByMessageID[raw.id] ?? []
            guard !text.isEmpty || !tools.isEmpty else { continue }
            switch raw.role {
            case .user:
                if !text.isEmpty {
                    builder.appendUser(id: raw.id, text: text, timestamp: raw.timestamp)
                }
            case .assistant:
                builder.appendAssistant(id: raw.id, text: text, toolCalls: tools, timestamp: raw.timestamp)
            }
        }

        return builder.messages
    }

    private static func loadOpenCodeLegacyJSONThread(
        sessionID: String,
        sourcePath: URL?,
        sessionsURL: URL
    ) -> [AgentThreadMessage] {
        let fm = FileManager.default
        let storageRoot = locateOpenCodeStorageRoot(sourcePath: sourcePath, sessionsURL: sessionsURL, fileManager: fm)
        guard let storageRoot else { return [] }

        let messageDir = storageRoot
            .appendingPathComponent("message", isDirectory: true)
            .appendingPathComponent(sessionID, isDirectory: true)
        guard directoryExists(at: messageDir, fileManager: fm) else { return [] }

        let messageFiles = ((try? fm.contentsOfDirectory(
            at: messageDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []).filter { $0.pathExtension.lowercased() == "json" }

        struct LegacyMessage {
            let id: String
            let role: AgentThreadRole
            let created: Double
            let timestamp: Date?
        }

        var rawMessages: [LegacyMessage] = []
        for file in messageFiles {
            guard let data = try? Data(contentsOf: file),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                continue
            }
            let msgID = nonEmptyTrimmed(obj["id"] as? String) ?? file.deletingPathExtension().lastPathComponent
            guard let roleStr = (obj["role"] as? String)?.lowercased() else { continue }
            let role: AgentThreadRole
            if roleStr == "user" {
                role = .user
            } else if roleStr == "assistant" {
                role = .assistant
            } else {
                continue
            }
            let createdEpoch = extractOpenCodeEpoch(from: obj) ?? 0
            let timestamp = dateFromEpoch(createdEpoch)
            rawMessages.append(LegacyMessage(id: msgID, role: role, created: createdEpoch, timestamp: timestamp))
        }

        rawMessages.sort { lhs, rhs in
            if lhs.created != rhs.created {
                return lhs.created < rhs.created
            }
            return lhs.id < rhs.id
        }

        let partRoot = storageRoot.appendingPathComponent("part", isDirectory: true)
        var builder = ThreadBuilder()

        for msg in rawMessages {
            let msgPartDir = partRoot.appendingPathComponent(msg.id, isDirectory: true)
            let partFiles = ((try? fm.contentsOfDirectory(
                at: msgPartDir,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )) ?? [])
                .filter { $0.pathExtension.lowercased() == "json" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }

            var texts: [String] = []
            var tools: [AgentThreadToolCall] = []

            for partFile in partFiles {
                guard let data = try? Data(contentsOf: partFile),
                      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let partType = (obj["type"] as? String)?.lowercased() else {
                    continue
                }
                if partType == "text", let text = nonEmptyTrimmed(obj["text"] as? String) {
                    texts.append(text)
                } else if partType == "tool" || partType == "tool-invocation" || partType == "tool_invocation" {
                    if let toolName = extractOpenCodeToolName(from: obj) {
                        let detail = extractOpenCodeToolDetail(from: obj)
                        tools.append(AgentThreadToolCall(name: toolName, detail: detail))
                    }
                }
            }

            let joinedText = texts.joined(separator: "\n")
            guard !joinedText.isEmpty || !tools.isEmpty else { continue }
            switch msg.role {
            case .user:
                if !joinedText.isEmpty {
                    builder.appendUser(id: msg.id, text: joinedText, timestamp: msg.timestamp)
                }
            case .assistant:
                builder.appendAssistant(id: msg.id, text: joinedText, toolCalls: tools, timestamp: msg.timestamp)
            }
        }

        return builder.messages
    }

    private static func locateOpenCodeStorageRoot(
        sourcePath: URL?,
        sessionsURL: URL,
        fileManager: FileManager
    ) -> URL? {
        if let sourcePath {
            var current = sourcePath.deletingLastPathComponent()
            for _ in 0..<5 {
                let candidateMsg = current.appendingPathComponent("message", isDirectory: true)
                if directoryExists(at: candidateMsg, fileManager: fileManager) {
                    return current
                }
                let parent = current.deletingLastPathComponent()
                if parent == current { break }
                current = parent
            }
        }

        let storageInSessions = sessionsURL.appendingPathComponent("storage", isDirectory: true)
        if directoryExists(at: storageInSessions.appendingPathComponent("message", isDirectory: true), fileManager: fileManager) {
            return storageInSessions
        }
        if directoryExists(at: sessionsURL.appendingPathComponent("message", isDirectory: true), fileManager: fileManager) {
            return sessionsURL
        }
        return nil
    }

    private static func extractOpenCodeToolName(from obj: [String: Any]) -> String? {
        if let name = nonEmptyTrimmed(obj["tool"] as? String)
            ?? nonEmptyTrimmed(obj["toolName"] as? String)
            ?? nonEmptyTrimmed(obj["name"] as? String)
        {
            return name
        }
        if let invocation = obj["toolInvocation"] as? [String: Any],
           let name = nonEmptyTrimmed(invocation["toolName"] as? String) ?? nonEmptyTrimmed(invocation["name"] as? String)
        {
            return name
        }
        return nil
    }

    private static func extractOpenCodeToolDetail(from obj: [String: Any]) -> String? {
        if let state = obj["state"] as? [String: Any],
           let detail = extractToolDetail(from: state["input"] ?? state["args"])
        {
            return detail
        }
        if let invocation = obj["toolInvocation"] as? [String: Any],
           let detail = extractToolDetail(from: invocation["args"] ?? invocation["input"])
        {
            return detail
        }
        return extractToolDetail(from: obj["input"] ?? obj["args"])
    }

    private static func extractOpenCodeEpoch(from obj: [String: Any]) -> Double? {
        if let timeObj = obj["time"] as? [String: Any],
           let created = (timeObj["created"] as? NSNumber)?.doubleValue
        {
            return created
        }
        if let created = (obj["time_created"] as? NSNumber)?.doubleValue {
            return created
        }
        return nil
    }

    // MARK: - SQLite Helpers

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
            return dateFromEpoch(sqlite3_column_double(stmt, index))
        case SQLITE_TEXT:
            if let text = sqliteColumnString(stmt, index: index), let raw = Double(text) {
                return dateFromEpoch(raw)
            }
            return nil
        default:
            return nil
        }
    }

    // MARK: - Common Helpers

    private struct ThreadBuilder {
        var messages: [AgentThreadMessage] = []
        private var counter = 0

        mutating func appendUser(id: String?, text: String, timestamp: Date?) {
            counter += 1
            let resolvedID = id ?? "msg-\(counter)"
            messages.append(AgentThreadMessage(
                id: resolvedID,
                role: .user,
                text: text,
                timestamp: timestamp,
                toolCalls: []
            ))
        }

        mutating func appendAssistant(
            id: String?,
            text: String,
            toolCalls: [AgentThreadToolCall],
            timestamp: Date?
        ) {
            if let last = messages.last, last.role == .assistant {
                let mergedText: String
                if last.text.isEmpty {
                    mergedText = text
                } else if text.isEmpty {
                    mergedText = last.text
                } else {
                    mergedText = "\(last.text)\n\n\(text)"
                }
                let mergedTools = last.toolCalls + toolCalls
                let mergedTimestamp = last.timestamp ?? timestamp
                messages[messages.count - 1] = AgentThreadMessage(
                    id: last.id,
                    role: .assistant,
                    text: mergedText,
                    timestamp: mergedTimestamp,
                    toolCalls: mergedTools
                )
            } else {
                counter += 1
                let resolvedID = id ?? "msg-\(counter)"
                messages.append(AgentThreadMessage(
                    id: resolvedID,
                    role: .assistant,
                    text: text,
                    timestamp: timestamp,
                    toolCalls: toolCalls
                ))
            }
        }
    }

    private struct ThreadDateParser {
        private let fractional: ISO8601DateFormatter
        private let standard: ISO8601DateFormatter

        init() {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            self.fractional = f

            let s = ISO8601DateFormatter()
            s.formatOptions = [.withInternetDateTime]
            self.standard = s
        }

        func parse(_ raw: Any?) -> Date? {
            if let num = raw as? NSNumber {
                return AgentSessionThreadLoader.dateFromEpoch(num.doubleValue)
            }
            guard let str = AgentSessionThreadLoader.nonEmptyTrimmed(raw as? String) else {
                return nil
            }
            if let epoch = Double(str) {
                return AgentSessionThreadLoader.dateFromEpoch(epoch)
            }
            return fractional.date(from: str) ?? standard.date(from: str)
        }
    }

    private static func extractToolDetail(from rawInput: Any?) -> String? {
        if let dict = rawInput as? [String: Any] {
            for key in ["file_path", "path", "command", "cmd", "pattern", "query", "url"] {
                if let val = nonEmptyTrimmed(dict[key] as? String) {
                    return truncateDetail(val)
                }
            }
            return nil
        }
        if let str = nonEmptyTrimmed(rawInput as? String) {
            if str.hasPrefix("{"), let parsed = parseJSONObject(str) {
                return extractToolDetail(from: parsed)
            }
            return truncateDetail(str)
        }
        return nil
    }

    private static func truncateDetail(_ raw: String) -> String {
        let singleLine = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if singleLine.count > 120 {
            return String(singleLine.prefix(119)) + "…"
        }
        return singleLine
    }

    private static func readLines(at url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            return []
        }
        // swiftlint:disable:next optional_data_string_conversion
        let text = String(decoding: data, as: UTF8.self)
        var lines: [String] = []
        text.enumerateLines { line, _ in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                lines.append(trimmed)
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

    private static func regularFileExists(at url: URL, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
    }

    private static func dateFromEpoch(_ value: Double) -> Date? {
        guard value.isFinite, value > 0 else { return nil }
        let seconds = value > 10_000_000_000 ? value / 1000.0 : value
        return Date(timeIntervalSince1970: seconds)
    }
}

import Foundation

public enum AgentTimelineEntryKind: Sendable {
    case user(text: String)
    case agent(kind: AgentResumeKind?, name: String, text: String)
    case tool(calls: [AgentThreadToolCall])
}

public struct AgentTimelineEntry: Sendable {
    public let id: String
    public let kind: AgentTimelineEntryKind
    public let timestamp: Date?

    public init(id: String, kind: AgentTimelineEntryKind, timestamp: Date?) {
        self.id = id
        self.kind = kind
        self.timestamp = timestamp
    }

    public func matches(query: String) -> Bool {
        switch kind {
        case .user(let text):
            return text.lowercased().contains(query)
        case .agent(_, let name, let text):
            return text.lowercased().contains(query) || name.lowercased().contains(query)
        case .tool(let calls):
            return calls.contains { call in
                call.name.lowercased().contains(query)
                    || (call.detail?.lowercased().contains(query) ?? false)
            }
        }
    }

    public static func build(
        from messages: [AgentThreadMessage],
        agentKind: AgentResumeKind?,
        assistantName: String
    ) -> [AgentTimelineEntry] {
        var entries: [AgentTimelineEntry] = []
        entries.reserveCapacity(messages.count)
        for message in messages {
            switch message.role {
            case .user:
                let trimmed = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    entries.append(AgentTimelineEntry(
                        id: "u-\(message.id)",
                        kind: .user(text: trimmed),
                        timestamp: message.timestamp
                    ))
                }
            case .assistant:
                if !message.toolCalls.isEmpty {
                    entries.append(AgentTimelineEntry(
                        id: "t-\(message.id)",
                        kind: .tool(calls: message.toolCalls),
                        timestamp: message.timestamp
                    ))
                }
                let trimmed = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    entries.append(AgentTimelineEntry(
                        id: "a-\(message.id)",
                        kind: .agent(kind: agentKind, name: assistantName, text: trimmed),
                        timestamp: message.timestamp
                    ))
                }
            }
        }
        return entries
    }

    public static func build(from history: [PromptHistoryEntry]) -> [AgentTimelineEntry] {
        history.map { entry in
            AgentTimelineEntry(
                id: "h-\(entry.id.uuidString)",
                kind: .user(text: entry.text),
                timestamp: entry.timestamp
            )
        }
    }
}

public struct AgentTimelineDateGroup: Sendable {
    public let label: String?
    public let items: [AgentTimelineEntry]

    public init(label: String?, items: [AgentTimelineEntry]) {
        self.label = label
        self.items = items
    }
}

public struct AgentSessionDateGroup: Sendable {
    public let label: String
    public let sessions: [AgentDiscoveredSession]

    public init(label: String, sessions: [AgentDiscoveredSession]) {
        self.label = label
        self.sessions = sessions
    }
}

public struct AgentMentionToken: Equatable, Sendable {
    public let range: NSRange
    public let query: String

    public init(range: NSRange, query: String) {
        self.range = range
        self.query = query
    }
}

public enum AgentTimelineHelpers {
    public static func formatDateGroup(
        _ date: Date,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale? = nil
    ) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return "TODAY"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday)
        {
            return "YESTERDAY"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        if let locale {
            formatter.locale = locale
        }
        formatter.dateFormat = "MMM d"
        return formatter.string(from: date).uppercased()
    }

    public static func formatTime(
        _ date: Date,
        calendar: Calendar = .current,
        locale: Locale? = nil
    ) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        if let locale {
            formatter.locale = locale
        }
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    public static func formatSessionTimeOnly(
        _ date: Date,
        calendar: Calendar = .current,
        locale: Locale? = nil
    ) -> String {
        guard date > .distantPast else { return "" }
        return formatTime(date, calendar: calendar, locale: locale)
    }

    public static func formatSessionRowTimestamp(
        _ date: Date,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale? = nil
    ) -> String {
        guard date > .distantPast else { return "" }
        if calendar.isDate(date, inSameDayAs: now) {
            return formatTime(date, calendar: calendar, locale: locale)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday)
        {
            return "Yesterday"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        if let locale {
            formatter.locale = locale
        }
        formatter.dateFormat = "MMM d"
        return formatter.string(from: date)
    }

    public static func assistantDisplayName(for kind: AgentResumeKind?) -> String {
        switch kind {
        case .claude:
            return "Claude"
        case .codex:
            return "Codex"
        case .agy:
            return "Agy"
        case .opencode:
            return "OpenCode"
        case nil:
            return "Assistant"
        }
    }

    public static func filterSessions(
        _ sessions: [AgentDiscoveredSession],
        query: String
    ) -> [AgentDiscoveredSession] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return sessions }
        return sessions.filter { session in
            if session.title.lowercased().contains(trimmed) { return true }
            if session.id.lowercased().contains(trimmed) { return true }
            if let preview = session.lastMessagePreview?.lowercased(), preview.contains(trimmed) { return true }
            if let branch = session.gitBranch?.lowercased(), branch.contains(trimmed) { return true }
            if let cwd = session.workingDirectory?.lowercased(), cwd.contains(trimmed) { return true }
            return false
        }
    }

    public static func groupSessionsByDate(
        _ sessions: [AgentDiscoveredSession],
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale? = nil
    ) -> [AgentSessionDateGroup] {
        var groups: [(label: String, sessions: [AgentDiscoveredSession])] = []
        for session in sessions {
            let label = formatDateGroup(session.updatedAt, now: now, calendar: calendar, locale: locale)
            if let lastIndex = groups.indices.last, groups[lastIndex].label == label {
                groups[lastIndex].sessions.append(session)
            } else {
                groups.append((label: label, sessions: [session]))
            }
        }
        return groups.map { AgentSessionDateGroup(label: $0.label, sessions: $0.sessions) }
    }

    public static func groupEntriesByDate(
        _ entries: [AgentTimelineEntry],
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale? = nil
    ) -> [AgentTimelineDateGroup] {
        var groups: [(label: String?, items: [AgentTimelineEntry])] = []
        for item in entries {
            let label = item.timestamp.map { formatDateGroup($0, now: now, calendar: calendar, locale: locale) }
            if let lastIndex = groups.indices.last, groups[lastIndex].label == label {
                groups[lastIndex].items.append(item)
            } else {
                groups.append((label: label, items: [item]))
            }
        }
        return groups.map { AgentTimelineDateGroup(label: $0.label, items: $0.items) }
    }

    public static func currentMentionToken(in text: String, cursorLocation: Int) -> AgentMentionToken? {
        let nsText = text as NSString
        guard cursorLocation >= 0, cursorLocation <= nsText.length else { return nil }

        var scan = cursorLocation
        while scan > 0 {
            let prevRange = nsText.rangeOfComposedCharacterSequence(at: scan - 1)
            let ch = nsText.substring(with: prevRange)
            if ch.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
                return nil
            }
            if ch == "@" {
                let isBoundary: Bool
                if prevRange.location == 0 {
                    isBoundary = true
                } else {
                    let beforeAt = nsText.rangeOfComposedCharacterSequence(at: prevRange.location - 1)
                    let beforeStr = nsText.substring(with: beforeAt)
                    isBoundary = beforeStr.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
                }
                guard isBoundary else { return nil }
                let tokenRange = NSRange(location: prevRange.location, length: cursorLocation - prevRange.location)
                let queryRange = NSRange(
                    location: prevRange.location + prevRange.length,
                    length: cursorLocation - (prevRange.location + prevRange.length)
                )
                let query = nsText.substring(with: queryRange)
                return AgentMentionToken(range: tokenRange, query: query)
            }
            scan = prevRange.location
        }
        return nil
    }
}

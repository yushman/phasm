import Foundation

public enum ComposeUpperMode: Sendable, Equatable {
    case journal
    case files
    case skills
}

public enum AgentBadgeTone: Sendable, Equatable {
    case neutral
    case accent
}

extension AgentCapabilityScope {
    public var displayLabel: String {
        switch self {
        case .project:
            return "Project"
        case .global:
            return "Global"
        case .plugin:
            return "Plugin"
        case .session:
            return "Session"
        }
    }

    public var badgeTone: AgentBadgeTone {
        switch self {
        case .project, .session:
            return .accent
        case .global, .plugin:
            return .neutral
        }
    }
}

public struct AgentPromptComposerState: Sendable {
    public enum EscapeAction: Sendable, Equatable {
        case dismissFiles
        case returnToJournal
        case exitSessionDetail
        case dismissPanel
    }

    public enum SessionSelectionAction: Sendable, Equatable {
        case switchToCompose
        case openDetail(AgentDiscoveredSession)
    }

    public enum SkillsToggleAction: Sendable, Equatable {
        case returnedToJournal
        case enteredSkills(needsLoad: Bool)
    }

    public struct MentionReplacement: Sendable, Equatable {
        public let range: NSRange
        public let text: String

        public init(range: NSRange, text: String) {
            self.range = range
            self.text = text
        }
    }

    public var activeTab: AgentPanelTab = .compose
    public var upperMode: ComposeUpperMode = .journal

    public var allSessions: [AgentDiscoveredSession] = []
    public var isSessionsLoading: Bool = false
    public var includeAllProjects: Bool = false
    public var selectedDetailSession: AgentDiscoveredSession?

    public var isMentionLoading: Bool = false
    public var mentionEntries: [ProjectFileEntry] = []
    public var activeMentionRange: NSRange?

    public var attachments: [PromptImageAttachment] = []

    public var capabilitiesSnapshot: AgentCapabilitiesSnapshot = .empty
    public var isCapabilitiesLoading: Bool = false
    public var hasLoadedCapabilities: Bool = false

    public init() {}

    public mutating func handleEscape() -> EscapeAction {
        if activeTab == .compose {
            if upperMode == .files {
                _ = dismissMentionList()
                return .dismissFiles
            }
            if upperMode == .skills {
                upperMode = .journal
                return .returnToJournal
            }
        } else if activeTab == .sessions, selectedDetailSession != nil {
            selectedDetailSession = nil
            return .exitSessionDetail
        }
        return .dismissPanel
    }

    public mutating func selectTab(_ tab: AgentPanelTab) -> Bool {
        let changed = activeTab != tab
        activeTab = tab
        if tab != .compose {
            _ = dismissMentionList(restoreJournal: true)
            if upperMode == .skills {
                upperMode = .journal
            }
        }
        return changed
    }

    public mutating func dismissTransientPopovers() -> Bool {
        let dismissedFiles = dismissMentionList(restoreJournal: true)
        if upperMode == .skills {
            upperMode = .journal
        }
        return dismissedFiles
    }

    public mutating func resetForPresent() {
        selectedDetailSession = nil
        _ = dismissMentionList(restoreJournal: true)
        upperMode = .journal
    }

    public mutating func toggleSkillsMode() -> SkillsToggleAction {
        if upperMode == .skills {
            upperMode = .journal
            return .returnedToJournal
        }
        _ = dismissMentionList(restoreJournal: false)
        upperMode = .skills
        let needsLoad = !hasLoadedCapabilities && !isCapabilitiesLoading
        return .enteredSkills(needsLoad: needsLoad)
    }

    public mutating func showMentionList(
        range: NSRange,
        query: String,
        cachedFiles: [ProjectFileEntry],
        isLoading: Bool,
        limit: Int = 30
    ) {
        activeMentionRange = range
        mentionEntries = FuzzyMatcher.filterAndRank(query: query, entries: cachedFiles, limit: limit)
        isMentionLoading = isLoading
        upperMode = .files
    }

    @discardableResult
    public mutating func dismissMentionList(restoreJournal: Bool = true) -> Bool {
        let wasFiles = upperMode == .files
        activeMentionRange = nil
        isMentionLoading = false
        mentionEntries = []
        if wasFiles && restoreJournal {
            upperMode = .journal
        }
        return wasFiles
    }

    public func nextMentionSelectionIndex(current: Int, delta: Int) -> Int? {
        guard !mentionEntries.isEmpty else { return nil }
        return current < 0 ? 0 : max(0, min(mentionEntries.count - 1, current + delta))
    }

    public mutating func mentionReplacement(
        for entry: ProjectFileEntry,
        fallbackSelection: NSRange
    ) -> MentionReplacement {
        let targetRange = activeMentionRange ?? fallbackSelection
        _ = dismissMentionList()
        return MentionReplacement(range: targetRange, text: "@\(entry.relativePath) ")
    }

    public static func mentionButtonPrefix(in text: String, cursorLocation: Int) -> String {
        let nsText = text as NSString
        if cursorLocation > 0 && cursorLocation <= nsText.length {
            let prevChar = nsText.substring(with: NSRange(location: cursorLocation - 1, length: 1))
            if prevChar.rangeOfCharacter(from: .whitespacesAndNewlines) == nil {
                return " @"
            }
        }
        return "@"
    }

    public static func insertSkillText(_ skill: AgentSkillItem, into existing: String) -> String {
        let token = "/\(skill.name) "
        if existing.isEmpty {
            return token
        }
        if existing.last?.isWhitespace == true || existing.last?.isNewline == true {
            return existing + token
        }
        return existing + " " + token
    }

    public mutating func setAttachments(_ newAttachments: [PromptImageAttachment]) -> Bool {
        guard attachments != newAttachments else { return false }
        attachments = newAttachments
        return true
    }

    public mutating func appendAttachments(_ newAttachments: [PromptImageAttachment]) -> Bool {
        guard !newAttachments.isEmpty else { return false }
        attachments.append(contentsOf: newAttachments)
        return true
    }

    @discardableResult
    public mutating func removeAttachment(id: UUID) -> Bool {
        let previousCount = attachments.count
        attachments.removeAll { $0.id == id }
        return attachments.count != previousCount
    }

    public mutating func toggleAllProjects() -> Bool {
        includeAllProjects.toggle()
        return includeAllProjects
    }

    public mutating func enableAllProjects() {
        includeAllProjects = true
    }

    public mutating func selectSession(
        _ session: AgentDiscoveredSession,
        currentExternalSessionID: String?
    ) -> SessionSelectionAction {
        if let currentExternalSessionID, session.id == currentExternalSessionID {
            selectedDetailSession = nil
            _ = selectTab(.compose)
            return .switchToCompose
        }
        selectedDetailSession = session
        return .openDetail(session)
    }

    public mutating func exitSessionDetail() {
        selectedDetailSession = nil
    }

    public func filteredSessions(query: String) -> [AgentDiscoveredSession] {
        AgentTimelineHelpers.filterSessions(allSessions, query: query)
    }

    public func filteredCapabilities(
        query: String
    ) -> (skills: [AgentSkillItem], mcpServers: [AgentMCPServerItem]) {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let skills = normalized.isEmpty
            ? capabilitiesSnapshot.skills
            : capabilitiesSnapshot.skills.filter {
                $0.name.lowercased().contains(normalized)
                    || ($0.description?.lowercased().contains(normalized) ?? false)
            }
        let mcps = normalized.isEmpty
            ? capabilitiesSnapshot.mcpServers
            : capabilitiesSnapshot.mcpServers.filter {
                $0.name.lowercased().contains(normalized)
                    || ($0.detail?.lowercased().contains(normalized) ?? false)
            }
        return (skills, mcps)
    }
}

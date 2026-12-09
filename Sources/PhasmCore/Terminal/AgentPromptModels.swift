import Foundation

public struct PromptHistoryEntry: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let text: String
    public let timestamp: Date

    public init(id: UUID = UUID(), text: String, timestamp: Date = Date()) {
        self.id = id
        self.text = text
        self.timestamp = timestamp
    }
}

public struct PromptHistoryBuffer: Sendable, Equatable {
    public static let defaultCapacity = 5

    public let capacity: Int
    public private(set) var entries: [PromptHistoryEntry]

    public var isEmpty: Bool { entries.isEmpty }
    public var count: Int { entries.count }

    public init(capacity: Int = PromptHistoryBuffer.defaultCapacity, entries: [PromptHistoryEntry] = []) {
        let clampedCapacity = max(1, capacity)
        self.capacity = clampedCapacity
        if entries.count > clampedCapacity {
            self.entries = Array(entries.suffix(clampedCapacity))
        } else {
            self.entries = entries
        }
    }

    @discardableResult
    public mutating func append(_ text: String, timestamp: Date = Date(), id: UUID = UUID()) -> PromptHistoryEntry? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let entry = PromptHistoryEntry(id: id, text: trimmed, timestamp: timestamp)
        entries.append(entry)
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
        return entry
    }

    public mutating func clear() {
        entries.removeAll()
    }
}

public struct PromptImageAttachment: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let fileURL: URL
    public let displayName: String

    public init(id: UUID = UUID(), fileURL: URL, displayName: String? = nil) {
        let standardized = fileURL.standardizedFileURL
        self.id = id
        self.fileURL = standardized
        let trimmedName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.displayName = trimmedName.isEmpty ? standardized.lastPathComponent : trimmedName
    }

    public var path: String {
        fileURL.path
    }
}

public enum PromptComposer {
    public static func compose(text: String, imagePaths: [String]) -> String? {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedPaths = imagePaths
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if trimmedText.isEmpty && cleanedPaths.isEmpty {
            return nil
        }
        if cleanedPaths.isEmpty {
            return trimmedText
        }
        let pathsBlock = cleanedPaths.joined(separator: "\n")
        if trimmedText.isEmpty {
            return pathsBlock
        }
        return "\(trimmedText)\n\(pathsBlock)"
    }

    public static func compose(text: String, attachments: [PromptImageAttachment]) -> String? {
        compose(text: text, imagePaths: attachments.map(\.path))
    }
}

public struct TerminalPromptState: Sendable, Equatable {
    public let historyCapacity: Int
    private var draftsByLeafID: [UUID: String] = [:]
    private var attachmentsByLeafID: [UUID: [PromptImageAttachment]] = [:]
    private var historyByLeafID: [UUID: PromptHistoryBuffer] = [:]

    public init(historyCapacity: Int = PromptHistoryBuffer.defaultCapacity) {
        self.historyCapacity = max(1, historyCapacity)
    }

    public func draft(for leafID: UUID) -> String {
        draftsByLeafID[leafID] ?? ""
    }

    public mutating func setDraft(_ text: String, for leafID: UUID) {
        if text.isEmpty {
            draftsByLeafID.removeValue(forKey: leafID)
        } else {
            draftsByLeafID[leafID] = text
        }
    }

    public func attachments(for leafID: UUID) -> [PromptImageAttachment] {
        attachmentsByLeafID[leafID] ?? []
    }

    public mutating func setAttachments(_ attachments: [PromptImageAttachment], for leafID: UUID) {
        if attachments.isEmpty {
            attachmentsByLeafID.removeValue(forKey: leafID)
        } else {
            attachmentsByLeafID[leafID] = attachments
        }
    }

    public func history(for leafID: UUID) -> [PromptHistoryEntry] {
        historyByLeafID[leafID]?.entries ?? []
    }

    public func historyBuffer(for leafID: UUID) -> PromptHistoryBuffer {
        historyByLeafID[leafID] ?? PromptHistoryBuffer(capacity: historyCapacity)
    }

    @discardableResult
    public mutating func recordSubmission(
        _ rawText: String,
        for leafID: UUID,
        timestamp: Date = Date(),
        id: UUID = UUID()
    ) -> PromptHistoryEntry? {
        var buffer = historyByLeafID[leafID] ?? PromptHistoryBuffer(capacity: historyCapacity)
        guard let entry = buffer.append(rawText, timestamp: timestamp, id: id) else {
            return nil
        }
        historyByLeafID[leafID] = buffer
        draftsByLeafID.removeValue(forKey: leafID)
        attachmentsByLeafID.removeValue(forKey: leafID)
        return entry
    }

    public mutating func prune(keeping activeLeafIDs: Set<UUID>) {
        draftsByLeafID = draftsByLeafID.filter { activeLeafIDs.contains($0.key) }
        attachmentsByLeafID = attachmentsByLeafID.filter { activeLeafIDs.contains($0.key) }
        historyByLeafID = historyByLeafID.filter { activeLeafIDs.contains($0.key) }
    }
}

public struct AgentPromptContext: Sendable, Equatable {
    public let title: String
    public let agentKind: AgentResumeKind?
    public let status: AgentSessionStatus
    public let statusBadgeText: String?
    public let subtitle: String?

    public init(
        title: String,
        agentKind: AgentResumeKind? = nil,
        status: AgentSessionStatus = .idle,
        statusBadgeText: String? = nil,
        subtitle: String? = nil
    ) {
        self.title = title
        self.agentKind = agentKind
        self.status = status
        self.statusBadgeText = statusBadgeText
        self.subtitle = subtitle
    }

    public init?(session: TerminalSession, showAgentStatus: Bool) {
        guard session.isAgentSession(showAgentStatus: showAgentStatus) else {
            return nil
        }
        let showChrome = session.agentState.shouldShowStatusChrome(agentControlEnabled: showAgentStatus)
        self.title = session.title
        self.agentKind = session.detectedAgentKind
        self.status = showChrome ? session.agentState.status : .idle
        self.statusBadgeText = showChrome ? session.agentState.statusBadgeText : nil
        self.subtitle = showChrome ? session.agentState.displaySubtitle : nil
    }
}

public struct PromptOverlaySizing: Sendable, Equatable {
    public static let defaultMargin: Double = 16
    public static let maxWidthFraction: Double = 0.5
    public static let maxHeightFraction: Double = 0.5
    public static let compactWidthThreshold: Double = 320
    public static let preferredMaxWidth: Double = 520
    public static let preferredMinHeight: Double = 160

    public let cardWidth: Double
    public let maxWidth: Double
    public let maxHeight: Double
    public let minHeight: Double
    public let horizontalMargin: Double
    public let verticalMargin: Double
    public let isCompact: Bool

    public init(
        containerWidth: Double,
        containerHeight: Double,
        margin: Double = PromptOverlaySizing.defaultMargin
    ) {
        let safeWidth = containerWidth.isFinite ? max(0, containerWidth) : 0
        let safeHeight = containerHeight.isFinite ? max(0, containerHeight) : 0
        let safeMargin = margin.isFinite ? max(0, margin) : 0

        let effectiveHorizontalMargin = min(safeMargin, floor(safeWidth * 0.5))
        let effectiveVerticalMargin = min(safeMargin, floor(safeHeight * 0.5))

        let fractionWidth = floor(safeWidth * Self.maxWidthFraction)
        let availableWidth = max(0, floor(safeWidth - effectiveHorizontalMargin * 2))
        let resolvedMaxWidth = min(fractionWidth, availableWidth)
        let resolvedCardWidth = min(Self.preferredMaxWidth, resolvedMaxWidth)

        let fractionHeight = floor(safeHeight * Self.maxHeightFraction)
        let availableHeight = max(0, floor(safeHeight - effectiveVerticalMargin * 2))
        let resolvedMaxHeight = min(fractionHeight, availableHeight)
        let resolvedMinHeight = min(Self.preferredMinHeight, resolvedMaxHeight)

        self.cardWidth = resolvedCardWidth
        self.maxWidth = resolvedMaxWidth
        self.maxHeight = resolvedMaxHeight
        self.minHeight = resolvedMinHeight
        self.horizontalMargin = effectiveHorizontalMargin
        self.verticalMargin = effectiveVerticalMargin
        self.isCompact = resolvedCardWidth < Self.compactWidthThreshold
    }
}

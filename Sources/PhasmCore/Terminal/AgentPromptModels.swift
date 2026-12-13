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

public enum AgentPanelTab: Int, CaseIterable, Sendable {
    case compose = 0
    case sessions = 1

    public var title: String {
        switch self {
        case .compose: return "Compose"
        case .sessions: return "Sessions"
        }
    }
}

public struct AgentPromptContext: Sendable, Equatable {
    public let title: String
    public let agentKind: AgentResumeKind?
    public let status: AgentSessionStatus
    public let statusBadgeText: String?
    public let subtitle: String?
    public let externalSessionID: String?

    public init(
        title: String,
        agentKind: AgentResumeKind? = nil,
        status: AgentSessionStatus = .idle,
        statusBadgeText: String? = nil,
        subtitle: String? = nil,
        externalSessionID: String? = nil
    ) {
        self.title = title
        self.agentKind = agentKind
        self.status = status
        self.statusBadgeText = statusBadgeText
        self.subtitle = subtitle
        self.externalSessionID = externalSessionID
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
        self.externalSessionID = session.externalSessionID
    }
}

public struct PromptOverlaySizing: Sendable, Equatable {
    public static let defaultMargin: Double = 16
    public static let maxWidthFraction: Double = 0.5
    public static let maxHeightFraction: Double = 0.65
    public static let compactWidthThreshold: Double = 320
    public static let preferredMaxWidth: Double = 560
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

public struct PromptPanelRect: Sendable, Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x.isFinite ? x : 0
        self.y = y.isFinite ? y : 0
        self.width = width.isFinite ? max(0, width) : 0
        self.height = height.isFinite ? max(0, height) : 0
    }
}

public struct PromptPanelSize: Sendable, Equatable {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) {
        self.width = width.isFinite ? max(0, width) : 0
        self.height = height.isFinite ? max(0, height) : 0
    }
}

public struct PromptPanelCustomPlacement: Sendable, Equatable, Codable {
    public static let minSize = PromptPanelSize(width: 280, height: 160)
    public static let maxSize = PromptPanelSize(width: 1200, height: 900)

    public var relativeX: Double?
    public var relativeY: Double?
    public var customWidth: Double?
    public var customHeight: Double?

    public init(
        relativeX: Double? = nil,
        relativeY: Double? = nil,
        customWidth: Double? = nil,
        customHeight: Double? = nil
    ) {
        self.relativeX = relativeX.flatMap { $0.isFinite ? $0 : nil }
        self.relativeY = relativeY.flatMap { $0.isFinite ? $0 : nil }
        self.customWidth = customWidth.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.customHeight = customHeight.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    public var hasCustomPosition: Bool {
        relativeX != nil && relativeY != nil
    }

    public var hasCustomSize: Bool {
        customWidth != nil && customHeight != nil
    }

    public var isEmpty: Bool {
        !hasCustomPosition && !hasCustomSize
    }

    public mutating func capturePosition(panelFrame: PromptPanelRect, anchorRect: PromptPanelRect) {
        relativeX = panelFrame.minX - anchorRect.minX
        relativeY = panelFrame.minY - anchorRect.minY
    }

    public mutating func captureSize(
        panelSize: PromptPanelSize,
        minSize: PromptPanelSize = PromptPanelCustomPlacement.minSize,
        maxSize: PromptPanelSize = PromptPanelCustomPlacement.maxSize
    ) {
        let clamped = Self.clampSize(panelSize, minSize: minSize, maxSize: maxSize, visibleFrame: nil)
        customWidth = clamped.width
        customHeight = clamped.height
    }

    public func resolvedCustomSize(
        minSize: PromptPanelSize = PromptPanelCustomPlacement.minSize,
        maxSize: PromptPanelSize = PromptPanelCustomPlacement.maxSize,
        visibleFrame: PromptPanelRect?
    ) -> PromptPanelSize? {
        guard let customWidth, let customHeight else { return nil }
        return Self.clampSize(
            PromptPanelSize(width: customWidth, height: customHeight),
            minSize: minSize,
            maxSize: maxSize,
            visibleFrame: visibleFrame
        )
    }

    public func resolvedFrame(
        defaultOriginX: Double,
        defaultOriginY: Double,
        panelSize: PromptPanelSize,
        anchorRect: PromptPanelRect,
        visibleFrame: PromptPanelRect?
    ) -> PromptPanelRect {
        let desiredX = (hasCustomPosition ? relativeX.map { anchorRect.minX + $0 } : nil) ?? defaultOriginX
        let desiredY = (hasCustomPosition ? relativeY.map { anchorRect.minY + $0 } : nil) ?? defaultOriginY

        if let visibleFrame {
            let clampedWidth = min(panelSize.width, max(1, visibleFrame.width))
            let clampedHeight = min(panelSize.height, max(1, visibleFrame.height))
            let minX = visibleFrame.minX
            let maxX = max(minX, visibleFrame.maxX - clampedWidth)
            let minY = visibleFrame.minY
            let maxY = max(minY, visibleFrame.maxY - clampedHeight)
            return PromptPanelRect(
                x: min(max(desiredX, minX), maxX),
                y: min(max(desiredY, minY), maxY),
                width: clampedWidth,
                height: clampedHeight
            )
        }

        return PromptPanelRect(
            x: desiredX,
            y: desiredY,
            width: panelSize.width,
            height: panelSize.height
        )
    }

    public static func clampSize(
        _ size: PromptPanelSize,
        minSize: PromptPanelSize = PromptPanelCustomPlacement.minSize,
        maxSize: PromptPanelSize = PromptPanelCustomPlacement.maxSize,
        visibleFrame: PromptPanelRect?
    ) -> PromptPanelSize {
        let upperWidth: Double
        let upperHeight: Double
        if let visibleFrame {
            upperWidth = max(1, min(maxSize.width, visibleFrame.width))
            upperHeight = max(1, min(maxSize.height, visibleFrame.height))
        } else {
            upperWidth = max(1, maxSize.width)
            upperHeight = max(1, maxSize.height)
        }
        let lowerWidth = min(max(1, minSize.width), upperWidth)
        let lowerHeight = min(max(1, minSize.height), upperHeight)
        return PromptPanelSize(
            width: min(max(size.width, lowerWidth), upperWidth),
            height: min(max(size.height, lowerHeight), upperHeight)
        )
    }
}

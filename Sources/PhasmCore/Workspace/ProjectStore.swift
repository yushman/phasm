import Foundation

public struct PhasmProject: Codable, Identifiable, Equatable, Sendable {
    public static let defaultSectionHeightRatios: [String: Double] = [
        SidebarSection.workspaces.rawValue: 0.45,
        SidebarSection.git.rawValue: 0.55,
    ]

    public let id: UUID
    public var name: String
    public var updatedAt: Date
    public var workspaces: [SavedWorkspaceSnapshot]
    public var activeWorkspaceID: UUID?
    public var isSidebarVisible: Bool
    public var visibleSections: [SidebarSection]
    public var sidebarWidth: Double
    public var sectionHeightRatios: [String: Double]

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case updatedAt
        case workspaces
        case activeWorkspaceID
        case isSidebarVisible
        case visibleSections
        case sidebarWidth
        case sectionHeightRatios
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        self.workspaces = try container.decode([SavedWorkspaceSnapshot].self, forKey: .workspaces)
        self.activeWorkspaceID = try container.decodeIfPresent(UUID.self, forKey: .activeWorkspaceID)
        self.isSidebarVisible = try container.decode(Bool.self, forKey: .isSidebarVisible)
        let rawSections = try container.decode([String].self, forKey: .visibleSections)
        self.visibleSections = rawSections.compactMap(SidebarSection.init(rawValue:))
        self.sidebarWidth = try container.decode(Double.self, forKey: .sidebarWidth)
        self.sectionHeightRatios = try container.decode([String: Double].self, forKey: .sectionHeightRatios)
    }

    public init(
        id: UUID = UUID(),
        name: String,
        updatedAt: Date = Date(),
        workspaces: [SavedWorkspaceSnapshot] = [],
        activeWorkspaceID: UUID? = nil,
        isSidebarVisible: Bool = true,
        visibleSections: [SidebarSection] = SidebarSection.allCases.filter { SidebarSection.defaultVisibleSections.contains($0) },
        sidebarWidth: Double = 260,
        sectionHeightRatios: [String: Double] = PhasmProject.defaultSectionHeightRatios
    ) {
        self.id = id
        self.name = name
        self.updatedAt = updatedAt
        self.workspaces = workspaces
        self.activeWorkspaceID = activeWorkspaceID
        self.isSidebarVisible = isSidebarVisible
        self.visibleSections = visibleSections
        self.sidebarWidth = sidebarWidth
        self.sectionHeightRatios = sectionHeightRatios
    }

    public static func snapshot(
        id: UUID = UUID(),
        name: String,
        appState: AppWorkspaceState,
        sectionHeightRatios: [SidebarSection: Double],
        updatedAt: Date = Date()
    ) -> PhasmProject {
        var encodedRatios: [String: Double] = [:]
        for (section, ratio) in sectionHeightRatios {
            encodedRatios[section.rawValue] = ratio
        }
        if encodedRatios.isEmpty {
            encodedRatios = defaultSectionHeightRatios
        }

        let orderedSections = SidebarSection.allCases.filter { appState.visibleSections.contains($0) }
        return PhasmProject(
            id: id,
            name: name,
            updatedAt: updatedAt,
            workspaces: appState.workspaces.map { SavedWorkspaceSnapshot(workspace: $0) },
            activeWorkspaceID: appState.activeWorkspaceID,
            isSidebarVisible: appState.isSidebarVisible,
            visibleSections: orderedSections,
            sidebarWidth: appState.sidebarWidth,
            sectionHeightRatios: encodedRatios
        )
    }

    public mutating func update(
        from appState: AppWorkspaceState,
        sectionHeightRatios: [SidebarSection: Double],
        updatedAt: Date = Date()
    ) {
        let next = Self.snapshot(
            id: id,
            name: name,
            appState: appState,
            sectionHeightRatios: sectionHeightRatios,
            updatedAt: updatedAt
        )
        self = next
    }

    public func hasSameLayout(as other: PhasmProject) -> Bool {
        name == other.name
            && workspaces == other.workspaces
            && activeWorkspaceID == other.activeWorkspaceID
            && isSidebarVisible == other.isSidebarVisible
            && visibleSections == other.visibleSections
            && abs(sidebarWidth - other.sidebarWidth) < 0.5
            && Self.ratiosEqual(sectionHeightRatios, other.sectionHeightRatios)
    }

    private static func ratiosEqual(_ lhs: [String: Double], _ rhs: [String: Double]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (key, value) in lhs {
            guard let otherValue = rhs[key], abs(value - otherValue) < 0.001 else {
                return false
            }
        }
        return true
    }

    public func restoreAppState(
        restoreTerminals: Bool = false
    ) -> (appState: AppWorkspaceState, sectionHeightRatios: [SidebarSection: Double]) {
        var restoredWorkspaces = workspaces.map { $0.toWorkspaceContext(restoreTerminals: restoreTerminals) }
        let validWorkspaceIDs = Set(restoredWorkspaces.map(\.id))
        for index in restoredWorkspaces.indices {
            if let parentID = restoredWorkspaces[index].parentWorkspaceID,
               !validWorkspaceIDs.contains(parentID) || parentID == restoredWorkspaces[index].id {
                restoredWorkspaces[index].parentWorkspaceID = nil
            }
        }
        let decodedSections = Set(visibleSections)
        let restoredSections = decodedSections.isEmpty ? SidebarSection.defaultVisibleSections : decodedSections
        let appState = AppWorkspaceState(
            workspaces: restoredWorkspaces,
            activeWorkspaceID: activeWorkspaceID,
            isSidebarVisible: isSidebarVisible,
            visibleSections: restoredSections,
            focusedSection: visibleSections.first ?? .workspaces,
            sidebarWidth: sidebarWidth
        )

        var restoredRatios: [SidebarSection: Double] = [:]
        for (rawKey, value) in sectionHeightRatios {
            if let section = SidebarSection(rawValue: rawKey), value.isFinite, value > 0 {
                restoredRatios[section] = value
            }
        }
        for section in SidebarSection.allCases where restoredRatios[section] == nil {
            restoredRatios[section] = Self.defaultSectionHeightRatios[section.rawValue] ?? 0.5
        }

        return (appState, restoredRatios)
    }
}

public struct SavedWorkspaceSnapshot: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var rootPath: String
    public var name: String
    public var mainPaneRoot: SavedPaneNode
    public var activeGroupID: UUID
    public var recentFilePaths: [String]
    public var parentWorkspaceID: UUID?

    public init(
        id: UUID,
        rootPath: String,
        name: String,
        mainPaneRoot: SavedPaneNode,
        activeGroupID: UUID,
        recentFilePaths: [String] = [],
        parentWorkspaceID: UUID? = nil
    ) {
        self.id = id
        self.rootPath = rootPath
        self.name = name
        self.mainPaneRoot = mainPaneRoot
        self.activeGroupID = activeGroupID
        self.recentFilePaths = recentFilePaths
        self.parentWorkspaceID = parentWorkspaceID
    }

    public init(workspace: WorkspaceContext) {
        self.id = workspace.id
        self.rootPath = workspace.rootURL.standardizedFileURL.path
        self.name = workspace.name
        let collapsedRoot = SavedPaneNode(paneNode: workspace.mainPaneRoot, fallbackGroupID: workspace.activeGroupID)
        self.mainPaneRoot = collapsedRoot
        self.activeGroupID = collapsedRoot.containsGroup(id: workspace.activeGroupID)
            ? workspace.activeGroupID
            : collapsedRoot.firstGroupID
        self.recentFilePaths = workspace.recentFileURLs.map { $0.standardizedFileURL.path }
        self.parentWorkspaceID = workspace.parentWorkspaceID
    }

    public func toWorkspaceContext(restoreTerminals: Bool = false) -> WorkspaceContext {
        let safePath = rootPath.isEmpty ? FileManager.default.homeDirectoryForCurrentUser.path : rootPath
        let rootURL = URL(fileURLWithPath: safePath).standardizedFileURL
        let filteredRoot = restoreTerminals ? mainPaneRoot : mainPaneRoot.filteringTerminals()
        let collapsedSavedRoot = filteredRoot.collapsingEmptyBranches(fallbackGroupID: activeGroupID)
        let restoredPaneRoot = collapsedSavedRoot.toMainPaneNode(workspaceRoot: rootURL)
        let resolvedActiveGroupID = collapsedSavedRoot.containsGroup(id: activeGroupID)
            ? activeGroupID
            : collapsedSavedRoot.firstGroupID
        let recentURLs = recentFilePaths
            .filter { !$0.isEmpty }
            .map { URL(fileURLWithPath: $0).standardizedFileURL }

        return WorkspaceContext(
            id: id,
            rootURL: rootURL,
            name: name,
            parentWorkspaceID: parentWorkspaceID,
            mainPaneRoot: restoredPaneRoot,
            activeGroupID: resolvedActiveGroupID,
            recentFileURLs: recentURLs
        )
    }
}

public indirect enum SavedPaneNode: Codable, Equatable, Sendable {
    case tabs(SavedTabGroup)
    case split(axis: TerminalSplitAxis, ratio: Double, first: SavedPaneNode, second: SavedPaneNode)

    public init(paneNode: MainPaneNode) {
        self.init(paneNode: paneNode, fallbackGroupID: nil)
    }

    init(paneNode: MainPaneNode, fallbackGroupID: UUID?) {
        let raw = Self.makeRaw(paneNode: paneNode)
        self = raw.collapsingEmptyBranches(fallbackGroupID: fallbackGroupID)
    }

    private static func makeRaw(paneNode: MainPaneNode) -> SavedPaneNode {
        switch paneNode {
        case .tabs(let group):
            return .tabs(SavedTabGroup(group: group))
        case .split(let axis, let ratio, let first, let second):
            return .split(
                axis: axis,
                ratio: ratio,
                first: makeRaw(paneNode: first),
                second: makeRaw(paneNode: second)
            )
        }
    }

    var firstGroupID: UUID {
        switch self {
        case .tabs(let group):
            return group.id
        case .split(_, _, let first, _):
            return first.firstGroupID
        }
    }

    func containsGroup(id: UUID) -> Bool {
        switch self {
        case .tabs(let group):
            return group.id == id
        case .split(_, _, let first, let second):
            return first.containsGroup(id: id) || second.containsGroup(id: id)
        }
    }

    func collapsingEmptyBranches(fallbackGroupID: UUID? = nil) -> SavedPaneNode {
        if let pruned = prunedNonEmpty() {
            return pruned
        }
        return .tabs(SavedTabGroup(id: fallbackGroupID ?? firstGroupID, tabs: [], activeTabID: nil))
    }

    func filteringTerminals() -> SavedPaneNode {
        switch self {
        case .tabs(let group):
            return .tabs(group.filteringTerminals())
        case .split(let axis, let ratio, let first, let second):
            return .split(
                axis: axis,
                ratio: ratio,
                first: first.filteringTerminals(),
                second: second.filteringTerminals()
            )
        }
    }

    private func prunedNonEmpty() -> SavedPaneNode? {
        switch self {
        case .tabs(let group):
            return group.tabs.isEmpty ? nil : .tabs(group)
        case .split(let axis, let ratio, let first, let second):
            let prunedFirst = first.prunedNonEmpty()
            let prunedSecond = second.prunedNonEmpty()
            switch (prunedFirst, prunedSecond) {
            case (.some(let lhs), .some(let rhs)):
                return .split(axis: axis, ratio: ratio, first: lhs, second: rhs)
            case (.some(let only), .none), (.none, .some(let only)):
                return only
            case (.none, .none):
                return nil
            }
        }
    }

    public func toMainPaneNode(workspaceRoot: URL) -> MainPaneNode {
        switch collapsingEmptyBranches() {
        case .tabs(let group):
            return .tabs(group.toMainTabGroup(workspaceRoot: workspaceRoot))
        case .split(let axis, let ratio, let first, let second):
            return .split(
                axis: axis,
                ratio: min(max(ratio, 0.1), 0.9),
                first: first.toMainPaneNode(workspaceRoot: workspaceRoot),
                second: second.toMainPaneNode(workspaceRoot: workspaceRoot)
            )
        }
    }
}

public struct SavedTabGroup: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var tabs: [SavedTabItem]
    public var activeTabID: UUID?

    public init(id: UUID, tabs: [SavedTabItem], activeTabID: UUID?) {
        self.id = id
        self.tabs = tabs
        if let activeTabID, tabs.contains(where: { $0.id == activeTabID }) {
            self.activeTabID = activeTabID
        } else {
            self.activeTabID = tabs.first?.id
        }
    }

    public init(group: MainTabGroup) {
        let savedTabs = group.tabs.compactMap { SavedTabItem(tab: $0) }
        self.id = group.id
        self.tabs = savedTabs
        if let activeTabID = group.activeTabID, savedTabs.contains(where: { $0.id == activeTabID }) {
            self.activeTabID = activeTabID
        } else {
            self.activeTabID = savedTabs.first?.id
        }
    }

    func filteringTerminals() -> SavedTabGroup {
        let filteredTabs = tabs.filter { !$0.isTerminal }
        return SavedTabGroup(id: id, tabs: filteredTabs, activeTabID: activeTabID)
    }

    public func toMainTabGroup(workspaceRoot: URL) -> MainTabGroup {
        let restoredTabs = tabs.map { $0.toMainTabItem(workspaceRoot: workspaceRoot) }
        let resolvedActiveID: UUID?
        if let activeTabID, restoredTabs.contains(where: { $0.id == activeTabID }) {
            resolvedActiveID = activeTabID
        } else {
            resolvedActiveID = restoredTabs.first?.id
        }
        return MainTabGroup(id: id, tabs: restoredTabs, activeTabID: resolvedActiveID)
    }
}

public struct SavedTabItem: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: Codable, Equatable, Sendable {
        case file(path: String)
        case projectTree
        case diff(path: String, staged: Bool)
        case compareFiles(leftPath: String, rightPath: String)
        case terminal(
            sessionID: UUID,
            workingDirectoryPath: String,
            initialCommand: String?,
            splitRoot: TerminalSplitNode?,
            externalSessionID: String? = nil,
            externalAgentKind: AgentResumeKind? = nil
        )
    }

    public let id: UUID
    public var title: String
    public var kind: Kind
    public var isPinned: Bool

    public var isTerminal: Bool {
        if case .terminal = kind { return true }
        return false
    }

    public init(
        id: UUID = UUID(),
        title: String,
        kind: Kind,
        isPinned: Bool = false
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.isPinned = isPinned
    }

    public init?(tab: MainTabItem) {
        switch tab.kind {
        case .file:
            guard let path = tab.fileURL?.standardizedFileURL.path else { return nil }
            self.id = tab.id
            self.title = tab.title
            self.kind = .file(path: path)
            self.isPinned = tab.isPinned
        case .projectTree:
            self.id = tab.id
            self.title = tab.title
            self.kind = .projectTree
            self.isPinned = tab.isPinned
        case .diff(let staged):
            guard let path = tab.fileURL?.standardizedFileURL.path else { return nil }
            self.id = tab.id
            self.title = tab.title
            self.kind = .diff(path: path, staged: staged)
            self.isPinned = tab.isPinned
        case .compareFiles(let left, let right):
            self.id = tab.id
            self.title = tab.title
            self.kind = .compareFiles(
                leftPath: left.standardizedFileURL.path,
                rightPath: right.standardizedFileURL.path
            )
            self.isPinned = tab.isPinned
        case .commitDiff, .turnDiff, .pushPreview:
            return nil
        case .terminal(let session):
            self.id = tab.id
            self.title = tab.title
            self.kind = .terminal(
                sessionID: session.id,
                workingDirectoryPath: session.workingDirectory.standardizedFileURL.path,
                initialCommand: session.persistedInitialCommand ?? session.initialCommand,
                splitRoot: session.splitRoot,
                externalSessionID: session.externalSessionID,
                externalAgentKind: session.externalAgentKind
            )
            self.isPinned = tab.isPinned
        }
    }

    public func toMainTabItem(workspaceRoot: URL) -> MainTabItem {
        switch kind {
        case .file(let path):
            let url = URL(fileURLWithPath: path).standardizedFileURL
            return MainTabItem(
                id: id,
                title: title,
                fileURL: url,
                kind: .file(),
                isPinned: isPinned
            )
        case .projectTree:
            return MainTabItem(
                id: id,
                title: title,
                fileURL: workspaceRoot.standardizedFileURL,
                kind: .projectTree,
                isPinned: isPinned
            )
        case .diff(let path, let staged):
            let url = URL(fileURLWithPath: path).standardizedFileURL
            return MainTabItem(
                id: id,
                title: title,
                fileURL: url,
                kind: .diff(staged: staged),
                isPinned: isPinned
            )
        case .compareFiles(let leftPath, let rightPath):
            let leftURL = URL(fileURLWithPath: leftPath).standardizedFileURL
            let rightURL = URL(fileURLWithPath: rightPath).standardizedFileURL
            return MainTabItem(
                id: id,
                title: title,
                fileURL: rightURL,
                kind: .compareFiles(left: leftURL, right: rightURL),
                isPinned: isPinned
            )
        case .terminal(let sessionID, let workingDirectoryPath, let initialCommand, let splitRoot, let externalSessionID, let externalAgentKind):
            let dirURL = workingDirectoryPath.isEmpty
                ? workspaceRoot.standardizedFileURL
                : URL(fileURLWithPath: workingDirectoryPath, isDirectory: true).standardizedFileURL
            let session = TerminalSession(
                id: sessionID,
                title: title,
                workingDirectory: dirURL,
                foregroundProcess: initialCommand != nil ? title : nil,
                activity: initialCommand != nil ? .running : .idle,
                splitRoot: splitRoot ?? .leaf(sessionID: sessionID),
                initialCommand: initialCommand,
                persistedInitialCommand: initialCommand,
                externalSessionID: externalSessionID,
                externalAgentKind: externalAgentKind
            )
            return MainTabItem(
                id: id,
                title: title,
                fileURL: nil,
                kind: .terminal(session),
                isPinned: isPinned
            )
        }
    }
}

public struct WindowFrame: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct WindowSnapshot: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var projectID: UUID
    public var frame: WindowFrame?

    public init(
        id: UUID = UUID(),
        projectID: UUID,
        frame: WindowFrame? = nil
    ) {
        self.id = id
        self.projectID = projectID
        self.frame = frame
    }
}

public struct MultiWindowState: Codable, Equatable, Sendable {
    public static let currentVersion = 2

    public var version: Int
    public var windows: [WindowSnapshot]
    public var activeWindowID: UUID?

    public init(
        version: Int = MultiWindowState.currentVersion,
        windows: [WindowSnapshot] = [],
        activeWindowID: UUID? = nil
    ) {
        self.version = version
        self.windows = windows
        if let activeWindowID, windows.contains(where: { $0.id == activeWindowID }) {
            self.activeWindowID = activeWindowID
        } else {
            self.activeWindowID = windows.first?.id
        }
    }
}

public final class PhasmProjectStore: Sendable {
    private struct SessionPointer: Codable, Equatable {
        var lastProjectID: UUID?
    }

    public let baseDirectory: URL
    private let ioQueue = DispatchQueue(label: "dev.phasm.project-store", qos: .utility)

    public var projectsDirectory: URL {
        baseDirectory.appendingPathComponent("projects", isDirectory: true)
    }

    public var sessionFileURL: URL {
        baseDirectory.appendingPathComponent("session.json", isDirectory: false)
    }

    public convenience init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        self.init(baseDirectory: appSupport.appendingPathComponent("Phasm", isDirectory: true))
    }

    public init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory.standardizedFileURL
    }

    public func listProjects() -> [PhasmProject] {
        ioQueue.sync {
            listProjectsOnQueue()
        }
    }

    public func listProjectsAsync() async -> [PhasmProject] {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                continuation.resume(returning: self.listProjectsOnQueue())
            }
        }
    }

    public func loadProject(id: UUID) -> PhasmProject? {
        ioQueue.sync {
            loadProjectOnQueue(id: id)
        }
    }

    public func saveProject(_ project: PhasmProject) throws {
        try ioQueue.sync {
            try saveProjectOnQueue(project)
        }
    }

    public func saveProjectAsync(_ project: PhasmProject) {
        ioQueue.async {
            try? self.saveProjectOnQueue(project)
        }
    }

    public func deleteProject(id: UUID) throws {
        try ioQueue.sync {
            try deleteProjectOnQueue(id: id)
        }
    }

    public func loadLastProject() -> PhasmProject? {
        ioQueue.sync {
            loadLastProjectOnQueue()
        }
    }

    public func setLastProjectID(_ id: UUID?) throws {
        try ioQueue.sync {
            try setLastProjectIDOnQueue(id)
        }
    }

    public func saveMultiWindow(_ state: MultiWindowState) throws {
        try ioQueue.sync {
            try saveMultiWindowOnQueue(state)
        }
    }

    public func saveMultiWindowAsync(_ state: MultiWindowState) {
        ioQueue.async {
            try? self.saveMultiWindowOnQueue(state)
        }
    }

    public func loadMultiWindow() -> MultiWindowState? {
        ioQueue.sync {
            loadMultiWindowOnQueue()
        }
    }

    public func flushPendingWrites() {
        ioQueue.sync {}
    }

    private func listProjectsOnQueue() -> [PhasmProject] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: projectsDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let decoder = Self.makeDecoder()
        var projects: [PhasmProject] = []
        for url in urls where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let project = try? decoder.decode(PhasmProject.self, from: data)
            else {
                continue
            }
            projects.append(project)
        }

        return projects.sorted {
            if $0.updatedAt != $1.updatedAt {
                return $0.updatedAt > $1.updatedAt
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func loadProjectOnQueue(id: UUID) -> PhasmProject? {
        let url = projectFileURL(for: id)
        guard let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? Self.makeDecoder().decode(PhasmProject.self, from: data)
    }

    private func saveProjectOnQueue(_ project: PhasmProject) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: projectsDirectory, withIntermediateDirectories: true)
        let data = try Self.makeEncoder().encode(project)
        try data.write(to: projectFileURL(for: project.id), options: .atomic)
    }

    private func deleteProjectOnQueue(id: UUID) throws {
        let fm = FileManager.default
        let url = projectFileURL(for: id)
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
        if let data = try? Data(contentsOf: sessionFileURL),
           let multiWindow = try? Self.makeDecoder().decode(MultiWindowState.self, from: data) {
            let remaining = multiWindow.windows.filter { $0.projectID != id }
            if remaining.count != multiWindow.windows.count {
                let updated = MultiWindowState(
                    version: multiWindow.version,
                    windows: remaining,
                    activeWindowID: multiWindow.activeWindowID
                )
                try saveMultiWindowOnQueue(updated)
            }
        } else if let pointer = readSessionPointerOnQueue(), pointer.lastProjectID == id {
            try setLastProjectIDOnQueue(nil)
        }
    }

    private func loadLastProjectOnQueue() -> PhasmProject? {
        if let multiWindow = loadMultiWindowOnQueue() {
            let activeWindow = multiWindow.windows.first { $0.id == multiWindow.activeWindowID }
                ?? multiWindow.windows.first
            guard let projectID = activeWindow?.projectID else {
                return nil
            }
            return loadProjectOnQueue(id: projectID)
        }
        return nil
    }

    private func setLastProjectIDOnQueue(_ id: UUID?) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let data = try Self.makeEncoder().encode(SessionPointer(lastProjectID: id))
        try data.write(to: sessionFileURL, options: .atomic)
    }

    private func saveMultiWindowOnQueue(_ state: MultiWindowState) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let data = try Self.makeEncoder().encode(state)
        try data.write(to: sessionFileURL, options: .atomic)
    }

    private func loadMultiWindowOnQueue() -> MultiWindowState? {
        guard let data = try? Data(contentsOf: sessionFileURL) else {
            return nil
        }
        let decoder = Self.makeDecoder()
        if let state = try? decoder.decode(MultiWindowState.self, from: data) {
            return state
        }
        if let pointer = try? decoder.decode(SessionPointer.self, from: data),
           let lastProjectID = pointer.lastProjectID {
            let window = WindowSnapshot(projectID: lastProjectID, frame: nil)
            return MultiWindowState(windows: [window], activeWindowID: window.id)
        }
        return nil
    }

    private func projectFileURL(for id: UUID) -> URL {
        projectsDirectory.appendingPathComponent("\(id.uuidString).json", isDirectory: false)
    }

    private func readSessionPointerOnQueue() -> SessionPointer? {
        guard let data = try? Data(contentsOf: sessionFileURL) else {
            return nil
        }
        return try? Self.makeDecoder().decode(SessionPointer.self, from: data)
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

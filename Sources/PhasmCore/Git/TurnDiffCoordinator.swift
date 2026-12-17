import Foundation

@MainActor
public final class TurnDiffCoordinator {
    public typealias CaptureTreeSnapshot = @Sendable (URL) async -> String?
    public typealias DiffTreeFiles = @Sendable (URL, String, String) async -> [GitTurnDiffFile]?

    private let captureTreeSnapshot: CaptureTreeSnapshot
    private let diffTreeFiles: DiffTreeFiles
    private let isWorkspaceValid: (UUID) -> Bool
    private let onSnapshotDidChange: (UUID) -> Void

    private var trackers: [UUID: WorkspaceTurnDiffTracker] = [:]
    private var baselineGenerations: [UUID: UInt64] = [:]
    private var captureGenerations: [UUID: UInt64] = [:]
    private var baselineTasks: [UUID: Task<Void, Never>] = [:]
    private var captureTasks: [UUID: Task<Void, Never>] = [:]
    private var isTerminating = false

    public init(
        captureTreeSnapshot: @escaping CaptureTreeSnapshot,
        diffTreeFiles: @escaping DiffTreeFiles,
        isWorkspaceValid: @escaping (UUID) -> Bool,
        onSnapshotDidChange: @escaping (UUID) -> Void
    ) {
        self.captureTreeSnapshot = captureTreeSnapshot
        self.diffTreeFiles = diffTreeFiles
        self.isWorkspaceValid = isWorkspaceValid
        self.onSnapshotDidChange = onSnapshotDidChange
    }

    public convenience init(
        gitService: GitService,
        isWorkspaceValid: @escaping (UUID) -> Bool,
        onSnapshotDidChange: @escaping (UUID) -> Void
    ) {
        self.init(
            captureTreeSnapshot: { rootURL in
                try? await gitService.captureWorkingTreeSnapshot(in: rootURL)
            },
            diffTreeFiles: { rootURL, baselineTreeSHA, afterTreeSHA in
                try? await gitService.treeDiffFiles(
                    in: rootURL,
                    from: baselineTreeSHA,
                    to: afterTreeSHA
                )
            },
            isWorkspaceValid: isWorkspaceValid,
            onSnapshotDidChange: onSnapshotDidChange
        )
    }

    public func lastNonEmptySnapshot(for workspaceID: UUID) -> GitTurnSnapshot? {
        trackers[workspaceID]?.lastNonEmptySnapshot
    }

    public func tracker(for workspaceID: UUID) -> WorkspaceTurnDiffTracker? {
        trackers[workspaceID]
    }

    public func handleStatusTransition(
        workspaceID: UUID,
        rootURL: URL,
        hasGitRepository: Bool,
        previousStatus: AgentSessionStatus,
        newStatus: AgentSessionStatus
    ) {
        guard !isTerminating else { return }
        guard hasGitRepository
            || FileManager.default.fileExists(atPath: rootURL.appendingPathComponent(".git").path)
        else {
            return
        }
        var tracker = trackers[workspaceID] ?? WorkspaceTurnDiffTracker()
        let action = tracker.handleStatusTransition(from: previousStatus, to: newStatus)
        trackers[workspaceID] = tracker
        executeAction(action, workspaceID: workspaceID, rootURL: rootURL)
    }

    public func cancelAndReset(workspaceID: UUID) {
        baselineTasks.removeValue(forKey: workspaceID)?.cancel()
        captureTasks.removeValue(forKey: workspaceID)?.cancel()
        trackers.removeValue(forKey: workspaceID)
        baselineGenerations.removeValue(forKey: workspaceID)
        captureGenerations.removeValue(forKey: workspaceID)
    }

    public func cancelAndResetAll(terminating: Bool = false) {
        if terminating {
            isTerminating = true
        }
        for task in baselineTasks.values {
            task.cancel()
        }
        baselineTasks.removeAll()
        for task in captureTasks.values {
            task.cancel()
        }
        captureTasks.removeAll()
        trackers.removeAll()
        baselineGenerations.removeAll()
        captureGenerations.removeAll()
    }

    private func executeAction(
        _ action: WorkspaceTurnDiffAction,
        workspaceID: UUID,
        rootURL: URL
    ) {
        switch action {
        case .none:
            return

        case .captureBaseline:
            baselineTasks.removeValue(forKey: workspaceID)?.cancel()
            let generation = (baselineGenerations[workspaceID] ?? 0) &+ 1
            baselineGenerations[workspaceID] = generation
            let capture = captureTreeSnapshot
            baselineTasks[workspaceID] = Task { [weak self] in
                let treeSHA = await Task.detached(priority: .utility) {
                    await capture(rootURL)
                }.value
                guard let self,
                      !Task.isCancelled,
                      !self.isTerminating,
                      self.baselineGenerations[workspaceID] == generation,
                      self.isWorkspaceValid(workspaceID)
                else {
                    return
                }
                self.baselineTasks.removeValue(forKey: workspaceID)
                var tracker = self.trackers[workspaceID] ?? WorkspaceTurnDiffTracker()
                let nextAction = tracker.completeBaselineCapture(treeSHA: treeSHA)
                self.trackers[workspaceID] = tracker
                self.executeAction(nextAction, workspaceID: workspaceID, rootURL: rootURL)
            }

        case .captureAfter(let baselineTreeSHA, let finalize):
            captureTasks.removeValue(forKey: workspaceID)?.cancel()
            let generation = (captureGenerations[workspaceID] ?? 0) &+ 1
            captureGenerations[workspaceID] = generation
            let capture = captureTreeSnapshot
            let diff = diffTreeFiles
            captureTasks[workspaceID] = Task { [weak self] in
                let snapshot: GitTurnSnapshot? = await Task.detached(priority: .utility) {
                    guard let afterTreeSHA = await capture(rootURL),
                          !Task.isCancelled,
                          let files = await diff(rootURL, baselineTreeSHA, afterTreeSHA)
                    else {
                        return nil
                    }
                    return GitTurnSnapshot(
                        baselineTreeSHA: baselineTreeSHA,
                        afterTreeSHA: afterTreeSHA,
                        files: files,
                        isInProgress: !finalize
                    )
                }.value
                guard let self,
                      !Task.isCancelled,
                      !self.isTerminating,
                      self.captureGenerations[workspaceID] == generation,
                      self.isWorkspaceValid(workspaceID)
                else {
                    return
                }
                self.captureTasks.removeValue(forKey: workspaceID)
                guard let snapshot else { return }
                var tracker = self.trackers[workspaceID] ?? WorkspaceTurnDiffTracker()
                let previous = tracker.lastNonEmptySnapshot
                tracker.applyCapturedSnapshot(snapshot)
                self.trackers[workspaceID] = tracker
                if tracker.lastNonEmptySnapshot != previous {
                    self.onSnapshotDidChange(workspaceID)
                }
            }
        }
    }
}

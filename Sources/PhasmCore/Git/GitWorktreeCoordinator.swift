import Foundation

@MainActor
public final class GitWorktreeCoordinator {
    public typealias AddWorktree = @Sendable (URL, URL, String, String?) async throws -> Void
    public typealias MergeAndRemoveWorktree = @Sendable (URL, URL, String) async throws -> Void
    public typealias RemoveWorktree = @Sendable (URL, URL, Bool) async throws -> Void
    public typealias PruneWorktrees = @Sendable (URL) async throws -> Void

    private let addWorktreeOp: AddWorktree
    private let mergeAndRemoveWorktreeOp: MergeAndRemoveWorktree
    private let removeWorktreeOp: RemoveWorktree
    private let pruneWorktreesOp: PruneWorktrees

    public init(
        addWorktree: @escaping AddWorktree,
        mergeAndRemoveWorktree: @escaping MergeAndRemoveWorktree,
        removeWorktree: @escaping RemoveWorktree,
        pruneWorktrees: @escaping PruneWorktrees
    ) {
        self.addWorktreeOp = addWorktree
        self.mergeAndRemoveWorktreeOp = mergeAndRemoveWorktree
        self.removeWorktreeOp = removeWorktree
        self.pruneWorktreesOp = pruneWorktrees
    }

    public convenience init(gitService: GitService) {
        self.init(
            addWorktree: { repoURL, path, branch, baseBranch in
                try await gitService.addWorktree(
                    in: repoURL,
                    path: path,
                    branch: branch,
                    baseBranch: baseBranch
                )
            },
            mergeAndRemoveWorktree: { parentRepoURL, worktreeURL, branch in
                try await gitService.mergeAndRemoveWorktree(
                    in: parentRepoURL,
                    worktreeURL: worktreeURL,
                    branch: branch
                )
            },
            removeWorktree: { parentRepoURL, worktreeURL, force in
                try await gitService.removeWorktree(
                    in: parentRepoURL,
                    path: worktreeURL,
                    force: force
                )
            },
            pruneWorktrees: { repoURL in
                try await gitService.pruneWorktrees(in: repoURL)
            }
        )
    }

    public static func openWorktreeWorkspaceID(
        for worktree: WorktreeRowSnapshot,
        in workspaces: [WorkspaceContext]
    ) -> UUID? {
        if let workspaceID = worktree.workspaceID,
           workspaces.contains(where: { $0.id == workspaceID }) {
            return workspaceID
        }
        let resolvedPath = WorkspaceSidebarBuilder.canonicalPath(for: worktree.rootURL)
        return workspaces.first(where: {
            $0.resolvedRootPath == resolvedPath
                || WorkspaceSidebarBuilder.canonicalPath(for: $0.rootURL) == resolvedPath
                || $0.rootURL.standardizedFileURL.path == worktree.rootURL.standardizedFileURL.path
        })?.id
    }

    public static func staleChildWorkspaceIDs(
        parentWorkspaceID: UUID,
        in workspaces: [WorkspaceContext],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [UUID] {
        workspaces
            .filter {
                $0.parentWorkspaceID == parentWorkspaceID
                    && !fileExists($0.rootURL.path)
            }
            .map(\.id)
    }

    public func createWorktree(
        repoURL: URL,
        request: WorktreeCreationRequest,
        onComplete: @escaping (Result<Void, Error>) -> Void
    ) {
        let operation = addWorktreeOp
        Task {
            let outcome: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    try await operation(repoURL, request.worktreeURL, request.branchName, request.baseBranch)
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value
            onComplete(outcome)
        }
    }

    public func mergeAndRemoveWorktree(
        parentRepoURL: URL,
        worktreeURL: URL,
        branch: String,
        onComplete: @escaping (Result<Void, Error>) -> Void
    ) {
        let operation = mergeAndRemoveWorktreeOp
        Task {
            let outcome: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    try await operation(parentRepoURL, worktreeURL, branch)
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value
            onComplete(outcome)
        }
    }

    public func removeWorktree(
        parentRepoURL: URL,
        worktreeURL: URL,
        force: Bool,
        onComplete: @escaping (Result<Void, Error>) -> Void
    ) {
        let operation = removeWorktreeOp
        Task {
            let outcome: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    try await operation(parentRepoURL, worktreeURL, force)
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value
            onComplete(outcome)
        }
    }

    public func pruneWorktrees(
        repoURL: URL,
        onComplete: @escaping (Result<Void, Error>) -> Void
    ) {
        let operation = pruneWorktreesOp
        Task {
            let outcome: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    try await operation(repoURL)
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value
            onComplete(outcome)
        }
    }
}

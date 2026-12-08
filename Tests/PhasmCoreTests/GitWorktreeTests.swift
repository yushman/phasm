import Foundation
import Testing
@testable import PhasmCore

@Suite("Git Worktree")
struct GitWorktreeTests {
    @Test("parses porcelain worktrees with main, linked, bare, detached, locked, prunable, and quoted stanzas")
    func parsesPorcelainWorktrees() {
        let porcelain = """
        worktree /Users/dev/proj/phasm
        HEAD 1111111111111111111111111111111111111111
        branch refs/heads/main

        worktree /Users/dev/proj/phasm-worktrees/feat-auth
        HEAD 2222222222222222222222222222222222222222
        branch refs/heads/feat/auth
        locked working on migration

        worktree /Users/dev/proj/phasm-worktrees/detached-wt
        HEAD 3333333333333333333333333333333333333333
        detached
        locked

        worktree /Users/dev/proj/phasm-worktrees/stale-wt
        HEAD 4444444444444444444444444444444444444444
        branch refs/heads/old-branch
        prunable gitdir file points to non-existent location

        worktree "/Users/dev/proj/phasm-worktrees/quoted \\"name\\""
        HEAD 5555555555555555555555555555555555555555
        branch refs/heads/feat/quoted

        """

        let worktrees = GitWorktreeParser.parse(porcelain)
        #expect(worktrees.count == 5)

        let main = worktrees[0]
        #expect(main.path.path == "/Users/dev/proj/phasm")
        #expect(main.head == "1111111111111111111111111111111111111111")
        #expect(main.branch == "main")
        #expect(main.isMain == true)
        #expect(main.isBare == false)
        #expect(main.isDetached == false)
        #expect(main.isLocked == false)
        #expect(main.isPrunable == false)
        #expect(main.displayName == "main")

        let linked = worktrees[1]
        #expect(linked.path.path == "/Users/dev/proj/phasm-worktrees/feat-auth")
        #expect(linked.branch == "feat/auth")
        #expect(linked.isMain == false)
        #expect(linked.isLocked == true)
        #expect(linked.lockReason == "working on migration")
        #expect(linked.displayName == "feat/auth")

        let detached = worktrees[2]
        #expect(detached.path.path == "/Users/dev/proj/phasm-worktrees/detached-wt")
        #expect(detached.branch == nil)
        #expect(detached.isDetached == true)
        #expect(detached.isLocked == true)
        #expect(detached.lockReason == nil)
        #expect(detached.displayName == "detached-wt")

        let prunable = worktrees[3]
        #expect(prunable.path.path == "/Users/dev/proj/phasm-worktrees/stale-wt")
        #expect(prunable.branch == "old-branch")
        #expect(prunable.isPrunable == true)
        #expect(prunable.prunableReason == "gitdir file points to non-existent location")

        let quoted = worktrees[4]
        #expect(quoted.path.path == "/Users/dev/proj/phasm-worktrees/quoted \"name\"")
        #expect(quoted.branch == "feat/quoted")
    }

    @Test("parses bare worktree stanza and empty input")
    func parsesBareAndEmpty() {
        #expect(GitWorktreeParser.parse("").isEmpty)
        #expect(GitWorktreeParser.parse("\n\n").isEmpty)

        let barePorcelain = """
        worktree /Users/dev/proj/repo.git
        bare

        worktree /Users/dev/proj/repo-worktrees/main
        HEAD aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
        branch refs/heads/main
        """

        let worktrees = GitWorktreeParser.parse(barePorcelain)
        #expect(worktrees.count == 2)
        #expect(worktrees[0].isMain == true)
        #expect(worktrees[0].isBare == true)
        #expect(worktrees[0].branch == nil)
        #expect(worktrees[1].isMain == false)
        #expect(worktrees[1].isBare == false)
        #expect(worktrees[1].branch == "main")
    }

    @Test("generates wt-<short-id> branch names and resolves sanitized default worktree paths")
    func computesNamingAndDefaultPaths() {
        let generated = GitWorktreeNaming.generatedBranchName()
        #expect(generated.hasPrefix("wt-"))
        #expect(generated.count == 9)

        #expect(GitWorktreeNaming.generatedBranchName(shortID: "abc123") == "wt-abc123")
        #expect(GitWorktreeNaming.resolvedBranchName(from: "   ", fallbackShortID: "f00bar") == "wt-f00bar")
        #expect(GitWorktreeNaming.resolvedBranchName(from: "  feat/login  ", fallbackShortID: "f00bar") == "feat/login")

        #expect(GitWorktreeNaming.sanitizeDirectoryName("feat/auth/oauth2") == "feat-auth-oauth2")
        #expect(GitWorktreeNaming.sanitizeDirectoryName("  ..--weird name!!--..  ") == "weird-name")
        #expect(GitWorktreeNaming.sanitizeDirectoryName("///") == "worktree")

        let repoURL = URL(fileURLWithPath: "/Users/dev/proj/phasm", isDirectory: true)
        let wtURL = GitWorktreeNaming.defaultWorktreeURL(for: repoURL, branchName: "feat/worktree discovery")
        #expect(wtURL.path == "/Users/dev/proj/phasm-worktrees/feat-worktree-discovery")
    }

    @Test("WorkspaceWorktreeSummary exposes branch, dirtyCount, ahead, behind, and displayName")
    func exposesSummaryFields() {
        let withBranch = WorkspaceWorktreeSummary(
            path: URL(fileURLWithPath: "/tmp/phasm-worktrees/feat-ui", isDirectory: true),
            branch: "feat/ui",
            head: "1234567890",
            dirtyCount: 3,
            ahead: 2,
            behind: 1
        )
        #expect(withBranch.branch == "feat/ui")
        #expect(withBranch.dirtyCount == 3)
        #expect(withBranch.ahead == 2)
        #expect(withBranch.behind == 1)
        #expect(withBranch.displayName == "feat/ui")

        let detached = WorkspaceWorktreeSummary(
            path: URL(fileURLWithPath: "/tmp/phasm-worktrees/detached-dir", isDirectory: true),
            branch: nil,
            head: "abcdef1234",
            isDetached: true
        )
        #expect(detached.displayName == "detached-dir")
    }

    // MARK: - GitService Worktree Integration Helpers

    private let service = GitService()

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-git-wt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @discardableResult
    private func runGit(_ args: [String], in dir: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = args
        process.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["LC_ALL"] = "C"
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        try process.run()
        process.waitUntilExit()

        let stdout = String(data: stdoutPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            throw GitServiceError.commandFailed(arguments: args, exitCode: process.terminationStatus, stderr: stderr)
        }
        return stdout
    }

    private func initRepo(at dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try runGit(["init", "-b", "main"], in: dir)
        try runGit(["config", "user.name", "Phasm Test"], in: dir)
        try runGit(["config", "user.email", "test@phasm.local"], in: dir)
        try "line 1\n".write(to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try runGit(["add", "README.md"], in: dir)
        try runGit(["commit", "-m", "initial commit"], in: dir)
    }

    @Test("discovers linked worktrees with bounded status, handles prunable entries, and validates add/remove/prune")
    func discoversAndManagesWorktrees() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let repoURL = root.appendingPathComponent("demo", isDirectory: true)
        try initRepo(at: repoURL)

        // Invalid branch names must be rejected
        await #expect(throws: GitServiceError.self) {
            try await service.addWorktree(
                in: repoURL,
                path: GitWorktreeNaming.defaultWorktreeURL(for: repoURL, branchName: "bad"),
                branch: "-leading-dash"
            )
        }
        await #expect(throws: GitServiceError.self) {
            try await service.addWorktree(
                in: repoURL,
                path: GitWorktreeNaming.defaultWorktreeURL(for: repoURL, branchName: "bad"),
                branch: "   "
            )
        }
        await #expect(throws: GitServiceError.self) {
            try await service.addWorktree(
                in: repoURL,
                path: GitWorktreeNaming.defaultWorktreeURL(for: repoURL, branchName: "ok"),
                branch: "feat/ok",
                baseBranch: "--bad-base"
            )
        }

        // Create two linked worktrees (parent container directory should be created automatically)
        let wt1 = GitWorktreeNaming.defaultWorktreeURL(for: repoURL, branchName: "feat/one")
        let wt2 = GitWorktreeNaming.defaultWorktreeURL(for: repoURL, branchName: "feat/two")
        try await service.addWorktree(in: repoURL, path: wt1, branch: "feat/one", baseBranch: "main")
        try await service.addWorktree(in: repoURL, path: wt2, branch: "feat/two")

        // Make wt1 dirty (2 changes: 1 modified, 1 untracked)
        try "modified\n".write(to: wt1.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "extra\n".write(to: wt1.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)

        let listed = try await service.worktrees(in: repoURL)
        #expect(listed.count == 3)
        #expect(listed.first?.isMain == true)

        let summaries = try await service.discoverWorktreeSummaries(in: repoURL, maxConcurrency: 1)
        #expect(summaries.count == 2)

        let firstSummary = try #require(summaries.first(where: { $0.branch == "feat/one" }))
        #expect(firstSummary.dirtyCount == 2)
        #expect(firstSummary.isPrunable == false)

        let secondSummary = try #require(summaries.first(where: { $0.branch == "feat/two" }))
        #expect(secondSummary.dirtyCount == 0)

        // Removing dirty worktree without force fails; with force succeeds
        await #expect(throws: GitServiceError.self) {
            try await service.removeWorktree(in: repoURL, path: wt1, force: false)
        }
        #expect(FileManager.default.fileExists(atPath: wt1.path))

        try await service.removeWorktree(in: repoURL, path: wt1, force: true)
        #expect(!FileManager.default.fileExists(atPath: wt1.path))

        // Delete wt2 directory manually to make it prunable; discovery should not fail
        try FileManager.default.removeItem(at: wt2)
        let summariesWithPrunable = try await service.discoverWorktreeSummaries(in: repoURL, maxConcurrency: 2)
        #expect(summariesWithPrunable.count == 1)
        #expect(summariesWithPrunable[0].isPrunable == true)
        #expect(summariesWithPrunable[0].dirtyCount == 0)

        // Prune removes stale metadata
        try await service.pruneWorktrees(in: repoURL)
        let summariesAfterPrune = try await service.discoverWorktreeSummaries(in: repoURL, maxConcurrency: 2)
        #expect(summariesAfterPrune.isEmpty)
    }

    @Test("mergeAndRemoveWorktree merges clean branch and preserves worktree on dirty state or merge conflict")
    func mergeAndRemoveWorktreeBehavior() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let repoURL = root.appendingPathComponent("merge-demo", isDirectory: true)
        try initRepo(at: repoURL)

        // 1. Clean merge & remove
        let cleanWT = GitWorktreeNaming.defaultWorktreeURL(for: repoURL, branchName: "feat/clean")
        try await service.addWorktree(in: repoURL, path: cleanWT, branch: "feat/clean")
        try "feature work\n".write(to: cleanWT.appendingPathComponent("feature.txt"), atomically: true, encoding: .utf8)
        try runGit(["add", "feature.txt"], in: cleanWT)
        try runGit(["commit", "-m", "add feature"], in: cleanWT)

        // Dirty worktree should abort before merge and preserve worktree
        try "uncommitted\n".write(to: cleanWT.appendingPathComponent("scratch.txt"), atomically: true, encoding: .utf8)
        await #expect(throws: GitServiceError.self) {
            try await service.mergeAndRemoveWorktree(in: repoURL, worktreeURL: cleanWT, branch: "feat/clean")
        }
        #expect(FileManager.default.fileExists(atPath: cleanWT.path))
        #expect(!FileManager.default.fileExists(atPath: repoURL.appendingPathComponent("feature.txt").path))

        // Remove scratch file and merge cleanly
        try FileManager.default.removeItem(at: cleanWT.appendingPathComponent("scratch.txt"))
        try await service.mergeAndRemoveWorktree(in: repoURL, worktreeURL: cleanWT, branch: "feat/clean")
        #expect(!FileManager.default.fileExists(atPath: cleanWT.path))
        #expect(FileManager.default.fileExists(atPath: repoURL.appendingPathComponent("feature.txt").path))

        // 2. Merge conflict must throw and leave worktree intact
        let conflictWT = GitWorktreeNaming.defaultWorktreeURL(for: repoURL, branchName: "feat/conflict")
        try await service.addWorktree(in: repoURL, path: conflictWT, branch: "feat/conflict")

        try "main change\n".write(to: repoURL.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try runGit(["add", "README.md"], in: repoURL)
        try runGit(["commit", "-m", "main edit"], in: repoURL)

        try "worktree change\n".write(to: conflictWT.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try runGit(["add", "README.md"], in: conflictWT)
        try runGit(["commit", "-m", "worktree edit"], in: conflictWT)

        await #expect(throws: GitServiceError.self) {
            try await service.mergeAndRemoveWorktree(in: repoURL, worktreeURL: conflictWT, branch: "feat/conflict")
        }
        #expect(FileManager.default.fileExists(atPath: conflictWT.path))
        let remaining = try await service.discoverWorktreeSummaries(in: repoURL)
        #expect(remaining.contains(where: { $0.branch == "feat/conflict" }))
    }
}

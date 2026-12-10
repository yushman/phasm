import Foundation
import Testing
@testable import PhasmCore

@Suite("Git Unified Changes")
struct GitUnifiedChangesTests {
    private let service = GitService()

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-git-unified-\(UUID().uuidString)", isDirectory: true)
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

    private func initRepo(at dir: URL, withInitialCommit: Bool = true) throws {
        try runGit(["init", "-b", "main"], in: dir)
        try runGit(["config", "user.name", "Phasm Test"], in: dir)
        try runGit(["config", "user.email", "test@phasm.local"], in: dir)
        if withInitialCommit {
            try "hello\n".write(to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
            try runGit(["add", "README.md"], in: dir)
            try runGit(["commit", "-m", "initial commit"], in: dir)
        }
    }

    @Test("unifiedEntries merges staged, unstaged, partially staged, untracked, and duplicate paths")
    func unifiedEntriesMergingAndCheckStates() {
        let status = GitRepositoryStatus(
            branch: GitBranchStatus(head: "main"),
            entries: [
                GitStatusEntry(path: "staged.swift", stagedStatus: .added, unstagedStatus: nil),
                GitStatusEntry(path: "unstaged.swift", stagedStatus: nil, unstagedStatus: .modified),
                GitStatusEntry(path: "partial.swift", stagedStatus: .modified, unstagedStatus: .modified),
                GitStatusEntry(path: "new.txt", stagedStatus: nil, unstagedStatus: .untracked),
                GitStatusEntry(path: "dup.swift", stagedStatus: .modified, unstagedStatus: nil),
                GitStatusEntry(path: "dup.swift", stagedStatus: nil, unstagedStatus: .deleted),
            ]
        )

        let unified = GitFileTreeBuilder.unifiedEntries(from: status)
        #expect(unified.count == 5)

        let staged = unified[0]
        #expect(staged.path == "staged.swift")
        #expect(staged.hasStagedChanges)
        #expect(!staged.hasUnstagedChanges)
        #expect(staged.checkState == .checked)
        #expect(staged.preferredDiffStaged == true)
        #expect(staged.statusBadge == "A")

        let unstaged = unified[1]
        #expect(unstaged.path == "unstaged.swift")
        #expect(!unstaged.hasStagedChanges)
        #expect(unstaged.hasUnstagedChanges)
        #expect(unstaged.checkState == .unchecked)
        #expect(unstaged.preferredDiffStaged == false)
        #expect(unstaged.statusBadge == "M")

        let partial = unified[2]
        #expect(partial.path == "partial.swift")
        #expect(partial.hasStagedChanges)
        #expect(partial.hasUnstagedChanges)
        #expect(partial.checkState == .mixed)
        #expect(partial.preferredDiffStaged == false)
        #expect(partial.statusBadge == "M")

        let untracked = unified[3]
        #expect(untracked.path == "new.txt")
        #expect(untracked.isUntracked)
        #expect(!untracked.hasStagedChanges)
        #expect(untracked.hasUnstagedChanges)
        #expect(untracked.checkState == .unchecked)
        #expect(untracked.preferredDiffStaged == false)
        #expect(untracked.statusBadge == "?")

        let dup = unified[4]
        #expect(dup.path == "dup.swift")
        #expect(dup.indexStatus == .modified)
        #expect(dup.worktreeStatus == .deleted)
        #expect(dup.checkState == .mixed)
        #expect(dup.statusBadge == "D")

        let filtered = GitFileTreeBuilder.filter(unified, query: "  PARTIAL ")
        #expect(filtered.map(\.path) == ["partial.swift"])
        #expect(GitFileTreeBuilder.filter(unified, query: "   ").count == 5)
    }

    @Test("buildUnifiedRows compacts directories and aggregates checkState and filePaths")
    func buildUnifiedRowsAggregationAndCollapse() {
        let entries = [
            GitUnifiedChangeEntry(path: "Sources/App/A.swift", indexStatus: .modified),
            GitUnifiedChangeEntry(path: "Sources/App/B.swift", indexStatus: .added),
            GitUnifiedChangeEntry(path: "Sources/Core/C.swift", worktreeStatus: .modified),
            GitUnifiedChangeEntry(path: "Sources/Core/D.swift", worktreeStatus: .untracked, isUntracked: true),
            GitUnifiedChangeEntry(path: "Sources/Mixed/Sub/E.swift", indexStatus: .modified, worktreeStatus: .modified),
            GitUnifiedChangeEntry(path: "README.md", worktreeStatus: .modified),
        ]

        let rows = GitFileTreeBuilder.buildUnifiedRows(
            from: entries,
            collapsedDirectoryKeys: ["Sources/Core"]
        )

        #expect(rows.count == 8)

        // Sources (contains checked App, unchecked Core, mixed Mixed -> .mixed)
        guard case .directory(let srcKey, let srcName, let srcFull, let srcDepth, let srcCount, let srcCheck, let srcPaths, let srcCollapsed) = rows[0] else {
            Issue.record("Expected Sources directory at index 0")
            return
        }
        #expect(srcKey == "Sources")
        #expect(srcName == "Sources")
        #expect(srcFull == "Sources")
        #expect(srcDepth == 0)
        #expect(srcCount == 5)
        #expect(srcCheck == .mixed)
        #expect(Set(srcPaths) == Set([
            "Sources/App/A.swift",
            "Sources/App/B.swift",
            "Sources/Core/C.swift",
            "Sources/Core/D.swift",
            "Sources/Mixed/Sub/E.swift",
        ]))
        #expect(!srcCollapsed)

        // Sources/App (all .checked -> .checked)
        guard case .directory(_, let appName, _, let appDepth, let appCount, let appCheck, let appPaths, _) = rows[1] else {
            Issue.record("Expected App directory at index 1")
            return
        }
        #expect(appName == "App")
        #expect(appDepth == 1)
        #expect(appCount == 2)
        #expect(appCheck == .checked)
        #expect(appPaths == ["Sources/App/A.swift", "Sources/App/B.swift"])

        // Sources/Core (all .unchecked, collapsed -> children omitted)
        guard case .directory(_, let coreName, _, let coreDepth, let coreCount, let coreCheck, let corePaths, let coreCollapsed) = rows[4] else {
            Issue.record("Expected Core directory at index 4")
            return
        }
        #expect(coreName == "Core")
        #expect(coreDepth == 1)
        #expect(coreCount == 2)
        #expect(coreCheck == .unchecked)
        #expect(corePaths == ["Sources/Core/C.swift", "Sources/Core/D.swift"])
        #expect(coreCollapsed)

        // Sources/Mixed/Sub (compacted to "Mixed/Sub", single .mixed file -> .mixed)
        guard case .directory(let mixedKey, let mixedName, let mixedFull, let mixedDepth, let mixedCount, let mixedCheck, let mixedPaths, _) = rows[5] else {
            Issue.record("Expected Mixed/Sub directory at index 5")
            return
        }
        #expect(mixedKey == "Sources/Mixed/Sub")
        #expect(mixedName == "Mixed/Sub")
        #expect(mixedFull == "Sources/Mixed/Sub")
        #expect(mixedDepth == 1)
        #expect(mixedCount == 1)
        #expect(mixedCheck == .mixed)
        #expect(mixedPaths == ["Sources/Mixed/Sub/E.swift"])

        // Root file README.md at index 7
        guard case .file(let readmeEntry, let readmeName, let readmeDepth) = rows[7] else {
            Issue.record("Expected README.md file at index 7")
            return
        }
        #expect(readmeEntry.path == "README.md")
        #expect(readmeName == "README.md")
        #expect(readmeDepth == 0)
    }

    @Test("GitService batch stage(in:paths:) and unstage(in:paths:) work with and without HEAD")
    func batchStageAndUnstagePaths() async throws {
        // 1. Repo with HEAD
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }
        try initRepo(at: repo, withInitialCommit: true)

        try "changed\n".write(to: repo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "one\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "two\n".write(to: repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)

        // Empty / empty-string paths are no-ops
        try await service.stage(in: repo, paths: [])
        try await service.stage(in: repo, paths: [""])
        var status = try await service.status(in: repo)
        #expect(status.stagedEntries.isEmpty)

        // Stage subset with duplicates
        try await service.stage(in: repo, paths: ["README.md", "a.txt", "README.md", ""])
        status = try await service.status(in: repo)
        #expect(Set(status.stagedEntries.map(\.path)) == Set(["README.md", "a.txt"]))
        #expect(Set(status.entries.filter(\.isUntracked).map(\.path)) == Set(["b.txt"]))

        // Unstage subset
        try await service.unstage(in: repo, paths: ["a.txt", "a.txt"])
        status = try await service.status(in: repo)
        #expect(status.stagedEntries.map(\.path) == ["README.md"])
        #expect(Set(status.entries.filter(\.isUntracked).map(\.path)) == Set(["a.txt", "b.txt"]))

        // Unstage remaining
        try await service.unstage(in: repo, paths: ["README.md"])
        status = try await service.status(in: repo)
        #expect(status.stagedEntries.isEmpty)
        #expect(status.entries.filter(\.isUnstaged).map(\.path) == ["README.md"])

        // 2. Unborn repo (no HEAD)
        let unbornRepo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: unbornRepo) }
        try initRepo(at: unbornRepo, withInitialCommit: false)

        try "x\n".write(to: unbornRepo.appendingPathComponent("x.txt"), atomically: true, encoding: .utf8)
        try "y\n".write(to: unbornRepo.appendingPathComponent("y.txt"), atomically: true, encoding: .utf8)

        try await service.stage(in: unbornRepo, paths: ["x.txt", "y.txt"])
        var unbornStatus = try await service.status(in: unbornRepo)
        #expect(Set(unbornStatus.stagedEntries.map(\.path)) == Set(["x.txt", "y.txt"]))

        try await service.unstage(in: unbornRepo, paths: ["x.txt"])
        unbornStatus = try await service.status(in: unbornRepo)
        #expect(unbornStatus.stagedEntries.map(\.path) == ["y.txt"])
        #expect(unbornStatus.entries.filter(\.isUntracked).map(\.path) == ["x.txt"])

        try await service.unstage(in: unbornRepo, paths: [])
        unbornStatus = try await service.status(in: unbornRepo)
        #expect(unbornStatus.stagedEntries.map(\.path) == ["y.txt"])
    }

    @Test("directoryActions aggregates unified entries with prefix boundary and filtering")
    func directoryActionsUnified() {
        let entries = [
            GitUnifiedChangeEntry(path: "Sources/App/Staged.swift", indexStatus: .modified),
            GitUnifiedChangeEntry(path: "Sources/App/Mixed.swift", indexStatus: .modified, worktreeStatus: .modified),
            GitUnifiedChangeEntry(path: "Sources/Core/Unstaged.swift", worktreeStatus: .modified),
            GitUnifiedChangeEntry(path: "Sources/New/Untracked.swift", worktreeStatus: .untracked, isUntracked: true),
            GitUnifiedChangeEntry(path: "SourcesExtra/Other.swift", worktreeStatus: .modified),
        ]

        let sources = GitFileTreeBuilder.directoryActions(for: entries, directoryPath: "Sources")
        #expect(sources.stageablePaths == [
            "Sources/App/Mixed.swift",
            "Sources/Core/Unstaged.swift",
            "Sources/New/Untracked.swift",
        ])
        #expect(sources.unstageablePaths == [
            "Sources/App/Staged.swift",
            "Sources/App/Mixed.swift",
        ])
        #expect(sources.discardableEntries == [
            GitDiscardTarget(path: "Sources/App/Mixed.swift", isUntracked: false),
            GitDiscardTarget(path: "Sources/Core/Unstaged.swift", isUntracked: false),
            GitDiscardTarget(path: "Sources/New/Untracked.swift", isUntracked: true),
        ])
        #expect(sources.hasTrackedFiles)

        let untrackedOnly = GitFileTreeBuilder.directoryActions(for: entries, directoryPath: "Sources/New")
        #expect(untrackedOnly.stageablePaths == ["Sources/New/Untracked.swift"])
        #expect(untrackedOnly.unstageablePaths.isEmpty)
        #expect(untrackedOnly.discardableEntries == [
            GitDiscardTarget(path: "Sources/New/Untracked.swift", isUntracked: true),
        ])
        #expect(!untrackedOnly.hasTrackedFiles)

        let filtered = GitFileTreeBuilder.filter(entries, query: "Staged.swift")
        let filteredApp = GitFileTreeBuilder.directoryActions(for: filtered, directoryPath: "Sources/App")
        #expect(filteredApp.stageablePaths.isEmpty)
        #expect(filteredApp.unstageablePaths == ["Sources/App/Staged.swift"])
        #expect(filteredApp.discardableEntries.isEmpty)
        #expect(filteredApp.hasTrackedFiles)

        let empty = GitFileTreeBuilder.directoryActions(for: entries, directoryPath: "")
        #expect(empty == GitDirectoryActions())
    }

    @Test("directoryActions aggregates classic staged and unstaged entries")
    func directoryActionsClassic() {
        let stagedEntries = [
            GitStatusEntry(path: "Sources/App/A.swift", stagedStatus: .modified, unstagedStatus: nil),
            GitStatusEntry(path: "Sources/App/B.swift", stagedStatus: .added, unstagedStatus: nil),
            GitStatusEntry(path: "SourcesExtra/C.swift", stagedStatus: .modified, unstagedStatus: nil),
        ]

        let stagedActions = GitFileTreeBuilder.directoryActions(
            for: stagedEntries,
            directoryPath: "Sources",
            staged: true
        )
        #expect(stagedActions.stageablePaths.isEmpty)
        #expect(stagedActions.unstageablePaths == ["Sources/App/A.swift", "Sources/App/B.swift"])
        #expect(stagedActions.discardableEntries.isEmpty)
        #expect(stagedActions.hasTrackedFiles)

        let unstagedEntries = [
            GitStatusEntry(path: "Sources/Core/D.swift", stagedStatus: nil, unstagedStatus: .modified),
            GitStatusEntry(path: "Sources/New/E.swift", stagedStatus: nil, unstagedStatus: .untracked),
            GitStatusEntry(path: "SourcesExtra/F.swift", stagedStatus: nil, unstagedStatus: .modified),
        ]

        let unstagedActions = GitFileTreeBuilder.directoryActions(
            for: unstagedEntries,
            directoryPath: "Sources",
            staged: false
        )
        #expect(unstagedActions.stageablePaths == ["Sources/Core/D.swift", "Sources/New/E.swift"])
        #expect(unstagedActions.unstageablePaths.isEmpty)
        #expect(unstagedActions.discardableEntries == [
            GitDiscardTarget(path: "Sources/Core/D.swift", isUntracked: false),
            GitDiscardTarget(path: "Sources/New/E.swift", isUntracked: true),
        ])
        #expect(unstagedActions.hasTrackedFiles)

        let untrackedOnly = GitFileTreeBuilder.directoryActions(
            for: unstagedEntries,
            directoryPath: "Sources/New",
            staged: false
        )
        #expect(untrackedOnly.stageablePaths == ["Sources/New/E.swift"])
        #expect(untrackedOnly.unstageablePaths.isEmpty)
        #expect(untrackedOnly.discardableEntries == [
            GitDiscardTarget(path: "Sources/New/E.swift", isUntracked: true),
        ])
        #expect(!untrackedOnly.hasTrackedFiles)
    }
}

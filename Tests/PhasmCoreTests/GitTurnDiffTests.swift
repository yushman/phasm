import Foundation
import Testing
@testable import PhasmCore

@Suite("Git Turn Diff")
struct GitTurnDiffTests {
    private let service = GitService()

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-git-turn-diff-\(UUID().uuidString)", isDirectory: true)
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
        try runGit(["init", "-b", "main"], in: dir)
        try runGit(["config", "user.name", "Phasm Author"], in: dir)
        try runGit(["config", "user.email", "author@phasm.local"], in: dir)
    }

    @Test("captures throwaway index snapshot without touching real index and respects gitignore")
    func throwawaySnapshotPreservesRealIndex() async throws {
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }
        try initRepo(at: repo)

        try "ignored.log\n".write(to: repo.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try "initial\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try runGit(["add", ".gitignore", "a.txt"], in: repo)
        try runGit(["commit", "-m", "initial"], in: repo)

        // Stage one change in real index, leave another untracked, and add an ignored file
        try "staged-content\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try runGit(["add", "a.txt"], in: repo)
        try "untracked-before\n".write(to: repo.appendingPathComponent("untracked.txt"), atomically: true, encoding: .utf8)
        try "secret\n".write(to: repo.appendingPathComponent("ignored.log"), atomically: true, encoding: .utf8)

        let statusBefore = try await service.status(in: repo)
        let baselineSHA = try await service.captureWorkingTreeSnapshot(in: repo)
        let statusAfter = try await service.status(in: repo)

        #expect(baselineSHA.count == 40)
        #expect(statusAfter.entries == statusBefore.entries)

        // Simulate agent turn: modify a.txt, add new.txt, modify ignored.log
        try "staged-content\nagent-line\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "brand new\n".write(to: repo.appendingPathComponent("new.txt"), atomically: true, encoding: .utf8)
        try "secret-2\n".write(to: repo.appendingPathComponent("ignored.log"), atomically: true, encoding: .utf8)

        let afterSHA = try await service.captureWorkingTreeSnapshot(in: repo)
        #expect(afterSHA != baselineSHA)

        // Even after committing and making further edits, baseline..after stays fixed
        try runGit(["add", "-A"], in: repo)
        try runGit(["commit", "-m", "agent commit"], in: repo)
        try "later-edit\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)

        let files = try await service.treeDiffFiles(in: repo, from: baselineSHA, to: afterSHA)
        #expect(files.map(\.path) == ["a.txt", "new.txt"])
        #expect(files[0].status == .modified)
        #expect(files[0].additions == 1)
        #expect(files[0].deletions == 0)
        #expect(files[1].status == .added)
        #expect(files[1].additions == 1)
        #expect(files[1].deletions == 0)

        let rawDiff = try await service.treeFileDiff(in: repo, from: baselineSHA, to: afterSHA, path: "a.txt")
        let parsed = GitDiffParser.parseSingle(rawDiff)
        #expect(parsed != nil)
        #expect(parsed?.hunks.count == 1)
        #expect(rawDiff.contains("+agent-line"))
        #expect(!rawDiff.contains("later-edit"))
    }

    @Test("treeDiffFiles short-circuits identical trees and fails cleanly on non-git folder")
    func identicalTreesAndNonGitFolder() async throws {
        let nonGit = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: nonGit) }

        await #expect(throws: Error.self) {
            _ = try await service.captureWorkingTreeSnapshot(in: nonGit)
        }

        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }
        try initRepo(at: repo)

        let emptySHA = try await service.captureWorkingTreeSnapshot(in: repo)
        #expect(emptySHA.count == 40)
        let sameFiles = try await service.treeDiffFiles(in: repo, from: emptySHA, to: emptySHA)
        #expect(sameFiles.isEmpty)
    }

    @Test("tracks working -> blocked -> working -> done as one logical turn and preserves non-empty snapshot on 0-diff turn")
    func turnTrackerStateMachine() {
        var tracker = WorkspaceTurnDiffTracker()

        // 1. idle -> working captures baseline
        let startAction = tracker.handleStatusTransition(from: .idle, to: .working)
        #expect(startAction == .captureBaseline)
        #expect(tracker.isCapturingBaseline)

        let afterBaseline = tracker.completeBaselineCapture(treeSHA: "aaa")
        #expect(afterBaseline == .none)
        #expect(tracker.activeBaselineTreeSHA == "aaa")

        // 2. working -> needsInput (blocked) captures intermediate after without clearing baseline
        let blockedAction = tracker.handleStatusTransition(from: .working, to: .needsInput)
        #expect(blockedAction == .captureAfter(baselineTreeSHA: "aaa", finalize: false))
        #expect(tracker.activeBaselineTreeSHA == "aaa")

        // 3. needsInput -> working resumes same turn without recapturing baseline
        let resumeAction = tracker.handleStatusTransition(from: .needsInput, to: .working)
        #expect(resumeAction == .none)
        #expect(tracker.activeBaselineTreeSHA == "aaa")

        // 4. working -> done finalizes and clears active baseline
        let doneAction = tracker.handleStatusTransition(from: .working, to: .done)
        #expect(doneAction == .captureAfter(baselineTreeSHA: "aaa", finalize: true))
        #expect(tracker.activeBaselineTreeSHA == nil)

        // Apply non-empty snapshot
        let turn1 = GitTurnSnapshot(
            baselineTreeSHA: "aaa",
            afterTreeSHA: "bbb",
            files: [
                GitTurnDiffFile(path: "Sources/A.swift", status: .modified, additions: 4, deletions: 1),
                GitTurnDiffFile(path: "Sources/B.swift", status: .added, additions: 10, deletions: 0),
            ]
        )
        tracker.applyCapturedSnapshot(turn1)
        #expect(tracker.lastNonEmptySnapshot == turn1)
        #expect(tracker.lastNonEmptySnapshot?.totalAdditions == 14)
        #expect(tracker.lastNonEmptySnapshot?.totalDeletions == 1)

        // 5. Next turn produces 0 changed files -> keep turn1 intact
        #expect(tracker.handleStatusTransition(from: .done, to: .working) == .captureBaseline)
        #expect(tracker.completeBaselineCapture(treeSHA: "bbb") == .none)
        #expect(tracker.handleStatusTransition(from: .working, to: .done) == .captureAfter(baselineTreeSHA: "bbb", finalize: true))
        tracker.applyCapturedSnapshot(GitTurnSnapshot(baselineTreeSHA: "bbb", afterTreeSHA: "bbb", files: []))
        #expect(tracker.lastNonEmptySnapshot == turn1)

        // 6. Fast transition race: done arrives before baseline capture finishes
        #expect(tracker.handleStatusTransition(from: .done, to: .working) == .captureBaseline)
        #expect(tracker.handleStatusTransition(from: .working, to: .done) == .none)
        #expect(tracker.completeBaselineCapture(treeSHA: "ccc") == .captureAfter(baselineTreeSHA: "ccc", finalize: true))
        #expect(tracker.activeBaselineTreeSHA == nil)
    }

    @Test("snapshot neighbors and adjacentFile step across turn files")
    func snapshotFileNavigation() {
        let f1 = GitTurnDiffFile(path: "a.swift", status: .modified, additions: 1, deletions: 0)
        let f2 = GitTurnDiffFile(path: "b.swift", status: .added, additions: 2, deletions: 0)
        let f3 = GitTurnDiffFile(path: "c.swift", status: .deleted, additions: 0, deletions: 3)
        let snapshot = GitTurnSnapshot(baselineTreeSHA: "111", afterTreeSHA: "222", files: [f1, f2, f3])

        let n1 = snapshot.neighbors(for: "a.swift")
        #expect(n1.previous == nil)
        #expect(n1.next == f2)

        let n2 = snapshot.neighbors(for: "b.swift")
        #expect(n2.previous == f1)
        #expect(n2.next == f3)

        #expect(snapshot.adjacentFile(for: "b.swift", delta: -1) == f1)
        #expect(snapshot.adjacentFile(for: "b.swift", delta: 1) == f3)
        #expect(snapshot.adjacentFile(for: "c.swift", delta: 1) == nil)
    }

    @Test("opens and reuses turnDiff tab and skips snapshot persistence")
    func opensAndReusesTurnDiffTab() {
        let root = URL(fileURLWithPath: "/tmp/phasm-turn-tab")
        var workspace = WorkspaceContext(rootURL: root)

        let first = workspace.openTurnDiff(
            baselineTreeSHA: "1111111",
            afterTreeSHA: "2222222",
            path: "Sources/Foo.swift"
        )
        #expect(first.title == "Foo.swift (Last Turn)")
        #expect(first.kind == .turnDiff(baselineTreeSHA: "1111111", afterTreeSHA: "2222222", path: "Sources/Foo.swift"))
        #expect(first.isUnmodifiedClosable)

        let duplicate = workspace.openTurnDiff(
            baselineTreeSHA: "1111111",
            afterTreeSHA: "2222222",
            path: "Sources/Foo.swift"
        )
        #expect(duplicate.id == first.id)

        #expect(SavedTabItem(tab: first) == nil)
        let snapshot = SavedWorkspaceSnapshot(workspace: workspace)
        #expect(snapshot.mainPaneRoot.toMainPaneNode(workspaceRoot: root).allTabGroups.first?.tabs.isEmpty == true)
    }
}

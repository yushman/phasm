import Foundation
import Testing
@testable import PhasmCore

@Suite("Git Push Preview")
struct GitPushPreviewTests {
    private let service = GitService()

    private func makeTempDir(_ prefix: String = "phasm-push-preview") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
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

    private func initBareRemote(at dir: URL) throws {
        try runGit(["init", "--bare"], in: dir)
    }

    @Test("pushPreview returns unpushed commits and aggregate files for tracked branch")
    func pushPreviewTrackedBranch() async throws {
        let remoteDir = try makeTempDir("phasm-remote")
        let localDir = try makeTempDir("phasm-local")
        defer {
            try? FileManager.default.removeItem(at: remoteDir)
            try? FileManager.default.removeItem(at: localDir)
        }

        try initBareRemote(at: remoteDir)
        try initRepo(at: localDir)
        try runGit(["remote", "add", "origin", remoteDir.path], in: localDir)

        try "initial\n".write(to: localDir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try runGit(["add", "a.txt"], in: localDir)
        try runGit(["commit", "-m", "Initial commit"], in: localDir)
        try runGit(["push", "-u", "origin", "main"], in: localDir)

        // Up-to-date check
        let upToDate = try await service.pushPreview(in: localDir)
        #expect(upToDate.branch == "main")
        #expect(upToDate.remote == "origin")
        #expect(upToDate.remoteBranch == "main")
        #expect(upToDate.targetDisplayName == "origin/main")
        #expect(upToDate.hasUpstream == true)
        #expect(upToDate.baseRef == "origin/main")
        #expect(upToDate.commits.isEmpty)
        #expect(upToDate.aggregateFiles.isEmpty)

        // Add two unpushed commits
        try "initial\nline2\n".write(to: localDir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try runGit(["add", "a.txt"], in: localDir)
        try runGit(["commit", "-m", "Update a.txt"], in: localDir)

        try "new file\n".write(to: localDir.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        try runGit(["add", "b.txt"], in: localDir)
        try runGit(["commit", "-m", "Add b.txt"], in: localDir)

        let preview = try await service.pushPreview(in: localDir)
        #expect(preview.branch == "main")
        #expect(preview.targetDisplayName == "origin/main")
        #expect(preview.hasUpstream == true)
        #expect(preview.baseRef == "origin/main")
        #expect(preview.commits.count == 2)
        #expect(preview.commits[0].subject == "Add b.txt")
        #expect(preview.commits[1].subject == "Update a.txt")
        #expect(preview.aggregateFiles.count == 2)
        #expect(preview.aggregateFiles.contains(GitCommitFileChange(path: "a.txt", status: .modified)))
        #expect(preview.aggregateFiles.contains(GitCommitFileChange(path: "b.txt", status: .added)))

        let diffA = try await service.rangeFileDiff(in: localDir, baseRef: preview.baseRef, path: "a.txt")
        #expect(diffA.contains("+line2"))
        let diffB = try await service.rangeFileDiff(in: localDir, baseRef: preview.baseRef, path: "b.txt")
        #expect(diffB.contains("+new file"))
    }

    @Test("pushPreview handles new local branch without upstream")
    func pushPreviewNewBranch() async throws {
        let remoteDir = try makeTempDir("phasm-remote")
        let localDir = try makeTempDir("phasm-local")
        defer {
            try? FileManager.default.removeItem(at: remoteDir)
            try? FileManager.default.removeItem(at: localDir)
        }

        try initBareRemote(at: remoteDir)
        try initRepo(at: localDir)
        try runGit(["remote", "add", "origin", remoteDir.path], in: localDir)

        try "base\n".write(to: localDir.appendingPathComponent("base.txt"), atomically: true, encoding: .utf8)
        try runGit(["add", "base.txt"], in: localDir)
        try runGit(["commit", "-m", "Base commit"], in: localDir)
        try runGit(["push", "-u", "origin", "main"], in: localDir)

        try runGit(["switch", "-c", "feature/preview"], in: localDir)
        try "feat\n".write(to: localDir.appendingPathComponent("feat.txt"), atomically: true, encoding: .utf8)
        try runGit(["add", "feat.txt"], in: localDir)
        try runGit(["commit", "-m", "Add feature"], in: localDir)

        let preview = try await service.pushPreview(in: localDir)
        #expect(preview.branch == "feature/preview")
        #expect(preview.remote == "origin")
        #expect(preview.remoteBranch == "feature/preview")
        #expect(preview.targetDisplayName == "origin/feature/preview")
        #expect(preview.hasUpstream == false)
        #expect(preview.baseRef != nil)
        #expect(preview.commits.count == 1)
        #expect(preview.commits[0].subject == "Add feature")
        #expect(preview.aggregateFiles == [GitCommitFileChange(path: "feat.txt", status: .added)])

        let diff = try await service.rangeFileDiff(in: localDir, baseRef: preview.baseRef, path: "feat.txt")
        #expect(diff.contains("+feat"))
    }

    @Test("pushPreview and rangeFileDiff handle root commit with nil baseRef")
    func pushPreviewRootCommit() async throws {
        let remoteDir = try makeTempDir("phasm-remote")
        let localDir = try makeTempDir("phasm-local")
        defer {
            try? FileManager.default.removeItem(at: remoteDir)
            try? FileManager.default.removeItem(at: localDir)
        }

        try initBareRemote(at: remoteDir)
        try initRepo(at: localDir)
        try runGit(["remote", "add", "origin", remoteDir.path], in: localDir)

        try "hello root\n".write(to: localDir.appendingPathComponent("root.txt"), atomically: true, encoding: .utf8)
        try runGit(["add", "root.txt"], in: localDir)
        try runGit(["commit", "-m", "Root commit"], in: localDir)

        let preview = try await service.pushPreview(in: localDir)
        #expect(preview.hasUpstream == false)
        #expect(preview.baseRef == nil)
        #expect(preview.commits.count == 1)
        #expect(preview.aggregateFiles == [GitCommitFileChange(path: "root.txt", status: .added)])

        let diff = try await service.rangeFileDiff(in: localDir, baseRef: nil, path: "root.txt")
        #expect(diff.contains("+hello root"))
    }

    @Test("pushPreview rejects detached HEAD and missing remote")
    func pushPreviewErrors() async throws {
        let localDir = try makeTempDir("phasm-errors")
        defer { try? FileManager.default.removeItem(at: localDir) }

        try initRepo(at: localDir)
        try "hello\n".write(to: localDir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try runGit(["add", "a.txt"], in: localDir)
        try runGit(["commit", "-m", "Initial"], in: localDir)

        // No remote configured
        await #expect(throws: GitServiceError.invalidOutput("No Git remote is configured for this repository.")) {
            _ = try await service.pushPreview(in: localDir)
        }

        // Detached HEAD
        let headHash = try runGit(["rev-parse", "HEAD"], in: localDir).trimmingCharacters(in: .whitespacesAndNewlines)
        try runGit(["checkout", "--detach", headHash], in: localDir)

        await #expect(throws: GitServiceError.invalidOutput("Cannot push from a detached HEAD.")) {
            _ = try await service.pushPreview(in: localDir)
        }
    }

    @Test("rangeFileDiff rejects invalid baseRef")
    func rangeFileDiffRejectsInvalidBaseRef() async throws {
        let localDir = try makeTempDir("phasm-invalid-ref")
        defer { try? FileManager.default.removeItem(at: localDir) }
        try initRepo(at: localDir)

        await #expect(throws: GitServiceError.invalidOutput("Invalid base ref: --cached")) {
            _ = try await service.rangeFileDiff(in: localDir, baseRef: "--cached", path: "a.txt")
        }
    }

    @Test("openPushPreview reuses existing tab across groups and ProjectStore skips persisting it")
    func workspaceOpenPushPreviewAndSkipPersistence() {
        let root = URL(fileURLWithPath: "/tmp/phasm-push-preview-ws")
        let fileURL = root.appendingPathComponent("README.md")
        var workspace = WorkspaceContext(rootURL: root)
        let firstGroupID = workspace.activeGroupID
        let fileTab = workspace.openFile(fileURL)

        let pushTab = workspace.openPushPreview()
        #expect(pushTab.kind == .pushPreview)
        #expect(pushTab.title == "Push")
        #expect(pushTab.isUnmodifiedClosable == true)

        // Split into a second group and call openPushPreview from it — should reuse the existing tab in firstGroupID
        let secondGroupID = workspace.splitGroup(id: firstGroupID, axis: .vertical)
        #expect(workspace.activeGroupID == secondGroupID)

        let reused = workspace.openPushPreview(inGroup: secondGroupID)
        #expect(reused.id == pushTab.id)
        #expect(workspace.activeGroupID == firstGroupID)
        #expect(workspace.activeTab?.id == pushTab.id)

        // ProjectStore skips persisting pushPreview tabs
        #expect(SavedTabItem(tab: pushTab) == nil)
        let appState = AppWorkspaceState(workspaces: [workspace], activeWorkspaceID: workspace.id)
        let snapshot = PhasmProject.snapshot(
            name: "Test",
            appState: appState,
            sectionHeightRatios: [:]
        )
        let restored = snapshot.restoreAppState().appState
        let restoredTabs = restored.activeWorkspace?.mainPaneRoot.allTabGroups.flatMap(\.tabs) ?? []
        #expect(restoredTabs.count == 1)
        #expect(restoredTabs[0].id == fileTab.id)
    }
}

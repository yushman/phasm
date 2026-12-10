import Foundation
import Testing
@testable import PhasmCore

@Suite("Git Operations")
struct GitOperationsTests {
    private let service = GitService()

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-git-ops-\(UUID().uuidString)", isDirectory: true)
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

    @Test("push auto-sets upstream with -u, and fetch/pull sync with bare remote")
    func pushFetchPull() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let bareRemote = root.appendingPathComponent("remote.git", isDirectory: true)
        let repoA = root.appendingPathComponent("repo-a", isDirectory: true)
        let repoB = root.appendingPathComponent("repo-b", isDirectory: true)
        try FileManager.default.createDirectory(at: bareRemote, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repoA, withIntermediateDirectories: true)

        try runGit(["init", "--bare", "-b", "main"], in: bareRemote)
        try initRepo(at: repoA, withInitialCommit: true)
        try runGit(["remote", "add", "origin", bareRemote.path], in: repoA)

        // First push has no upstream -> should auto-set upstream via `push -u origin main`
        try await service.push(in: repoA)
        let statusAfterFirstPush = try await service.status(in: repoA)
        #expect(statusAfterFirstPush.branch.upstream == "origin/main")
        #expect(statusAfterFirstPush.branch.ahead == 0)
        #expect(statusAfterFirstPush.branch.behind == 0)

        // Clone into repoB
        try runGit(["clone", bareRemote.path, repoB.path], in: root)
        try runGit(["config", "user.name", "Phasm Test"], in: repoB)
        try runGit(["config", "user.email", "test@phasm.local"], in: repoB)

        // Commit and push from repoA (now has upstream)
        try "line2\n".write(to: repoA.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try await service.stageAll(in: repoA)
        try await service.commit(in: repoA, message: "second commit")

        let statusBeforePush = try await service.status(in: repoA)
        #expect(statusBeforePush.branch.ahead == 1)

        try await service.push(in: repoA)
        let statusAfterPush = try await service.status(in: repoA)
        #expect(statusAfterPush.branch.ahead == 0)

        // Fetch in repoB -> should see behind == 1
        try await service.fetch(in: repoB)
        let statusBBehind = try await service.status(in: repoB)
        #expect(statusBBehind.branch.behind == 1)

        // Pull in repoB -> should fast-forward and behind == 0
        try await service.pull(in: repoB)
        let statusBAfterPull = try await service.status(in: repoB)
        #expect(statusBAfterPull.branch.behind == 0)
        let contentB = try String(contentsOf: repoB.appendingPathComponent("README.md"), encoding: .utf8)
        #expect(contentB == "line2\n")
    }

    @Test("push throws clear error on detached HEAD or missing remote")
    func pushErrors() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let repo = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try initRepo(at: repo, withInitialCommit: true)

        // No remote configured
        await #expect(throws: GitServiceError.self) {
            try await service.push(in: repo)
        }

        // Detached HEAD
        let sha = try runGit(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        try runGit(["checkout", "--detach", sha], in: repo)
        await #expect(throws: GitServiceError.invalidOutput("Cannot push from a detached HEAD.")) {
            try await service.push(in: repo)
        }
    }

    @Test("createBranch creates and switches to branch, rejecting empty names")
    func createBranch() async throws {
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }
        try initRepo(at: repo, withInitialCommit: true)

        await #expect(throws: GitServiceError.invalidOutput("Branch name cannot be empty.")) {
            try await service.createBranch(in: repo, name: "   ")
        }

        try await service.createBranch(in: repo, name: "feature/git-ops")
        let status = try await service.status(in: repo)
        #expect(status.branch.head == "feature/git-ops")
        let branches = try await service.branches(in: repo)
        #expect(branches.contains("feature/git-ops"))
    }

    @Test("stageAll and unstageAll work with and without HEAD")
    func stageAndUnstageAll() async throws {
        // 1. Unborn repo (no HEAD)
        let unbornRepo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: unbornRepo) }
        try initRepo(at: unbornRepo, withInitialCommit: false)

        try "a".write(to: unbornRepo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "b".write(to: unbornRepo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)

        try await service.stageAll(in: unbornRepo)
        var unbornStatus = try await service.status(in: unbornRepo)
        #expect(unbornStatus.stagedEntries.count == 2)

        try await service.unstageAll(in: unbornRepo)
        unbornStatus = try await service.status(in: unbornRepo)
        #expect(unbornStatus.stagedEntries.isEmpty)
        #expect(unbornStatus.entries.filter(\.isUntracked).count == 2)

        // 2. Repo with HEAD
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }
        try initRepo(at: repo, withInitialCommit: true)

        try "modified\n".write(to: repo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "new\n".write(to: repo.appendingPathComponent("new.txt"), atomically: true, encoding: .utf8)

        try await service.stageAll(in: repo)
        var status = try await service.status(in: repo)
        #expect(status.stagedEntries.count == 2)
        #expect(status.entries.filter(\.isUnstaged).isEmpty)
        #expect(status.entries.filter(\.isUntracked).isEmpty)

        try await service.unstageAll(in: repo)
        status = try await service.status(in: repo)
        #expect(status.stagedEntries.isEmpty)
        #expect(status.entries.filter(\.isUnstaged).count == 1)
        #expect(status.entries.filter(\.isUntracked).count == 1)
    }

    @Test("discard reverts tracked files, deletes untracked files/dirs, and blocks path traversal")
    func discardTrackedAndUntracked() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let repo = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try initRepo(at: repo, withInitialCommit: true)

        // Tracked modification
        let readmeURL = repo.appendingPathComponent("README.md")
        try "dirty\n".write(to: readmeURL, atomically: true, encoding: .utf8)
        try await service.discard(in: repo, path: "README.md", isUntracked: false)
        #expect(try String(contentsOf: readmeURL, encoding: .utf8) == "hello\n")

        // Untracked file and directory
        let untrackedFile = repo.appendingPathComponent("temp.txt")
        try "tmp".write(to: untrackedFile, atomically: true, encoding: .utf8)
        let untrackedDir = repo.appendingPathComponent("tempdir", isDirectory: true)
        try FileManager.default.createDirectory(at: untrackedDir, withIntermediateDirectories: true)
        try "nested".write(to: untrackedDir.appendingPathComponent("inner.txt"), atomically: true, encoding: .utf8)

        try await service.discard(in: repo, path: "temp.txt", isUntracked: true)
        #expect(!FileManager.default.fileExists(atPath: untrackedFile.path))

        try await service.discard(in: repo, path: "tempdir", isUntracked: true)
        #expect(!FileManager.default.fileExists(atPath: untrackedDir.path))

        // Path traversal outside repo must be rejected
        let outsideFile = root.appendingPathComponent("outside.txt")
        try "keep".write(to: outsideFile, atomically: true, encoding: .utf8)
        await #expect(throws: GitServiceError.self) {
            try await service.discard(in: repo, path: "../outside.txt", isUntracked: true)
        }
        #expect(FileManager.default.fileExists(atPath: outsideFile.path))
    }

    @Test("stash push, list, apply, pop, and drop")
    func stashLifecycle() async throws {
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }
        try initRepo(at: repo, withInitialCommit: true)

        let readmeURL = repo.appendingPathComponent("README.md")
        let untrackedURL = repo.appendingPathComponent("untracked.txt")

        // Create first stash with message and untracked file
        try "stash-one\n".write(to: readmeURL, atomically: true, encoding: .utf8)
        try "u1".write(to: untrackedURL, atomically: true, encoding: .utf8)
        try await service.stashPush(in: repo, message: "first stash", includeUntracked: true)

        var status = try await service.status(in: repo)
        #expect(status.entries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: untrackedURL.path))

        // Create second stash
        try "stash-two\n".write(to: readmeURL, atomically: true, encoding: .utf8)
        try await service.stashPush(in: repo, message: "second stash", includeUntracked: true)

        let stashes = try await service.stashList(in: repo)
        #expect(stashes.count == 2)
        #expect(stashes[0].reference == "stash@{0}")
        #expect(stashes[0].index == 0)
        #expect(stashes[0].branch == "main")
        #expect(stashes[0].message == "second stash")
        #expect(stashes[1].reference == "stash@{1}")
        #expect(stashes[1].index == 1)
        #expect(stashes[1].message == "first stash")

        // Apply stash@{1} (keeps stash in list)
        try await service.stashApply(in: repo, reference: "stash@{1}")
        #expect(try String(contentsOf: readmeURL, encoding: .utf8) == "stash-one\n")
        #expect(FileManager.default.fileExists(atPath: untrackedURL.path))
        #expect((try await service.stashList(in: repo)).count == 2)

        // Clean working tree before drop/pop
        try await service.discard(in: repo, path: "README.md", isUntracked: false)
        try await service.discard(in: repo, path: "untracked.txt", isUntracked: true)

        // Drop stash@{1}
        try await service.stashDrop(in: repo, reference: "stash@{1}")
        let afterDrop = try await service.stashList(in: repo)
        #expect(afterDrop.count == 1)
        #expect(afterDrop[0].message == "second stash")

        // Pop latest stash
        try await service.stashPop(in: repo)
        #expect(try String(contentsOf: readmeURL, encoding: .utf8) == "stash-two\n")
        status = try await service.status(in: repo)
        #expect(!status.entries.isEmpty)
        #expect((try await service.stashList(in: repo)).isEmpty)
    }

    @Test("GitService status and diff preserve unquoted non-ASCII Cyrillic and CJK filenames")
    func nonASCIICyrillicAndCJKFilenames() async throws {
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }
        try initRepo(at: repo, withInitialCommit: true)

        let cyrillicName = "привет.txt"
        let cjkName = "日本語.txt"
        let cyrillicURL = repo.appendingPathComponent(cyrillicName)
        let cjkURL = repo.appendingPathComponent(cjkName)

        try "line1\n".write(to: cyrillicURL, atomically: true, encoding: .utf8)
        try await service.stageAll(in: repo)
        try await service.commit(in: repo, message: "add cyrillic")

        try "line1\nline2\n".write(to: cyrillicURL, atomically: true, encoding: .utf8)
        try "hello cjk\n".write(to: cjkURL, atomically: true, encoding: .utf8)

        let status = try await service.status(in: repo)
        let paths = Set(status.entries.map(\.path))
        #expect(paths.contains(cyrillicName))
        #expect(paths.contains(cjkName))

        let diffText = try await service.diff(in: repo, path: cyrillicName)
        let parsedDiff = GitDiffParser.parseSingle(diffText)
        #expect(parsedDiff?.oldPath == cyrillicName)
        #expect(parsedDiff?.newPath == cyrillicName)

        // Parsers also unquote C-escaped git paths when present
        let quotedStatusOutput = """
        # branch.head main
        ? "\\346\\227\\245\\346\\234\\254\\350\\252\\236.txt"
        1 .M N... 100644 100644 100644 abcdef1 abcdef1 "\\320\\277\\321\\200\\320\\270\\320\\262\\320\\265\\321\\202.txt"
        """
        let parsedStatus = GitStatusParser.parse(quotedStatusOutput)
        #expect(parsedStatus.entries.map(\.path) == [cjkName, cyrillicName])

        let quotedDiffOutput = """
        diff --git "a/\\320\\277\\321\\200\\320\\270\\320\\262\\320\\265\\321\\202.txt" "b/\\320\\277\\321\\200\\320\\270\\320\\262\\320\\265\\321\\202.txt"
        --- "a/\\320\\277\\321\\200\\320\\270\\320\\262\\320\\265\\321\\202.txt"
        +++ "b/\\320\\277\\321\\200\\320\\270\\320\\262\\320\\265\\321\\202.txt"
        @@ -1 +1,2 @@
         line1
        +line2
        """
        let parsedQuotedDiff = GitDiffParser.parseSingle(quotedDiffOutput)
        #expect(parsedQuotedDiff?.oldPath == cyrillicName)
        #expect(parsedQuotedDiff?.newPath == cyrillicName)
    }

    @Test("GitService rejects leading-dash branch or stash refs and discards untracked file with trailing space")
    func rejectsLeadingDashRefsAndPreservesFilenameSpacesInDiscard() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let repo = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try initRepo(at: repo, withInitialCommit: true)

        // Leading-dash branch names must be rejected before invoking git
        await #expect(throws: GitServiceError.invalidOutput("Invalid branch name: --detach")) {
            try await service.switchBranch(in: repo, name: "--detach")
        }
        await #expect(throws: GitServiceError.invalidOutput("Invalid branch name: -bad")) {
            try await service.createBranch(in: repo, name: "-bad")
        }

        // Leading-dash and invalid stash refs must be rejected before invoking git
        await #expect(throws: GitServiceError.invalidOutput("Invalid stash reference: --index")) {
            try await service.stashPop(in: repo, reference: "--index")
        }
        await #expect(throws: GitServiceError.invalidOutput("Invalid stash reference: -q")) {
            try await service.stashApply(in: repo, reference: "-q")
        }
        await #expect(throws: GitServiceError.invalidOutput("Invalid stash reference: --all")) {
            try await service.stashDrop(in: repo, reference: "--all")
        }
        await #expect(throws: GitServiceError.invalidOutput("Invalid stash reference: HEAD~1")) {
            try await service.stashDrop(in: repo, reference: "HEAD~1")
        }

        // Leading '/' path in discard must be rejected
        await #expect(throws: GitServiceError.invalidOutput("Cannot discard path outside repository: /tmp/evil.txt")) {
            try await service.discard(in: repo, path: "/tmp/evil.txt", isUntracked: true)
        }

        // Untracked file with trailing space (and leading space) must be discarded intact
        let trailingSpaceName = "notes.txt "
        let trailingSpaceURL = repo.appendingPathComponent(trailingSpaceName)
        try "trailing".write(to: trailingSpaceURL, atomically: true, encoding: .utf8)
        #expect(FileManager.default.fileExists(atPath: trailingSpaceURL.path))

        try await service.discard(in: repo, path: trailingSpaceName, isUntracked: true)
        #expect(!FileManager.default.fileExists(atPath: trailingSpaceURL.path))

        let leadingSpaceName = " leading.txt"
        let leadingSpaceURL = repo.appendingPathComponent(leadingSpaceName)
        try "leading".write(to: leadingSpaceURL, atomically: true, encoding: .utf8)
        #expect(FileManager.default.fileExists(atPath: leadingSpaceURL.path))

        try await service.discard(in: repo, path: leadingSpaceName, isUntracked: true)
        #expect(!FileManager.default.fileExists(atPath: leadingSpaceURL.path))
    }

    @Test("GitService.applyPatch throws commandFailed without SIGPIPE crash when git exits early on large stdin")
    func applyPatchEarlyExitLargeStdinDoesNotCrashWithSIGPIPE() async throws {
        let nonGitDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: nonGitDir) }

        let largePatch = String(repeating: "+aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n", count: 16_384)
        #expect(largePatch.utf8.count > 256 * 1024)

        do {
            try await service.applyPatch(in: nonGitDir, patch: largePatch, cached: true)
            Issue.record("Expected GitServiceError.commandFailed when running git apply --cached in a non-git directory")
        } catch let error as GitServiceError {
            guard case .commandFailed(_, let exitCode, _, _) = error else {
                Issue.record("Expected GitServiceError.commandFailed, got \(error)")
                return
            }
            #expect(exitCode != 0)
        }
    }

    @Test("GitErrorDiagnostics detects SSH auth, host key, HTTPS prompt errors, and returns nil for normal errors")
    func errorDiagnosticsHints() {
        let sshExpected = "SSH authentication failed (your key may require a passphrase or isn't loaded in ssh-agent). Run `ssh-add --apple-use-keychain` in Terminal and retry."
        let hostKeyExpected = "SSH host key is not trusted yet. Connect once via SSH in Terminal to verify and add the host key."
        let httpsExpected = "Git credentials could not be prompted in non-interactive mode. Configure a credential helper (e.g. osxkeychain) or run the command in Terminal."

        #expect(GitErrorDiagnostics.hint(stderr: "git@github.com: Permission denied (publickey).") == sshExpected)
        #expect(GitErrorDiagnostics.hint(stderr: "ssh_askpass: exec(/usr/X11R6/bin/ssh-askpass): No such file") == sshExpected)
        #expect(GitErrorDiagnostics.hint(stderr: "Enter passphrase for key '/Users/me/.ssh/id_ed25519':") == sshExpected)
        #expect(GitErrorDiagnostics.hint(stderr: "sign_and_send_pubkey: signing failed for ED25519") == sshExpected)
        #expect(GitErrorDiagnostics.hint(stderr: "Load key \"/Users/me/.ssh/id_rsa\": invalid format") == sshExpected)
        #expect(GitErrorDiagnostics.hint(stderr: "fatal: Could not read from remote repository.\nSSH authentication failed.") == sshExpected)

        #expect(GitErrorDiagnostics.hint(stderr: "Host key verification failed.\nfatal: Could not read from remote repository.") == hostKeyExpected)

        #expect(GitErrorDiagnostics.hint(stderr: "fatal: could not read Username for 'https://github.com': terminal prompts disabled") == httpsExpected)
        #expect(GitErrorDiagnostics.hint(stderr: "fatal: could not read Username for 'https://example.com': Device not configured") == httpsExpected)

        #expect(GitErrorDiagnostics.hint(stderr: "error: pathspec 'missing.txt' did not match any file(s) known to git") == nil)
        #expect(GitErrorDiagnostics.hint(stderr: "fatal: Could not read from remote repository.") == nil)
    }

    @Test("GitServiceError.commandFailed formats command, exit code, stderr, stdout, and diagnostic hint")
    func commandFailedErrorDescriptionFormatting() {
        let errWithHint = GitServiceError.commandFailed(
            arguments: ["push", "origin", "main"],
            exitCode: 128,
            stderr: "git@github.com: Permission denied (publickey).\n",
            stdout: "Everything up-to-date\n"
        )
        let desc = errWithHint.errorDescription ?? ""
        #expect(desc.contains("git push origin main failed (exit 128)"))
        #expect(desc.contains("Permission denied (publickey)."))
        #expect(desc.contains("Everything up-to-date"))
        #expect(desc.contains("Hint: SSH authentication failed"))

        let errDuplicateOutput = GitServiceError.commandFailed(
            arguments: ["commit", "-m", "test"],
            exitCode: 1,
            stderr: "nothing to commit",
            stdout: "nothing to commit"
        )
        let dupDesc = errDuplicateOutput.errorDescription ?? ""
        #expect(dupDesc.contains("git commit -m test failed (exit 1)"))
        #expect(dupDesc.components(separatedBy: "nothing to commit").count == 2)
        #expect(!dupDesc.contains("Hint:"))
    }

    @Test("GitService onCommandExecuted logs user mutations on success and failure, and skips background queries")
    func commandLoggingHook() async throws {
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }
        try initRepo(at: repo, withInitialCommit: true)

        final class LogBox: @unchecked Sendable {
            private let lock = NSLock()
            private var entries: [GitCommandLogEntry] = []

            func append(_ entry: GitCommandLogEntry) {
                lock.lock()
                entries.append(entry)
                lock.unlock()
            }

            func snapshot() -> [GitCommandLogEntry] {
                lock.lock()
                defer { lock.unlock() }
                return entries
            }
        }

        let logBox = LogBox()
        let loggedService = GitService { entry in
            logBox.append(entry)
        }

        // Background queries should not emit log entries
        _ = try await loggedService.status(in: repo)
        _ = try await loggedService.branches(in: repo)
        _ = try await loggedService.stashList(in: repo)
        #expect(logBox.snapshot().isEmpty)

        // Successful mutation should emit log entry with exitCode 0
        try "updated\n".write(to: repo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try await loggedService.stageAll(in: repo)
        try await loggedService.commit(in: repo, message: "log test")

        var entries = logBox.snapshot()
        #expect(entries.count == 2)
        #expect(entries[0].commandLine == "git add -A")
        #expect(entries[0].exitCode == 0)
        #expect(entries[1].commandLine == "git commit -m log test")
        #expect(entries[1].exitCode == 0)

        // Failed mutation should also emit log entry with non-zero exitCode
        await #expect(throws: GitServiceError.self) {
            try await loggedService.switchBranch(in: repo, name: "nonexistent-branch-xyz")
        }

        entries = logBox.snapshot()
        #expect(entries.count == 3)
        #expect(entries[2].commandLine == "git switch nonexistent-branch-xyz")
        #expect(entries[2].exitCode != 0)
        #expect(!entries[2].stderr.isEmpty)
    }

    @Test("commit with amend replaces message or preserves it with --no-edit without adding commits")
    func commitAmend() async throws {
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }
        try initRepo(at: repo, withInitialCommit: true)

        let readmeURL = repo.appendingPathComponent("README.md")
        try "v1\n".write(to: readmeURL, atomically: true, encoding: .utf8)
        try await service.stageAll(in: repo)
        try await service.commit(in: repo, message: "original message")

        let countBefore = try runGit(["rev-list", "--count", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(countBefore == "2")

        // Message-only amend with a new message
        try await service.commit(in: repo, message: "amended message", amend: true)
        let countAfterRename = try runGit(["rev-list", "--count", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        let subjectAfterRename = try runGit(["log", "-1", "--format=%s"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(countAfterRename == "2")
        #expect(subjectAfterRename == "amended message")

        // Fold staged changes with empty message (--no-edit)
        try "v2\n".write(to: readmeURL, atomically: true, encoding: .utf8)
        try await service.stageAll(in: repo)
        try await service.commit(in: repo, message: "   ", amend: true)

        let countAfterNoEdit = try runGit(["rev-list", "--count", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        let subjectAfterNoEdit = try runGit(["log", "-1", "--format=%s"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        let committedContent = try runGit(["show", "HEAD:README.md"], in: repo)
        #expect(countAfterNoEdit == "2")
        #expect(subjectAfterNoEdit == "amended message")
        #expect(committedContent == "v2\n")
    }

    @Test("push with forceWithLease succeeds after amending an already-pushed commit")
    func forcePushWithLeaseAfterAmend() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let bareRemote = root.appendingPathComponent("remote.git", isDirectory: true)
        let repo = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: bareRemote, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)

        try runGit(["init", "--bare", "-b", "main"], in: bareRemote)
        try initRepo(at: repo, withInitialCommit: true)
        try runGit(["remote", "add", "origin", bareRemote.path], in: repo)

        // Initial push establishes upstream
        try await service.push(in: repo)

        // Amend pushed commit
        try "amended\n".write(to: repo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try await service.stageAll(in: repo)
        try await service.commit(in: repo, message: "amended initial", amend: true)

        // Regular push must fail due to non-fast-forward
        await #expect(throws: GitServiceError.self) {
            try await service.push(in: repo)
        }

        // Force push with lease must succeed and update remote HEAD
        try await service.push(in: repo, forceWithLease: true)
        let localHead = try runGit(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        let remoteHead = try runGit(["rev-parse", "refs/heads/main"], in: bareRemote).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(localHead == remoteHead)
    }

    @Test("createBranch from base, updateBranch fast-forwards non-current and current branch, renameBranch, and deleteBranch")
    func branchSubmenuOperations() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let bareRemote = root.appendingPathComponent("remote.git", isDirectory: true)
        let repoA = root.appendingPathComponent("repo-a", isDirectory: true)
        let repoB = root.appendingPathComponent("repo-b", isDirectory: true)
        try FileManager.default.createDirectory(at: bareRemote, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repoA, withIntermediateDirectories: true)

        try runGit(["init", "--bare", "-b", "main"], in: bareRemote)
        try initRepo(at: repoA, withInitialCommit: true)
        try runGit(["remote", "add", "origin", bareRemote.path], in: repoA)
        try await service.push(in: repoA)

        // Clone into repoB and create a feature branch with its own commit
        try runGit(["clone", bareRemote.path, repoB.path], in: root)
        try runGit(["config", "user.name", "Phasm Test"], in: repoB)
        try runGit(["config", "user.email", "test@phasm.local"], in: repoB)

        let baseMainSHA = try runGit(["rev-parse", "main"], in: repoB).trimmingCharacters(in: .whitespacesAndNewlines)
        try await service.createBranch(in: repoB, name: "feature/a")
        try "feature-a\n".write(to: repoB.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try await service.stageAll(in: repoB)
        try await service.commit(in: repoB, message: "feature a commit")

        // 1. createBranch(from:) while on feature/a creates branch from main, not HEAD
        try await service.createBranch(in: repoB, name: "feature/from-main", from: "main")
        let fromMainStatus = try await service.status(in: repoB)
        #expect(fromMainStatus.branch.head == "feature/from-main")
        let fromMainSHA = try runGit(["rev-parse", "HEAD"], in: repoB).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(fromMainSHA == baseMainSHA)

        // Validation rejects leading-dash base branch
        await #expect(throws: GitServiceError.invalidOutput("Invalid branch name: --bad")) {
            try await service.createBranch(in: repoB, name: "ok-name", from: "--bad")
        }

        // 2. Push a new commit to main from repoA, then updateBranch("main") in repoB without checking out main
        try "updated-main\n".write(to: repoA.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try await service.stageAll(in: repoA)
        try await service.commit(in: repoA, message: "main advance 1")
        try await service.push(in: repoA)
        let newMainSHA = try runGit(["rev-parse", "HEAD"], in: repoA).trimmingCharacters(in: .whitespacesAndNewlines)

        try await service.updateBranch(in: repoB, name: "main")
        let repoBHeadAfterUpdate = try await service.status(in: repoB).branch.head
        #expect(repoBHeadAfterUpdate == "feature/from-main")
        let repoBMainSHA = try runGit(["rev-parse", "main"], in: repoB).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(repoBMainSHA == newMainSHA)

        // Missing upstream throws clear invalidOutput error
        await #expect(throws: GitServiceError.invalidOutput("Branch 'feature/a' has no upstream configured.")) {
            try await service.updateBranch(in: repoB, name: "feature/a")
        }

        // Current branch updateBranch fast-forwards via pull --ff-only
        try await service.switchBranch(in: repoB, name: "main")
        try "updated-main-2\n".write(to: repoA.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try await service.stageAll(in: repoA)
        try await service.commit(in: repoA, message: "main advance 2")
        try await service.push(in: repoA)
        let newerMainSHA = try runGit(["rev-parse", "HEAD"], in: repoA).trimmingCharacters(in: .whitespacesAndNewlines)

        try await service.updateBranch(in: repoB, name: "main")
        let repoBMainAfterPull = try runGit(["rev-parse", "main"], in: repoB).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(repoBMainAfterPull == newerMainSHA)

        // 3. renameBranch renames a non-current branch and validates names
        await #expect(throws: GitServiceError.invalidOutput("Invalid branch name: -bad")) {
            try await service.renameBranch(in: repoB, from: "feature/from-main", to: "-bad")
        }
        try await service.renameBranch(in: repoB, from: "feature/from-main", to: "feature/renamed")
        var branches = try await service.branches(in: repoB)
        #expect(!branches.contains("feature/from-main"))
        #expect(branches.contains("feature/renamed"))

        // 4. deleteBranch deletes a merged non-current branch, rejects unmerged with git error, and validates names
        await #expect(throws: GitServiceError.invalidOutput("Branch name cannot be empty.")) {
            try await service.deleteBranch(in: repoB, name: "  ")
        }
        try await service.deleteBranch(in: repoB, name: "feature/renamed")
        branches = try await service.branches(in: repoB)
        #expect(!branches.contains("feature/renamed"))

        // Unmerged branch fails with commandFailed (git branch -d, no silent -D)
        await #expect(throws: GitServiceError.self) {
            try await service.deleteBranch(in: repoB, name: "feature/a")
        }
        branches = try await service.branches(in: repoB)
        #expect(branches.contains("feature/a"))
    }

    @Test("GitFileTreeBuilder filters paths case-insensitively and compacts single-child directories with collapse support")
    func fileTreeBuilderFilterCompactAndCollapse() {
        let entries: [GitStatusEntry] = [
            GitStatusEntry(path: "Sources/PhasmApp/LeftSidebarViewController.swift", unstagedStatus: .modified),
            GitStatusEntry(path: "Sources/PhasmApp/AppMain.swift", unstagedStatus: .modified),
            GitStatusEntry(path: "Sources/PhasmCore/Git/GitService.swift", unstagedStatus: .modified),
            GitStatusEntry(path: "README.md", unstagedStatus: .modified),
        ]

        // Filter is case-insensitive and ignores whitespace-only queries
        #expect(GitFileTreeBuilder.filter(entries, query: "   ").count == 4)
        let filtered = GitFileTreeBuilder.filter(entries, query: "phasmcore")
        #expect(filtered.map(\.path) == ["Sources/PhasmCore/Git/GitService.swift"])

        // Compact single-child chain when only one nested branch exists
        let compactedFiltered = GitFileTreeBuilder.buildRows(from: filtered, sectionKey: "changes")
        #expect(compactedFiltered == [
            .directory(
                key: "changes::Sources/PhasmCore/Git",
                displayName: "Sources/PhasmCore/Git",
                fullPath: "Sources/PhasmCore/Git",
                depth: 0,
                fileCount: 1,
                isCollapsed: false
            ),
            .file(
                entry: entries[2],
                displayName: "GitService.swift",
                depth: 1
            ),
        ])

        // Full tree: Sources has two children (PhasmApp and PhasmCore/Git), plus root-level README.md
        let expanded = GitFileTreeBuilder.buildRows(from: entries, sectionKey: "changes")
        #expect(expanded == [
            .directory(key: "changes::Sources", displayName: "Sources", fullPath: "Sources", depth: 0, fileCount: 3, isCollapsed: false),
            .directory(key: "changes::Sources/PhasmApp", displayName: "PhasmApp", fullPath: "Sources/PhasmApp", depth: 1, fileCount: 2, isCollapsed: false),
            .file(entry: entries[1], displayName: "AppMain.swift", depth: 2),
            .file(entry: entries[0], displayName: "LeftSidebarViewController.swift", depth: 2),
            .directory(key: "changes::Sources/PhasmCore/Git", displayName: "PhasmCore/Git", fullPath: "Sources/PhasmCore/Git", depth: 1, fileCount: 1, isCollapsed: false),
            .file(entry: entries[2], displayName: "GitService.swift", depth: 2),
            .file(entry: entries[3], displayName: "README.md", depth: 0),
        ])

        // Collapsing Sources/PhasmApp hides its children while keeping sibling PhasmCore/Git expanded
        let collapsed = GitFileTreeBuilder.buildRows(
            from: entries,
            sectionKey: "changes",
            collapsedDirectoryKeys: ["changes::Sources/PhasmApp"]
        )
        #expect(collapsed == [
            .directory(key: "changes::Sources", displayName: "Sources", fullPath: "Sources", depth: 0, fileCount: 3, isCollapsed: false),
            .directory(key: "changes::Sources/PhasmApp", displayName: "PhasmApp", fullPath: "Sources/PhasmApp", depth: 1, fileCount: 2, isCollapsed: true),
            .directory(key: "changes::Sources/PhasmCore/Git", displayName: "PhasmCore/Git", fullPath: "Sources/PhasmCore/Git", depth: 1, fileCount: 1, isCollapsed: false),
            .file(entry: entries[2], displayName: "GitService.swift", depth: 2),
            .file(entry: entries[3], displayName: "README.md", depth: 0),
        ])

        // Collapse keys are scoped per sectionKey
        let stagedRows = GitFileTreeBuilder.buildRows(
            from: entries,
            sectionKey: "staged",
            collapsedDirectoryKeys: ["changes::Sources/PhasmApp"]
        )
        #expect(stagedRows.contains(.file(entry: entries[0], displayName: "LeftSidebarViewController.swift", depth: 2)))
    }

    @Test("remoteBranches and recentBranches handle remotes, symbolic HEAD, unborn, detached, and missing-remote repos")
    func remoteAndRecentBranches() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. Unborn repo with no remotes
        let unbornRepo = root.appendingPathComponent("unborn", isDirectory: true)
        try FileManager.default.createDirectory(at: unbornRepo, withIntermediateDirectories: true)
        try initRepo(at: unbornRepo, withInitialCommit: false)

        #expect(try await service.remoteBranches(in: unbornRepo).isEmpty)
        #expect(try await service.recentBranches(in: unbornRepo).isEmpty)

        // 2. Repo with commits, bare remote, multiple branches, and symbolic origin/HEAD
        let bareRemote = root.appendingPathComponent("remote.git", isDirectory: true)
        let repoA = root.appendingPathComponent("repo-a", isDirectory: true)
        let repoB = root.appendingPathComponent("repo-b", isDirectory: true)
        try FileManager.default.createDirectory(at: bareRemote, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repoA, withIntermediateDirectories: true)

        try runGit(["init", "--bare", "-b", "main"], in: bareRemote)
        try initRepo(at: repoA, withInitialCommit: true)
        try runGit(["remote", "add", "origin", bareRemote.path], in: repoA)
        try await service.push(in: repoA)

        // Create and push a remote-only feature branch from repoA
        try await service.createBranch(in: repoA, name: "feature/remote-only")
        try "remote-feature\n".write(to: repoA.appendingPathComponent("rf.txt"), atomically: true, encoding: .utf8)
        try await service.stageAll(in: repoA)
        try await service.commit(in: repoA, message: "remote feature commit")
        try await service.push(in: repoA)

        // Clone into repoB so refs/remotes/origin/HEAD symbolic ref exists
        try runGit(["clone", bareRemote.path, repoB.path], in: root)
        try runGit(["config", "user.name", "Phasm Test"], in: repoB)
        try runGit(["config", "user.email", "test@phasm.local"], in: repoB)

        let remotes = try await service.remoteBranches(in: repoB)
        #expect(remotes.contains("origin/main"))
        #expect(remotes.contains("origin/feature/remote-only"))
        #expect(!remotes.contains("origin/HEAD"))
        #expect(!remotes.contains("origin"))

        // Create extra local branches to verify recentBranches limit & ordering
        for i in 1...6 {
            try await service.createBranch(in: repoB, name: "local/b\(i)", from: "main")
            try "content \(i)\n".write(to: repoB.appendingPathComponent("b\(i).txt"), atomically: true, encoding: .utf8)
            try await service.stageAll(in: repoB)
            try await service.commit(in: repoB, message: "commit b\(i)")
        }

        let recentDefault = try await service.recentBranches(in: repoB)
        #expect(recentDefault.count == 5)
        let recentTop2 = try await service.recentBranches(in: repoB, limit: 2)
        #expect(recentTop2.count == 2)
        #expect(try await service.recentBranches(in: repoB, limit: 0).isEmpty)

        // Works in detached HEAD state as well
        let headSHA = try runGit(["rev-parse", "HEAD"], in: repoB).trimmingCharacters(in: .whitespacesAndNewlines)
        try runGit(["switch", "--detach", headSHA], in: repoB)
        #expect(try await service.recentBranches(in: repoB, limit: 3).count == 3)
        #expect(try await service.remoteBranches(in: repoB).contains("origin/feature/remote-only"))
    }

    @Test("checkoutRemoteBranch, mergeBranch, checkoutCommit, cherryPick, and revertCommit execute, validate refs, and log mutations")
    func branchAndCommitMutationOperations() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        final class LogBox: @unchecked Sendable {
            private let lock = NSLock()
            private var entries: [GitCommandLogEntry] = []

            func append(_ entry: GitCommandLogEntry) {
                lock.lock()
                entries.append(entry)
                lock.unlock()
            }

            func snapshot() -> [GitCommandLogEntry] {
                lock.lock()
                defer { lock.unlock() }
                return entries
            }
        }

        let logBox = LogBox()
        let loggedService = GitService { entry in
            logBox.append(entry)
        }

        let bareRemote = root.appendingPathComponent("remote.git", isDirectory: true)
        let repoA = root.appendingPathComponent("repo-a", isDirectory: true)
        let repoB = root.appendingPathComponent("repo-b", isDirectory: true)
        try FileManager.default.createDirectory(at: bareRemote, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repoA, withIntermediateDirectories: true)

        try runGit(["init", "--bare", "-b", "main"], in: bareRemote)
        try initRepo(at: repoA, withInitialCommit: true)
        try runGit(["remote", "add", "origin", bareRemote.path], in: repoA)
        try await service.push(in: repoA)

        // Create a remote branch on repoA
        try await service.createBranch(in: repoA, name: "feature/track-me")
        try "tracked\n".write(to: repoA.appendingPathComponent("tracked.txt"), atomically: true, encoding: .utf8)
        try await service.stageAll(in: repoA)
        try await service.commit(in: repoA, message: "tracked commit")
        try await service.push(in: repoA)

        // Clone into repoB
        try runGit(["clone", bareRemote.path, repoB.path], in: root)
        try runGit(["config", "user.name", "Phasm Test"], in: repoB)
        try runGit(["config", "user.email", "test@phasm.local"], in: repoB)

        // Validation: reject leading-dash inputs before invoking git
        await #expect(throws: GitServiceError.invalidOutput("Invalid branch name: --bad")) {
            try await loggedService.checkoutRemoteBranch(in: repoB, remoteBranch: "--bad")
        }
        await #expect(throws: GitServiceError.invalidOutput("Invalid remote branch name: main")) {
            try await loggedService.checkoutRemoteBranch(in: repoB, remoteBranch: "main")
        }
        await #expect(throws: GitServiceError.invalidOutput("Invalid branch name: --abort")) {
            try await loggedService.mergeBranch(in: repoB, name: "--abort")
        }
        await #expect(throws: GitServiceError.invalidOutput("Invalid commit hash: --detach")) {
            try await loggedService.checkoutCommit(in: repoB, hash: "--detach")
        }
        await #expect(throws: GitServiceError.invalidOutput("Invalid commit hash: --abort")) {
            try await loggedService.cherryPick(in: repoB, hash: "--abort")
        }
        await #expect(throws: GitServiceError.invalidOutput("Invalid commit hash: --no-commit")) {
            try await loggedService.revertCommit(in: repoB, hash: "--no-commit")
        }
        #expect(logBox.snapshot().isEmpty)

        // 1. checkoutRemoteBranch creates tracking local branch
        try await loggedService.checkoutRemoteBranch(in: repoB, remoteBranch: "origin/feature/track-me")
        let trackedStatus = try await loggedService.status(in: repoB)
        #expect(trackedStatus.branch.head == "feature/track-me")
        #expect(trackedStatus.branch.upstream == "origin/feature/track-me")

        // Checking out a remote branch whose local branch already exists switches cleanly
        try await loggedService.checkoutRemoteBranch(in: repoB, remoteBranch: "origin/main")
        #expect((try await loggedService.status(in: repoB)).branch.head == "main")

        // 2. mergeBranch merges feature branch into main (non-ff merge with --no-edit)
        try "main-change\n".write(to: repoB.appendingPathComponent("main-only.txt"), atomically: true, encoding: .utf8)
        try await service.stageAll(in: repoB)
        try await service.commit(in: repoB, message: "main commit")

        try await loggedService.mergeBranch(in: repoB, name: "feature/track-me")
        #expect(FileManager.default.fileExists(atPath: repoB.appendingPathComponent("tracked.txt").path))

        // 3. cherryPick applies a commit from another branch onto main
        try await service.createBranch(in: repoB, name: "side-branch")
        try "cherry\n".write(to: repoB.appendingPathComponent("cherry.txt"), atomically: true, encoding: .utf8)
        try await service.stageAll(in: repoB)
        try await service.commit(in: repoB, message: "cherry commit")
        let cherryHash = try runGit(["rev-parse", "HEAD"], in: repoB).trimmingCharacters(in: .whitespacesAndNewlines)

        try await service.switchBranch(in: repoB, name: "main")
        #expect(!FileManager.default.fileExists(atPath: repoB.appendingPathComponent("cherry.txt").path))
        try await loggedService.cherryPick(in: repoB, hash: cherryHash)
        #expect(FileManager.default.fileExists(atPath: repoB.appendingPathComponent("cherry.txt").path))
        let cherryPickedHead = try runGit(["rev-parse", "HEAD"], in: repoB).trimmingCharacters(in: .whitespacesAndNewlines)

        // 4. revertCommit reverts using --no-edit and removes the file
        try await loggedService.revertCommit(in: repoB, hash: cherryPickedHead)
        #expect(!FileManager.default.fileExists(atPath: repoB.appendingPathComponent("cherry.txt").path))
        let revertSubject = try runGit(["log", "-1", "--format=%s"], in: repoB).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(revertSubject.contains("Revert"))

        // 5. checkoutCommit detaches HEAD at the target commit
        let initialHash = try runGit(["rev-list", "--max-parents=0", "HEAD"], in: repoB).trimmingCharacters(in: .whitespacesAndNewlines)
        try await loggedService.checkoutCommit(in: repoB, hash: initialHash)
        let detachedStatus = try await loggedService.status(in: repoB)
        #expect(detachedStatus.branch.isDetached)
        let currentSHA = try runGit(["rev-parse", "HEAD"], in: repoB).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(currentSHA == initialHash)

        // Verify all 5 mutation operations logged via onCommandExecuted
        let loggedCommands = logBox.snapshot().map(\.commandLine)
        #expect(loggedCommands.contains { $0.contains("switch --track origin/feature/track-me") })
        #expect(loggedCommands.contains { $0.contains("merge") && $0.contains("feature/track-me") })
        #expect(loggedCommands.contains { $0.contains("cherry-pick \(cherryHash)") })
        #expect(loggedCommands.contains { $0.contains("revert --no-edit \(cherryPickedHead)") })
        #expect(loggedCommands.contains { $0.contains("switch --detach \(initialHash)") })
    }

    @Test("isUntracked distinguishes untracked, tracked, and gitignored files")
    func isUntrackedDetection() async throws {
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }

        try initRepo(at: repo, withInitialCommit: true)
        try "*.ignored\n".write(to: repo.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try "new file\n".write(to: repo.appendingPathComponent("untracked.txt"), atomically: true, encoding: .utf8)
        try "secret\n".write(to: repo.appendingPathComponent("skip.ignored"), atomically: true, encoding: .utf8)

        #expect(try await service.isUntracked(in: repo, path: "untracked.txt") == true)
        #expect(try await service.isUntracked(in: repo, path: "README.md") == false)
        #expect(try await service.isUntracked(in: repo, path: "skip.ignored") == false)
        #expect(try await service.isUntracked(in: repo, path: "") == false)
    }

    @Test("read-only status succeeds even when .git/index.lock already exists")
    func readOnlyStatusIgnoresExistingIndexLock() async throws {
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }

        try initRepo(at: repo, withInitialCommit: true)
        try "dirty\n".write(to: repo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)

        let lockURL = repo.appendingPathComponent(".git/index.lock")
        try "locked".write(to: lockURL, atomically: true, encoding: .utf8)

        let status = try await service.status(in: repo)
        #expect(status.branch.head == "main")
        #expect(status.entries.contains { $0.path == "README.md" })
        #expect(FileManager.default.fileExists(atPath: lockURL.path))
    }

    @Test("Task cancellation terminates a long-running git process promptly")
    func taskCancellationTerminatesLongRunningGitProcess() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fakeGit = dir.appendingPathComponent("fake-git.sh")
        let script = """
        #!/bin/sh
        exec /bin/sleep 30
        """
        try script.write(to: fakeGit, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeGit.path)

        let slowService = GitService(gitExecutableURL: fakeGit)
        let start = Date()
        let task = Task {
            try await slowService.status(in: dir)
        }

        try await Task.sleep(nanoseconds: 150_000_000)
        task.cancel()

        do {
            _ = try await task.value
            Issue.record("Expected CancellationError when cancelling a running git task")
        } catch is CancellationError {
            let elapsed = Date().timeIntervalSince(start)
            #expect(elapsed < 3.0)
        } catch {
            Issue.record("Expected CancellationError, got \(error)")
        }
    }
}

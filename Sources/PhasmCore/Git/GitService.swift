import Darwin
import Foundation

public enum GitServiceError: Error, LocalizedError, Sendable, Equatable {
    case commandFailed(arguments: [String], exitCode: Int32, stderr: String, stdout: String = "")
    case timedOut(arguments: [String], timeout: TimeInterval)
    case invalidOutput(String)
    case emptyCommitMessage

    public var errorDescription: String? {
        switch self {
        case .commandFailed(let arguments, let exitCode, let stderr, let stdout):
            let command = "git \(arguments.joined(separator: " "))"
            let trimmedStderr = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedStdout = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            var parts: [String] = ["\(command) failed (exit \(exitCode))"]
            if !trimmedStderr.isEmpty {
                parts.append(trimmedStderr)
            }
            if !trimmedStdout.isEmpty && trimmedStdout != trimmedStderr {
                parts.append(trimmedStdout)
            }
            if let hint = GitErrorDiagnostics.hint(stderr: stderr, stdout: stdout) {
                parts.append("Hint: \(hint)")
            }
            return parts.joined(separator: "\n\n")
        case .timedOut(let arguments, let timeout):
            let command = "git \(arguments.joined(separator: " "))"
            return "\(command) timed out after \(Int(timeout.rounded()))s."
        case .invalidOutput(let message):
            return message
        case .emptyCommitMessage:
            return "Commit message cannot be empty."
        }
    }
}

public actor GitService {
    private static let readOnlyTimeout: TimeInterval = 15
    private static let mutationTimeout: TimeInterval = 30
    private static let networkTimeout: TimeInterval = 120

    public let gitExecutableURL: URL
    private let onCommandExecuted: (@Sendable (GitCommandLogEntry) -> Void)?

    public init(
        gitExecutableURL: URL = URL(fileURLWithPath: "/usr/bin/git"),
        onCommandExecuted: (@Sendable (GitCommandLogEntry) -> Void)? = nil
    ) {
        self.gitExecutableURL = gitExecutableURL
        self.onCommandExecuted = onCommandExecuted
    }

    public func status(in repoURL: URL) async throws -> GitRepositoryStatus {
        let result = try await runGit(["status", "--porcelain=v2", "--branch", "-uall"], in: repoURL)
        return GitStatusParser.parse(result.stdout)
    }

    public func isUntracked(in rootURL: URL, path: String) async throws -> Bool {
        guard !path.isEmpty else { return false }
        let result = try await runGit(
            ["ls-files", "--others", "--exclude-standard", "--", path],
            in: rootURL
        )
        return !result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func diff(
        in repoURL: URL,
        path: String? = nil,
        staged: Bool = false
    ) async throws -> String {
        var args = ["diff", "--no-color"]
        if staged {
            args.append("--cached")
        }
        if let path {
            args.append("--")
            args.append(path)
        }
        let result = try await runGit(args, in: repoURL)
        return result.stdout
    }

    public func untrackedDiff(in repoURL: URL, path: String) async throws -> String {
        let result = try await runGit(
            ["diff", "--no-index", "--no-color", "--", "/dev/null", path],
            in: repoURL,
            acceptedExitCodes: [0, 1]
        )
        return result.stdout
    }

    public func diffFiles(
        left: URL,
        right: URL,
        in workingDirectory: URL? = nil
    ) async throws -> String {
        let leftURL = left.standardizedFileURL
        let rightURL = right.standardizedFileURL
        let fm = FileManager.default
        for url in [leftURL, rightURL] {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                throw GitServiceError.invalidOutput("File not found: \(url.lastPathComponent)")
            }
            guard !isDirectory.boolValue else {
                throw GitServiceError.invalidOutput("Cannot compare directory: \(url.lastPathComponent)")
            }
            guard fm.isReadableFile(atPath: url.path) else {
                throw GitServiceError.invalidOutput("File is not readable: \(url.lastPathComponent)")
            }
        }
        let candidateDir = (workingDirectory ?? leftURL.deletingLastPathComponent()).standardizedFileURL
        var isDir: ObjCBool = false
        let cwd = fm.fileExists(atPath: candidateDir.path, isDirectory: &isDir) && isDir.boolValue
            ? candidateDir
            : fm.temporaryDirectory
        let result = try await runGit(
            ["diff", "--no-index", "--no-color", "--", leftURL.path, rightURL.path],
            in: cwd,
            acceptedExitCodes: [0, 1]
        )
        return result.stdout
    }

    public func diffAgainstHead(in repoURL: URL, path: String) async -> String? {
        guard let result = try? await runGit(["diff", "--no-color", "HEAD", "--", path], in: repoURL) else {
            return nil
        }
        return result.stdout.isEmpty ? nil : result.stdout
    }

    public func stage(in repoURL: URL, path: String) async throws {
        _ = try await runGit(["add", "--", path], in: repoURL, logOutput: true, readOnly: false)
    }

    public func stage(in repoURL: URL, paths: [String]) async throws {
        let uniquePaths = Self.deduplicatedNonEmptyPaths(paths)
        guard !uniquePaths.isEmpty else { return }
        _ = try await runGit(["add", "--"] + uniquePaths, in: repoURL, logOutput: true, readOnly: false)
    }

    public func stageAll(in repoURL: URL) async throws {
        _ = try await runGit(["add", "-A"], in: repoURL, logOutput: true, readOnly: false)
    }

    public func unstage(in repoURL: URL, path: String) async throws {
        let headExists = (try? await runGit(["rev-parse", "--verify", "HEAD"], in: repoURL)) != nil
        if headExists {
            _ = try await runGit(["restore", "--staged", "--", path], in: repoURL, logOutput: true, readOnly: false)
        } else {
            _ = try await runGit(["rm", "--cached", "-q", "--", path], in: repoURL, logOutput: true, readOnly: false)
        }
    }

    public func unstage(in repoURL: URL, paths: [String]) async throws {
        let uniquePaths = Self.deduplicatedNonEmptyPaths(paths)
        guard !uniquePaths.isEmpty else { return }
        let headExists = (try? await runGit(["rev-parse", "--verify", "HEAD"], in: repoURL)) != nil
        if headExists {
            _ = try await runGit(["reset", "-q", "HEAD", "--"] + uniquePaths, in: repoURL, logOutput: true, readOnly: false)
        } else {
            _ = try await runGit(["rm", "--cached", "-q", "--ignore-unmatch", "--"] + uniquePaths, in: repoURL, logOutput: true, readOnly: false)
        }
    }

    private static func deduplicatedNonEmptyPaths(_ paths: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        result.reserveCapacity(paths.count)
        for path in paths where !path.isEmpty {
            if seen.insert(path).inserted {
                result.append(path)
            }
        }
        return result
    }

    public func unstageAll(in repoURL: URL) async throws {
        let headExists = (try? await runGit(["rev-parse", "--verify", "HEAD"], in: repoURL)) != nil
        if headExists {
            _ = try await runGit(["reset", "-q", "HEAD"], in: repoURL, logOutput: true, readOnly: false)
        } else {
            _ = try await runGit(["rm", "-r", "--cached", "-q", "--ignore-unmatch", "."], in: repoURL, logOutput: true, readOnly: false)
        }
    }

    public func restore(in repoURL: URL, path: String) async throws {
        _ = try await runGit(["restore", "--worktree", "--", path], in: repoURL, logOutput: true, readOnly: false)
    }

    public func discard(in repoURL: URL, path: String, isUntracked: Bool) async throws {
        if isUntracked {
            guard !path.isEmpty else {
                throw GitServiceError.invalidOutput("Path cannot be empty.")
            }
            guard !path.hasPrefix("/") else {
                throw GitServiceError.invalidOutput("Cannot discard path outside repository: \(path)")
            }

            let resolvedRoot = repoURL.resolvingSymlinksInPath().standardizedFileURL
            let rootPath = resolvedRoot.path
            let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

            let candidateURL = resolvedRoot.appendingPathComponent(path).standardizedFileURL
            let resolvedCandidateURL = candidateURL.resolvingSymlinksInPath().standardizedFileURL

            guard candidateURL.path.hasPrefix(rootPrefix),
                  resolvedCandidateURL.path.hasPrefix(rootPrefix)
            else {
                throw GitServiceError.invalidOutput("Cannot discard path outside repository: \(path)")
            }

            let fm = FileManager.default
            if fm.fileExists(atPath: candidateURL.path) || (try? fm.attributesOfItem(atPath: candidateURL.path)) != nil {
                try fm.removeItem(at: candidateURL)
            }
        } else {
            _ = try await runGit(["restore", "--worktree", "--", path], in: repoURL, logOutput: true, readOnly: false)
        }
    }

    public func fetch(in repoURL: URL) async throws {
        _ = try await runGit(["fetch", "--prune"], in: repoURL, logOutput: true, readOnly: false, timeout: Self.networkTimeout)
    }

    public func pull(in repoURL: URL) async throws {
        _ = try await runGit(["pull"], in: repoURL, logOutput: true, readOnly: false, timeout: Self.networkTimeout)
    }

    public func push(in repoURL: URL, forceWithLease: Bool = false) async throws {
        let hasUpstream = (try? await runGit(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"], in: repoURL)) != nil
        if hasUpstream {
            let args = forceWithLease ? ["push", "--force-with-lease"] : ["push"]
            _ = try await runGit(args, in: repoURL, logOutput: true, readOnly: false, timeout: Self.networkTimeout)
            return
        }

        let branchResult = try await runGit(["rev-parse", "--abbrev-ref", "HEAD"], in: repoURL)
        let branch = branchResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !branch.isEmpty, branch != "HEAD" else {
            throw GitServiceError.invalidOutput("Cannot push from a detached HEAD.")
        }

        let remoteResult = try await runGit(["remote"], in: repoURL)
        let remotes = remoteResult.stdout
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let remote = remotes.contains("origin") ? "origin" : remotes.first else {
            throw GitServiceError.invalidOutput("No Git remote is configured for this repository.")
        }

        let args = forceWithLease
            ? ["push", "--force-with-lease", "-u", remote, branch]
            : ["push", "-u", remote, branch]
        _ = try await runGit(args, in: repoURL, logOutput: true, readOnly: false, timeout: Self.networkTimeout)
    }

    public func pushPreview(in repoURL: URL) async throws -> GitPushPreview {
        let branchResult = try await runGit(["rev-parse", "--abbrev-ref", "HEAD"], in: repoURL)
        let branch = branchResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !branch.isEmpty, branch != "HEAD" else {
            throw GitServiceError.invalidOutput("Cannot push from a detached HEAD.")
        }

        if let upstreamResult = try? await runGit(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"], in: repoURL) {
            let upstream = upstreamResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if !upstream.isEmpty {
                let remote: String
                let remoteBranch: String
                if let slashIndex = upstream.firstIndex(of: "/") {
                    remote = String(upstream[..<slashIndex])
                    remoteBranch = String(upstream[upstream.index(after: slashIndex)...])
                } else {
                    remote = upstream
                    remoteBranch = branch
                }

                let logResult = try await runGit(
                    ["log", "-n", "200", "--format=\(GitHistoryParser.logFormat)", "\(upstream)..HEAD"],
                    in: repoURL
                )
                let commits = GitHistoryParser.parseLog(logResult.stdout)

                let aggregateFiles: [GitCommitFileChange]
                if commits.isEmpty {
                    aggregateFiles = []
                } else {
                    let diffResult = try await runGit(
                        ["diff", "--name-status", "\(upstream)..HEAD"],
                        in: repoURL
                    )
                    aggregateFiles = GitHistoryParser.parseCommitFiles(diffResult.stdout)
                }

                return GitPushPreview(
                    branch: branch,
                    remote: remote,
                    remoteBranch: remoteBranch,
                    hasUpstream: true,
                    baseRef: upstream,
                    commits: commits,
                    aggregateFiles: aggregateFiles
                )
            }
        }

        let remoteResult = try await runGit(["remote"], in: repoURL)
        let remotes = remoteResult.stdout
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let remote = remotes.contains("origin") ? "origin" : remotes.first else {
            throw GitServiceError.invalidOutput("No Git remote is configured for this repository.")
        }

        let logResult = try await runGit(
            ["log", "-n", "200", "--format=\(GitHistoryParser.logFormat)", "HEAD", "--not", "--remotes"],
            in: repoURL
        )
        let commits = GitHistoryParser.parseLog(logResult.stdout)

        let baseRef: String?
        let aggregateFiles: [GitCommitFileChange]
        if commits.isEmpty {
            baseRef = nil
            aggregateFiles = []
        } else if let parentBase = commits.last?.parentHashes.first {
            baseRef = parentBase
            let diffResult = try await runGit(
                ["diff", "--name-status", "\(parentBase)..HEAD"],
                in: repoURL
            )
            aggregateFiles = GitHistoryParser.parseCommitFiles(diffResult.stdout)
        } else {
            baseRef = nil
            let emptyTree = try await emptyTreeHash(in: repoURL)
            let diffResult = try await runGit(
                ["diff", "--name-status", emptyTree, "HEAD"],
                in: repoURL
            )
            aggregateFiles = GitHistoryParser.parseCommitFiles(diffResult.stdout)
        }

        return GitPushPreview(
            branch: branch,
            remote: remote,
            remoteBranch: branch,
            hasUpstream: false,
            baseRef: baseRef,
            commits: commits,
            aggregateFiles: aggregateFiles
        )
    }

    public func rangeFileDiff(in repoURL: URL, baseRef: String?, path: String) async throws -> String {
        if let baseRef {
            let trimmed = baseRef.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("-") else {
                throw GitServiceError.invalidOutput("Invalid base ref: \(baseRef)")
            }
            let result = try await runGit(
                ["diff", "--no-color", "\(trimmed)..HEAD", "--", path],
                in: repoURL
            )
            return result.stdout
        }

        let emptyTree = try await emptyTreeHash(in: repoURL)
        let result = try await runGit(
            ["diff", "--no-color", emptyTree, "HEAD", "--", path],
            in: repoURL
        )
        return result.stdout
    }

    private func emptyTreeHash(in repoURL: URL) async throws -> String {
        let result = try await runGit(["hash-object", "-t", "tree", "/dev/null"], in: repoURL)
        let hash = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hash.isEmpty else {
            throw GitServiceError.invalidOutput("Unable to resolve empty Git tree hash.")
        }
        return hash
    }

    public func applyPatch(
        in repoURL: URL,
        patch: String,
        cached: Bool = false,
        reverse: Bool = false
    ) async throws {
        var args = ["apply"]
        if cached {
            args.append("--cached")
        }
        if reverse {
            args.append("--reverse")
        }
        args.append("-")
        _ = try await runGit(args, in: repoURL, stdinData: Data(patch.utf8), logOutput: true, readOnly: false)
    }

    public func commit(in repoURL: URL, message: String, amend: Bool = false) async throws {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if amend {
            if trimmed.isEmpty {
                _ = try await runGit(["commit", "--amend", "--no-edit"], in: repoURL, logOutput: true, readOnly: false)
            } else {
                _ = try await runGit(["commit", "--amend", "-m", trimmed], in: repoURL, logOutput: true, readOnly: false)
            }
            return
        }
        guard !trimmed.isEmpty else {
            throw GitServiceError.emptyCommitMessage
        }
        _ = try await runGit(["commit", "-m", trimmed], in: repoURL, logOutput: true, readOnly: false)
    }

    public func branches(in repoURL: URL) async throws -> [String] {
        let result = try await runGit(["branch", "--format=%(refname:short)"], in: repoURL)
        return result.stdout
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public func switchBranch(in repoURL: URL, name: String) async throws {
        let validated = try validateBranchName(name)
        _ = try await runGit(["switch", validated], in: repoURL, logOutput: true, readOnly: false)
    }

    public func createBranch(in repoURL: URL, name: String, from baseBranch: String? = nil) async throws {
        let validated = try validateBranchName(name)
        var args = ["switch", "-c", validated]
        if let baseBranch {
            args.append(try validateBranchName(baseBranch))
        }
        _ = try await runGit(args, in: repoURL, logOutput: true, readOnly: false)
    }

    public func updateBranch(in repoURL: URL, name: String) async throws {
        let validated = try validateBranchName(name)
        let currentBranch = (try? await runGit(["rev-parse", "--abbrev-ref", "HEAD"], in: repoURL))?
            .stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if currentBranch == validated {
            _ = try await runGit(["pull", "--ff-only"], in: repoURL, logOutput: true, readOnly: false, timeout: Self.networkTimeout)
            return
        }

        let remote = (try? await runGit(["config", "--get", "branch.\(validated).remote"], in: repoURL))?
            .stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let mergeRef = (try? await runGit(["config", "--get", "branch.\(validated).merge"], in: repoURL))?
            .stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !remote.isEmpty, !mergeRef.isEmpty else {
            throw GitServiceError.invalidOutput("Branch '\(validated)' has no upstream configured.")
        }

        let remoteBranch = mergeRef.hasPrefix("refs/heads/")
            ? String(mergeRef.dropFirst("refs/heads/".count))
            : mergeRef
        _ = try await runGit(["fetch", remote, "\(remoteBranch):\(validated)"], in: repoURL, logOutput: true, readOnly: false, timeout: Self.networkTimeout)
    }

    public func renameBranch(in repoURL: URL, from oldName: String, to newName: String) async throws {
        let validatedOld = try validateBranchName(oldName)
        let validatedNew = try validateBranchName(newName)
        _ = try await runGit(["branch", "-m", validatedOld, validatedNew], in: repoURL, logOutput: true, readOnly: false)
    }

    public func deleteBranch(in repoURL: URL, name: String) async throws {
        let validated = try validateBranchName(name)
        _ = try await runGit(["branch", "-d", validated], in: repoURL, logOutput: true, readOnly: false)
    }

    public func remoteBranches(in repoURL: URL) async throws -> [String] {
        let result = try await runGit(
            ["for-each-ref", "--sort=refname", "--format=%(refname)%09%(symref)", "refs/remotes"],
            in: repoURL
        )
        let prefix = "refs/remotes/"
        var branches: [String] = []
        for rawLine in result.stdout.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard let refPart = parts.first else { continue }
            let symref = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
            guard symref.isEmpty else { continue }
            let fullRef = String(refPart).trimmingCharacters(in: .whitespaces)
            guard fullRef.hasPrefix(prefix) else { continue }
            let shortName = String(fullRef.dropFirst(prefix.count))
            guard !shortName.isEmpty, shortName.contains("/"), !shortName.hasSuffix("/HEAD") else { continue }
            branches.append(shortName)
        }
        return branches
    }

    public func recentBranches(in repoURL: URL, limit: Int = 5) async throws -> [String] {
        guard limit > 0 else { return [] }
        let result = try await runGit(
            ["for-each-ref", "--sort=-committerdate", "--count=\(limit)", "--format=%(refname:short)", "refs/heads"],
            in: repoURL
        )
        return result.stdout
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public func checkoutRemoteBranch(in repoURL: URL, remoteBranch: String) async throws {
        let validated = try validateBranchName(remoteBranch)
        guard let slashIndex = validated.firstIndex(of: "/") else {
            throw GitServiceError.invalidOutput("Invalid remote branch name: \(validated)")
        }
        let remoteName = String(validated[..<slashIndex])
        let localBranch = String(validated[validated.index(after: slashIndex)...])
        guard !remoteName.isEmpty, !localBranch.isEmpty, !localBranch.hasPrefix("-"), localBranch != "HEAD" else {
            throw GitServiceError.invalidOutput("Invalid remote branch name: \(validated)")
        }
        let localExists = (try? await runGit(["show-ref", "--verify", "--quiet", "refs/heads/\(localBranch)"], in: repoURL)) != nil
        if localExists {
            _ = try await runGit(["switch", localBranch], in: repoURL, logOutput: true, readOnly: false)
        } else {
            _ = try await runGit(["switch", "--track", validated], in: repoURL, logOutput: true, readOnly: false)
        }
    }

    public func mergeBranch(in repoURL: URL, name: String) async throws {
        let validated = try validateBranchName(name)
        _ = try await runGit(["merge", "--no-edit", validated], in: repoURL, logOutput: true, readOnly: false)
    }

    public func checkoutCommit(in repoURL: URL, hash: String) async throws {
        let validated = try validateCommitHash(hash)
        _ = try await runGit(["switch", "--detach", validated], in: repoURL, logOutput: true, readOnly: false)
    }

    public func cherryPick(in repoURL: URL, hash: String) async throws {
        let validated = try validateCommitHash(hash)
        _ = try await runGit(["cherry-pick", validated], in: repoURL, logOutput: true, readOnly: false)
    }

    public func revertCommit(in repoURL: URL, hash: String) async throws {
        let validated = try validateCommitHash(hash)
        _ = try await runGit(["revert", "--no-edit", validated], in: repoURL, logOutput: true, readOnly: false)
    }

    public func stashList(in repoURL: URL) async throws -> [GitStashEntry] {
        let result = try await runGit(["stash", "list", "--format=%gd%x1f%gs"], in: repoURL)
        return GitStashParser.parse(result.stdout)
    }

    public func stashPush(
        in repoURL: URL,
        message: String? = nil,
        includeUntracked: Bool = true
    ) async throws {
        var args = ["stash", "push"]
        if includeUntracked {
            args.append("-u")
        }
        if let message {
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                args.append("-m")
                args.append(trimmed)
            }
        }
        _ = try await runGit(args, in: repoURL, logOutput: true, readOnly: false)
    }

    public func stashPop(in repoURL: URL, reference: String? = nil) async throws {
        var args = ["stash", "pop"]
        if let reference {
            let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                args.append(try validateStashReference(trimmed))
            }
        }
        _ = try await runGit(args, in: repoURL, logOutput: true, readOnly: false)
    }

    public func stashApply(in repoURL: URL, reference: String) async throws {
        let validated = try validateStashReference(reference)
        _ = try await runGit(["stash", "apply", validated], in: repoURL, logOutput: true, readOnly: false)
    }

    public func stashDrop(in repoURL: URL, reference: String) async throws {
        let validated = try validateStashReference(reference)
        _ = try await runGit(["stash", "drop", validated], in: repoURL, logOutput: true, readOnly: false)
    }

    public func commitLog(
        in repoURL: URL,
        limit: Int = 100,
        skip: Int = 0,
        path: String? = nil
    ) async throws -> [GitCommitSummary] {
        var args = [
            "log",
            "--format=\(GitHistoryParser.logFormat)",
            "-n", "\(max(1, limit))",
            "--skip", "\(max(0, skip))"
        ]
        if let path {
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                args.append("--")
                args.append(trimmed)
            }
        }
        do {
            let result = try await runGit(args, in: repoURL)
            return GitHistoryParser.parseLog(result.stdout)
        } catch GitServiceError.commandFailed(_, let exitCode, let stderr, _)
            where exitCode == 128 && stderr.localizedCaseInsensitiveContains("does not have any commits yet") {
            return []
        }
    }

    public func commitSummary(in repoURL: URL, hash: String) async throws -> GitCommitSummary? {
        let validated = try validateCommitHash(hash)
        let result = try await runGit(
            ["log", "-n", "1", "--format=\(GitHistoryParser.logFormat)", validated],
            in: repoURL
        )
        return GitHistoryParser.parseLog(result.stdout).first
    }

    public func commitFiles(in repoURL: URL, hash: String) async throws -> [GitCommitFileChange] {
        let validated = try validateCommitHash(hash)
        let result = try await runGit(
            ["diff-tree", "--no-commit-id", "--name-status", "-r", "--root", "-m", "--first-parent", validated],
            in: repoURL
        )
        return GitHistoryParser.parseCommitFiles(result.stdout)
    }

    public func commitFileDiff(in repoURL: URL, hash: String, path: String) async throws -> String {
        let validated = try validateCommitHash(hash)
        let result = try await runGit(
            ["show", "--first-parent", "--no-color", "--format=", validated, "--", path],
            in: repoURL
        )
        return result.stdout
    }

    public func captureWorkingTreeSnapshot(in repoURL: URL) async throws -> String {
        let tempIndexURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-turn-index-\(UUID().uuidString)", isDirectory: false)
        let lockURL = URL(fileURLWithPath: tempIndexURL.path + ".lock")
        defer {
            try? FileManager.default.removeItem(at: tempIndexURL)
            try? FileManager.default.removeItem(at: lockURL)
        }

        let env = ["GIT_INDEX_FILE": tempIndexURL.path]
        _ = try await runGit(["add", "-A"], in: repoURL, extraEnvironment: env, readOnly: false)
        let writeResult = try await runGit(["write-tree"], in: repoURL, extraEnvironment: env, readOnly: false)
        let sha = writeResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sha.isEmpty else {
            throw GitServiceError.invalidOutput("git write-tree returned an empty tree SHA.")
        }
        return sha
    }

    public func treeDiffFiles(
        in repoURL: URL,
        from baselineTreeSHA: String,
        to afterTreeSHA: String
    ) async throws -> [GitTurnDiffFile] {
        let baseline = try validateCommitHash(baselineTreeSHA)
        let after = try validateCommitHash(afterTreeSHA)
        if baseline == after {
            return []
        }
        let nameStatus = try await runGit(
            ["diff", "--name-status", "-M", "-z", baseline, after],
            in: repoURL
        )
        if nameStatus.stdout.isEmpty {
            return []
        }
        let numstat = try await runGit(
            ["diff", "--numstat", "-M", "-z", baseline, after],
            in: repoURL
        )
        return GitTurnDiffParser.parse(nameStatusZ: nameStatus.stdout, numstatZ: numstat.stdout)
    }

    public func treeFileDiff(
        in repoURL: URL,
        from baselineTreeSHA: String,
        to afterTreeSHA: String,
        path: String,
        previousPath: String? = nil
    ) async throws -> String {
        let baseline = try validateCommitHash(baselineTreeSHA)
        let after = try validateCommitHash(afterTreeSHA)
        var args = ["diff", "--no-color", "-M", baseline, after, "--"]
        if let previousPath, !previousPath.isEmpty, previousPath != path {
            args.append(previousPath)
        }
        args.append(path)
        let result = try await runGit(args, in: repoURL)
        return result.stdout
    }

    public func blameLine(
        in repoURL: URL,
        path: String,
        line: Int,
        contents: String? = nil
    ) async throws -> GitBlameLine? {
        let clampedLine = max(1, line)
        var args = ["blame", "--porcelain", "-L", "\(clampedLine),\(clampedLine)"]
        let stdinData: Data?
        if let contents {
            args.append(contentsOf: ["--contents", "-"])
            stdinData = Data(contents.utf8)
        } else {
            stdinData = nil
        }
        args.append(contentsOf: ["--", path])
        let result = try await runGit(args, in: repoURL, stdinData: stdinData)
        return GitHistoryParser.parseBlamePorcelain(result.stdout)
    }

    public func worktrees(in repoURL: URL) async throws -> [GitWorktree] {
        let result = try await runGit(["worktree", "list", "--porcelain"], in: repoURL)
        return GitWorktreeParser.parse(result.stdout)
    }

    public func discoverWorktreeSummaries(
        in repoURL: URL,
        maxConcurrency: Int = 4
    ) async throws -> [WorkspaceWorktreeSummary] {
        let all = try await worktrees(in: repoURL)
        let resolvedRepoPath = repoURL.resolvingSymlinksInPath().standardizedFileURL.path
        let linked = all.filter { wt in
            !wt.isMain
                && !wt.isBare
                && wt.path.resolvingSymlinksInPath().standardizedFileURL.path != resolvedRepoPath
        }
        guard !linked.isEmpty else { return [] }

        let limit = max(1, maxConcurrency)
        var indexedSummaries: [(Int, WorkspaceWorktreeSummary)] = []
        indexedSummaries.reserveCapacity(linked.count)

        await withTaskGroup(of: (Int, WorkspaceWorktreeSummary).self) { group in
            var nextIndex = 0

            func enqueue(_ index: Int) {
                let wt = linked[index]
                group.addTask {
                    let summary = await self.worktreeSummary(for: wt)
                    return (index, summary)
                }
            }

            while nextIndex < min(limit, linked.count) {
                enqueue(nextIndex)
                nextIndex += 1
            }

            for await result in group {
                indexedSummaries.append(result)
                if nextIndex < linked.count {
                    enqueue(nextIndex)
                    nextIndex += 1
                }
            }
        }

        return indexedSummaries
            .sorted { $0.0 < $1.0 }
            .map(\.1)
    }

    private func worktreeSummary(for wt: GitWorktree) async -> WorkspaceWorktreeSummary {
        if wt.isPrunable || !FileManager.default.fileExists(atPath: wt.path.path) {
            return WorkspaceWorktreeSummary(
                path: wt.path,
                branch: wt.branch,
                head: wt.head,
                isDetached: wt.isDetached,
                isLocked: wt.isLocked,
                lockReason: wt.lockReason,
                isPrunable: wt.isPrunable,
                prunableReason: wt.prunableReason,
                dirtyCount: 0,
                ahead: 0,
                behind: 0
            )
        }

        let repoStatus = (try? await runGit(["status", "--porcelain=v2", "--branch", "-unormal"], in: wt.path))
            .map { GitStatusParser.parse($0.stdout) }
        let resolvedBranch = wt.branch ?? (repoStatus?.branch.isDetached == true ? nil : repoStatus?.branch.head)
        return WorkspaceWorktreeSummary(
            path: wt.path,
            branch: resolvedBranch,
            head: wt.head ?? repoStatus?.branch.oid,
            isDetached: wt.isDetached || (repoStatus?.branch.isDetached ?? false),
            isLocked: wt.isLocked,
            lockReason: wt.lockReason,
            isPrunable: wt.isPrunable,
            prunableReason: wt.prunableReason,
            dirtyCount: repoStatus?.totalChangesCount ?? 0,
            ahead: repoStatus?.branch.ahead ?? 0,
            behind: repoStatus?.branch.behind ?? 0
        )
    }

    public func addWorktree(
        in repoURL: URL,
        path: URL,
        branch: String,
        baseBranch: String? = nil
    ) async throws {
        let validatedBranch = try validateBranchName(branch)
        let validatedBase: String?
        if let baseBranch {
            let trimmed = baseBranch.trimmingCharacters(in: .whitespacesAndNewlines)
            validatedBase = trimmed.isEmpty ? nil : try validateBranchName(trimmed)
        } else {
            validatedBase = nil
        }

        let targetURL = path.standardizedFileURL
        try FileManager.default.createDirectory(
            at: targetURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        var args = ["worktree", "add", "-b", validatedBranch, targetURL.path]
        if let validatedBase {
            args.append(validatedBase)
        }
        _ = try await runGit(args, in: repoURL, logOutput: true, readOnly: false)
    }

    public func removeWorktree(
        in repoURL: URL,
        path: URL,
        force: Bool = false
    ) async throws {
        var args = ["worktree", "remove"]
        if force {
            args.append(contentsOf: ["--force", "--force"])
        }
        args.append(path.standardizedFileURL.path)
        _ = try await runGit(args, in: repoURL, logOutput: true, readOnly: false)
        try await pruneWorktrees(in: repoURL)
    }

    public func pruneWorktrees(in repoURL: URL) async throws {
        _ = try await runGit(["worktree", "prune"], in: repoURL, logOutput: true, readOnly: false)
    }

    public func mergeAndRemoveWorktree(
        in repoURL: URL,
        worktreeURL: URL,
        branch: String
    ) async throws {
        let validatedBranch = try validateBranchName(branch)
        let worktreeStatus = try await status(in: worktreeURL)
        guard worktreeStatus.totalChangesCount == 0 else {
            throw GitServiceError.invalidOutput(
                "Worktree has uncommitted changes. Commit, stash, or discard them before merging."
            )
        }

        do {
            _ = try await runGit(["merge", "--no-edit", validatedBranch], in: repoURL, logOutput: true, readOnly: false)
        } catch {
            _ = try? await runGit(["merge", "--abort"], in: repoURL, readOnly: false)
            throw error
        }

        try await removeWorktree(in: repoURL, path: worktreeURL, force: false)
    }

    private func validateCommitHash(_ hash: String) throws -> String {
        let trimmed = hash.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw GitServiceError.invalidOutput("Commit hash cannot be empty.")
        }
        guard !trimmed.hasPrefix("-") else {
            throw GitServiceError.invalidOutput("Invalid commit hash: \(trimmed)")
        }
        return trimmed
    }

    private func validateBranchName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw GitServiceError.invalidOutput("Branch name cannot be empty.")
        }
        guard !trimmed.hasPrefix("-") else {
            throw GitServiceError.invalidOutput("Invalid branch name: \(trimmed)")
        }
        return trimmed
    }

    private func validateStashReference(_ reference: String) throws -> String {
        let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw GitServiceError.invalidOutput("Stash reference cannot be empty.")
        }
        guard !trimmed.hasPrefix("-"), trimmed.wholeMatch(of: /^stash@\{\d+\}$/) != nil else {
            throw GitServiceError.invalidOutput("Invalid stash reference: \(trimmed)")
        }
        return trimmed
    }

    private struct CommandOutput: Sendable {
        let stdout: String
        let stderr: String
        let exitCode: Int32
    }

    private final class GitProcessRunner: @unchecked Sendable {
        private enum TerminationReason {
            case none
            case cancelled
            case timedOut
        }

        private static let killGraceMilliseconds = 500
        private static let eofGraceMilliseconds = 250

        private let lock = NSLock()
        private let ioQueue = DispatchQueue(label: "com.phasm.git.process-io", qos: .userInitiated)
        private let arguments: [String]
        private let timeout: TimeInterval

        private var process: Process?
        private var continuation: CheckedContinuation<CommandOutput, Error>?
        private var stdoutData = Data()
        private var stderrData = Data()
        private var stdoutSource: DispatchSourceRead?
        private var stderrSource: DispatchSourceRead?
        private var stdoutDone = false
        private var stderrDone = false
        private var processTerminated = false
        private var exitCode: Int32 = -1
        private var terminationReason: TerminationReason = .none
        private var timeoutTimer: DispatchSourceTimer?
        private var killTimer: DispatchSourceTimer?
        private var eofGraceTimer: DispatchSourceTimer?
        private var didStart = false
        private var didResume = false
        private var pendingCancelBeforeStart = false

        init(arguments: [String], timeout: TimeInterval) {
            self.arguments = arguments
            self.timeout = timeout
        }

        func start(
            executableURL: URL,
            fullArguments: [String],
            workingDir: URL,
            environment: [String: String],
            stdinData: Data?,
            continuation: CheckedContinuation<CommandOutput, Error>
        ) {
            let cancelledEarly: Bool = lock.withLock {
                self.continuation = continuation
                if pendingCancelBeforeStart {
                    didResume = true
                    self.continuation = nil
                    return true
                }
                didStart = true
                return false
            }
            if cancelledEarly {
                continuation.resume(throwing: CancellationError())
                return
            }

            let process = Process()
            process.executableURL = executableURL
            process.arguments = fullArguments
            process.currentDirectoryURL = workingDir
            process.environment = environment

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let stdinPipe: Pipe? = stdinData != nil ? Pipe() : nil
            if let stdinPipe {
                process.standardInput = stdinPipe
            } else {
                process.standardInput = FileHandle.nullDevice
            }

            process.terminationHandler = { [weak self] finishedProcess in
                self?.handleTermination(status: finishedProcess.terminationStatus)
            }

            let cancelledBeforeRun: Bool = lock.withLock {
                if pendingCancelBeforeStart || terminationReason == .cancelled {
                    didResume = true
                    self.continuation = nil
                    return true
                }
                self.process = process
                return false
            }
            if cancelledBeforeRun {
                Self.closePipes(stdout: stdoutPipe, stderr: stderrPipe, stdin: stdinPipe)
                continuation.resume(throwing: CancellationError())
                return
            }

            do {
                try process.run()
            } catch {
                Self.closePipes(stdout: stdoutPipe, stderr: stderrPipe, stdin: stdinPipe)
                let cont: CheckedContinuation<CommandOutput, Error>? = lock.withLock {
                    self.process = nil
                    guard !didResume else { return nil }
                    didResume = true
                    let c = self.continuation
                    self.continuation = nil
                    return c
                }
                cont?.resume(throwing: error)
                return
            }

            try? stdoutPipe.fileHandleForWriting.close()
            try? stderrPipe.fileHandleForWriting.close()
            if let stdinPipe {
                try? stdinPipe.fileHandleForReading.close()
            }

            let outSource = makeReadSource(for: stdoutPipe.fileHandleForReading, isStdout: true)
            let errSource = makeReadSource(for: stderrPipe.fileHandleForReading, isStdout: false)

            lock.withLock {
                self.stdoutSource = outSource
                self.stderrSource = errSource
                if timeout > 0 && !processTerminated && !didResume {
                    let timer = DispatchSource.makeTimerSource(queue: ioQueue)
                    timer.schedule(deadline: .now() + timeout)
                    timer.setEventHandler { [weak self] in
                        self?.handleTimeout()
                    }
                    self.timeoutTimer = timer
                    timer.resume()
                }
                if terminationReason != .none {
                    terminateProcessLocked()
                }
            }

            outSource.resume()
            errSource.resume()

            if let stdinData, let stdinPipe {
                DispatchQueue.global(qos: .userInitiated).async {
                    _ = fcntl(stdinPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                    try? stdinPipe.fileHandleForWriting.write(contentsOf: stdinData)
                    try? stdinPipe.fileHandleForWriting.close()
                }
            }
        }

        func cancel() {
            lock.withLock {
                guard !didResume else { return }
                if terminationReason == .none {
                    terminationReason = .cancelled
                }
                if !didStart || process == nil {
                    pendingCancelBeforeStart = true
                    return
                }
                terminateProcessLocked()
            }
        }

        private func makeReadSource(for handle: FileHandle, isStdout: Bool) -> DispatchSourceRead {
            let fd = handle.fileDescriptor
            let flags = fcntl(fd, F_GETFL)
            if flags >= 0 {
                _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            }
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
            source.setEventHandler { [weak self] in
                self?.drainPipe(fd: fd, isStdout: isStdout)
            }
            source.setCancelHandler {
                try? handle.close()
            }
            return source
        }

        private func drainPipe(fd: Int32, isStdout: Bool) {
            var buffer = [UInt8](repeating: 0, count: 16_384)
            var chunk = Data()
            var reachedEOF = false

            while true {
                let bytesRead = Darwin.read(fd, &buffer, buffer.count)
                if bytesRead > 0 {
                    chunk.append(contentsOf: buffer[0..<bytesRead])
                } else if bytesRead == 0 {
                    reachedEOF = true
                    break
                } else {
                    let err = errno
                    if err == EINTR {
                        continue
                    }
                    if err == EAGAIN || err == EWOULDBLOCK {
                        break
                    }
                    reachedEOF = true
                    break
                }
            }

            let completion: (CheckedContinuation<CommandOutput, Error>, Result<CommandOutput, Error>)? = lock.withLock {
                if !chunk.isEmpty {
                    if isStdout {
                        stdoutData.append(chunk)
                    } else {
                        stderrData.append(chunk)
                    }
                }
                guard reachedEOF else { return nil }
                if isStdout {
                    stdoutDone = true
                    stdoutSource?.cancel()
                    stdoutSource = nil
                } else {
                    stderrDone = true
                    stderrSource?.cancel()
                    stderrSource = nil
                }
                if processTerminated && stdoutDone && stderrDone {
                    return finishLocked()
                }
                return nil
            }

            if let (cont, result) = completion {
                cont.resume(with: result)
            }
        }

        private func handleTimeout() {
            lock.withLock {
                guard !didResume, !processTerminated else { return }
                if terminationReason == .none {
                    terminationReason = .timedOut
                }
                terminateProcessLocked()
            }
        }

        private func handleTermination(status: Int32) {
            let completion: (CheckedContinuation<CommandOutput, Error>, Result<CommandOutput, Error>)? = lock.withLock {
                processTerminated = true
                exitCode = status
                timeoutTimer?.cancel()
                timeoutTimer = nil
                killTimer?.cancel()
                killTimer = nil

                if stdoutDone && stderrDone {
                    return finishLocked()
                }

                if eofGraceTimer == nil && !didResume {
                    let timer = DispatchSource.makeTimerSource(queue: ioQueue)
                    timer.schedule(deadline: .now() + .milliseconds(Self.eofGraceMilliseconds))
                    timer.setEventHandler { [weak self] in
                        self?.handleEOFGraceTimeout()
                    }
                    eofGraceTimer = timer
                    timer.resume()
                }
                return nil
            }

            if let (cont, result) = completion {
                cont.resume(with: result)
            }
        }

        private func handleEOFGraceTimeout() {
            let completion: (CheckedContinuation<CommandOutput, Error>, Result<CommandOutput, Error>)? = lock.withLock {
                eofGraceTimer?.cancel()
                eofGraceTimer = nil
                guard !didResume else { return nil }
                stdoutSource?.cancel()
                stdoutSource = nil
                stderrSource?.cancel()
                stderrSource = nil
                stdoutDone = true
                stderrDone = true
                return finishLocked()
            }

            if let (cont, result) = completion {
                cont.resume(with: result)
            }
        }

        private func terminateProcessLocked() {
            guard !processTerminated, let process, process.isRunning else { return }
            let pid = process.processIdentifier
            process.terminate()
            guard pid > 0, killTimer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: ioQueue)
            timer.schedule(deadline: .now() + .milliseconds(Self.killGraceMilliseconds))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                let shouldKill: Bool = self.lock.withLock {
                    guard !self.processTerminated,
                          let proc = self.process,
                          proc.isRunning,
                          proc.processIdentifier == pid
                    else {
                        return false
                    }
                    return true
                }
                if shouldKill {
                    _ = Darwin.kill(pid, SIGKILL)
                }
            }
            killTimer = timer
            timer.resume()
        }

        private func finishLocked() -> (CheckedContinuation<CommandOutput, Error>, Result<CommandOutput, Error>)? {
            guard !didResume, let cont = continuation else { return nil }
            didResume = true
            continuation = nil
            timeoutTimer?.cancel()
            timeoutTimer = nil
            killTimer?.cancel()
            killTimer = nil
            eofGraceTimer?.cancel()
            eofGraceTimer = nil

            let result: Result<CommandOutput, Error>
            switch terminationReason {
            case .cancelled:
                result = .failure(CancellationError())
            case .timedOut:
                result = .failure(GitServiceError.timedOut(arguments: arguments, timeout: timeout))
            case .none:
                let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
                let stderr = String(data: stderrData, encoding: .utf8) ?? ""
                result = .success(CommandOutput(stdout: stdout, stderr: stderr, exitCode: exitCode))
            }
            return (cont, result)
        }

        private static func closePipes(stdout: Pipe, stderr: Pipe, stdin: Pipe?) {
            try? stdout.fileHandleForReading.close()
            try? stdout.fileHandleForWriting.close()
            try? stderr.fileHandleForReading.close()
            try? stderr.fileHandleForWriting.close()
            try? stdin?.fileHandleForReading.close()
            try? stdin?.fileHandleForWriting.close()
        }
    }

    private func runGit(
        _ arguments: [String],
        in repoURL: URL,
        stdinData: Data? = nil,
        acceptedExitCodes: Set<Int32> = [0],
        logOutput: Bool = false,
        extraEnvironment: [String: String] = [:],
        readOnly: Bool = true,
        timeout: TimeInterval? = nil
    ) async throws -> CommandOutput {
        try Task.checkCancellation()

        let executableURL = gitExecutableURL
        let workingDir = repoURL.standardizedFileURL
        let effectiveTimeout = timeout ?? (readOnly ? Self.readOnlyTimeout : Self.mutationTimeout)

        var fullArguments = ["-c", "core.quotePath=false"]
        if readOnly {
            fullArguments.append(contentsOf: ["--no-optional-locks", "-c", "gc.auto=0"])
        }
        fullArguments.append(contentsOf: arguments)

        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GCM_INTERACTIVE"] = "never"
        env["GIT_ASKPASS"] = ""
        env["SSH_ASKPASS"] = ""
        env["SSH_ASKPASS_REQUIRE"] = "never"
        env["LC_ALL"] = "C"
        if readOnly {
            env["GIT_OPTIONAL_LOCKS"] = "0"
        }
        for (key, value) in extraEnvironment {
            env[key] = value
        }

        let runner = GitProcessRunner(arguments: arguments, timeout: effectiveTimeout)
        let output: CommandOutput = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                runner.start(
                    executableURL: executableURL,
                    fullArguments: fullArguments,
                    workingDir: workingDir,
                    environment: env,
                    stdinData: stdinData,
                    continuation: continuation
                )
            }
        } onCancel: {
            runner.cancel()
        }

        let succeeded = acceptedExitCodes.contains(output.exitCode)
        if logOutput, let onCommandExecuted {
            let hint = succeeded ? nil : GitErrorDiagnostics.hint(stderr: output.stderr, stdout: output.stdout)
            let entry = GitCommandLogEntry(
                workingDirectory: workingDir,
                arguments: arguments,
                stdout: output.stdout,
                stderr: output.stderr,
                exitCode: output.exitCode,
                hint: hint
            )
            onCommandExecuted(entry)
        }

        guard succeeded else {
            throw GitServiceError.commandFailed(
                arguments: arguments,
                exitCode: output.exitCode,
                stderr: output.stderr,
                stdout: output.stdout
            )
        }
        return output
    }
}

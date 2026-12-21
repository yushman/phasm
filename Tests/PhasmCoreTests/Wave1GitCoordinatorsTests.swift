import Foundation
import Testing
@testable import PhasmCore

@Suite("Wave 1 Git Coordinators & Diff/Worktree Logic")
struct Wave1GitCoordinatorsTests {
    private func waitUntil(
        timeoutNanoseconds: UInt64 = 2_000_000_000,
        condition: @MainActor () -> Bool
    ) async -> Bool {
        let start = DispatchTime.now().uptimeNanoseconds
        while DispatchTime.now().uptimeNanoseconds - start < timeoutNanoseconds {
            if await MainActor.run(body: condition) {
                return true
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return await MainActor.run(body: condition)
    }

    private func sampleCommit(hash: String, subject: String) -> GitCommitSummary {
        GitCommitSummary(
            hash: hash,
            shortHash: String(hash.prefix(7)),
            authorName: "Tester",
            authorEmail: "tester@example.com",
            date: Date(timeIntervalSince1970: 1_700_000_000),
            relativeDate: "just now",
            subject: subject,
            fullMessage: subject,
            refs: [],
            parentHashes: []
        )
    }

    private func sampleHunk() -> GitDiffHunk {
        GitDiffHunk(
            header: "@@ -10,3 +10,4 @@",
            oldStart: 10,
            oldCount: 3,
            newStart: 10,
            newCount: 4,
            lines: [
                GitDiffLine(kind: .context, content: "let a = 1", oldLineNumber: 10, newLineNumber: 10),
                GitDiffLine(kind: .deleted, content: "let b = 2", oldLineNumber: 11, newLineNumber: nil),
                GitDiffLine(kind: .added, content: "let b = 3", oldLineNumber: nil, newLineNumber: 11),
                GitDiffLine(kind: .added, content: "let c = 4", oldLineNumber: nil, newLineNumber: 12),
            ]
        )
    }

    @Test("DiffInlineReviewTargeting resolves unified, side-by-side, fallback targets, and reference")
    func diffInlineReviewTargeting() {
        let hunk = sampleHunk()
        let unifiedText = hunk.lines.map(\.content).joined(separator: "\n")

        let deletedOnlyRange = (unifiedText as NSString).range(of: "let b = 2")
        let deletedTarget = DiffInlineReviewTargeting.targetFromUnifiedSelection(
            selectedRange: deletedOnlyRange,
            text: unifiedText,
            lines: hunk.lines
        )
        #expect(deletedTarget?.side == .old)
        #expect(deletedTarget?.startLine == 11)
        #expect(deletedTarget?.endLine == 11)
        #expect(deletedTarget?.rangeLabel == "L11 (old)")

        let addedRange = (unifiedText as NSString).range(of: "let b = 3\nlet c = 4")
        let addedTarget = DiffInlineReviewTargeting.targetFromUnifiedSelection(
            selectedRange: addedRange,
            text: unifiedText,
            lines: hunk.lines
        )
        #expect(addedTarget?.side == .new)
        #expect(addedTarget?.startLine == 11)
        #expect(addedTarget?.endLine == 12)
        #expect(addedTarget?.rangeLabel == "L11-L12")

        #expect(
            DiffInlineReviewTargeting.targetFromUnifiedSelection(
                selectedRange: NSRange(location: 0, length: 0),
                text: unifiedText,
                lines: hunk.lines
            ) == nil
        )

        let sideRows = hunk.sideBySideRows()
        let leftText = sideRows.map { $0.left?.content ?? "" }.joined(separator: "\n")
        let rightText = sideRows.map { $0.right?.content ?? "" }.joined(separator: "\n")

        let leftSelection = (leftText as NSString).range(of: "let b = 2")
        let leftTarget = DiffInlineReviewTargeting.targetFromSideSelection(
            selectedRange: leftSelection,
            text: leftText,
            sideBySideRows: sideRows,
            isLeft: true
        )
        #expect(leftTarget?.side == .old)
        #expect(leftTarget?.startLine == 11)

        let rightSelection = (rightText as NSString).range(of: "let c = 4")
        let rightTarget = DiffInlineReviewTargeting.targetFromSideSelection(
            selectedRange: rightSelection,
            text: rightText,
            sideBySideRows: sideRows,
            isLeft: false
        )
        #expect(rightTarget?.side == .new)
        #expect(rightTarget?.startLine == 12)

        let fallbackNew = DiffInlineReviewTargeting.fallbackHunkTarget(for: hunk)
        #expect(fallbackNew.side == .new)
        #expect(fallbackNew.startLine == 10)
        #expect(fallbackNew.endLine == 13)

        let deleteOnlyHunk = GitDiffHunk(
            header: "@@ -5,2 +5,0 @@",
            oldStart: 5,
            oldCount: 2,
            newStart: 5,
            newCount: 0,
            lines: [
                GitDiffLine(kind: .deleted, content: "old1", oldLineNumber: 5, newLineNumber: nil),
                GitDiffLine(kind: .deleted, content: "old2", oldLineNumber: 6, newLineNumber: nil),
            ]
        )
        let fallbackOld = DiffInlineReviewTargeting.fallbackHunkTarget(for: deleteOnlyHunk)
        #expect(fallbackOld.side == InlineReviewSide.old)
        #expect(fallbackOld.startLine == 5)
        #expect(fallbackOld.endLine == 6)

        let root = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        let file = root.appendingPathComponent("Sources/App.swift")
        let reference = DiffInlineReviewTargeting.formattedReference(
            target: DiffCommentTarget(startLine: 11, endLine: 12, side: .new, snippet: nil),
            fileURL: file,
            workspaceRoot: root
        )
        #expect(reference.contains("Sources/App.swift"))
        #expect(reference.contains("11"))
        #expect(reference.contains("12"))
    }

    @Test("WorktreeCreationValidator validates branches, normalizes bases, and previews paths")
    func worktreeCreationValidationAndPreview() {
        #expect(WorktreeCreationValidator.isValidBranchName("feat/new-ui"))
        #expect(!WorktreeCreationValidator.isValidBranchName(""))
        #expect(!WorktreeCreationValidator.isValidBranchName("-leading-dash"))
        #expect(!WorktreeCreationValidator.isValidBranchName("has space"))

        #expect(
            WorktreeCreationValidator.effectiveBranchName(input: "   ", defaultBranchName: "wt-abc123")
                == "wt-abc123"
        )
        #expect(
            WorktreeCreationValidator.effectiveBranchName(input: "  feat/a  ", defaultBranchName: "wt-abc123")
                == "feat/a"
        )

        let repoURL = URL(fileURLWithPath: "/tmp/my-repo", isDirectory: true)
        let preview = WorktreeCreationValidator.targetPathPreview(for: repoURL, branchName: "feat/my branch")
        #expect(preview.relativePreview == "../my-repo-worktrees/feat-my-branch")
        #expect(preview.resolvedURL.path == "/tmp/my-repo-worktrees/feat-my-branch")

        let normalized = WorktreeCreationValidator.normalizedBaseBranches(
            currentBranch: "main",
            availableBranches: ["HEAD", "(detached)", "", "main", "develop", "develop", "release"]
        )
        #expect(normalized == ["main", "develop", "release"])
    }

    @Test("Git row and selection helpers resolve batch staging, commit index, and adjacent files")
    func gitRowAndSelectionHelpers() {
        let stagedEntry = GitUnifiedChangeEntry(path: "a.swift", indexStatus: .modified)
        let unstagedEntry = GitUnifiedChangeEntry(path: "b.swift", worktreeStatus: .modified)
        let classicStaged = GitStatusEntry(path: "a.swift", stagedStatus: .modified, unstagedStatus: .none)
        let rows: [GitChangesRow] = [
            .header("Changes"),
            .entry(stagedEntry, displayName: "a.swift", depth: 0),
            .entry(unstagedEntry, displayName: "b.swift", depth: 0),
            .classicEntry(classicStaged, staged: true, displayName: "a.swift", depth: 0),
        ]

        #expect(
            GitChangesRowBuilder.resolveBatchStagingToggle(rows: rows, selectedRowIndexes: IndexSet([1]))
                == .unstage(["a.swift"])
        )
        #expect(
            GitChangesRowBuilder.resolveBatchStagingToggle(rows: rows, selectedRowIndexes: IndexSet([1, 2]))
                == .stage(["a.swift", "b.swift"])
        )
        #expect(
            GitChangesRowBuilder.resolveBatchStagingToggle(rows: rows, selectedRowIndexes: IndexSet([3]))
                == .unstage(["a.swift"])
        )

        let c1 = sampleCommit(hash: "1111111", subject: "First")
        let c2 = sampleCommit(hash: "2222222", subject: "Second")
        let historyRows: [HistoryRow] = [
            .dateHeader("Today"),
            .commit(c1, isExpanded: false),
            .commit(c2, isExpanded: true),
        ]
        #expect(HistoryRow.commitRowIndex(for: "2222222", in: historyRows) == 2)
        #expect(HistoryRow.commitRowIndex(for: "missing", in: historyRows) == nil)

        let preview = GitPushPreview(
            branch: "main",
            remote: "origin",
            remoteBranch: "origin/main",
            hasUpstream: true,
            baseRef: "origin/main",
            commits: [c1, c2],
            aggregateFiles: [
                GitCommitFileChange(path: "one.swift", status: .modified),
                GitCommitFileChange(path: "two.swift", status: .added),
            ]
        )
        var pushState = PushPreviewViewState(
            isLoading: false,
            preview: preview,
            selection: .commit(hash: "2222222"),
            selectedFilePath: "one.swift"
        )
        let commitItems = pushState.commitRowItems
        #expect(commitItems.count == 3)
        #expect(pushState.selectedCommitRowIndex(in: commitItems) == 2)

        pushState.selection = PushPreviewSelection.allCommits
        #expect(pushState.selectedCommitRowIndex(in: commitItems) == 0)
        #expect(pushState.adjacentFilePath(offset: 1) == "two.swift")
        #expect(pushState.adjacentFilePath(offset: -1) == nil)
    }

    @Test("GitCommandLogStore caps entries and clears")
    @MainActor
    func gitCommandLogStore() {
        var notifications = 0
        let store = GitCommandLogStore(maxEntries: 2)
        store.onEntriesDidChange = { _ in notifications += 1 }

        for idx in 1...3 {
            store.record(
                GitCommandLogEntry(
                    workingDirectory: URL(fileURLWithPath: "/tmp/repo", isDirectory: true),
                    arguments: ["status", "\(idx)"],
                    stdout: "",
                    stderr: "",
                    exitCode: 0
                )
            )
        }

        #expect(store.entries.count == 2)
        #expect(store.entries.first?.arguments == ["status", "2"])
        #expect(store.entries.last?.arguments == ["status", "3"])
        #expect(notifications == 3)

        store.clear()
        #expect(store.entries.isEmpty)
        #expect(notifications == 4)
    }

    @Test("GitWorkspaceCoordinator refreshes state and runs commit lifecycle")
    @MainActor
    func gitWorkspaceCoordinatorRefreshAndCommit() async {
        let workspaceID = UUID()
        let rootURL = URL(fileURLWithPath: "/Users/tester/proj/sample", isDirectory: true)
        var refreshSucceededCount = 0
        var clearedCommitCount = 0

        let status = GitRepositoryStatus(
            branch: GitBranchStatus(head: "main", upstream: "origin/main", ahead: 1, behind: 0),
            entries: [
                GitStatusEntry(path: "a.swift", stagedStatus: .modified, unstagedStatus: .none),
                GitStatusEntry(path: "b.swift", stagedStatus: .none, unstagedStatus: .modified),
            ]
        )
        let stash = GitStashEntry(index: 0, reference: "stash@{0}", branch: "main", message: "WIP")

        let coordinator = GitWorkspaceCoordinator(
            fetchRefreshSnapshot: { _, _ in
                GitWorkspaceRefreshSnapshot(
                    status: status,
                    branches: ["main", "dev"],
                    remoteBranches: ["origin/main"],
                    recentBranches: ["main"],
                    stashes: [stash],
                    worktrees: []
                )
            },
            commitOperation: { _, _, _ in },
            pushOperation: { _, _ in },
            applyPatchOperation: { _, _, _, _ in },
            fetchHeadDiff: { _, _ in nil },
            callbacks: GitWorkspaceCoordinator.Callbacks(
                onClearCommitMessage: { clearedCommitCount += 1 },
                onRefreshSucceeded: { _ in refreshSucceededCount += 1 }
            )
        )

        coordinator.refreshGitState(for: workspaceID, rootURL: rootURL, parentWorkspaceID: nil)
        let refreshed = await waitUntil { refreshSucceededCount == 1 }
        #expect(refreshed)
        #expect(coordinator.hasRepository(for: workspaceID))
        #expect(coordinator.canStageAll(for: workspaceID))
        #expect(coordinator.canUnstageAll(for: workspaceID))
        #expect(coordinator.canStash(for: workspaceID))
        #expect(coordinator.canPopStash(for: workspaceID))
        #expect(coordinator.branches[workspaceID] == ["main", "dev"])

        coordinator.performCommit(
            workspaceID: workspaceID,
            rootURL: rootURL,
            parentWorkspaceID: nil,
            message: "feat: test"
        )
        let committed = await waitUntil { clearedCommitCount == 1 && refreshSucceededCount == 2 }
        #expect(committed)
    }

    @Test("GitHistoryCoordinator loads, expands, filters, and reveals blame commit")
    @MainActor
    func gitHistoryCoordinatorTransitions() async {
        let workspaceID = UUID()
        let rootURL = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        let c1 = sampleCommit(hash: "aaaa111", subject: "Initial")
        let c2 = sampleCommit(hash: "bbbb222", subject: "Follow-up")
        let c3 = sampleCommit(hash: "cccc333", subject: "Older")

        let coordinator = GitHistoryCoordinator(
            pageSize: 2,
            fetchCommitLog: { _, _, skip, path in
                if path != nil {
                    return [c2]
                }
                return skip == 0 ? [c1, c2] : [c2, c3]
            },
            fetchCommitFiles: { _, hash in
                [GitCommitFileChange(path: "\(hash).swift", status: .modified)]
            },
            fetchCommitSummary: { _, hash in
                sampleCommit(hash: hash, subject: "Blame target")
            },
            isWorkspaceValid: { $0 == workspaceID },
            onStateDidChange: {}
        )

        coordinator.loadHistory(for: workspaceID, rootURL: rootURL, append: false)
        #expect(await waitUntil { !coordinator.state(for: workspaceID).isLoading })
        #expect(coordinator.state(for: workspaceID).commits.map(\.hash) == ["aaaa111", "bbbb222"])
        #expect(coordinator.state(for: workspaceID).hasMore)

        coordinator.loadHistory(for: workspaceID, rootURL: rootURL, append: true)
        #expect(await waitUntil { coordinator.state(for: workspaceID).commits.count == 3 })
        #expect(coordinator.state(for: workspaceID).commits.map(\.hash) == ["aaaa111", "bbbb222", "cccc333"])

        coordinator.toggleExpandCommit(c1, in: workspaceID, rootURL: rootURL)
        #expect(await waitUntil { coordinator.state(for: workspaceID).commitFilesByHash["aaaa111"] != nil })
        #expect(coordinator.state(for: workspaceID).expandedCommitHash == "aaaa111")

        coordinator.toggleExpandCommit(c1, in: workspaceID, rootURL: rootURL)
        #expect(coordinator.state(for: workspaceID).expandedCommitHash == nil)

        coordinator.setFileFilter("Sources/File.swift", for: workspaceID, rootURL: rootURL)
        #expect(await waitUntil {
            !coordinator.state(for: workspaceID).isLoading
                && coordinator.state(for: workspaceID).commits.map(\.hash) == ["bbbb222"]
        })

        var revealedHash: String?
        coordinator.showCommitFromBlame(
            commitHash: "dddd444",
            in: workspaceID,
            rootURL: rootURL,
            onRevealCommit: { revealedHash = $0 }
        )
        #expect(await waitUntil { revealedHash == "dddd444" })
        #expect(coordinator.state(for: workspaceID).commits.first?.hash == "dddd444")
        #expect(coordinator.state(for: workspaceID).fileFilterPath == nil)
    }

    @Test("PushPreviewCoordinator loads preview, switches scopes, and loads file diffs")
    @MainActor
    func pushPreviewCoordinatorTransitions() async {
        let workspaceID = UUID()
        let tabID = UUID()
        let rootURL = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        let c1 = sampleCommit(hash: "1111aaa", subject: "One")
        let c2 = sampleCommit(hash: "2222bbb", subject: "Two")
        let sampleDiff = """
            diff --git a/one.swift b/one.swift
            --- a/one.swift
            +++ b/one.swift
            @@ -1,1 +1,1 @@
            -old
            +new
            """

        let coordinator = PushPreviewCoordinator(
            fetchPushPreview: { _ in
                GitPushPreview(
                    branch: "main",
                    remote: "origin",
                    remoteBranch: "origin/main",
                    hasUpstream: true,
                    baseRef: "origin/main",
                    commits: [c1, c2],
                    aggregateFiles: [
                        GitCommitFileChange(path: "one.swift", status: .modified),
                        GitCommitFileChange(path: "two.swift", status: .added),
                    ]
                )
            },
            fetchCommitFiles: { _, _ in
                [GitCommitFileChange(path: "commit-file.swift", status: .modified)]
            },
            fetchRangeFileDiff: { _, _, _ in sampleDiff },
            fetchCommitFileDiff: { _, _, _ in sampleDiff },
            isTabValid: { $0 == workspaceID && $1 == tabID },
            isWorkspacePushing: { _ in false },
            onStateDidChange: {}
        )

        coordinator.loadPushPreview(for: tabID, in: workspaceID, rootURL: rootURL)
        #expect(await waitUntil {
            coordinator.state(for: tabID)?.diffCache["all:one.swift"] != nil
        })
        #expect(coordinator.state(for: tabID)?.selection == PushPreviewSelection.allCommits)
        #expect(coordinator.state(for: tabID)?.selectedFilePath == "one.swift")

        coordinator.selectScope(tabID: tabID, rootURL: rootURL, selection: .commit(hash: "2222bbb"))
        #expect(await waitUntil {
            coordinator.state(for: tabID)?.diffCache["2222bbb:commit-file.swift"] != nil
        })
        #expect(coordinator.state(for: tabID)?.selectedFilePath == "commit-file.swift")

        coordinator.cleanup(tabID: tabID)
        #expect(coordinator.state(for: tabID) == nil)
    }

    @Test("GitDiffCoordinator navigates diff files and loads staged fallback")
    @MainActor
    func gitDiffCoordinatorNavigationAndLoad() async {
        let rootURL = URL(fileURLWithPath: "/tmp/repo", isDirectory: true)
        var workspace = WorkspaceContext(rootURL: rootURL)
        let firstURL = rootURL.appendingPathComponent("a.swift")
        let diffTab = workspace.openDiff(firstURL, staged: false)
        var workspaces = [workspace]

        let sampleDiff = """
            diff --git a/b.swift b/b.swift
            --- a/b.swift
            +++ b/b.swift
            @@ -1,1 +1,1 @@
            -old
            +new
            """

        var resolvedStagedUpdate: Bool?
        var stateDidChangeCount = 0
        let coordinator = GitDiffCoordinator(
            fetchWorkingDiff: { _, _, staged in
                staged ? sampleDiff : ""
            },
            checkIsUntracked: { _, _ in false },
            fetchUntrackedDiff: { _, _ in "" },
            fetchCompareDiff: { _, _, _ in sampleDiff },
            fetchCommitFileDiff: { _, _, _ in sampleDiff },
            fetchTreeFileDiff: { _, _, _, _, _ in sampleDiff },
            isTabValid: { _, _ in true },
            onResolvedStaged: { _, _, staged in
                resolvedStagedUpdate = staged
            },
            onStateDidChange: {
                stateDidChangeCount += 1
            }
        )

        let status = GitRepositoryStatus(
            branch: GitBranchStatus(head: "main"),
            entries: [
                GitStatusEntry(path: "a.swift", stagedStatus: .none, unstagedStatus: .modified),
                GitStatusEntry(path: "b.swift", stagedStatus: .none, unstagedStatus: .modified),
            ]
        )

        let didNavigate = coordinator.navigateDiffFile(
            tabID: diffTab.id,
            delta: 1,
            in: &workspaces,
            statusProvider: { _ in status },
            turnSnapshotProvider: { _ in nil }
        )

        #expect(didNavigate)
        #expect(stateDidChangeCount == 0)
        #expect(workspaces[0].mainPaneRoot.tab(withID: diffTab.id)?.fileURL?.lastPathComponent == "b.swift")
        #expect(await waitUntil { coordinator.cachedEntry(for: diffTab.id)?.diff != nil })
        #expect(stateDidChangeCount == 1)
        #expect(resolvedStagedUpdate == true)
    }

    @Test("GitDiffCoordinator inout methods avoid synchronous onStateDidChange callbacks")
    @MainActor
    func gitDiffCoordinatorExclusivity() async {
        @MainActor
        final class Harness {
            var workspaces: [WorkspaceContext]
            var syncCount = 0

            init(workspaces: [WorkspaceContext]) {
                self.workspaces = workspaces
            }
        }

        let root = URL(fileURLWithPath: "/tmp/phasm-diff-excl", isDirectory: true)
        let left = root.appendingPathComponent("left.swift")
        let right = root.appendingPathComponent("right.swift")
        let workspace = WorkspaceContext(rootURL: root)
        let harness = Harness(workspaces: [workspace])

        let sampleDiff = """
            diff --git a/a.swift b/a.swift
            --- a/a.swift
            +++ b/a.swift
            @@ -1,1 +1,1 @@
            -old
            +new
            """

        var observedWorkspaceCount = 0
        let coordinator = GitDiffCoordinator(
            fetchWorkingDiff: { _, _, _ in sampleDiff },
            checkIsUntracked: { _, _ in false },
            fetchUntrackedDiff: { _, _ in "" },
            fetchCompareDiff: { _, _, _ in sampleDiff },
            fetchCommitFileDiff: { _, _, _ in sampleDiff },
            fetchTreeFileDiff: { _, _, _, _, _ in sampleDiff },
            isTabValid: { wsID, tabID in
                harness.workspaces.first(where: { $0.id == wsID })?.mainPaneRoot.tab(withID: tabID) != nil
            },
            onResolvedStaged: { _, _, _ in },
            onStateDidChange: {
                observedWorkspaceCount = harness.workspaces.count
                harness.syncCount += 1
            }
        )

        let snapshot = GitTurnSnapshot(
            baselineTreeSHA: "1111111",
            afterTreeSHA: "2222222",
            files: [
                GitTurnDiffFile(path: "a.swift", status: .modified),
                GitTurnDiffFile(path: "b.swift", status: .modified),
            ]
        )

        let turnTab = coordinator.openTurnDiffFile(snapshot: snapshot, file: snapshot.files[0], in: &harness.workspaces[0])
        #expect(harness.syncCount == 0)

        let compareTab = coordinator.openCompareFiles(left: left, right: right, in: &harness.workspaces[0])
        #expect(harness.syncCount == 0)

        let swapped = coordinator.swapCompareFiles(tabID: compareTab.id, in: &harness.workspaces)
        #expect(swapped)
        #expect(harness.syncCount == 0)

        let didNavigateTurn = coordinator.navigateDiffFile(
            tabID: turnTab.id,
            delta: 1,
            in: &harness.workspaces,
            statusProvider: { _ in nil },
            turnSnapshotProvider: { _ in snapshot }
        )
        #expect(didNavigateTurn)
        #expect(harness.syncCount == 0)

        #expect(!coordinator.swapCompareFiles(tabID: UUID(), in: &harness.workspaces))
        #expect(!coordinator.navigateDiffFile(
            tabID: compareTab.id,
            delta: 1,
            in: &harness.workspaces,
            statusProvider: { _ in nil },
            turnSnapshotProvider: { _ in nil }
        ))

        #expect(await waitUntil { harness.syncCount >= 2 })
        #expect(observedWorkspaceCount == 1)
    }

    @Test("GitWorktreeCoordinator resolves open worktree workspace ID and stale children")
    @MainActor
    func gitWorktreeCoordinatorLookups() {
        let parent = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/parent", isDirectory: true))
        let childURL = URL(fileURLWithPath: "/tmp/parent-worktrees/feat-a", isDirectory: true)
        let child = WorkspaceContext(rootURL: childURL, parentWorkspaceID: parent.id)
        let workspaces = [parent, child]

        let snapshot = WorktreeRowSnapshot(
            parentWorkspaceID: parent.id,
            workspaceID: nil,
            rootPath: childURL.path,
            displayName: "feat-a",
            branch: "feat-a"
        )

        #expect(GitWorktreeCoordinator.openWorktreeWorkspaceID(for: snapshot, in: workspaces) == child.id)
        #expect(
            GitWorktreeCoordinator.staleChildWorkspaceIDs(
                parentWorkspaceID: parent.id,
                in: workspaces,
                fileExists: { _ in false }
            ) == [child.id]
        )
        #expect(
            GitWorktreeCoordinator.staleChildWorkspaceIDs(
                parentWorkspaceID: parent.id,
                in: workspaces,
                fileExists: { _ in true }
            ).isEmpty
        )
    }
}

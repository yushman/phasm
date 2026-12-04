import Foundation
import Testing
@testable import PhasmCore

@Suite("PhasmCore")
struct PhasmCoreTests {
    @Test("GitStatusParser parses branch metadata and entries")
    func gitStatusParserParsesBranchAndEntries() {
        let sample = """
        # branch.oid 0123456789abcdef
        # branch.head main
        # branch.upstream origin/main
        # branch.ab +2 -1
        1 M. N... 100644 100644 100644 abcdef1 abcdef2 Sources/App.swift
        1 .M N... 100644 100644 100644 abcdef1 abcdef2 Sources/File With Spaces.swift
        2 R. N... 100644 100644 100644 abcdef1 abcdef2 R100 Sources/NewName.swift\tSources/OldName.swift
        u UU N... 100644 100644 100644 100644 abcdef1 abcdef2 abcdef3 Sources/Conflict.swift
        ? Notes/todo.md
        """

        let status = GitStatusParser.parse(sample)

        #expect(status.branch.head == "main")
        #expect(status.branch.upstream == "origin/main")
        #expect(status.branch.ahead == 2)
        #expect(status.branch.behind == 1)
        #expect(!status.branch.isDetached)
        #expect(status.totalChangesCount == 5)

        #expect(status.stagedEntries.map(\.path) == [
            "Sources/App.swift",
            "Sources/NewName.swift",
            "Sources/Conflict.swift",
        ])
        #expect(status.unstagedEntries.map(\.path) == [
            "Sources/File With Spaces.swift",
            "Sources/Conflict.swift",
        ])
        #expect(status.untrackedEntries.map(\.path) == ["Notes/todo.md"])

        let renamed = status.entries[2]
        #expect(renamed.stagedStatus == .renamed)
        #expect(renamed.originalPath == "Sources/OldName.swift")
        #expect(status.entries[3].isConflicted)
    }

    @Test("GitStatusParser detects detached HEAD")
    func gitStatusParserDetachedHead() {
        let sample = """
        # branch.oid deadbeef
        # branch.head (detached)
        """
        let status = GitStatusParser.parse(sample)
        #expect(status.branch.isDetached)
        #expect(status.branch.oid == "deadbeef")
        #expect(status.totalChangesCount == 0)
    }

    @Test("TerminalLinkDetector matches file links and filters URLs/timestamps")
    func terminalLinkDetectorMatchesPathsAndFiltersNoise() {
        let line = "error: Sources/PhasmCore/Workspace/WorkspaceState.swift:42:10 and ./main.rs:7, ignore https://example.com:8080/a.swift:1 and 12:34:56"
        let links = TerminalLinkDetector.detectLinks(in: line)

        #expect(links.count == 2)
        #expect(links[0].path == "Sources/PhasmCore/Workspace/WorkspaceState.swift")
        #expect(links[0].line == 42)
        #expect(links[0].column == 10)

        #expect(links[1].path == "./main.rs")
        #expect(links[1].line == 7)
        #expect(links[1].column == nil)
    }

    @Test("TerminalLinkDetector detects bare file paths, wrapped tokens, and line fragments")
    func terminalLinkDetectorDetectsBarePaths() throws {
        let relLine = "edited Sources/PhasmApp/TerminalTabContentView.swift successfully"
        let relLink = try #require(TerminalLinkDetector.detectBarePath(in: relLine, atColumn: 15))
        #expect(relLink.path == "Sources/PhasmApp/TerminalTabContentView.swift")
        #expect(relLink.line == nil)
        #expect(relLink.column == nil)

        let backtickLine = "See `Package.swift` for targets."
        let backtickLink = try #require(TerminalLinkDetector.detectBarePath(in: backtickLine, atColumn: 8))
        #expect(backtickLink.path == "Package.swift")
        #expect(backtickLink.line == nil)

        let parenLine = "Notes (docs/TECH_DEBT.md), done"
        let parenLink = try #require(TerminalLinkDetector.detectBarePath(in: parenLine, atColumn: 12))
        #expect(parenLink.path == "docs/TECH_DEBT.md")

        let tuiLine = "│ ./Package.swift │"
        let tuiLink = try #require(TerminalLinkDetector.detectBarePath(in: tuiLine, atColumn: 6))
        #expect(tuiLink.path == "./Package.swift")

        let fragLine = "Check docs/TECH_DEBT.md#L10 and Sources/App.swift#L12C4 and Sources/App.swift#L12-L20"
        let frag1 = try #require(TerminalLinkDetector.detectBarePath(in: fragLine, atColumn: 12))
        #expect(frag1.path == "docs/TECH_DEBT.md")
        #expect(frag1.line == 10)
        #expect(frag1.column == nil)

        let frag2 = try #require(TerminalLinkDetector.detectBarePath(in: fragLine, atColumn: 40))
        #expect(frag2.path == "Sources/App.swift")
        #expect(frag2.line == 12)
        #expect(frag2.column == 4)

        let frag3 = try #require(TerminalLinkDetector.detectBarePath(in: fragLine, atColumn: 68))
        #expect(frag3.path == "Sources/App.swift")
        #expect(frag3.line == 12)
        #expect(frag3.column == nil)

        let noiseLine = "visit https://example.com/foo.swift or say hello   world"
        #expect(TerminalLinkDetector.detectBarePath(in: noiseLine, atColumn: 12) == nil)
        #expect(TerminalLinkDetector.detectBarePath(in: noiseLine, atColumn: 45) == nil)
        #expect(TerminalLinkDetector.detectBarePath(in: noiseLine, atColumn: 49) == nil)
        #expect(TerminalLinkDetector.detectBarePath(in: noiseLine, atColumn: -1) == nil)
        #expect(TerminalLinkDetector.detectBarePath(in: noiseLine, atColumn: noiseLine.count) == nil)
    }

    @Test("TerminalFileLink resolves cwd first then repository root")
    func terminalLinkResolutionPrefersCwdThenRepoRoot() {
        let link = TerminalFileLink(
            path: "Sources/File.swift",
            line: 12,
            column: nil,
            range: "Sources/File.swift:12".startIndex..<"Sources/File.swift:12".endIndex
        )
        let cwd = URL(fileURLWithPath: "/repo/subdir")
        let repo = URL(fileURLWithPath: "/repo")

        let resolvedRepoFallback = link.resolve(
            workingDirectory: cwd,
            repositoryRoot: repo,
            fileExists: { $0.path == "/repo/Sources/File.swift" }
        )
        #expect(resolvedRepoFallback?.path == "/repo/Sources/File.swift")

        let resolvedCwdMatch = link.resolve(
            workingDirectory: cwd,
            repositoryRoot: repo,
            fileExists: { $0.path == "/repo/subdir/Sources/File.swift" }
        )
        #expect(resolvedCwdMatch?.path == "/repo/subdir/Sources/File.swift")
    }

    @Test("AgentChangeTracker suppresses recent editor saves and tracks agent edits")
    func agentChangeTrackerSuppressionWindow() {
        final class MutableClock: @unchecked Sendable {
            var now: Date
            init(_ now: Date) { self.now = now }
        }

        let clock = MutableClock(Date(timeIntervalSince1970: 1000))
        var tracker = AgentChangeTracker(suppressionWindow: 0.5, clock: { clock.now })
        let fileURL = URL(fileURLWithPath: "/tmp/example.swift")

        tracker.recordEditorSave(for: fileURL)
        clock.now = clock.now.addingTimeInterval(0.2)
        #expect(tracker.handleFileSystemEvent(for: fileURL) == .suppressedEditorSave)
        #expect(!tracker.isAgentTouched(fileURL))

        clock.now = clock.now.addingTimeInterval(1.0)
        #expect(tracker.handleFileSystemEvent(for: fileURL) == .externalAgentChange)
        #expect(tracker.isAgentTouched(fileURL))
        #expect(tracker.agentTouchedURLs == [fileURL.standardizedFileURL])
    }

    @Test("AgentChangeTracker suppresses repeated FSEvents within window and clears agent touch")
    func agentChangeTrackerRepeatedSuppressionAndClear() {
        final class MutableClock: @unchecked Sendable {
            var now: Date
            init(_ now: Date) { self.now = now }
        }

        let clock = MutableClock(Date(timeIntervalSince1970: 2000))
        var tracker = AgentChangeTracker(suppressionWindow: 0.5, clock: { clock.now })
        let fileURL = URL(fileURLWithPath: "/tmp/atomic-save.swift")
        let resolvedURL = fileURL.standardizedFileURL.resolvingSymlinksInPath()

        tracker.recordEditorSave(for: fileURL)
        clock.now = clock.now.addingTimeInterval(0.1)
        #expect(tracker.handleFileSystemEvent(for: fileURL) == .suppressedEditorSave)
        clock.now = clock.now.addingTimeInterval(0.15)
        #expect(tracker.handleFileSystemEvent(for: resolvedURL) == .suppressedEditorSave)
        clock.now = clock.now.addingTimeInterval(0.2)
        #expect(tracker.handleFileSystemEvent(for: fileURL) == .suppressedEditorSave)
        #expect(!tracker.isAgentTouched(fileURL))
        #expect(tracker.agentTouchedURLs.isEmpty)

        clock.now = clock.now.addingTimeInterval(0.2)
        #expect(tracker.handleFileSystemEvent(for: fileURL) == .externalAgentChange)
        #expect(tracker.isAgentTouched(fileURL))
        #expect(tracker.agentTouchedURLs == [fileURL.standardizedFileURL])

        tracker.clearAgentTouch(for: resolvedURL)
        #expect(!tracker.isAgentTouched(fileURL))
        #expect(tracker.agentTouchedURLs.isEmpty)

        #expect(tracker.handleFileSystemEvent(for: fileURL) == .externalAgentChange)
        #expect(tracker.isAgentTouched(fileURL))
        tracker.recordEditorSave(for: fileURL)
        #expect(!tracker.isAgentTouched(fileURL))
        #expect(tracker.agentTouchedURLs.isEmpty)
    }

    @Test("AgentChangeTracker exposes resolved agentTouchedPaths and evicts oldest entries past maxTrackedEntries")
    func agentChangeTrackerPathsAndBoundedEviction() {
        final class MutableClock: @unchecked Sendable {
            var now: Date
            init(_ now: Date) { self.now = now }
        }

        let clock = MutableClock(Date(timeIntervalSince1970: 3000))
        var tracker = AgentChangeTracker(
            suppressionWindow: 0.5,
            maxTrackedEntries: 3,
            clock: { clock.now }
        )

        let url1 = URL(fileURLWithPath: "/tmp/file1.swift")
        let url2 = URL(fileURLWithPath: "/tmp/file2.swift")
        let url3 = URL(fileURLWithPath: "/tmp/file3.swift")
        let url4 = URL(fileURLWithPath: "/tmp/file4.swift")

        _ = tracker.handleFileSystemEvent(for: url1)
        clock.now = clock.now.addingTimeInterval(1)
        _ = tracker.handleFileSystemEvent(for: url2)
        clock.now = clock.now.addingTimeInterval(1)
        _ = tracker.handleFileSystemEvent(for: url3)

        let expectedInitialPaths: Set<String> = [
            url1.standardizedFileURL.resolvingSymlinksInPath().path,
            url2.standardizedFileURL.resolvingSymlinksInPath().path,
            url3.standardizedFileURL.resolvingSymlinksInPath().path,
        ]
        #expect(tracker.agentTouchedPaths == expectedInitialPaths)
        #expect(tracker.agentTouchedURLs == [url3, url2, url1].map(\.standardizedFileURL))

        // Refresh url1 timestamp so url2 becomes the oldest entry.
        clock.now = clock.now.addingTimeInterval(1)
        _ = tracker.handleFileSystemEvent(for: url1)

        // Adding a 4th distinct file should evict url2 (the oldest).
        clock.now = clock.now.addingTimeInterval(1)
        _ = tracker.handleFileSystemEvent(for: url4)

        let expectedAfterEviction: Set<String> = [
            url1.standardizedFileURL.resolvingSymlinksInPath().path,
            url3.standardizedFileURL.resolvingSymlinksInPath().path,
            url4.standardizedFileURL.resolvingSymlinksInPath().path,
        ]
        #expect(tracker.agentTouchedPaths == expectedAfterEviction)
        #expect(!tracker.isAgentTouched(url2))
        #expect(tracker.agentTouchedURLs == [url4, url1, url3].map(\.standardizedFileURL))
    }

    @Test("WorkspaceState toggles panes and auto-expands center on openFile")
    func workspaceStatePaneTogglesAndFileOpen() {
        var workspace = WorkspaceState(rootURL: URL(fileURLWithPath: "/tmp/project"))

        workspace.toggleLeftPane(mode: .git)
        #expect(workspace.layout.isLeftVisible)
        #expect(workspace.layout.sidebarMode == .git)

        workspace.toggleLeftPane(mode: .git)
        #expect(!workspace.layout.isLeftVisible)

        workspace.toggleCenterPane()
        #expect(!workspace.layout.isCenterVisible)

        let opened = workspace.openFile(URL(fileURLWithPath: "/tmp/project/main.swift"), line: 15, column: 3)
        #expect(workspace.layout.isCenterVisible)
        #expect(workspace.activeEditorTabID == opened.id)
        #expect(workspace.activeEditorTab?.kind == .file(line: 15, column: 3))

        workspace.toggleRightPane()
        #expect(!workspace.layout.isRightVisible)
    }

    @Test("WorkspaceState auto-reloads clean tabs and flags dirty tabs on external change")
    func externalFileChangeBehaviorCleanVsDirtyTab() {
        let cleanURL = URL(fileURLWithPath: "/tmp/project/clean.swift")
        let dirtyURL = URL(fileURLWithPath: "/tmp/project/dirty.swift")
        let cleanTab = EditorTabItem(fileURL: cleanURL, isDirty: false)
        let dirtyTab = EditorTabItem(fileURL: dirtyURL, isDirty: true)

        var workspace = WorkspaceState(editorTabs: [cleanTab, dirtyTab])

        #expect(workspace.applyExternalFileChange(at: cleanURL) == .autoReload(tabID: cleanTab.id))
        #expect(!workspace.editorTabs[0].hasExternalUpdate)

        #expect(workspace.applyExternalFileChange(at: dirtyURL) == .promptConflictBanner(tabID: dirtyTab.id))
        #expect(workspace.editorTabs[1].hasExternalUpdate)
    }

    @Test("WorkspaceState opens diffs, closes tabs, and updates dirty state")
    func workspaceStateDiffAndTabLifecycle() {
        var workspace = WorkspaceState(rootURL: URL(fileURLWithPath: "/tmp/project"))
        let fileURL = URL(fileURLWithPath: "/tmp/project/App.swift")

        let diffTab = workspace.openDiff(fileURL, staged: false)
        #expect(workspace.activeEditorTabID == diffTab.id)
        #expect(diffTab.title == "App.swift (Diff)")

        let sameDiffTab = workspace.openDiff(fileURL, staged: false)
        #expect(sameDiffTab.id == diffTab.id)
        #expect(workspace.editorTabs.count == 1)

        let fileTab = workspace.openFile(fileURL)
        #expect(workspace.editorTabs.count == 2)
        workspace.markTabDirty(id: fileTab.id, isDirty: true)
        #expect(workspace.editorTabs[1].isDirty)

        workspace.markTabDirty(id: fileTab.id, isDirty: false)
        #expect(!workspace.editorTabs[1].isDirty)

        workspace.closeEditorTab(id: fileTab.id)
        #expect(workspace.editorTabs.count == 1)
        #expect(workspace.activeEditorTabID == diffTab.id)
    }

    @Test("FileTreeScanner sorts directories before files, loads lazily, and ignores build/git entries")
    func fileTreeScannerSortingLazyAndIgnore() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-tree-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        for ignored in [".git", ".build", ".swiftpm", "node_modules"] {
            try FileManager.default.createDirectory(
                at: tempRoot.appendingPathComponent(ignored),
                withIntermediateDirectories: true
            )
        }
        try Data().write(to: tempRoot.appendingPathComponent(".DS_Store"))

        let subDir = tempRoot.appendingPathComponent("betaDir")
        let alphaDir = tempRoot.appendingPathComponent("AlphaDir")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: alphaDir, withIntermediateDirectories: true)
        try Data("nested".utf8).write(to: subDir.appendingPathComponent("nested.swift"))

        try Data("a".utf8).write(to: tempRoot.appendingPathComponent("aFile.txt"))
        try Data("B".utf8).write(to: tempRoot.appendingPathComponent("BFile.txt"))

        var root = FileTreeScanner.rootNode(at: tempRoot)
        let children = try #require(root.children)

        #expect(children.map(\.name) == ["AlphaDir", "betaDir", "aFile.txt", "BFile.txt"])
        #expect(children.map(\.isDirectory) == [true, true, false, false])
        #expect(children[1].children == nil)

        var betaNode = children[1]
        FileTreeScanner.loadChildren(for: &betaNode)
        #expect(betaNode.children?.map(\.name) == ["nested.swift"])
        root.children?[1] = betaNode
        #expect(root.children?[1].children?.count == 1)
    }

    @Test("GitDiffParser parses hunks, line numbers, and builds single-hunk patches")
    func gitDiffParserParsesAndBuildsPatch() throws {
        let rawDiff = """
        diff --git a/Sources/App.swift b/Sources/App.swift
        index 1111111..2222222 100644
        --- a/Sources/App.swift
        +++ b/Sources/App.swift
        @@ -1,4 +1,5 @@
         import Foundation
        -let old = 1
        +let new = 2
        +let extra = 3
         let tail = true
        @@ -10,2 +11,3 @@
         func end() {
        +    print("done")
         }
        """

        let fileDiff = try #require(GitDiffParser.parseSingle(rawDiff))
        #expect(fileDiff.oldPath == "Sources/App.swift")
        #expect(fileDiff.newPath == "Sources/App.swift")
        #expect(fileDiff.hunks.count == 2)

        let first = fileDiff.hunks[0]
        #expect(first.oldStart == 1)
        #expect(first.oldCount == 4)
        #expect(first.newStart == 1)
        #expect(first.newCount == 5)
        #expect(first.lines.count == 5)
        #expect(first.lines[0].kind == .context)
        #expect(first.lines[0].oldLineNumber == 1)
        #expect(first.lines[0].newLineNumber == 1)
        #expect(first.lines[1].kind == .deleted)
        #expect(first.lines[1].oldLineNumber == 2)
        #expect(first.lines[1].newLineNumber == nil)
        #expect(first.lines[2].kind == .added)
        #expect(first.lines[2].oldLineNumber == nil)
        #expect(first.lines[2].newLineNumber == 2)

        let patch = try #require(fileDiff.buildPatch(for: 1))
        #expect(patch.contains("--- a/Sources/App.swift"))
        #expect(patch.contains("+++ b/Sources/App.swift"))
        #expect(patch.contains("@@ -10,2 +11,3 @@"))
        #expect(!patch.contains("@@ -1,4 +1,5 @@"))
        #expect(patch.hasSuffix("\n"))
    }

    @Test("GitDiffHunk sideBySideRows pairs context, balanced blocks, surplus deletions, and surplus additions")
    func gitDiffHunkSideBySideRows() {
        let contextLine = GitDiffLine(kind: .context, content: "let a = 1", oldLineNumber: 1, newLineNumber: 1)
        let del1 = GitDiffLine(kind: .deleted, content: "let b = 2", oldLineNumber: 2, newLineNumber: nil)
        let del2 = GitDiffLine(kind: .deleted, content: "let c = 3", oldLineNumber: 3, newLineNumber: nil)
        let add1 = GitDiffLine(kind: .added, content: "let b = 20", oldLineNumber: nil, newLineNumber: 2)
        let add2 = GitDiffLine(kind: .added, content: "let c = 30", oldLineNumber: nil, newLineNumber: 3)
        let add3 = GitDiffLine(kind: .added, content: "let d = 40", oldLineNumber: nil, newLineNumber: 4)
        let delOnly = GitDiffLine(kind: .deleted, content: "let e = 5", oldLineNumber: 4, newLineNumber: nil)
        let delOnly2 = GitDiffLine(kind: .deleted, content: "let f = 6", oldLineNumber: 5, newLineNumber: nil)
        let tailContext = GitDiffLine(kind: .context, content: "let g = 7", oldLineNumber: 6, newLineNumber: 5)
        let standaloneAdd = GitDiffLine(kind: .added, content: "let h = 8", oldLineNumber: nil, newLineNumber: 6)

        let hunk = GitDiffHunk(
            header: "@@ -1,6 +1,6 @@",
            oldStart: 1,
            oldCount: 6,
            newStart: 1,
            newCount: 6,
            lines: [
                contextLine,
                del1, del2, add1, add2, add3,
                delOnly, delOnly2,
                tailContext,
                standaloneAdd,
            ]
        )

        let rows = hunk.sideBySideRows()
        #expect(rows == [
            GitSideBySideRow(left: contextLine, right: contextLine),
            GitSideBySideRow(left: del1, right: add1),
            GitSideBySideRow(left: del2, right: add2),
            GitSideBySideRow(left: nil, right: add3),
            GitSideBySideRow(left: delOnly, right: nil),
            GitSideBySideRow(left: delOnly2, right: nil),
            GitSideBySideRow(left: tailContext, right: tailContext),
            GitSideBySideRow(left: nil, right: standaloneAdd),
        ])
    }

    @Test("GitService executes status, stage, diff, applyPatch, commit, and branch switching")
    func gitServiceTempRepoIntegration() async throws {
        let repoURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-git-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: repoURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: repoURL) }

        try runShellGit(["init", "-b", "main"], in: repoURL)
        try runShellGit(["config", "user.name", "Phasm Test"], in: repoURL)
        try runShellGit(["config", "user.email", "test@phasm.local"], in: repoURL)

        let fileURL = repoURL.appendingPathComponent("notes.txt")
        let initialLines = (1...20).map { "line \($0)" }.joined(separator: "\n") + "\n"
        try Data(initialLines.utf8).write(to: fileURL)

        let service = GitService()
        try await service.stage(in: repoURL, path: "notes.txt")
        try await service.commit(in: repoURL, message: "initial commit")

        var modified = (1...20).map { "line \($0)" }
        modified[1] = "line 2 edited"
        modified[17] = "line 18 edited"
        try Data((modified.joined(separator: "\n") + "\n").utf8).write(to: fileURL)

        let statusBefore = try await service.status(in: repoURL)
        #expect(statusBefore.branch.head == "main")
        #expect(statusBefore.unstagedEntries.map(\.path) == ["notes.txt"])

        let unstagedRaw = try await service.diff(in: repoURL, path: "notes.txt", staged: false)
        let parsed = try #require(GitDiffParser.parseSingle(unstagedRaw))
        #expect(parsed.hunks.count == 2)

        let firstHunkPatch = try #require(parsed.buildPatch(for: 0))
        try await service.applyPatch(in: repoURL, patch: firstHunkPatch, cached: true, reverse: false)

        let stagedRaw = try await service.diff(in: repoURL, path: "notes.txt", staged: true)
        let stagedParsed = try #require(GitDiffParser.parseSingle(stagedRaw))
        #expect(stagedParsed.hunks.count == 1)
        #expect(stagedRaw.contains("line 2 edited"))
        #expect(!stagedRaw.contains("line 18 edited"))

        try await service.commit(in: repoURL, message: "partial stage commit")
        let remainingDiff = try await service.diff(in: repoURL, path: "notes.txt", staged: false)
        let remainingParsed = try #require(GitDiffParser.parseSingle(remainingDiff))
        let remainingPatch = try #require(remainingParsed.buildPatch(for: 0))
        try await service.applyPatch(in: repoURL, patch: remainingPatch, cached: false, reverse: true)

        let statusClean = try await service.status(in: repoURL)
        #expect(statusClean.totalChangesCount == 0)

        try runShellGit(["branch", "feature/ui"], in: repoURL)
        let branches = try await service.branches(in: repoURL)
        #expect(Set(branches) == ["main", "feature/ui"])

        try await service.switchBranch(in: repoURL, name: "feature/ui")
        let switchedStatus = try await service.status(in: repoURL)
        #expect(switchedStatus.branch.head == "feature/ui")
    }

    @Test("FileWatcher filters .git and .build paths and debounces live directory events")
    func fileWatcherFilteringAndLiveDebounce() async throws {
        let fakeHome = URL(fileURLWithPath: "/Users/tester")
        #expect(!FileWatcher.shouldWatchRoot(URL(fileURLWithPath: "/"), homeDirectory: fakeHome))
        #expect(!FileWatcher.shouldWatchRoot(URL(fileURLWithPath: "/Users"), homeDirectory: fakeHome))
        #expect(!FileWatcher.shouldWatchRoot(fakeHome, homeDirectory: fakeHome))
        #expect(!FileWatcher.shouldWatchRoot(URL(fileURLWithPath: "/tmp"), homeDirectory: fakeHome))
        #expect(FileWatcher.shouldWatchRoot(URL(fileURLWithPath: "/Users/tester/proj/phasm"), homeDirectory: fakeHome))

        #expect(FileWatcher.shouldIgnore(path: "/repo/.git/index"))
        #expect(FileWatcher.shouldIgnore(path: "/repo/.build/debug/Phasm"))
        #expect(FileWatcher.shouldIgnore(path: "/Users/tester/Library/Caches/Phasm/control.sock"))
        #expect(FileWatcher.shouldIgnore(path: "/Users/tester/Library/Logs/app.log"))
        #expect(FileWatcher.shouldIgnore(path: "/Users/tester/.Trash/old.txt"))
        #expect(FileWatcher.shouldIgnore(path: "/repo/node_modules/pkg/index.js"))
        #expect(!FileWatcher.shouldIgnore(path: "/repo/Sources/App.swift"))

        let filtered = FileWatcher.filterRelevantURLs(from: [
            "/repo/.git/HEAD",
            "/repo/.build/checkouts/foo.swift",
            "/repo/Sources/Main.swift",
            "/repo/Sources/Main.swift",
        ])
        #expect(filtered == [URL(fileURLWithPath: "/repo/Sources/Main.swift").standardizedFileURL])

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempDir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        final class EventCapture: @unchecked Sendable {
            private let lock = NSLock()
            private(set) var batches: [[URL]] = []
            func append(_ urls: [URL]) {
                lock.lock()
                batches.append(urls)
                lock.unlock()
            }
            var allPaths: [String] {
                lock.lock()
                defer { lock.unlock() }
                return batches.flatMap { $0.map(\.lastPathComponent) }
            }
        }

        let capture = EventCapture()
        let watcher = FileWatcher(rootURL: tempDir, debounceInterval: 0.1) { urls in
            capture.append(urls)
        }
        watcher.start()
        defer { watcher.stop() }

        try await Task.sleep(for: .milliseconds(100))
        try Data("ignored".utf8).write(to: tempDir.appendingPathComponent(".git/HEAD"))
        try Data("hello".utf8).write(to: tempDir.appendingPathComponent("hello.swift"))

        for _ in 0..<20 {
            if capture.allPaths.contains("hello.swift") {
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }

        let observed = capture.allPaths
        #expect(observed.contains("hello.swift"))
        #expect(!observed.contains("HEAD"))
    }

    @Test("FileWatcher detects relevant git metadata changes and fires onGitMetadataChange")
    func fileWatcherGitMetadataDetection() async throws {
        #expect(FileWatcher.isGitMetadataChange(path: "/repo/.git/index"))
        #expect(FileWatcher.isGitMetadataChange(path: "/repo/.git/HEAD"))
        #expect(FileWatcher.isGitMetadataChange(path: "/repo/.git/refs/heads/main"))
        #expect(FileWatcher.isGitMetadataChange(path: "/repo/.git/packed-refs"))
        #expect(FileWatcher.isGitMetadataChange(path: "/repo/.git/MERGE_HEAD"))
        #expect(FileWatcher.isGitMetadataChange(path: "/repo/.git/REBASE_HEAD"))
        #expect(FileWatcher.isGitMetadataChange(path: "/repo/.git/CHERRY_PICK_HEAD"))
        #expect(FileWatcher.isGitMetadataChange(path: "/repo/.git/REVERT_HEAD"))

        #expect(!FileWatcher.isGitMetadataChange(path: "/repo/.git/index.lock"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/repo/.git/HEAD.lock"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/repo/.git/refs/heads/main.lock"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/repo/.git/objects/ab/cdef1234"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/repo/.git/logs/HEAD"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/repo/.git"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/repo/.git/COMMIT_EDITMSG"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/repo/Sources/App.swift"))
        #expect(!FileWatcher.isGitMetadataChange(path: "/repo/HEAD"))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-git-watch-\(UUID().uuidString)")
        let gitDir = tempDir.appendingPathComponent(".git")
        try FileManager.default.createDirectory(at: gitDir.appendingPathComponent("objects/ab"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: gitDir.appendingPathComponent("refs/heads"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        final class GitEventCapture: @unchecked Sendable {
            private let lock = NSLock()
            private(set) var gitEventCount = 0
            private(set) var fileURLs: [URL] = []

            func recordGitEvent() {
                lock.lock()
                gitEventCount += 1
                lock.unlock()
            }

            func recordFiles(_ urls: [URL]) {
                lock.lock()
                fileURLs.append(contentsOf: urls)
                lock.unlock()
            }

            var snapshot: (gitEventCount: Int, fileURLs: [URL]) {
                lock.lock()
                defer { lock.unlock() }
                return (gitEventCount, fileURLs)
            }

            func reset() {
                lock.lock()
                gitEventCount = 0
                fileURLs.removeAll()
                lock.unlock()
            }
        }

        let capture = GitEventCapture()
        let watcher = FileWatcher(
            rootURL: tempDir,
            debounceInterval: 0.05,
            onGitMetadataChange: {
                capture.recordGitEvent()
            },
            onChange: { urls in
                capture.recordFiles(urls)
            }
        )
        watcher.start()
        defer { watcher.stop() }

        // Drain any delayed FSEvents from initial directory setup before testing writes.
        try await Task.sleep(for: .milliseconds(350))
        capture.reset()

        try Data("lock".utf8).write(to: gitDir.appendingPathComponent("index.lock"))
        try Data("obj".utf8).write(to: gitDir.appendingPathComponent("objects/ab/1234"))
        try await Task.sleep(for: .milliseconds(250))

        #expect(capture.snapshot.gitEventCount == 0)
        #expect(capture.snapshot.fileURLs.isEmpty)

        try Data("ref: refs/heads/main\n".utf8).write(to: gitDir.appendingPathComponent("HEAD"))

        for _ in 0..<20 {
            if capture.snapshot.gitEventCount > 0 {
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }

        let finalSnapshot = capture.snapshot
        #expect(finalSnapshot.gitEventCount >= 1)
        #expect(finalSnapshot.fileURLs.isEmpty)
    }

    @Test("PhasmConfigLoader parses comments, sections, numbers, arrays, and overrides global with .phasm.toml")
    func phasmConfigLoaderParsesAndOverrides() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-config-\(UUID().uuidString)")
        let projectDir = tempDir.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let globalURL = tempDir.appendingPathComponent("global.toml")
        let globalTOML = """
        # Global config
        theme = "dark" # inline comment
        left_sidebar_width = 280.5

        [editor]
        font_name = "Menlo"
        font_size = 15
        tab_width = 2
        large_file_threshold_bytes = 524_288

        [files]
        ignored_directories = [
          ".git",
          ".build", # skip build artifacts
          "DerivedData",
        ]
        """
        try Data(globalTOML.utf8).write(to: globalURL)

        let projectTOML = """
        theme = "light"
        right_terminal_width = 480

        [editor]
        font_size = 16.5
        """
        try Data(projectTOML.utf8).write(to: projectDir.appendingPathComponent(".phasm.toml"))

        let config = PhasmConfigLoader.load(
            globalURL: globalURL,
            globalPluginsDirectory: nil,
            projectRoot: projectDir
        )
        #expect(config.theme == .light)
        #expect(config.editorFontName == "Menlo")
        #expect(config.editorFontSize == 16.5)
        #expect(config.tabWidth == 2)
        #expect(config.leftSidebarWidth == 280.5)
        #expect(config.rightTerminalWidth == 480)
        #expect(config.ignoredDirectories == [".git", ".build", "DerivedData"])
        #expect(config.largeFileThresholdBytes == 524_288)

        let missingConfig = PhasmConfigLoader.load(
            globalURL: tempDir.appendingPathComponent("missing.toml"),
            globalPluginsDirectory: nil,
            projectRoot: tempDir.appendingPathComponent("missing-repo")
        )
        #expect(missingConfig == PhasmConfig())
    }

    @Test("ProjectFileIndex skips ignored directories and FuzzyMatcher ranks boundary hits above loose matches")
    func projectFileIndexAndFuzzyMatcherRanking() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-index-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempRoot.appendingPathComponent(".build/debug"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempRoot.appendingPathComponent("Sources/Workspace"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempRoot.appendingPathComponent("Sources/Misc"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        try Data("git".utf8).write(to: tempRoot.appendingPathComponent(".git/config"))
        try Data("bin".utf8).write(to: tempRoot.appendingPathComponent(".build/debug/Phasm"))
        try Data("ws".utf8).write(to: tempRoot.appendingPathComponent("Sources/Workspace/WorkspaceState.swift"))
        try Data("loose".utf8).write(to: tempRoot.appendingPathComponent("Sources/Misc/bowser_test.swift"))
        try Data("ftn".utf8).write(to: tempRoot.appendingPathComponent("Sources/Workspace/FileTreeNode.swift"))
        try Data("aft".utf8).write(to: tempRoot.appendingPathComponent("Sources/Misc/afternoon.swift"))

        let entries = ProjectFileIndex.collectFiles(in: tempRoot)
        let paths = entries.map(\.relativePath)
        #expect(paths.contains("Sources/Workspace/WorkspaceState.swift"))
        #expect(paths.contains("Sources/Workspace/FileTreeNode.swift"))
        #expect(!paths.contains(".git/config"))
        #expect(!paths.contains(".build/debug/Phasm"))

        let wsRanked = FuzzyMatcher.filterAndRank(query: "ws", entries: entries)
        #expect(wsRanked.first?.fileName == "WorkspaceState.swift")

        let ftnRanked = FuzzyMatcher.filterAndRank(query: "ftn", entries: entries)
        #expect(ftnRanked.first?.fileName == "FileTreeNode.swift")

        let boundaryScore = try #require(FuzzyMatcher.score(query: "ftn", candidate: "FileTreeNode.swift"))
        let looseScore = try #require(FuzzyMatcher.score(query: "ftn", candidate: "afternoon.swift"))
        #expect(boundaryScore > looseScore)
    }

    @Test("ProjectFileIndex skips symlinked directories instead of indexing them as files")
    func projectFileIndexSkipsSymlinkedDirectories() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-symlink-index-\(UUID().uuidString)")
        let externalDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-symlink-target-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: externalDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: tempRoot)
            try? FileManager.default.removeItem(at: externalDir)
        }

        try Data("let a = 1".utf8).write(to: tempRoot.appendingPathComponent("Sources/Real.swift"))
        try Data("let ext = 2".utf8).write(to: externalDir.appendingPathComponent("External.swift"))

        let dirSymlink = tempRoot.appendingPathComponent("LinkedDir")
        try FileManager.default.createSymbolicLink(at: dirSymlink, withDestinationURL: externalDir)

        let fileSymlink = tempRoot.appendingPathComponent("Sources/LinkedFile.swift")
        try FileManager.default.createSymbolicLink(
            at: fileSymlink,
            withDestinationURL: externalDir.appendingPathComponent("External.swift")
        )

        let entries = ProjectFileIndex.collectFiles(in: tempRoot)
        let paths = entries.map(\.relativePath)

        #expect(paths.contains("Sources/Real.swift"))
        #expect(paths.contains("Sources/LinkedFile.swift"))
        #expect(!paths.contains("LinkedDir"))
        #expect(!paths.contains(externalDir.lastPathComponent))
    }

    @Test("WorkspaceState tracks deduplicated recent files and combines recentAndAgentFiles")
    func workspaceStateRecentAndAgentFiles() {
        var workspace = WorkspaceState(rootURL: URL(fileURLWithPath: "/tmp/project"))
        let fileA = URL(fileURLWithPath: "/tmp/project/A.swift")
        let fileB = URL(fileURLWithPath: "/tmp/project/B.swift")
        let fileC = URL(fileURLWithPath: "/tmp/project/C.swift")

        workspace.openFile(fileA)
        workspace.openFile(fileB)
        workspace.openFile(fileA)
        #expect(workspace.recentFileURLs == [fileA.standardizedFileURL, fileB.standardizedFileURL])

        _ = workspace.applyExternalFileChange(at: fileC)
        _ = workspace.applyExternalFileChange(at: fileB)

        let combined = workspace.recentAndAgentFiles()
        #expect(combined.map(\.url) == [
            fileB.standardizedFileURL,
            fileC.standardizedFileURL,
            fileA.standardizedFileURL,
        ])
        #expect(combined.map(\.isAgentTouched) == [true, true, false])
    }

    @Test("WorkspaceState splits and closes terminal panes and tabs")
    func workspaceStateTerminalSplitsAndTabs() {
        let cwd = URL(fileURLWithPath: "/tmp/project")
        let initial = TerminalSession(title: "zsh 1", workingDirectory: cwd)
        var workspace = WorkspaceState(
            rootURL: cwd,
            terminalSessions: [initial],
            activeTerminalSessionID: initial.id
        )

        let secondTab = workspace.addTerminalSession(workingDirectory: cwd)
        #expect(workspace.terminalSessions.count == 2)
        #expect(workspace.activeTerminalSessionID == secondTab.id)

        let splitLeaf = workspace.splitTerminalSession(
            tabID: secondTab.id,
            targetLeafID: secondTab.id,
            axis: .vertical
        )
        #expect(splitLeaf != nil)
        #expect(workspace.terminalSessions[1].splitRoot.leafSessionIDs == [secondTab.id, splitLeaf!])

        let closeSplitOutcome = workspace.closeTerminalLeaf(tabID: secondTab.id, leafID: splitLeaf!)
        #expect(closeSplitOutcome == .closedLeaf(tabID: secondTab.id, nextFocusLeafID: secondTab.id))
        #expect(workspace.terminalSessions[1].splitRoot == .leaf(sessionID: secondTab.id))

        let closeTabOutcome = workspace.closeTerminalLeaf(tabID: secondTab.id, leafID: secondTab.id)
        #expect(closeTabOutcome == .closedTab(closedTabID: secondTab.id, nextActiveTabID: initial.id))
        #expect(workspace.terminalSessions.count == 1)
        #expect(workspace.activeTerminalSessionID == initial.id)
    }

    @Test("RipgrepJSONParser parses matches, ignores non-match events and malformed lines")
    func ripgrepJSONParserParsesAndFilters() {
        let rootURL = URL(fileURLWithPath: "/tmp/phasm-repo")
        let ndjson = """
        {"type":"begin","data":{"path":{"text":"Sources/App.swift"}}}
        not valid json
        {"type":"match","data":{"path":{"text":"Sources/App.swift"},"lines":{"text":"    let needle = 42\\n"},"line_number":18,"submatches":[{"match":{"text":"needle"},"start":8,"end":14}]}}
        {"type":"match","data":{"path":{"text":"./README.md"},"lines":{"text":"needle in docs\\r\\n"},"line_number":3,"submatches":[{"match":{"text":"needle"},"start":0,"end":6}]}}
        {"type":"match","data":{"path":{"text":""},"lines":{"text":"skip"},"line_number":1}}
        {"type":"context","data":{"path":{"text":"Sources/App.swift"},"lines":{"text":"other"},"line_number":19}}
        {"type":"summary","data":{"stats":{"matches":2}}}
        """

        let matches = RipgrepJSONParser.parse(output: ndjson, rootURL: rootURL)
        #expect(matches.count == 2)

        #expect(matches[0].url == rootURL.appendingPathComponent("Sources/App.swift").standardizedFileURL)
        #expect(matches[0].relativePath == "Sources/App.swift")
        #expect(matches[0].line == 18)
        #expect(matches[0].column == 9)
        #expect(matches[0].lineText == "    let needle = 42")

        #expect(matches[1].url == rootURL.appendingPathComponent("README.md").standardizedFileURL)
        #expect(matches[1].relativePath == "README.md")
        #expect(matches[1].line == 3)
        #expect(matches[1].column == 1)
        #expect(matches[1].lineText == "needle in docs")
    }

    @Test("RipgrepSearchService searches temporary directory and respects ignored directories")
    func ripgrepSearchServiceIntegration() async throws {
        guard RipgrepSearchService.findRipgrepExecutable() != nil else {
            return
        }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-rg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: tempRoot.appendingPathComponent("Sources"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: tempRoot.appendingPathComponent(".build"),
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        try Data("alpha\nlet searchNeedle = 123\nomega\n".utf8)
            .write(to: tempRoot.appendingPathComponent("Sources/Sample.swift"))
        try Data("let searchNeedle = 999\n".utf8)
            .write(to: tempRoot.appendingPathComponent(".build/Ignored.swift"))

        let service = RipgrepSearchService()
        let matches = try await service.search(
            query: "searchNeedle",
            in: tempRoot,
            ignoredDirectories: [".build", ".git"]
        )

        #expect(matches.count == 1)
        #expect(matches[0].relativePath == "Sources/Sample.swift")
        #expect(matches[0].line == 2)
        #expect(matches[0].column == 5)
        #expect(matches[0].lineText == "let searchNeedle = 123")

        let emptyMatches = try await service.search(query: "noSuchSymbolAnywhere", in: tempRoot)
        #expect(emptyMatches.isEmpty)
    }

    @Test("RipgrepSearchService resolves rg from PATH, standard fallbacks, login shell PATH, or nil")
    func ripgrepExecutableResolutionOrder() {
        let fromPath = RipgrepSearchService.findRipgrepExecutable(
            environment: ["PATH": "/custom/bin:/opt/homebrew/bin"],
            isExecutableFile: { $0 == "/custom/bin/rg" || $0 == "/opt/homebrew/bin/rg" },
            loginShellPathProvider: {
                Issue.record("loginShellPathProvider should not be called when rg is in PATH")
                return nil
            }
        )
        #expect(fromPath == URL(fileURLWithPath: "/custom/bin/rg"))

        let fromFallback = RipgrepSearchService.findRipgrepExecutable(
            environment: ["PATH": "/empty/bin", "HOME": "/Users/tester"],
            isExecutableFile: { $0 == "/Users/tester/.cargo/bin/rg" },
            loginShellPathProvider: {
                Issue.record("loginShellPathProvider should not be called when rg is in fallback directories")
                return nil
            }
        )
        #expect(fromFallback == URL(fileURLWithPath: "/Users/tester/.cargo/bin/rg"))

        let fromLoginShell = RipgrepSearchService.findRipgrepExecutable(
            environment: ["PATH": "/usr/bin"],
            isExecutableFile: { $0 == "/opt/mise/shims/rg" },
            loginShellPathProvider: { "/usr/bin:/opt/mise/shims" }
        )
        #expect(fromLoginShell == URL(fileURLWithPath: "/opt/mise/shims/rg"))

        let missing = RipgrepSearchService.findRipgrepExecutable(
            environment: ["PATH": "/empty/bin"],
            isExecutableFile: { _ in false },
            loginShellPathProvider: { "/also/empty" }
        )
        #expect(missing == nil)
    }

    @Test("TerminalLinkDetector picks link around column and parses file URLs")
    func terminalLinkDetectorAroundColumnAndFileURLs() {
        let row = "first Sources/A.swift:10:2 then Sources/B.swift:25:7 end"
        let firstStart = row.distance(from: row.startIndex, to: row.range(of: "Sources/A.swift:10:2")!.lowerBound)
        let secondStart = row.distance(from: row.startIndex, to: row.range(of: "Sources/B.swift:25:7")!.lowerBound)

        let hitFirst = TerminalLinkDetector.detectLink(in: row, aroundColumn: firstStart + 3)
        #expect(hitFirst?.path == "Sources/A.swift")
        #expect(hitFirst?.line == 10)
        #expect(hitFirst?.column == 2)

        let hitSecond = TerminalLinkDetector.detectLink(in: row, aroundColumn: secondStart + 4)
        #expect(hitSecond?.path == "Sources/B.swift")
        #expect(hitSecond?.line == 25)
        #expect(hitSecond?.column == 7)

        let hitFallback = TerminalLinkDetector.detectLink(in: row, aroundColumn: -1)
        #expect(hitFallback?.path == "Sources/A.swift")

        let parsedFragment = TerminalLinkDetector.parseFileURL("file:///tmp/Sources/App.swift#L42:9")
        #expect(parsedFragment?.path == "/tmp/Sources/App.swift")
        #expect(parsedFragment?.line == 42)
        #expect(parsedFragment?.column == 9)

        let parsedColon = TerminalLinkDetector.parseFileURL("file:///tmp/Sources/App.swift:15:3")
        #expect(parsedColon?.path == "/tmp/Sources/App.swift")
        #expect(parsedColon?.line == 15)
        #expect(parsedColon?.column == 3)

        let parsedPlain = TerminalLinkDetector.parseFileURL("file://localhost/tmp/My%20File.swift")
        #expect(parsedPlain?.path == "/tmp/My File.swift")
        #expect(parsedPlain?.line == nil)
        #expect(parsedPlain?.column == nil)

        #expect(TerminalLinkDetector.parseFileURL("https://example.com/a.swift:1") == nil)
    }

    @Test("TerminalLinkDetector parses external HTTP/HTTPS URLs and deeplinks")
    func terminalLinkDetectorParsesExternalURLs() {
        #expect(TerminalLinkDetector.parseExternalURL("https://example.com/path")?.absoluteString == "https://example.com/path")
        #expect(TerminalLinkDetector.parseExternalURL("http://localhost:3000/path?a=1#frag")?.absoluteString == "http://localhost:3000/path?a=1#frag")
        #expect(TerminalLinkDetector.parseExternalURL("slack://open?team=T1")?.absoluteString == "slack://open?team=T1")
        #expect(TerminalLinkDetector.parseExternalURL("vscode://file/tmp/a.swift:10")?.absoluteString == "vscode://file/tmp/a.swift:10")
        #expect(TerminalLinkDetector.parseExternalURL("cursor://file/Users/dev/app.swift:42")?.absoluteString == "cursor://file/Users/dev/app.swift:42")
        #expect(TerminalLinkDetector.parseExternalURL("antigravity://workspace/open")?.absoluteString == "antigravity://workspace/open")
        #expect(TerminalLinkDetector.parseExternalURL("mailto:test@example.com")?.absoluteString == "mailto:test@example.com")
        #expect(TerminalLinkDetector.parseExternalURL("tel:+15551234567")?.absoluteString == "tel:+15551234567")
        #expect(TerminalLinkDetector.parseExternalURL("https://example.com/путь") != nil)

        #expect(TerminalLinkDetector.parseExternalURL("file:///tmp/a") == nil)
        #expect(TerminalLinkDetector.parseExternalURL("javascript:alert(1)") == nil)
        #expect(TerminalLinkDetector.parseExternalURL("data:text/html,hi") == nil)
        #expect(TerminalLinkDetector.parseExternalURL("blob:https://example.com/123") == nil)
        #expect(TerminalLinkDetector.parseExternalURL("about:blank") == nil)
        #expect(TerminalLinkDetector.parseExternalURL("foo://") == nil)
        #expect(TerminalLinkDetector.parseExternalURL("foo:///") == nil)
        #expect(TerminalLinkDetector.parseExternalURL("mailto:") == nil)
        #expect(TerminalLinkDetector.parseExternalURL("Sources/App.swift:10") == nil)
    }

    @Test("TerminalLinkDetector detects external URLs and deeplinks at column")
    func terminalLinkDetectorDetectsExternalURLs() throws {
        func col(_ text: String, _ needle: String) -> Int {
            text.distance(from: text.startIndex, to: text.range(of: needle)!.lowerBound)
        }

        let webLine = "Open http://localhost:3000/path?a=1#frag or https://example.com/page now"
        #expect(
            TerminalLinkDetector.detectExternalURL(in: webLine, atColumn: col(webLine, "localhost"))?.absoluteString
                == "http://localhost:3000/path?a=1#frag"
        )
        #expect(
            TerminalLinkDetector.detectExternalURL(in: webLine, atColumn: col(webLine, "example.com"))?.absoluteString
                == "https://example.com/page"
        )
        #expect(TerminalLinkDetector.detectExternalURL(in: webLine, atColumn: 1) == nil)
        #expect(TerminalLinkDetector.detectExternalURL(in: webLine, atColumn: -1) == nil)
        #expect(TerminalLinkDetector.detectExternalURL(in: webLine, atColumn: webLine.count) == nil)

        let deeplinkLine = "slack://open?team=T1 vscode://file/tmp/a.swift:10 cursor://file/tmp/b.swift antigravity://open/1 mailto:test@example.com"
        #expect(
            TerminalLinkDetector.detectExternalURL(in: deeplinkLine, atColumn: col(deeplinkLine, "slack://"))?.absoluteString
                == "slack://open?team=T1"
        )
        #expect(
            TerminalLinkDetector.detectExternalURL(in: deeplinkLine, atColumn: col(deeplinkLine, "vscode://"))?.absoluteString
                == "vscode://file/tmp/a.swift:10"
        )
        #expect(
            TerminalLinkDetector.detectExternalURL(in: deeplinkLine, atColumn: col(deeplinkLine, "cursor://"))?.absoluteString
                == "cursor://file/tmp/b.swift"
        )
        #expect(
            TerminalLinkDetector.detectExternalURL(in: deeplinkLine, atColumn: col(deeplinkLine, "antigravity://"))?.absoluteString
                == "antigravity://open/1"
        )
        #expect(
            TerminalLinkDetector.detectExternalURL(in: deeplinkLine, atColumn: col(deeplinkLine, "mailto:"))?.absoluteString
                == "mailto:test@example.com"
        )

        let wrappedLine = "See (https://example.com/a), <https://example.com>, \"https://example.com.\""
        #expect(
            TerminalLinkDetector.detectExternalURL(in: wrappedLine, atColumn: col(wrappedLine, "example.com/a"))?.absoluteString
                == "https://example.com/a"
        )
        #expect(
            TerminalLinkDetector.detectExternalURL(in: wrappedLine, atColumn: col(wrappedLine, "<https://"))?.absoluteString
                == "https://example.com"
        )
        #expect(
            TerminalLinkDetector.detectExternalURL(in: wrappedLine, atColumn: col(wrappedLine, "\"https://"))?.absoluteString
                == "https://example.com"
        )

        let mdLine = "Read [docs](https://example.com/path) today"
        #expect(
            TerminalLinkDetector.detectExternalURL(in: mdLine, atColumn: col(mdLine, "https://"))?.absoluteString
                == "https://example.com/path"
        )
        #expect(TerminalLinkDetector.detectExternalURL(in: mdLine, atColumn: col(mdLine, "docs")) == nil)

        let wikiURL = "https://en.wikipedia.org/wiki/Swift_(programming_language)"
        let wikiLine = "Ref (\(wikiURL)) and [Swift](\(wikiURL))"
        #expect(
            TerminalLinkDetector.detectExternalURL(in: wikiLine, atColumn: col(wikiLine, "en.wikipedia.org"))?.absoluteString
                == wikiURL
        )
        let secondWikiStart = wikiLine.distance(
            from: wikiLine.startIndex,
            to: wikiLine.range(of: "[Swift](")!.upperBound
        )
        #expect(
            TerminalLinkDetector.detectExternalURL(in: wikiLine, atColumn: secondWikiStart + 4)?.absoluteString
                == wikiURL
        )

        let rejectedLine = "file:///tmp/a javascript:alert(1) data:text/html,hi Sources/App.swift:10"
        #expect(TerminalLinkDetector.detectExternalURL(in: rejectedLine, atColumn: col(rejectedLine, "file://")) == nil)
        #expect(TerminalLinkDetector.detectExternalURL(in: rejectedLine, atColumn: col(rejectedLine, "javascript:")) == nil)
        #expect(TerminalLinkDetector.detectExternalURL(in: rejectedLine, atColumn: col(rejectedLine, "data:")) == nil)
        #expect(TerminalLinkDetector.detectExternalURL(in: rejectedLine, atColumn: col(rejectedLine, "Sources/")) == nil)
    }

    @Test("PhasmConfigLoader provides default agents and overrides or extends via [[agents]]")
    func phasmConfigLoaderAgentsParsing() {
        let defaults = PhasmConfig()
        #expect(defaults.agents.map(\.name) == ["Claude Code", "Codex", "Antigravity", "OpenCode"])
        #expect(defaults.agents.map(\.command) == ["claude", "codex", "agy", "opencode"])

        let toml = """
        theme = "dark"

        [[agents]]
        name = "Claude Code"
        command = "claude --model opus"

        [[agents]]
        name = "Aider"
        command = "aider --watch"

        [[agents]]
        name = "Incomplete"

        [editor]
        tab_width = 2
        """

        let parsed = PhasmConfigLoader.parse(toml)
        #expect(parsed.theme == .dark)
        #expect(parsed.tabWidth == 2)
        #expect(parsed.agents.count == 5)
        #expect(parsed.agents[0].name == "Claude Code")
        #expect(parsed.agents[0].command == "claude --model opus")
        #expect(parsed.agents[1].command == "codex")
        #expect(parsed.agents[4].name == "Aider")
        #expect(parsed.agents[4].command == "aider --watch")
    }

    @Test("MainPaneNode splits groups, selects tabs, closes tabs, and collapses empty split branches")
    func mainPaneNodeSplitSelectCloseAndCollapse() {
        let fileA = MainTabItem(fileURL: URL(fileURLWithPath: "/tmp/A.swift"), kind: .file())
        let fileB = MainTabItem(fileURL: URL(fileURLWithPath: "/tmp/B.swift"), kind: .file())
        let diffB = MainTabItem(fileURL: URL(fileURLWithPath: "/tmp/B.swift"), kind: .diff(staged: false))

        let rootGroup = MainTabGroup(tabs: [fileA])
        var root = MainPaneNode.tabs(rootGroup)

        #expect(root.allTabGroups.count == 1)
        #expect(root.tab(withID: fileA.id)?.title == "A.swift")

        let secondGroupID = root.splitGroup(id: rootGroup.id, axis: .vertical, newTab: fileB, ratio: 0.6)
        #expect(root.allTabGroups.count == 2)
        #expect(root.group(for: secondGroupID)?.activeTabID == fileB.id)

        root.openTab(diffB, in: secondGroupID)
        #expect(root.group(for: secondGroupID)?.tabs.count == 2)
        #expect(root.group(for: secondGroupID)?.activeTabID == diffB.id)

        root.selectTab(id: fileB.id, in: secondGroupID)
        #expect(root.group(for: secondGroupID)?.activeTabID == fileB.id)

        let closedFirst = root.closeTab(id: fileB.id, in: secondGroupID)
        #expect(closedFirst)
        #expect(root.group(for: secondGroupID)?.tabs.map(\.id) == [diffB.id])
        #expect(root.group(for: secondGroupID)?.activeTabID == diffB.id)

        // Closing last tab in secondGroup collapses the split back to rootGroup
        let closedSecond = root.closeTab(id: diffB.id, in: secondGroupID)
        #expect(closedSecond)
        #expect(root.allTabGroups.count == 1)
        #expect(root.group(for: rootGroup.id)?.tabs.map(\.id) == [fileA.id])

        // Closing last tab at root keeps an empty MainTabGroup
        let closedRoot = root.closeTab(id: fileA.id, in: rootGroup.id)
        #expect(closedRoot)
        #expect(root.allTabGroups.count == 1)
        #expect(root.allTabGroups[0].tabs.isEmpty)
        #expect(root.allTabGroups[0].activeTabID == nil)
    }

    @Test("MainPaneNode and WorkspaceContext closeGroup collapses empty splits and preserves last group")
    func mainPaneNodeAndWorkspaceCloseEmptyGroup() {
        let fileA = MainTabItem(fileURL: URL(fileURLWithPath: "/tmp/A.swift"), kind: .file())
        let rootGroup = MainTabGroup(tabs: [fileA])
        var root = MainPaneNode.tabs(rootGroup)

        let closedSole = root.closeGroup(id: rootGroup.id)
        #expect(!closedSole)
        #expect(root.allTabGroups.count == 1)
        #expect(root.group(for: rootGroup.id)?.tabs.map(\.id) == [fileA.id])

        let emptyRightID = root.splitGroup(id: rootGroup.id, axis: .vertical)
        #expect(root.allTabGroups.count == 2)
        #expect(root.group(for: emptyRightID)?.tabs.isEmpty == true)

        let closedEmptyRight = root.closeGroup(id: emptyRightID)
        #expect(closedEmptyRight)
        #expect(root.allTabGroups.count == 1)
        #expect(root.group(for: rootGroup.id)?.tabs.map(\.id) == [fileA.id])

        let secondID = root.splitGroup(id: rootGroup.id, axis: .vertical)
        let thirdID = root.splitGroup(id: secondID, axis: .horizontal)
        #expect(root.allTabGroups.count == 3)

        let closedNested = root.closeGroup(id: secondID)
        #expect(closedNested)
        #expect(root.allTabGroups.count == 2)
        #expect(root.group(for: rootGroup.id) != nil)
        #expect(root.group(for: secondID) == nil)
        #expect(root.group(for: thirdID) != nil)

        var workspace = WorkspaceContext(rootURL: URL(fileURLWithPath: "/tmp/close-group-ws"))
        let initialGroupID = workspace.activeGroupID
        workspace.openFile(URL(fileURLWithPath: "/tmp/close-group-ws/Main.swift"))
        let splitGroupID = workspace.splitGroup(axis: .vertical)
        #expect(workspace.activeGroupID == splitGroupID)
        #expect(workspace.mainPaneRoot.allTabGroups.count == 2)

        let closedActiveSplit = workspace.closeGroup()
        #expect(closedActiveSplit)
        #expect(workspace.mainPaneRoot.allTabGroups.count == 1)
        #expect(workspace.activeGroupID == initialGroupID)
        let closedRemaining = workspace.closeGroup()
        #expect(!closedRemaining)
        #expect(workspace.mainPaneRoot.allTabGroups.count == 1)
    }

    @Test("AppWorkspaceState manages multi-workspace switching, terminal works, project tree, and per-workspace agent tracking")
    func appWorkspaceStateMultiWorkspaceAndTerminalWorks() {
        let repoA = URL(fileURLWithPath: "/tmp/repo-a")
        let repoB = URL(fileURLWithPath: "/tmp/repo-b")
        var state = AppWorkspaceState()

        #expect(state.visibleSections == SidebarSection.defaultVisibleSections)
        state.toggleSection(.workspaces)
        #expect(state.isSidebarVisible)
        #expect(state.visibleSections == [.git])
        // Hiding last visible section collapses sidebar while preserving visibleSections
        state.toggleSection(.git)
        #expect(!state.isSidebarVisible)
        #expect(state.visibleSections == [.git])
        // Collapse toggle restores preserved visibleSections
        state.toggleSidebarCollapse()
        #expect(state.isSidebarVisible)
        #expect(state.visibleSections == [.git])
        // Clicking section while collapsed opens only that section
        state.toggleSidebarCollapse()
        #expect(!state.isSidebarVisible)
        state.toggleSection(.git)
        #expect(state.isSidebarVisible)
        #expect(state.visibleSections == [.git])
        #expect(state.focusedSection == .git)
        // openOnlySection selects single section and expands sidebar
        state.openOnlySection(.workspaces)
        #expect(state.isSidebarVisible)
        #expect(state.visibleSections == [.workspaces])
        #expect(state.focusedSection == .workspaces)

        let wsA = state.addOrSelectWorkspace(rootURL: repoA)
        let wsB = state.addOrSelectWorkspace(rootURL: repoB)
        #expect(state.workspaces.count == 2)
        #expect(state.activeWorkspaceID == wsB.id)

        // Deduplicates existing workspace
        let reselectedA = state.addOrSelectWorkspace(rootURL: repoA)
        #expect(reselectedA.id == wsA.id)
        #expect(state.workspaces.count == 2)
        #expect(state.activeWorkspaceID == wsA.id)

        // Open project tree and terminal in workspace A
        let treeTabA = state.workspaces[0].openProjectTree()
        #expect(treeTabA.kind == .projectTree)
        #expect(treeTabA.title == "Files")
        let sameTreeTabA = state.workspaces[0].openProjectTree()
        #expect(sameTreeTabA.id == treeTabA.id)

        let sessionA = TerminalSession(
            title: "claude",
            workingDirectory: repoA,
            foregroundProcess: "claude",
            activity: .running,
            lastCommandDurationNanos: 1_500_000_000,
            lastExitCode: 0
        )
        let termTabA = state.workspaces[0].openTerminal(sessionA)

        // Open terminal in workspace B inside a split group
        let sessionB = TerminalSession(
            title: "codex",
            workingDirectory: repoB,
            foregroundProcess: "codex",
            activity: .bell,
            lastCommandDurationNanos: 2_000_000_000,
            lastExitCode: 1
        )
        let termTabB = MainTabItem(fileURL: repoB, kind: .terminal(sessionB))
        let splitGroupB = state.workspaces[1].splitGroup(axis: .vertical, newTab: termTabB)
        #expect(state.workspaces[1].activeGroupID == splitGroupB)

        // Cross-workspace terminal works listing
        let works = state.allTerminalWorks()
        #expect(works.count == 2)
        #expect(works[0].workspaceID == wsA.id)
        #expect(works[0].tabID == termTabA.id)
        #expect(works[0].lastCommandDurationNanos == 1_500_000_000)
        #expect(works[0].lastExitCode == 0)
        #expect(works[1].workspaceID == wsB.id)
        #expect(works[1].tabID == termTabB.id)
        #expect(works[1].groupID == splitGroupB)
        #expect(works[1].lastExitCode == 1)

        // Focus terminal in workspace B switches active workspace & group tab
        state.selectWorkspace(id: wsA.id)
        #expect(state.activeWorkspaceID == wsA.id)
        state.focusTerminal(tabID: termTabB.id, in: wsB.id)
        #expect(state.activeWorkspaceID == wsB.id)
        #expect(state.activeWorkspace?.mainPaneRoot.group(for: splitGroupB)?.activeTabID == termTabB.id)

        // Per-workspace AgentChangeTracker reactivity
        let cleanFileA = repoA.appendingPathComponent("Clean.swift")
        let dirtyFileB = repoB.appendingPathComponent("Dirty.swift")
        let cleanTab = state.workspaces[0].openFile(cleanFileA)
        let dirtyTab = state.workspaces[1].openFile(dirtyFileB)
        state.workspaces[1].mainPaneRoot.updateTab(id: dirtyTab.id) { $0.isDirty = true }

        #expect(state.workspaces[0].applyExternalFileChange(at: cleanFileA) == .autoReload(tabID: cleanTab.id))
        #expect(state.workspaces[1].applyExternalFileChange(at: dirtyFileB) == .promptConflictBanner(tabID: dirtyTab.id))
        #expect(state.workspaces[0].agentTracker.isAgentTouched(cleanFileA))
        #expect(!state.workspaces[0].agentTracker.isAgentTouched(dirtyFileB))
        #expect(state.workspaces[1].agentTracker.isAgentTouched(dirtyFileB))

        // Removing active workspace selects remaining workspace
        state.removeWorkspace(id: wsB.id)
        #expect(state.workspaces.count == 1)
        #expect(state.activeWorkspaceID == wsA.id)
    }

    @Test("WorkspaceContext updates terminal sessions, splits/closes terminal leaves, and tracks dirty state")
    func workspaceContextTerminalLeafAndDirtyHelpers() {
        let repo = URL(fileURLWithPath: "/tmp/repo-helpers")
        var state = AppWorkspaceState()
        let ws = state.addOrSelectWorkspace(rootURL: repo)

        let session = TerminalSession(
            title: "Claude Code",
            workingDirectory: repo,
            foregroundProcess: "claude",
            activity: .running,
            initialCommand: "claude"
        )
        let termTab = MainTabItem(fileURL: repo, kind: .terminal(session))
        state.updateActiveWorkspace { context in
            context.openTab(termTab)
        }

        let fileURL = repo.appendingPathComponent("Main.swift")
        state.updateActiveWorkspace { context in
            let fileTab = context.openFile(fileURL)
            context.markTabDirty(id: fileTab.id, isDirty: true)
            #expect(context.activeTab?.isDirty == true)
            _ = context.applyExternalFileChange(at: fileURL)
            #expect(context.activeTab?.hasExternalUpdate == true)
            context.clearExternalUpdate(id: fileTab.id)
            #expect(context.activeTab?.hasExternalUpdate == false)
            context.markTabDirty(id: fileTab.id, isDirty: false)
            #expect(context.activeTab?.isDirty == false)
        }

        state.updateWorkspace(id: ws.id) { context in
            let newLeaf = context.splitTerminalLeaf(tabID: termTab.id, targetLeafID: session.id, axis: .vertical)
            #expect(newLeaf != nil)
            let updated = context.updateTerminalSession(tabID: termTab.id) { sess in
                sess.title = "Claude Active"
                sess.lastExitCode = 0
                sess.lastCommandDurationNanos = 42_000_000
            }
            #expect(updated)
            #expect(context.mainPaneRoot.tab(withID: termTab.id)?.title == "Claude Active")

            let leafOutcome = context.closeTerminalLeaf(tabID: termTab.id, leafID: newLeaf!)
            #expect(leafOutcome == .closedLeaf(tabID: termTab.id, nextFocusLeafID: session.id))

            let tabOutcome = context.closeTerminalLeaf(tabID: termTab.id, leafID: session.id)
            if case .closedTab(let closedTabID, _) = tabOutcome {
                #expect(closedTabID == termTab.id)
            } else {
                Issue.record("Expected closing last terminal leaf to close the tab")
            }
            #expect(context.mainPaneRoot.tab(withID: termTab.id) == nil)
        }
    }

    @Test("Terminal close confirmation copy formats single and multi-pane prompts")
    func terminalCloseConfirmationCopy() {
        let repo = URL(fileURLWithPath: "/tmp/repo-confirm")
        var session = TerminalSession(title: "zsh", workingDirectory: repo)

        let single = TerminalCloseConfirmation.make(session: session, closingPaneOnly: false)
        #expect(single.title == "Close \"zsh\"?")
        #expect(single.confirmButtonTitle == "Close Terminal")
        #expect(single.message == "Closing this terminal will terminate any running process.")

        session.splitRoot = session.splitRoot.splitting(
            targetID: session.id,
            axis: .vertical,
            newSessionID: UUID()
        )
        let multiTab = TerminalCloseConfirmation.make(session: session, closingPaneOnly: false)
        #expect(multiTab.title == "Close \"zsh\"?")
        #expect(multiTab.confirmButtonTitle == "Close Terminal")
        #expect(multiTab.message.contains("2 panes"))

        let multiPane = TerminalCloseConfirmation.make(session: session, closingPaneOnly: true)
        #expect(multiPane.title == "Close terminal pane in \"zsh\"?")
        #expect(multiPane.confirmButtonTitle == "Close Pane")
        #expect(multiPane.message.contains("2 panes"))
    }

    @Test("Workspace close summary and confirmation copy reflect terminals and dirty files")
    func workspaceCloseSummaryAndConfirmationCopy() {
        let repo = URL(fileURLWithPath: "/tmp/my-app")
        var context = WorkspaceContext(rootURL: repo)

        let emptyCopy = WorkspaceCloseConfirmation.make(
            workspaceName: context.name,
            summary: context.closeSummary()
        )
        #expect(emptyCopy.title == "Close workspace \"my-app\"?")
        #expect(emptyCopy.message == "Are you sure you want to close this workspace?")

        var session = TerminalSession(title: "Claude", workingDirectory: repo)
        session.splitRoot = session.splitRoot.splitting(
            targetID: session.id,
            axis: .horizontal,
            newSessionID: UUID()
        )
        context.openTab(MainTabItem(fileURL: repo, kind: .terminal(session)))
        let termOnlySummary = context.closeSummary()
        #expect(termOnlySummary == WorkspaceCloseSummary(terminalCount: 1, terminalPaneCount: 2, dirtyFileCount: 0))
        let termOnlyCopy = WorkspaceCloseConfirmation.make(workspaceName: context.name, summary: termOnlySummary)
        #expect(termOnlyCopy.message.contains("1 open terminal (2 panes)"))

        let fileA = context.openFile(repo.appendingPathComponent("A.swift"))
        context.markTabDirty(id: fileA.id, isDirty: true)
        let bothSummary = context.closeSummary()
        #expect(bothSummary == WorkspaceCloseSummary(terminalCount: 1, terminalPaneCount: 2, dirtyFileCount: 1))
        let bothCopy = WorkspaceCloseConfirmation.make(workspaceName: context.name, summary: bothSummary)
        #expect(bothCopy.message.contains("1 unsaved file"))
        #expect(bothCopy.message.contains("1 open terminal (2 panes)"))
    }

    @Test("formats editor selection reference and structured diff review prompt and manages workspace review comments")
    func inlineReviewFormattingAndWorkspaceManagement() {
        let root = URL(fileURLWithPath: "/tmp/phasm-repo")
        let fileURL = root.appendingPathComponent("Sources/App.swift")
        let outsideURL = URL(fileURLWithPath: "/var/other/file.swift")

        // Line range calculation with UTF-16 NSRange
        let sample = "first\nsecond 😀\nthird\nfourth"
        #expect(InlineReviewFormatter.lineRange(for: NSRange(location: 0, length: 0), in: "") == 1...1)
        #expect(InlineReviewFormatter.lineRange(for: NSRange(location: 0, length: 0), in: sample) == 1...1)
        #expect(InlineReviewFormatter.lineRange(for: NSRange(location: 0, length: 6), in: sample) == 1...1) // "first\n" excludes trailing newline
        #expect(InlineReviewFormatter.lineRange(for: NSRange(location: 6, length: 0), in: sample) == 2...2) // start of line 2
        // "first\n" (6) + "second 😀\n" (7 + 2 + 1 = 10) -> location 16 is start of "third"
        #expect(InlineReviewFormatter.lineRange(for: NSRange(location: 6, length: 12), in: sample) == 2...3)
        #expect(InlineReviewFormatter.lineRange(for: NSRange(location: 999, length: 10), in: sample) == 4...4)

        // Editor reference formatting
        let singleRef = InlineReviewFormatter.formatEditorReference(
            fileURL: fileURL,
            workspaceRoot: root,
            utf16Range: NSRange(location: 6, length: 0),
            in: sample
        )
        #expect(singleRef == "@Sources/App.swift:L2 ")

        let multiRef = InlineReviewFormatter.formatEditorReference(
            fileURL: fileURL,
            workspaceRoot: root,
            utf16Range: NSRange(location: 6, length: 12),
            in: sample
        )
        #expect(multiRef == "@Sources/App.swift:L2-L3 ")

        let outsideRef = InlineReviewFormatter.formatEditorReference(
            fileURL: outsideURL,
            workspaceRoot: root,
            lineRange: 10...10
        )
        #expect(outsideRef == "@/var/other/file.swift:L10 ")

        // File reference formatting
        #expect(InlineReviewFormatter.formatFileReference(fileURL: fileURL, workspaceRoot: root) == "@Sources/App.swift ")
        #expect(InlineReviewFormatter.formatFileReference(fileURL: root.appendingPathComponent("Sources"), workspaceRoot: root) == "@Sources ")
        #expect(InlineReviewFormatter.formatFileReference(fileURL: outsideURL, workspaceRoot: root) == "@/var/other/file.swift ")
        #expect(InlineReviewFormatter.formatFileReferences(fileURLs: [], workspaceRoot: root) == nil)
        #expect(
            InlineReviewFormatter.formatFileReferences(
                fileURLs: [fileURL],
                workspaceRoot: root
            ) == "@Sources/App.swift "
        )
        #expect(
            InlineReviewFormatter.formatFileReferences(
                fileURLs: [fileURL, root.appendingPathComponent("Sources/Other.swift")],
                workspaceRoot: root
            ) == "@Sources/App.swift @Sources/Other.swift "
        )

        // Structured diff review prompt formatting
        #expect(InlineReviewFormatter.formatReviewPrompt(comments: []) == nil)

        let c1 = InlineReviewComment(
            fileURL: fileURL,
            relativePath: "Sources/App.swift",
            startLine: 10,
            endLine: 12,
            hunkHeader: "@@ -8,4 +10,5 @@",
            codeSnippet: "let x = 1\nlet y = 2",
            body: "Extract this into a helper."
        )
        let c2 = InlineReviewComment(
            fileURL: root.appendingPathComponent("Sources/Other.swift"),
            relativePath: "Sources/Other.swift",
            startLine: 42,
            endLine: 42,
            side: .old,
            codeSnippet: "   ",
            body: "Why was this guard removed?"
        )
        let prompt = InlineReviewFormatter.formatReviewPrompt(comments: [c1, c2])
        #expect(prompt != nil)
        #expect(prompt?.contains("Sources/App.swift:L10-L12") == true)
        #expect(prompt?.contains("let x = 1\nlet y = 2") == true)
        #expect(prompt?.contains("Extract this into a helper.") == true)
        #expect(prompt?.contains("Sources/Other.swift:L42 (old)") == true)
        #expect(prompt?.contains("Why was this guard removed?") == true)

        // Workspace review comments CRUD
        var workspace = WorkspaceContext(rootURL: root)
        #expect(workspace.reviewComments.isEmpty)

        workspace.addReviewComment(c1)
        workspace.addReviewComment(c2)
        #expect(workspace.reviewComments.count == 2)
        #expect(workspace.reviewComments(for: fileURL).map(\.id) == [c1.id])

        let didUpdate = workspace.updateReviewComment(id: c1.id, body: "Updated comment body")
        #expect(didUpdate)
        #expect(workspace.reviewComments.first(where: { $0.id == c1.id })?.body == "Updated comment body")
        let didUpdateMissing = workspace.updateReviewComment(id: UUID(), body: "Missing")
        #expect(!didUpdateMissing)

        let didRemove = workspace.removeReviewComment(id: c1.id)
        #expect(didRemove)
        #expect(workspace.reviewComments.map(\.id) == [c2.id])
        let didRemoveAgain = workspace.removeReviewComment(id: c1.id)
        #expect(!didRemoveAgain)

        workspace.clearReviewComments()
        #expect(workspace.reviewComments.isEmpty)

        // Preferred terminal resolution
        #expect(workspace.preferredTerminalTabID() == nil)
        #expect(workspace.terminalTabs().isEmpty)

        let term1 = workspace.openTerminal(TerminalSession(title: "Claude", workingDirectory: root))
        let term2 = workspace.openTerminal(TerminalSession(title: "Codex", workingDirectory: root))
        #expect(workspace.terminalTabs().map(\.id) == [term1.id, term2.id])
        #expect(workspace.preferredTerminalTabID() == term2.id)

        // Switching to a file tab remembers the last focused terminal
        _ = workspace.openFile(fileURL)
        #expect(workspace.preferredTerminalTabID() == term2.id)

        // Explicitly recording focus on term1 updates preference
        workspace.recordFocusedTerminal(tabID: term1.id)
        #expect(workspace.preferredTerminalTabID() == term1.id)

        // Closing term1 falls back to remaining term2
        _ = workspace.closeTab(id: term1.id)
        #expect(workspace.preferredTerminalTabID() == term2.id)

        // Closing last terminal yields nil
        _ = workspace.closeTab(id: term2.id)
        #expect(workspace.preferredTerminalTabID() == nil)
    }

    @Test("InlineReviewFormatter.lineRange handles NSRange(location: NSNotFound, length: 1) without integer overflow")
    func inlineReviewFormatterHandlesNSNotFoundRange() {
        let sample = "first\nsecond\nthird"
        let notFoundRange = InlineReviewFormatter.lineRange(
            for: NSRange(location: NSNotFound, length: 1),
            in: sample
        )
        #expect(notFoundRange.lowerBound >= 1)
        #expect(notFoundRange.upperBound <= 3)
        #expect(notFoundRange == 1...1)

        let hugeLengthRange = InlineReviewFormatter.lineRange(
            for: NSRange(location: 6, length: Int.max),
            in: sample
        )
        #expect(hugeLengthRange == 2...3)
    }

    @Test("PhasmConfig parses [[formatters]], normalizes extensions, and applies project overrides")
    func phasmConfigFormattersParsingAndOverrides() throws {
        let defaultConfig = PhasmConfig()
        #expect(defaultConfig.formatOnSave == true)
        #expect(defaultConfig.formatters.isEmpty)

        let globalTOML = """
        format_on_save = true

        [[formatters]]
        name = "Prettier"
        extensions = [".TS", " tsx ", "ts", "..JS"]
        command = "prettier"
        args = ["--stdin-filepath", "{file}"]

        [[formatters]]
        extensions = ["swift"]
        command = "/usr/local/bin/swift-format"
        args = ["format"]
        on_save = false

        [[formatters]]
        extensions = ["py"]
        command = ""

        [[formatters]]
        extensions = [".", "  "]
        command = "black"
        """

        let projectTOML = """
        [editor]
        format_on_save = true

        [[formatters]]
        name = "Prettier"
        extensions = ["ts", "tsx"]
        command = "node_modules/.bin/prettier"
        args = ["--stdin-filepath", "{relative_path}"]

        [[formatters]]
        id = "rustfmt"
        extensions = [".rs"]
        command = "rustfmt"
        """

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-formatter-config-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let globalURL = tempDir.appendingPathComponent("config.toml")
        let projectDir = tempDir.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        let projectConfigURL = projectDir.appendingPathComponent(".phasm.toml")

        try globalTOML.write(to: globalURL, atomically: true, encoding: .utf8)
        try projectTOML.write(to: projectConfigURL, atomically: true, encoding: .utf8)

        let config = PhasmConfigLoader.load(
            globalURL: globalURL,
            globalPluginsDirectory: nil,
            projectRoot: projectDir
        )
        #expect(config.formatOnSave == true)
        #expect(config.formatters.count == 3)

        // Global Prettier replaced by project Prettier (matched by explicit name)
        let prettier = config.formatter(
            for: projectDir.appendingPathComponent("src/App.TSX"),
            forSave: true
        )
        #expect(prettier?.command == "node_modules/.bin/prettier")
        #expect(prettier?.extensions == ["ts", "tsx"])
        #expect(prettier?.args == ["--stdin-filepath", "{relative_path}"])
        #expect(config.formatter(for: projectDir.appendingPathComponent("legacy.js"), forSave: false) == nil)

        // Swift formatter has default name from command basename and on_save = false
        let swiftManual = config.formatter(
            for: projectDir.appendingPathComponent("Sources/Main.swift"),
            forSave: false
        )
        #expect(swiftManual?.name == "swift-format")
        #expect(swiftManual?.onSave == false)
        #expect(config.formatter(for: projectDir.appendingPathComponent("Sources/Main.swift"), forSave: true) == nil)

        // Rust formatter appended with explicit id
        let rustFormatter = config.formatter(
            for: projectDir.appendingPathComponent("src/lib.rs"),
            forSave: true
        )
        #expect(rustFormatter?.id == "rustfmt")
        #expect(rustFormatter?.name == "rustfmt")

        // Global format_on_save = false disables all forSave lookups while keeping manual format
        var disabledSaveConfig = config
        PhasmConfigLoader.apply(toml: "[editor]\nformat_on_save = false\n", to: &disabledSaveConfig)
        #expect(disabledSaveConfig.formatOnSave == false)
        #expect(disabledSaveConfig.formatter(for: projectDir.appendingPathComponent("src/lib.rs"), forSave: true) == nil)
        #expect(disabledSaveConfig.formatter(for: projectDir.appendingPathComponent("src/lib.rs"), forSave: false)?.id == "rustfmt")

        // Last matching entry wins when project adds a second formatter for an extension
        PhasmConfigLoader.apply(
            toml: """
            [[formatters]]
            id = "biome"
            extensions = ["ts"]
            command = "biome"
            """,
            to: &disabledSaveConfig
        )
        #expect(disabledSaveConfig.formatter(for: projectDir.appendingPathComponent("src/index.ts"), forSave: false)?.id == "biome")
    }

    @Test("PhasmConfig parses restore_terminals with default false")
    func parsesRestoreTerminalsConfig() {
        let defaultConfig = PhasmConfigLoader.parse("")
        #expect(defaultConfig.restoreTerminals == false)

        let enabledConfig = PhasmConfigLoader.parse("restore_terminals = true\n")
        #expect(enabledConfig.restoreTerminals == true)

        var toggledConfig = enabledConfig
        PhasmConfigLoader.apply(toml: "restore_terminals = false\n", to: &toggledConfig)
        #expect(toggledConfig.restoreTerminals == false)

        #expect(ClaudeHooksConfig.isClaudeCommand("claude"))
        #expect(ClaudeHooksConfig.isClaudeCommand("FOO=bar /usr/local/bin/claude --model sonnet"))
        #expect(!ClaudeHooksConfig.isClaudeCommand("codex"))
    }

    @Test("CLIFormatterService expands placeholders and resolves executables")
    func cliFormatterPlaceholdersAndResolution() {
        let root = URL(fileURLWithPath: "/tmp/phasm-workspace")
        let fileURL = root.appendingPathComponent("Sources/App.swift")

        let expanded = CLIFormatterService.expandArguments(
            ["--file", "{file}", "--path={path}", "--rel={relative_path}", "--root", "{root}"],
            fileURL: fileURL,
            workspaceRoot: root
        )
        #expect(expanded == [
            "--file", "/tmp/phasm-workspace/Sources/App.swift",
            "--path=/tmp/phasm-workspace/Sources/App.swift",
            "--rel=Sources/App.swift",
            "--root", "/tmp/phasm-workspace",
        ])

        let localBin = CLIFormatterService.resolveExecutable(
            command: "node_modules/.bin/prettier",
            workspaceRoot: root,
            environment: [:],
            isExecutableFile: { $0 == "/tmp/phasm-workspace/node_modules/.bin/prettier" },
            loginShellPathProvider: { nil }
        )
        #expect(localBin?.path == "/tmp/phasm-workspace/node_modules/.bin/prettier")

        let pathBin = CLIFormatterService.resolveExecutable(
            command: "myfmt",
            workspaceRoot: root,
            environment: ["PATH": "/custom/bin:/usr/bin"],
            isExecutableFile: { $0 == "/custom/bin/myfmt" },
            loginShellPathProvider: { nil }
        )
        #expect(pathBin?.path == "/custom/bin/myfmt")

        let missing = CLIFormatterService.resolveExecutable(
            command: "nonexistent-formatter-binary",
            workspaceRoot: root,
            environment: ["PATH": "/custom/bin"],
            isExecutableFile: { _ in false },
            loginShellPathProvider: { nil }
        )
        #expect(missing == nil)
    }

    @Test("CLIFormatterService executes stdin/stdout formatter and reports errors")
    func cliFormatterExecutionAndErrors() async throws {
        let root = FileManager.default.temporaryDirectory
        let fileURL = root.appendingPathComponent("sample.txt")

        let upperFormatter = FormatterPreset(
            name: "Uppercase",
            extensions: ["txt"],
            command: "/usr/bin/tr",
            args: ["a-z", "A-Z"]
        )
        let formatted = try await CLIFormatterService.format(
            text: "hello phasm\n",
            fileURL: fileURL,
            workspaceRoot: root,
            formatter: upperFormatter
        )
        #expect(formatted == "HELLO PHASM\n")

        let failingFormatter = FormatterPreset(
            name: "Failing",
            extensions: ["txt"],
            command: "/bin/sh",
            args: ["-c", "echo 'syntax error on line 1' >&2; exit 2"]
        )
        do {
            _ = try await CLIFormatterService.format(
                text: "broken",
                fileURL: fileURL,
                workspaceRoot: root,
                formatter: failingFormatter
            )
            Issue.record("Expected nonZeroExit error")
        } catch let error as CLIFormatterError {
            guard case .nonZeroExit(let code, let stderr) = error else {
                Issue.record("Unexpected error case: \(error)")
                return
            }
            #expect(code == 2)
            #expect(stderr.contains("syntax error on line 1"))
        }

        let missingFormatter = FormatterPreset(
            name: "Missing",
            extensions: ["txt"],
            command: "/nonexistent/phasm-missing-formatter"
        )
        do {
            _ = try await CLIFormatterService.format(
                text: "hello",
                fileURL: fileURL,
                workspaceRoot: root,
                formatter: missingFormatter
            )
            Issue.record("Expected executableNotFound error")
        } catch let error as CLIFormatterError {
            #expect(error == .executableNotFound(command: "/nonexistent/phasm-missing-formatter"))
        }
    }

    // MARK: - GitGutterDiff Tests

    @Test("GitGutterDiff maps added, modified, and deleted hunks accurately")
    func gitGutterDiffMapsAllLineKinds() {
        let unifiedDiff = """
        diff --git a/sample.swift b/sample.swift
        index 1111111..2222222 100644
        --- a/sample.swift
        +++ b/sample.swift
        @@ -1,4 +1,3 @@
        -deletedAtBOF
         line1
         line2
         line3
        @@ -10,4 +9,6 @@
         ctxBefore
        -oldA
        -oldB
        +modA
        +modB
        +extraAdded
         ctxMid
        +standaloneAdded
         ctxAfter
        @@ -20,4 +21,3 @@
         keep1
        -removedMid1
        -removedMid2
         keep2
        @@ -30,3 +30,2 @@
         tail1
         tail2
        -deletedAtEOF
        """

        guard let fileDiff = GitDiffParser.parseSingle(unifiedDiff) else {
            Issue.record("Expected parsed diff")
            return
        }

        let markers = GitGutterDiff.markers(from: fileDiff)
        #expect(markers[1] == .deleted)
        #expect(markers[10] == .modified)
        #expect(markers[11] == .modified)
        #expect(markers[12] == .added)
        #expect(markers[14] == .added)
        #expect(markers[22] == .deleted)
        #expect(markers[31] == .deleted)
        #expect(markers.count == 7)
    }

    @Test("GitGutterDiff handles more deleted than added and empty new file")
    func gitGutterDiffHandlesDeleteHeavyAndEmptyFile() {
        let deleteHeavy = """
        diff --git a/a.txt b/a.txt
        --- a/a.txt
        +++ b/a.txt
        @@ -1,5 +1,3 @@
         top
        -d1
        -d2
        -d3
        +r1
         bottom
        """
        let heavyMarkers = GitGutterDiff.markers(from: GitDiffParser.parseSingle(deleteHeavy)!)
        #expect(heavyMarkers == [2: .modified])

        let emptiedFile = """
        diff --git a/a.txt b/a.txt
        --- a/a.txt
        +++ b/a.txt
        @@ -1,2 +0,0 @@
        -line1
        -line2
        """
        let emptyMarkers = GitGutterDiff.markers(from: GitDiffParser.parseSingle(emptiedFile)!)
        #expect(emptyMarkers == [1: .deleted])
    }

    @Test("GitService.diffAgainstHead returns diff for staged and unstaged edits and nil for untracked or unborn HEAD")
    func gitServiceDiffAgainstHead() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-gutter-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        try runShellGit(["init"], in: tempRoot)
        try runShellGit(["config", "user.email", "test@example.com"], in: tempRoot)
        try runShellGit(["config", "user.name", "Test"], in: tempRoot)

        let service = GitService()
        let fileURL = tempRoot.appendingPathComponent("demo.txt")
        try "one\ntwo\nthree\n".write(to: fileURL, atomically: true, encoding: .utf8)

        // Unborn HEAD -> nil
        let unbornDiff = await service.diffAgainstHead(in: tempRoot, path: "demo.txt")
        #expect(unbornDiff == nil)

        try runShellGit(["add", "demo.txt"], in: tempRoot)
        try runShellGit(["commit", "-m", "initial"], in: tempRoot)

        // Untracked file -> nil
        let untrackedURL = tempRoot.appendingPathComponent("untracked.txt")
        try "new\n".write(to: untrackedURL, atomically: true, encoding: .utf8)
        let untrackedDiff = await service.diffAgainstHead(in: tempRoot, path: "untracked.txt")
        #expect(untrackedDiff == nil)

        // Stage a modification + add an unstaged line
        try "one\ntwo-mod\nthree\nfour\n".write(to: fileURL, atomically: true, encoding: .utf8)
        try runShellGit(["add", "demo.txt"], in: tempRoot)
        let headDiff = await service.diffAgainstHead(in: tempRoot, path: "demo.txt")
        #expect(headDiff != nil)
        let parsed = GitDiffParser.parseSingle(headDiff!)
        #expect(parsed != nil)
        let markers = GitGutterDiff.markers(from: parsed!)
        #expect(markers[2] == .modified)
        #expect(markers[4] == .added)
    }

    // MARK: - EditorEditing Tests

    @Test("EditorEditing auto-closes pairs, wraps selections, overtypes closers, and deletes empty pairs")
    func editorEditingAutoClosePairs() {
        // Insert pair with empty selection
        let insertParen = EditorEditing.handleTypedCharacter("(", in: "foo", selection: NSRange(location: 3, length: 0))
        #expect(insertParen != nil)
        #expect(insertParen?.applying(to: "foo") == "foo()")
        #expect(insertParen?.selectedRange == NSRange(location: 4, length: 0))

        // Wrap non-empty selection keeping inner text selected
        let wrapSelection = EditorEditing.handleTypedCharacter("\"", in: "hello world", selection: NSRange(location: 6, length: 5))
        #expect(wrapSelection != nil)
        #expect(wrapSelection?.applying(to: "hello world") == "hello \"world\"")
        #expect(wrapSelection?.selectedRange == NSRange(location: 7, length: 5))

        // Quote preceded by identifier char does not auto-close (e.g. don't)
        let apostrophe = EditorEditing.handleTypedCharacter("'", in: "don", selection: NSRange(location: 3, length: 0))
        #expect(apostrophe == nil)

        // Quote after whitespace auto-closes
        let openQuote = EditorEditing.handleTypedCharacter("'", in: "x = ", selection: NSRange(location: 4, length: 0))
        #expect(openQuote?.applying(to: "x = ") == "x = ''")
        #expect(openQuote?.selectedRange == NSRange(location: 5, length: 0))

        // Overtype closer skips over existing closer
        let overtype = EditorEditing.handleTypedCharacter(")", in: "foo()", selection: NSRange(location: 4, length: 0))
        #expect(overtype?.replacementText == "")
        #expect(overtype?.applying(to: "foo()") == "foo()")
        #expect(overtype?.selectedRange == NSRange(location: 5, length: 0))

        // Overtype quote skips over existing quote unless escaped
        let overtypeQuote = EditorEditing.handleTypedCharacter("\"", in: "\"hi\"", selection: NSRange(location: 3, length: 0))
        #expect(overtypeQuote?.replacementText == "")
        #expect(overtypeQuote?.selectedRange == NSRange(location: 4, length: 0))

        let escapedQuote = EditorEditing.handleTypedCharacter("\"", in: "\"\\\"", selection: NSRange(location: 2, length: 0))
        #expect(escapedQuote == nil)

        // Backspace between empty pair deletes both characters
        let backspacePair = EditorEditing.handleBackspace(in: "let x = []", selection: NSRange(location: 9, length: 0))
        #expect(backspacePair?.applying(to: "let x = []") == "let x = ")
        #expect(backspacePair?.selectedRange == NSRange(location: 8, length: 0))

        // Backspace not between empty pair returns nil
        let backspaceNormal = EditorEditing.handleBackspace(in: "let x = [1]", selection: NSRange(location: 9, length: 0))
        #expect(backspaceNormal == nil)
    }

    @Test("EditorEditing auto-indents on Enter for normal lines, block openers, tabs, and bracket pairs")
    func editorEditingAutoIndentOnNewline() {
        // Preserves leading spaces
        let plain = EditorEditing.handleNewline(in: "    let a = 1", selection: NSRange(location: 13, length: 0), tabWidth: 4)
        #expect(plain.applying(to: "    let a = 1") == "    let a = 1\n    ")
        #expect(plain.selectedRange == NSRange(location: 18, length: 0))

        // Increases indent after '{' and ':'
        let afterBrace = EditorEditing.handleNewline(in: "  if ok {", selection: NSRange(location: 9, length: 0), tabWidth: 2)
        #expect(afterBrace.applying(to: "  if ok {") == "  if ok {\n    ")

        let afterColon = EditorEditing.handleNewline(in: "\tdef foo():", selection: NSRange(location: 11, length: 0), tabWidth: 4)
        #expect(afterColon.applying(to: "\tdef foo():") == "\tdef foo():\n\t\t")

        // Splits matching {} onto indented inner line + closing line at base indent
        let betweenBraces = EditorEditing.handleNewline(in: "    func f() {}", selection: NSRange(location: 14, length: 0), tabWidth: 4)
        #expect(betweenBraces.applying(to: "    func f() {}") == "    func f() {\n        \n    }")
        #expect(betweenBraces.selectedRange == NSRange(location: 23, length: 0))
    }

    @Test("EditorEditing toggles line comments across languages and multi-line selections")
    func editorEditingToggleLineComment() {
        #expect(EditorEditing.commentSyntax(forExtension: "swift") == CommentSyntax(prefix: "//"))
        #expect(EditorEditing.commentSyntax(forExtension: "py") == CommentSyntax(prefix: "#"))
        #expect(EditorEditing.commentSyntax(forExtension: nil, fileName: "Makefile") == CommentSyntax(prefix: "#"))
        #expect(EditorEditing.commentSyntax(forExtension: "sql") == CommentSyntax(prefix: "--"))
        #expect(EditorEditing.commentSyntax(forExtension: "html") == CommentSyntax(prefix: "<!--", suffix: "-->"))
        #expect(EditorEditing.commentSyntax(forExtension: "css") == CommentSyntax(prefix: "/*", suffix: "*/"))

        // Comment multi-line block preserving common indentation and skipping blank lines
        let source = "    let a = 1\n\n        let b = 2"
        let commentEdit = EditorEditing.toggleLineComment(
            in: source,
            selection: NSRange(location: 0, length: (source as NSString).length),
            syntax: CommentSyntax(prefix: "//")
        )
        let commented = commentEdit.applying(to: source)
        #expect(commented == "    // let a = 1\n\n    //     let b = 2")

        // Uncomment all when every non-empty line is commented
        let uncommentEdit = EditorEditing.toggleLineComment(
            in: commented,
            selection: commentEdit.selectedRange,
            syntax: CommentSyntax(prefix: "//")
        )
        #expect(uncommentEdit.applying(to: commented) == source)

        // Block comment syntax (HTML)
        let html = "  <div>hi</div>"
        let htmlCommented = EditorEditing.toggleLineComment(
            in: html,
            selection: NSRange(location: 4, length: 0),
            syntax: CommentSyntax(prefix: "<!--", suffix: "-->")
        )
        #expect(htmlCommented.applying(to: html) == "  <!-- <div>hi</div> -->")

        let htmlUncommented = EditorEditing.toggleLineComment(
            in: htmlCommented.applying(to: html),
            selection: htmlCommented.selectedRange,
            syntax: CommentSyntax(prefix: "<!--", suffix: "-->")
        )
        #expect(htmlUncommented.applying(to: htmlCommented.applying(to: html)) == html)
    }

    @Test("EditorEditing preserves caret position on block uncomment and comments CRLF lines cleanly")
    func editorEditingBlockUncommentCaretAndCRLF() {
        // Block comment round-trip preserves exact caret position inside the commented content
        let html = "  <div>hi</div>"
        let initialCaret = NSRange(location: 9, length: 0) // right before "hi"
        let htmlSyntax = CommentSyntax(prefix: "<!--", suffix: "-->")

        let commented = EditorEditing.toggleLineComment(in: html, selection: initialCaret, syntax: htmlSyntax)
        let commentedText = commented.applying(to: html)
        #expect(commentedText == "  <!-- <div>hi</div> -->")
        #expect(commented.selectedRange == NSRange(location: 14, length: 0))

        let uncommented = EditorEditing.toggleLineComment(
            in: commentedText,
            selection: commented.selectedRange,
            syntax: htmlSyntax
        )
        #expect(uncommented.applying(to: commentedText) == html)
        #expect(uncommented.selectedRange == initialCaret)

        // CRLF lines with block comment syntax keep \r\n endings intact and round-trip cleanly
        let crlfHTML = "  <div>hi</div>\r\n\r\n  <p>ok</p>\r\n"
        let crlfCommented = EditorEditing.toggleLineComment(
            in: crlfHTML,
            selection: NSRange(location: 0, length: (crlfHTML as NSString).length),
            syntax: htmlSyntax
        )
        let crlfCommentedText = crlfCommented.applying(to: crlfHTML)
        #expect(crlfCommentedText == "  <!-- <div>hi</div> -->\r\n\r\n  <!-- <p>ok</p> -->\r\n")

        let crlfUncommented = EditorEditing.toggleLineComment(
            in: crlfCommentedText,
            selection: crlfCommented.selectedRange,
            syntax: htmlSyntax
        )
        #expect(crlfUncommented.applying(to: crlfCommentedText) == crlfHTML)

        // CRLF lines with line comment syntax skip blank \r lines
        let crlfSwift = "    let a = 1\r\n\r\n        let b = 2\r\n"
        let crlfSwiftCommented = EditorEditing.toggleLineComment(
            in: crlfSwift,
            selection: NSRange(location: 0, length: (crlfSwift as NSString).length),
            syntax: CommentSyntax(prefix: "//")
        )
        let crlfSwiftCommentedText = crlfSwiftCommented.applying(to: crlfSwift)
        #expect(crlfSwiftCommentedText == "    // let a = 1\r\n\r\n    //     let b = 2\r\n")
    }

    @Test("EditorEditing moves single and multi-line selections up and down respecting boundaries")
    func editorEditingMoveLines() {
        let text = "alpha\nbeta\ngamma\n"

        // No-op at top boundary
        #expect(EditorEditing.moveLines(.up, in: text, selection: NSRange(location: 2, length: 0)) == nil)

        // Move line 2 up
        let moveUp = EditorEditing.moveLines(.up, in: text, selection: NSRange(location: 8, length: 0))
        #expect(moveUp?.applying(to: text) == "beta\nalpha\ngamma\n")
        #expect(moveUp?.selectedRange == NSRange(location: 2, length: 0))

        // Move multi-line selection (lines 1-2) down
        let moveBlockDown = EditorEditing.moveLines(.down, in: "one\ntwo\nthree", selection: NSRange(location: 0, length: 7))
        #expect(moveBlockDown?.applying(to: "one\ntwo\nthree") == "three\none\ntwo")
        #expect(moveBlockDown?.selectedRange == NSRange(location: 6, length: 7))

        // No-op at bottom boundary (no trailing newline)
        #expect(EditorEditing.moveLines(.down, in: "one\ntwo", selection: NSRange(location: 5, length: 0)) == nil)
    }

    @Test("EditorEditing finds matching brackets with nesting, adjacency priority, and scan bound")
    func editorEditingFindMatchingBracket() {
        let code = "fn((a + [b]))"

        // Char before caret has priority over char at caret: caret at index 3 is between '(' (2) and '(' (3)
        let beforePriority = EditorEditing.findMatchingBracket(in: code, caretLocation: 3)
        #expect(beforePriority == BracketMatch(openLocation: 2, closeLocation: 12))

        // Char at caret when char before is not a bracket: caret at index 2 ('(')
        let atCaret = EditorEditing.findMatchingBracket(in: code, caretLocation: 2)
        #expect(atCaret == BracketMatch(openLocation: 2, closeLocation: 12))

        // Closing bracket before caret: caret at index 11 (after ']')
        let closing = EditorEditing.findMatchingBracket(in: code, caretLocation: 11)
        #expect(closing == BracketMatch(openLocation: 8, closeLocation: 10))

        // Unmatched bracket returns nil
        #expect(EditorEditing.findMatchingBracket(in: "(abc", caretLocation: 1) == nil)
        #expect(EditorEditing.findMatchingBracket(in: "((abc)", caretLocation: 0) == nil)

        // Respects maxScanDistance
        let wide = "(" + String(repeating: "x", count: 100) + ")"
        #expect(EditorEditing.findMatchingBracket(in: wide, caretLocation: 1, maxScanDistance: 20) == nil)
        #expect(EditorEditing.findMatchingBracket(in: wide, caretLocation: 1, maxScanDistance: 200) == BracketMatch(openLocation: 0, closeLocation: 101))
    }

    // MARK: - Tab Limit, LRU Eviction & Tab Move Tests

    @Test("PhasmConfig parses tab_limit with default, zero unlimited, and clamping")
    func phasmConfigTabLimitParsing() {
        let defaultConfig = PhasmConfig()
        #expect(defaultConfig.tabLimit == 10)

        let parsed = PhasmConfigLoader.parse("tab_limit = 15\n")
        #expect(parsed.tabLimit == 15)

        let unlimited = PhasmConfigLoader.parse("[editor]\ntab_limit = 0\n")
        #expect(unlimited.tabLimit == 0)

        let negative = PhasmConfigLoader.parse("tab_limit = -5\n")
        #expect(negative.tabLimit == 0)

        let capped = PhasmConfigLoader.parse("tab_limit = 250\n")
        #expect(capped.tabLimit == 100)
    }

    @Test("WorkspaceContext enforces LRU tab limit while protecting active, dirty, terminal, and projectTree tabs")
    func workspaceContextLRUTabEviction() {
        let root = URL(fileURLWithPath: "/tmp/lru-test")
        var context = WorkspaceContext(rootURL: root, tabLimit: 3)

        let fileA = context.openFile(root.appendingPathComponent("A.swift"))
        let fileB = context.openFile(root.appendingPathComponent("B.swift"))
        let fileC = context.openFile(root.appendingPathComponent("C.swift"))
        #expect(context.activeGroup?.tabs.map(\.id) == [fileA.id, fileB.id, fileC.id])

        // Touch fileA so fileB becomes least-recently-used
        let didSelectA = context.selectTab(id: fileA.id)
        #expect(didSelectA)

        // Opening fileD exceeds limit 3 -> fileB should be evicted
        let fileD = context.openFile(root.appendingPathComponent("D.swift"))
        #expect(context.activeGroup?.tabs.map(\.id) == [fileA.id, fileC.id, fileD.id])
        #expect(context.activeTab?.id == fileD.id)

        // Opening a diff tab exceeds limit 3 -> fileC (LRU) should be evicted
        let diffE = context.openDiff(root.appendingPathComponent("E.swift"), staged: false)
        #expect(context.activeGroup?.tabs.map(\.id) == [fileA.id, fileD.id, diffE.id])

        // Mark fileA dirty; add protected projectTree and terminal tabs
        context.markTabDirty(id: fileA.id, isDirty: true)
        let treeTab = context.openProjectTree()
        // fileD is LRU and clean -> evicted (tabs: fileA(dirty), diffE, treeTab)
        #expect(context.activeGroup?.tabs.map(\.id) == [fileA.id, diffE.id, treeTab.id])

        let termTab = context.openTerminal(TerminalSession(title: "zsh", workingDirectory: root))
        // diffE is clean and LRU -> evicted (tabs: fileA(dirty), treeTab, termTab)
        #expect(context.activeGroup?.tabs.map(\.id) == [fileA.id, treeTab.id, termTab.id])

        // All remaining tabs are protected (dirty, projectTree, terminal) + new active file -> none evicted
        let fileF = context.openFile(root.appendingPathComponent("F.swift"))
        #expect(context.activeGroup?.tabs.map(\.id) == [fileA.id, treeTab.id, termTab.id, fileF.id])

        // tabLimit = 0 disables eviction
        var unlimitedContext = WorkspaceContext(rootURL: root, tabLimit: 0)
        for i in 1...15 {
            _ = unlimitedContext.openFile(root.appendingPathComponent("File\(i).swift"))
        }
        #expect(unlimitedContext.activeGroup?.tabs.count == 15)
    }

    @Test("MainPaneNode and WorkspaceContext reorder tabs within a group and move tabs across split groups")
    func tabReorderingAndCrossGroupMove() {
        let root = URL(fileURLWithPath: "/tmp/move-test")
        var context = WorkspaceContext(rootURL: root, tabLimit: 10)
        let firstGroupID = context.activeGroupID

        let tabA = context.openFile(root.appendingPathComponent("A.swift"))
        let tabB = context.openFile(root.appendingPathComponent("B.swift"))
        let tabC = context.openFile(root.appendingPathComponent("C.swift"))
        let tabD = context.openFile(root.appendingPathComponent("D.swift"))
        #expect(context.mainPaneRoot.group(for: firstGroupID)?.tabs.map(\.id) == [tabA.id, tabB.id, tabC.id, tabD.id])

        // Reorder forward within same group: move A (0) before D (index 3 -> ends up at index 2)
        let movedForward = context.moveTab(id: tabA.id, from: firstGroupID, to: firstGroupID, at: 3)
        #expect(movedForward)
        #expect(context.mainPaneRoot.group(for: firstGroupID)?.tabs.map(\.id) == [tabB.id, tabC.id, tabA.id, tabD.id])
        #expect(context.mainPaneRoot.group(for: firstGroupID)?.activeTabID == tabA.id)

        // Reorder backward within same group: move D (3) to index 0
        let movedBackward = context.moveTab(id: tabD.id, from: firstGroupID, to: firstGroupID, at: 0)
        #expect(movedBackward)
        #expect(context.mainPaneRoot.group(for: firstGroupID)?.tabs.map(\.id) == [tabD.id, tabB.id, tabC.id, tabA.id])

        // Split into a second group with a terminal tab
        let termTab = MainTabItem(fileURL: root, kind: .terminal(TerminalSession(title: "zsh", workingDirectory: root)))
        let secondGroupID = context.splitGroup(id: firstGroupID, axis: .vertical, newTab: termTab)
        #expect(context.mainPaneRoot.allTabGroups.count == 2)

        // Move tabB from firstGroup into secondGroup at index 0
        let movedToSecond = context.moveTab(id: tabB.id, from: firstGroupID, to: secondGroupID, at: 0)
        #expect(movedToSecond)
        #expect(context.activeGroupID == secondGroupID)
        #expect(context.mainPaneRoot.group(for: firstGroupID)?.tabs.map(\.id) == [tabD.id, tabC.id, tabA.id])
        #expect(context.mainPaneRoot.group(for: secondGroupID)?.tabs.map(\.id) == [tabB.id, termTab.id])
        #expect(context.mainPaneRoot.group(for: secondGroupID)?.activeTabID == tabB.id)

        // Move terminal tab from secondGroup to firstGroup -> updates lastFocusedTerminalTabID
        let movedTerm = context.moveTab(id: termTab.id, from: secondGroupID, to: firstGroupID, at: nil)
        #expect(movedTerm)
        #expect(context.activeGroupID == firstGroupID)
        #expect(context.lastFocusedTerminalTabID == termTab.id)
        #expect(context.mainPaneRoot.group(for: firstGroupID)?.tabs.map(\.id) == [tabD.id, tabC.id, tabA.id, termTab.id])
        #expect(context.mainPaneRoot.group(for: secondGroupID)?.tabs.map(\.id) == [tabB.id])

        // Moving last tab (tabB) out of secondGroup collapses secondGroup cleanly
        let movedLast = context.moveTab(id: tabB.id, from: secondGroupID, to: firstGroupID, at: 1)
        #expect(movedLast)
        #expect(context.mainPaneRoot.allTabGroups.count == 1)
        #expect(context.activeGroupID == firstGroupID)
        #expect(context.mainPaneRoot.group(for: firstGroupID)?.tabs.map(\.id) == [tabD.id, tabB.id, tabC.id, tabA.id, termTab.id])

        // Invalid group ID returns false and leaves state untouched
        let beforeInvalid = context.mainPaneRoot
        let movedInvalid = context.moveTab(id: tabB.id, from: firstGroupID, to: UUID(), at: 0)
        #expect(!movedInvalid)
        #expect(context.mainPaneRoot == beforeInvalid)
    }

    @Test("PhasmProjectStore saveProjectAsync, flushPendingWrites, and listProjectsAsync persist and order projects")
    func testProjectStoreAsyncPersistenceAndListing() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("phasm-store-async-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let store = PhasmProjectStore(baseDirectory: tempDir)
        let older = PhasmProject(name: "Older", updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let newer = PhasmProject(name: "Newer", updatedAt: Date(timeIntervalSince1970: 1_700_000_100))

        store.saveProjectAsync(older)
        store.saveProjectAsync(newer)
        store.flushPendingWrites()

        #expect(store.loadProject(id: older.id) == older)
        #expect(store.loadProject(id: newer.id) == newer)

        let listed = await store.listProjectsAsync()
        #expect(listed.map(\.id) == [newer.id, older.id])
    }

    @Test("GhosttyThemeParser caches loaded palette and invalidates when theme or config changes on disk")
    func testGhosttyThemeParserCacheAndInvalidation() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("phasm-ghostty-cache-\(UUID().uuidString)", isDirectory: true)
        let themesDir = tempDir.appendingPathComponent("themes", isDirectory: true)
        try fm.createDirectory(at: themesDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let configURL = tempDir.appendingPathComponent("config", isDirectory: false)
        let themeURL = themesDir.appendingPathComponent("Custom", isDirectory: false)

        try "background = #112233\nforeground = #eeeeee\n".write(to: themeURL, atomically: true, encoding: .utf8)
        try "theme = Custom\n".write(to: configURL, atomically: true, encoding: .utf8)

        let first = try #require(GhosttyThemeParser.loadPalette(configURL: configURL, themesDirectories: [themesDir]))
        let cached = try #require(GhosttyThemeParser.loadPalette(configURL: configURL, themesDirectories: [themesDir]))
        #expect(first.background == "#112233")
        #expect(cached == first)

        try "background = #445566\nforeground = #dddddd\n# updated theme\n".write(to: themeURL, atomically: true, encoding: .utf8)
        let afterThemeEdit = try #require(GhosttyThemeParser.loadPalette(configURL: configURL, themesDirectories: [themesDir]))
        #expect(afterThemeEdit.background == "#445566")

        try "theme = Custom\nbackground = #778899\n".write(to: configURL, atomically: true, encoding: .utf8)
        let afterConfigEdit = try #require(GhosttyThemeParser.loadPalette(configURL: configURL, themesDirectories: [themesDir]))
        #expect(afterConfigEdit.background == "#778899")
    }

    @Test("MainTabItem.resolvedFilePath and WorkspaceContext.resolvedRootPath cache on init and update on mutation")
    func testResolvedPathCachingOnInitAndUpdate() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("phasm-resolved-paths-\(UUID().uuidString)", isDirectory: true)
        let realDirA = tempDir.appendingPathComponent("real-a", isDirectory: true)
        let realDirB = tempDir.appendingPathComponent("real-b", isDirectory: true)
        let linkDir = tempDir.appendingPathComponent("link-a", isDirectory: true)
        try fm.createDirectory(at: realDirA, withIntermediateDirectories: true)
        try fm.createDirectory(at: realDirB, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        try fm.createSymbolicLink(at: linkDir, withDestinationURL: realDirA)
        let realFileA = realDirA.appendingPathComponent("a.swift")
        let realFileB = realDirB.appendingPathComponent("b.swift")
        try "let a = 1\n".write(to: realFileA, atomically: true, encoding: .utf8)
        try "let b = 2\n".write(to: realFileB, atomically: true, encoding: .utf8)

        let linkFileA = linkDir.appendingPathComponent("a.swift")
        var tab = MainTabItem(fileURL: linkFileA, kind: .file())
        #expect(tab.resolvedFilePath == realFileA.standardizedFileURL.resolvingSymlinksInPath().path)

        tab.fileURL = realFileB
        #expect(tab.resolvedFilePath == realFileB.standardizedFileURL.resolvingSymlinksInPath().path)

        tab.fileURL = nil
        #expect(tab.resolvedFilePath == nil)

        var workspace = WorkspaceContext(rootURL: linkDir)
        #expect(workspace.resolvedRootPath == realDirA.standardizedFileURL.resolvingSymlinksInPath().path)

        workspace.rootURL = realDirB
        #expect(workspace.resolvedRootPath == realDirB.standardizedFileURL.resolvingSymlinksInPath().path)
    }

    @Test("GitRepositoryStatus diff file navigation resolves neighbors per section")
    func testGitRepositoryStatusDiffFileNavigation() {
        let root = URL(fileURLWithPath: "/tmp/phasm-diff-nav-repo", isDirectory: true)
        let status = GitRepositoryStatus(
            branch: GitBranchStatus(head: "main"),
            entries: [
                GitStatusEntry(path: "Sources/A.swift", stagedStatus: .modified, unstagedStatus: .modified),
                GitStatusEntry(path: "Sources/B.swift", stagedStatus: .added, unstagedStatus: nil),
                GitStatusEntry(path: "Sources/C.swift", stagedStatus: nil, unstagedStatus: .modified),
                GitStatusEntry(path: "Sources/D.swift", stagedStatus: nil, unstagedStatus: .untracked),
            ]
        )

        // Staged section: [A, B]
        let urlA = root.appendingPathComponent("Sources/A.swift")
        let urlB = root.appendingPathComponent("Sources/B.swift")
        let urlC = root.appendingPathComponent("Sources/C.swift")
        let urlD = root.appendingPathComponent("Sources/D.swift")

        let stagedA = status.diffFileNeighbors(for: urlA, rootURL: root, staged: true)
        #expect(stagedA.previous == nil)
        #expect(stagedA.next?.path == "Sources/B.swift")

        let stagedB = status.diffFileNeighbors(for: urlB, rootURL: root, staged: true)
        #expect(stagedB.previous?.path == "Sources/A.swift")
        #expect(stagedB.next == nil)

        #expect(status.adjacentDiffEntry(for: urlA, rootURL: root, staged: true, delta: 1)?.path == "Sources/B.swift")
        #expect(status.adjacentDiffEntry(for: urlA, rootURL: root, staged: true, delta: -1) == nil)
        #expect(status.adjacentDiffEntry(for: urlB, rootURL: root, staged: true, delta: -1)?.path == "Sources/A.swift")
        #expect(status.adjacentDiffEntry(for: urlB, rootURL: root, staged: true, delta: 1) == nil)

        // Unstaged + untracked section: [A, C, D]
        let unstagedA = status.diffFileNeighbors(for: urlA, rootURL: root, staged: false)
        #expect(unstagedA.previous == nil)
        #expect(unstagedA.next?.path == "Sources/C.swift")

        let unstagedC = status.diffFileNeighbors(for: urlC, rootURL: root, staged: false)
        #expect(unstagedC.previous?.path == "Sources/A.swift")
        #expect(unstagedC.next?.path == "Sources/D.swift")

        let unstagedD = status.diffFileNeighbors(for: urlD, rootURL: root, staged: false)
        #expect(unstagedD.previous?.path == "Sources/C.swift")
        #expect(unstagedD.next == nil)

        #expect(status.adjacentDiffEntry(for: urlC, rootURL: root, staged: false, delta: -1)?.path == "Sources/A.swift")
        #expect(status.adjacentDiffEntry(for: urlC, rootURL: root, staged: false, delta: 1)?.path == "Sources/D.swift")
        #expect(status.adjacentDiffEntry(for: urlC, rootURL: root, staged: false, delta: 0) == nil)

        // Outside root or missing file
        let outside = URL(fileURLWithPath: "/tmp/other/A.swift")
        #expect(status.adjacentDiffEntry(for: outside, rootURL: root, staged: false, delta: 1) == nil)
        #expect(status.diffFileNeighbors(for: urlB, rootURL: root, staged: false).previous == nil)
        #expect(status.diffFileNeighbors(for: urlB, rootURL: root, staged: false).next == nil)
    }

    @Test("GitPanelTab exposes branches, changes, history and AppWorkspaceState toggles git section cleanly")
    func testGitPanelTabAndAppWorkspaceStateGitToggle() throws {
        #expect(GitPanelTab.allCases == [.branches, .changes, .history])
        #expect(GitPanelTab.branches.rawValue == "branches")
        #expect(GitPanelTab.changes.rawValue == "changes")
        #expect(GitPanelTab.history.rawValue == "history")

        let encoded = try JSONEncoder().encode(GitPanelTab.allCases)
        let decoded = try JSONDecoder().decode([GitPanelTab].self, from: encoded)
        #expect(decoded == [.branches, .changes, .history])

        var state = AppWorkspaceState(
            isSidebarVisible: true,
            visibleSections: [.workspaces, .git],
            focusedSection: .git
        )

        state.toggleSection(.git)
        #expect(state.isSidebarVisible)
        #expect(!state.visibleSections.contains(.git))
        #expect(state.focusedSection == .workspaces)

        state.toggleSection(.git)
        #expect(state.isSidebarVisible)
        #expect(state.visibleSections.contains(.git))
        #expect(state.focusedSection == .git)

        state.openOnlySection(.git)
        #expect(state.isSidebarVisible)
        #expect(state.visibleSections == [.git])
        #expect(state.focusedSection == .git)

        state.toggleSection(.git)
        #expect(!state.isSidebarVisible)

        state.toggleSection(.git)
        #expect(state.isSidebarVisible)
        #expect(state.visibleSections == [.git])
        #expect(state.focusedSection == .git)
    }

    @Test("SidebarSection includes only workspaces and git and excludes terminals and gitHistory")
    func testSidebarSectionIncludesOnlyWorkspacesAndGit() {
        #expect(SidebarSection.allCases == [.workspaces, .git])
        #expect(SidebarSection(rawValue: "terminals") == nil)
        #expect(SidebarSection(rawValue: "gitHistory") == nil)
        #expect(SidebarSection.defaultVisibleSections == [.workspaces, .git])
    }
}

private func runShellGit(_ arguments: [String], in repoURL: URL) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments = arguments
    process.currentDirectoryURL = repoURL
    let stderr = Pipe()
    process.standardError = stderr
    try process.run()
    process.waitUntilExit()
    if process.terminationStatus != 0 {
        let errText = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        struct ShellGitError: Error, CustomStringConvertible {
            let description: String
        }
        throw ShellGitError(description: "git \(arguments.joined(separator: " ")) failed: \(errText)")
    }
}

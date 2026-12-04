import Foundation
import Testing
@testable import PhasmCore

@Suite("Git History & Blame")
struct GitHistoryTests {
    private let service = GitService()

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-git-history-\(UUID().uuidString)", isDirectory: true)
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

    @Test("parses git log records with refs and merge parents")
    func parseLogRecords() {
        let sep = "\u{1f}"
        let rec = "\u{1e}"
        let raw = [
            [
                "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                "aaaaaaa",
                "Alice",
                "alice@example.com",
                "1700000000",
                "2 hours ago",
                "Merge feature branch",
                "HEAD -> main, tag: v1.0, origin/main",
                "1111111111111111111111111111111111111111 2222222222222222222222222222222222222222"
            ].joined(separator: sep) + rec,
            [
                "1111111111111111111111111111111111111111",
                "1111111",
                "Bob",
                "bob@example.com",
                "1699990000",
                "5 hours ago",
                "Initial commit",
                "",
                ""
            ].joined(separator: sep) + rec
        ].joined(separator: "\n")

        let commits = GitHistoryParser.parseLog(raw)
        #expect(commits.count == 2)

        #expect(commits[0].hash == "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
        #expect(commits[0].shortHash == "aaaaaaa")
        #expect(commits[0].authorName == "Alice")
        #expect(commits[0].authorEmail == "alice@example.com")
        #expect(commits[0].date == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(commits[0].relativeDate == "2 hours ago")
        #expect(commits[0].subject == "Merge feature branch")
        #expect(commits[0].refs == ["HEAD -> main", "tag: v1.0", "origin/main"])
        #expect(commits[0].parentHashes.count == 2)
        #expect(commits[0].isMerge == true)

        #expect(commits[1].shortHash == "1111111")
        #expect(commits[1].refs.isEmpty)
        #expect(commits[1].parentHashes.isEmpty)
        #expect(commits[1].isMerge == false)
        #expect(commits[1].fullMessage == "Initial commit")
    }

    @Test("parses multi-line fullMessage (%B) while staying compatible with legacy 7-9 field records")
    func parseLogFullMessageAndLegacyRecords() {
        #expect(GitHistoryParser.logFormat.contains("%x1f%B"))

        let sep = "\u{1f}"
        let rec = "\u{1e}"
        let body = "Add unified Git panel\n\nIncludes Branches, Changes, and History tabs.\n  - preserves indentation\n"
        let raw = [
            // 10-field record with multi-line %B
            [
                "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                "aaaaaaa",
                "Alice",
                "alice@example.com",
                "1700000000",
                "1 hour ago",
                "Add unified Git panel",
                "HEAD -> main",
                "1111111111111111111111111111111111111111",
                body
            ].joined(separator: sep) + rec,
            // Legacy 7-field record (no refs, no parents, no fullMessage)
            [
                "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
                "bbbbbbb",
                "Bob",
                "bob@example.com",
                "1699990000",
                "2 hours ago",
                "Legacy seven fields"
            ].joined(separator: sep) + rec,
            // Legacy 8-field record (refs only)
            [
                "cccccccccccccccccccccccccccccccccccccccc",
                "ccccccc",
                "Carol",
                "carol@example.com",
                "1699980000",
                "3 hours ago",
                "Legacy eight fields",
                "tag: v0.1"
            ].joined(separator: sep) + rec,
            // Legacy 9-field record (refs + parents, no fullMessage)
            [
                "dddddddddddddddddddddddddddddddddddddddd",
                "ddddddd",
                "Dave",
                "dave@example.com",
                "1699970000",
                "4 hours ago",
                "Legacy nine fields",
                "",
                "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"
            ].joined(separator: sep) + rec
        ].joined(separator: "\n")

        let commits = GitHistoryParser.parseLog(raw)
        #expect(commits.count == 4)
        #expect(commits[0].subject == "Add unified Git panel")
        #expect(commits[0].fullMessage == "Add unified Git panel\n\nIncludes Branches, Changes, and History tabs.\n  - preserves indentation")
        #expect(commits[1].fullMessage == "Legacy seven fields")
        #expect(commits[2].fullMessage == "Legacy eight fields")
        #expect(commits[2].refs == ["tag: v0.1"])
        #expect(commits[3].fullMessage == "Legacy nine fields")
        #expect(commits[3].parentHashes == ["eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"])
    }

    @Test("loads multi-line fullMessage from real git repo via commitLog")
    func gitServiceCommitLogParsesMultiLineFullMessage() async throws {
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }
        try initRepo(at: repo)

        let fileA = repo.appendingPathComponent("a.txt")
        try "hello\n".write(to: fileA, atomically: true, encoding: .utf8)
        try runGit(["add", "a.txt"], in: repo)
        try runGit([
            "commit",
            "-m", "Multi-line subject",
            "-m", "First paragraph.\n\n- item one\n- item two"
        ], in: repo)

        let log = try await service.commitLog(in: repo, limit: 5, skip: 0)
        #expect(log.count == 1)
        #expect(log[0].subject == "Multi-line subject")
        #expect(log[0].fullMessage == "Multi-line subject\n\nFirst paragraph.\n\n- item one\n- item two")
    }

    @Test("parses commit file changes including renames and copies")
    func parseCommitFiles() {
        let raw = """
        M\tSources/App.swift
        A\tSources/NewFile.swift
        D\tSources/OldFile.swift
        R100\tSources/Before.swift\tSources/After.swift
        C092\tSources/Template.swift\tSources/Copy.swift
        """

        let files = GitHistoryParser.parseCommitFiles(raw)
        #expect(files.count == 5)
        #expect(files[0] == GitCommitFileChange(path: "Sources/App.swift", previousPath: nil, status: .modified))
        #expect(files[1] == GitCommitFileChange(path: "Sources/NewFile.swift", previousPath: nil, status: .added))
        #expect(files[2] == GitCommitFileChange(path: "Sources/OldFile.swift", previousPath: nil, status: .deleted))
        #expect(files[3] == GitCommitFileChange(path: "Sources/After.swift", previousPath: "Sources/Before.swift", status: .renamed))
        #expect(files[4] == GitCommitFileChange(path: "Sources/Copy.swift", previousPath: "Sources/Template.swift", status: .copied))
    }

    @Test("parses porcelain blame for committed and uncommitted lines")
    func parseBlamePorcelain() {
        let committedOutput = """
        9f8e7d6c5b4a32109f8e7d6c5b4a32109f8e7d6c 12 15 1
        author Jane Doe
        author-mail <jane@example.com>
        author-time 1710000000
        author-tz +0000
        committer Jane Doe
        committer-mail <jane@example.com>
        committer-time 1710000000
        committer-tz +0000
        summary Fix parser edge case
        filename Sources/Parser.swift
        \tlet value = 42
        """

        let committed = GitHistoryParser.parseBlamePorcelain(committedOutput)
        #expect(committed != nil)
        #expect(committed?.hash == "9f8e7d6c5b4a32109f8e7d6c5b4a32109f8e7d6c")
        #expect(committed?.shortHash == "9f8e7d6")
        #expect(committed?.authorName == "Jane Doe")
        #expect(committed?.authorEmail == "jane@example.com")
        #expect(committed?.authorDate == Date(timeIntervalSince1970: 1_710_000_000))
        #expect(committed?.summary == "Fix parser edge case")
        #expect(committed?.originalLineNumber == 12)
        #expect(committed?.lineNumber == 15)
        #expect(committed?.filename == "Sources/Parser.swift")
        #expect(committed?.isUncommitted == false)

        let uncommittedOutput = """
        0000000000000000000000000000000000000000 3 3 1
        author Not Committed Yet
        author-mail <not.committed.yet>
        author-time 1710000100
        author-tz +0000
        committer Not Committed Yet
        committer-mail <not.committed.yet>
        committer-time 1710000100
        committer-tz +0000
        summary Version of Sources/Parser.swift from standard input
        filename Sources/Parser.swift
        \tlet draft = true
        """

        let uncommitted = GitHistoryParser.parseBlamePorcelain(uncommittedOutput)
        #expect(uncommitted != nil)
        #expect(uncommitted?.isUncommitted == true)
        #expect(uncommitted?.lineNumber == 3)
    }

    @Test("formats commit references for agent handoff")
    func formatCommitReferences() {
        let root = URL(fileURLWithPath: "/tmp/phasm-repo")
        let file = root.appendingPathComponent("Sources/Foo.swift")

        let commitRef = InlineReviewFormatter.formatCommitReference(
            shortHash: "a1b2c3d",
            subject: "Fix crash on startup"
        )
        #expect(commitRef == "commit a1b2c3d (\"Fix crash on startup\") ")

        let fileLineRef = InlineReviewFormatter.formatCommitFileReference(
            fileURL: file,
            workspaceRoot: root,
            lineRange: 42...42,
            shortHash: "a1b2c3d",
            subject: "Fix crash on startup"
        )
        #expect(fileLineRef == "@Sources/Foo.swift:L42 (commit a1b2c3d \"Fix crash on startup\") ")

        let fileRangeRef = InlineReviewFormatter.formatCommitFileReference(
            fileURL: file,
            workspaceRoot: root,
            lineRange: 10...14,
            shortHash: "a1b2c3d",
            subject: "Fix crash on startup"
        )
        #expect(fileRangeRef == "@Sources/Foo.swift:L10-L14 (commit a1b2c3d \"Fix crash on startup\") ")

        let fileOnlyRef = InlineReviewFormatter.formatCommitFileReference(
            fileURL: file,
            workspaceRoot: root,
            lineRange: nil,
            shortHash: "a1b2c3d",
            subject: "Fix crash on startup"
        )
        #expect(fileOnlyRef == "@Sources/Foo.swift (commit a1b2c3d \"Fix crash on startup\") ")
    }

    @Test("loads commit log, commit files, commit diff, and live-buffer blame from a git repo")
    func gitServiceHistoryAndBlameIntegration() async throws {
        let repo = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: repo) }
        try initRepo(at: repo)

        // Unborn repo returns empty log
        let emptyLog = try await service.commitLog(in: repo)
        #expect(emptyLog.isEmpty)

        // Commit 1 (root commit)
        let fileA = repo.appendingPathComponent("a.txt")
        try "line 1\nline 2\n".write(to: fileA, atomically: true, encoding: .utf8)
        try runGit(["add", "a.txt"], in: repo)
        try runGit(["commit", "-m", "Add a.txt"], in: repo)

        // Commit 2
        let fileB = repo.appendingPathComponent("b.txt")
        try "hello b\n".write(to: fileB, atomically: true, encoding: .utf8)
        try runGit(["add", "b.txt"], in: repo)
        try runGit(["commit", "-m", "Add b.txt"], in: repo)

        // Commit 3 modifies a.txt
        try "line 1\nline 2 updated\nline 3\n".write(to: fileA, atomically: true, encoding: .utf8)
        try runGit(["add", "a.txt"], in: repo)
        try runGit(["commit", "-m", "Update a.txt"], in: repo)

        let fullLog = try await service.commitLog(in: repo, limit: 10, skip: 0)
        #expect(fullLog.count == 3)
        #expect(fullLog.map(\.subject) == ["Update a.txt", "Add b.txt", "Add a.txt"])

        // Pagination
        let page2 = try await service.commitLog(in: repo, limit: 1, skip: 1)
        #expect(page2.count == 1)
        #expect(page2[0].subject == "Add b.txt")

        // Path filter
        let aLog = try await service.commitLog(in: repo, limit: 10, skip: 0, path: "a.txt")
        #expect(aLog.map(\.subject) == ["Update a.txt", "Add a.txt"])

        // Single commit summary lookup
        let rootCommit = fullLog[2]
        let fetchedRoot = try await service.commitSummary(in: repo, hash: rootCommit.hash)
        #expect(fetchedRoot?.hash == rootCommit.hash)
        #expect(fetchedRoot?.subject == "Add a.txt")

        // Root commit files & diff
        let rootFiles = try await service.commitFiles(in: repo, hash: rootCommit.hash)
        #expect(rootFiles == [GitCommitFileChange(path: "a.txt", status: .added)])
        let rootDiff = try await service.commitFileDiff(in: repo, hash: rootCommit.hash, path: "a.txt")
        #expect(rootDiff.contains("+line 1"))

        // Latest commit files & diff
        let latestCommit = fullLog[0]
        let latestFiles = try await service.commitFiles(in: repo, hash: latestCommit.hash)
        #expect(latestFiles == [GitCommitFileChange(path: "a.txt", status: .modified)])
        let latestDiff = try await service.commitFileDiff(in: repo, hash: latestCommit.hash, path: "a.txt")
        #expect(latestDiff.contains("-line 2"))
        #expect(latestDiff.contains("+line 2 updated"))

        // Blame committed line on disk
        let blameLine1 = try await service.blameLine(in: repo, path: "a.txt", line: 1)
        #expect(blameLine1?.hash == rootCommit.hash)
        #expect(blameLine1?.summary == "Add a.txt")
        #expect(blameLine1?.isUncommitted == false)

        // Blame with unsaved live editor contents (`--contents -`):
        // insert a new uncommitted line at line 2 -> line 2 should be uncommitted, line 3 should blame to latestCommit
        let dirtyBuffer = "line 1\nunsaved new line\nline 2 updated\nline 3\n"
        let dirtyBlame2 = try await service.blameLine(in: repo, path: "a.txt", line: 2, contents: dirtyBuffer)
        #expect(dirtyBlame2?.isUncommitted == true)
        #expect(dirtyBlame2?.lineNumber == 2)

        let dirtyBlame3 = try await service.blameLine(in: repo, path: "a.txt", line: 3, contents: dirtyBuffer)
        #expect(dirtyBlame3?.hash == latestCommit.hash)
        #expect(dirtyBlame3?.isUncommitted == false)
    }

    @Test("opens and reuses commitDiff tab with shortHash title and skips snapshot persistence")
    func opensAndReusesCommitDiffTab() {
        let root = URL(fileURLWithPath: "/tmp/phasm-commit-tab-repo")
        var workspace = WorkspaceContext(rootURL: root)

        let first = workspace.openCommitDiff(
            commitHash: "a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2",
            shortHash: "a1b2c3d",
            subject: "Fix startup race",
            path: "Sources/App.swift"
        )
        #expect(first.title == "App.swift (a1b2c3d)")
        #expect(first.fileURL == root.appendingPathComponent("Sources/App.swift").standardizedFileURL)
        #expect(first.kind == .commitDiff(
            commitHash: "a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2",
            shortHash: "a1b2c3d",
            subject: "Fix startup race",
            path: "Sources/App.swift"
        ))
        #expect(first.isUnmodifiedClosable == true)
        #expect(workspace.activeTab?.id == first.id)

        // Opening the same commit + path reuses the existing tab
        let duplicate = workspace.openCommitDiff(
            commitHash: "a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2",
            shortHash: "a1b2c3d",
            subject: "Fix startup race",
            path: "Sources/App.swift"
        )
        #expect(duplicate.id == first.id)
        #expect(workspace.activeGroup?.tabs.count == 1)

        // Different commit for same path opens a new tab
        let otherCommit = workspace.openCommitDiff(
            commitHash: "9999999999999999999999999999999999999999",
            shortHash: "9999999",
            subject: "Initial import",
            path: "Sources/App.swift"
        )
        #expect(otherCommit.id != first.id)
        #expect(otherCommit.title == "App.swift (9999999)")
        #expect(workspace.activeGroup?.tabs.count == 2)

        // ProjectStore skips persisting commitDiff tabs
        #expect(SavedTabItem(tab: first) == nil)
        let snapshot = SavedWorkspaceSnapshot(workspace: workspace)
        #expect(snapshot.mainPaneRoot.toMainPaneNode(workspaceRoot: root).allTabGroups.first?.tabs.isEmpty == true)
    }

    @Test("groups commits into Today, Yesterday, and formatted date buckets")
    func groupsCommitsByDateBuckets() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let locale = Locale(identifier: "en_US_POSIX")

        func makeDate(year: Int, month: Int, day: Int, hour: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(
                timeZone: calendar.timeZone,
                year: year,
                month: month,
                day: day,
                hour: hour
            )))
        }

        let now = try makeDate(year: 2026, month: 4, day: 24, hour: 15)
        let todayMorning = try makeDate(year: 2026, month: 4, day: 24, hour: 9)
        let yesterdayEvening = try makeDate(year: 2026, month: 4, day: 23, hour: 21)
        let earlierThisYear = try makeDate(year: 2026, month: 3, day: 10, hour: 12)
        let previousYear = try makeDate(year: 2025, month: 12, day: 31, hour: 18)

        #expect(GitHistoryGrouping.dateGroupTitle(for: todayMorning, now: now, calendar: calendar, locale: locale) == "Today")
        #expect(GitHistoryGrouping.dateGroupTitle(for: yesterdayEvening, now: now, calendar: calendar, locale: locale) == "Yesterday")
        #expect(GitHistoryGrouping.dateGroupTitle(for: earlierThisYear, now: now, calendar: calendar, locale: locale) == "Mar 10")
        #expect(GitHistoryGrouping.dateGroupTitle(for: previousYear, now: now, calendar: calendar, locale: locale) == "Dec 31, 2025")

        let commits = [
            GitCommitSummary(hash: "1111111", shortHash: "1111111", authorName: "A", authorEmail: "a@x", date: now, relativeDate: "now", subject: "Latest"),
            GitCommitSummary(hash: "2222222", shortHash: "2222222", authorName: "A", authorEmail: "a@x", date: todayMorning, relativeDate: "6h ago", subject: "Morning"),
            GitCommitSummary(hash: "3333333", shortHash: "3333333", authorName: "B", authorEmail: "b@x", date: yesterdayEvening, relativeDate: "1d ago", subject: "Yesterday work"),
            GitCommitSummary(hash: "4444444", shortHash: "4444444", authorName: "C", authorEmail: "c@x", date: earlierThisYear, relativeDate: "1m ago", subject: "March work"),
            GitCommitSummary(hash: "5555555", shortHash: "5555555", authorName: "D", authorEmail: "d@x", date: previousYear, relativeDate: "4m ago", subject: "Last year")
        ]

        let groups = GitHistoryGrouping.groupCommitsByDate(commits, now: now, calendar: calendar, locale: locale)
        #expect(groups.map(\.title) == ["Today", "Yesterday", "Mar 10", "Dec 31, 2025"])
        #expect(groups[0].commits.map(\.hash) == ["1111111", "2222222"])
        #expect(groups[1].commits.map(\.hash) == ["3333333"])
        #expect(groups[2].commits.map(\.hash) == ["4444444"])
        #expect(groups[3].commits.map(\.hash) == ["5555555"])
    }

    @Test("filters commits across subject, fullMessage, author, hash, refs, and files")
    func filtersCommitsAcrossAllFields() {
        let c1 = GitCommitSummary(
            hash: "aaaa1111bbbb2222cccc3333dddd4444eeee5555",
            shortHash: "aaaa111",
            authorName: "Alice Dev",
            authorEmail: "alice@phasm.dev",
            date: Date(timeIntervalSince1970: 1_700_000_000),
            relativeDate: "1h ago",
            subject: "Refactor sidebar",
            fullMessage: "Refactor sidebar\n\nAdds Variant C rail switcher",
            refs: ["HEAD -> feat/git-panel", "tag: v2.0"],
            parentHashes: ["0000000"]
        )
        let c2 = GitCommitSummary(
            hash: "9999888877776666555544443333222211110000",
            shortHash: "9999888",
            authorName: "Bob Ops",
            authorEmail: "bob@phasm.dev",
            date: Date(timeIntervalSince1970: 1_699_990_000),
            relativeDate: "2h ago",
            subject: "Fix build script",
            fullMessage: "Fix build script",
            refs: ["origin/main"],
            parentHashes: ["1111111", "2222222"]
        )
        let filesByCommit: [String: [GitCommitFileChange]] = [
            c1.hash: [GitCommitFileChange(path: "Sources/PhasmApp/ToolRailView.swift", status: .modified)],
            c2.hash: [GitCommitFileChange(path: "Scripts/release.sh", previousPath: "Scripts/old-release.sh", status: .renamed)]
        ]

        // Empty / whitespace query returns all
        #expect(GitHistoryGrouping.filterCommits([c1, c2], query: "   ", filesByCommit: filesByCommit).map(\.hash) == [c1.hash, c2.hash])
        // Subject
        #expect(GitHistoryGrouping.filterCommits([c1, c2], query: "SIDEBAR", filesByCommit: filesByCommit).map(\.hash) == [c1.hash])
        // Full message body
        #expect(GitHistoryGrouping.filterCommits([c1, c2], query: "variant c", filesByCommit: filesByCommit).map(\.hash) == [c1.hash])
        // Author name & email
        #expect(GitHistoryGrouping.filterCommits([c1, c2], query: "bob ops", filesByCommit: filesByCommit).map(\.hash) == [c2.hash])
        #expect(GitHistoryGrouping.filterCommits([c1, c2], query: "alice@phasm", filesByCommit: filesByCommit).map(\.hash) == [c1.hash])
        // Short & full hash
        #expect(GitHistoryGrouping.filterCommits([c1, c2], query: "9999888", filesByCommit: filesByCommit).map(\.hash) == [c2.hash])
        #expect(GitHistoryGrouping.filterCommits([c1, c2], query: "dddd4444", filesByCommit: filesByCommit).map(\.hash) == [c1.hash])
        // Refs
        #expect(GitHistoryGrouping.filterCommits([c1, c2], query: "v2.0", filesByCommit: filesByCommit).map(\.hash) == [c1.hash])
        // Changed file path and previousPath
        #expect(GitHistoryGrouping.filterCommits([c1, c2], query: "ToolRailView", filesByCommit: filesByCommit).map(\.hash) == [c1.hash])
        #expect(GitHistoryGrouping.filterCommits([c1, c2], query: "old-release.sh", filesByCommit: filesByCommit).map(\.hash) == [c2.hash])
        // No match
        #expect(GitHistoryGrouping.filterCommits([c1, c2], query: "nonexistent", filesByCommit: filesByCommit).isEmpty)
    }

    @Test("computes HEAD/merge commit badges and formats rail badge and branch pill summary")
    func commitBadgesAndPanelFormatting() {
        let headMerge = GitCommitSummary(
            hash: "aaaa",
            shortHash: "aaaa",
            authorName: "Alice",
            authorEmail: "a@x",
            date: Date(),
            relativeDate: "now",
            subject: "Merge branch",
            refs: ["HEAD -> main", "origin/main"],
            parentHashes: ["1111", "2222"]
        )
        let detachedHead = GitCommitSummary(
            hash: "bbbb",
            shortHash: "bbbb",
            authorName: "Alice",
            authorEmail: "a@x",
            date: Date(),
            relativeDate: "now",
            subject: "Detached",
            refs: ["HEAD"],
            parentHashes: ["1111"]
        )
        let plain = GitCommitSummary(
            hash: "cccc",
            shortHash: "cccc",
            authorName: "Alice",
            authorEmail: "a@x",
            date: Date(),
            relativeDate: "now",
            subject: "Plain",
            refs: ["origin/main"],
            parentHashes: ["1111"]
        )

        #expect(GitHistoryGrouping.commitBadges(for: headMerge) == [
            GitCommitBadge(kind: .head, label: "HEAD"),
            GitCommitBadge(kind: .merge, label: "merge")
        ])
        #expect(GitHistoryGrouping.commitBadges(for: detachedHead) == [
            GitCommitBadge(kind: .head, label: "HEAD")
        ])
        #expect(GitHistoryGrouping.commitBadges(for: plain).isEmpty)

        // Rail badge text
        #expect(GitPanelFormatting.badgeText(for: 0) == nil)
        #expect(GitPanelFormatting.badgeText(for: -3) == nil)
        #expect(GitPanelFormatting.badgeText(for: 7) == "7")
        #expect(GitPanelFormatting.badgeText(for: 99) == "99")
        #expect(GitPanelFormatting.badgeText(for: 100) == "99+")

        // Branch pill summary
        let shortBranch = GitPanelFormatting.branchPillSummary(branch: "main", ahead: 2, behind: 0)
        #expect(shortBranch.fullName == "main")
        #expect(shortBranch.displayName == "main")
        #expect(shortBranch.aheadText == "↑2")
        #expect(shortBranch.behindText == nil)
        #expect(shortBranch.counterText == "↑2")

        let longSlashed = GitPanelFormatting.branchPillSummary(
            branch: "feature/team/very-long-prefix/git-panel",
            ahead: 3,
            behind: 1,
            maxLength: 20
        )
        #expect(longSlashed.fullName == "feature/team/very-long-prefix/git-panel")
        #expect(longSlashed.displayName == "…/git-panel")
        #expect(longSlashed.aheadText == "↑3")
        #expect(longSlashed.behindText == "↓1")
        #expect(longSlashed.counterText == "↑3 ↓1")

        let longFlat = GitPanelFormatting.branchPillSummary(
            branch: "superlongbranchnamewithoutslashes",
            ahead: 0,
            behind: 0,
            maxLength: 12
        )
        #expect(longFlat.displayName == "…houtslashes")
        #expect(longFlat.counterText == nil)

        let detached = GitPanelFormatting.branchPillSummary(branch: nil, ahead: 0, behind: 4)
        #expect(detached.fullName == "HEAD")
        #expect(detached.displayName == "HEAD")
        #expect(detached.behindText == "↓4")
        #expect(detached.counterText == "↓4")
    }
}

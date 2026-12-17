import Foundation
import Testing
@testable import PhasmCore

@Suite("Tier 1 Core Extractions")
struct Tier1CoreExtractionTests {
    @Test("GitChangesRowBuilder builds clean, unified, single-file, last-turn, and stash rows")
    func gitChangesRowBuilder() {
        let emptyRows = GitChangesRowBuilder.buildRows(for: GitChangesRowsInput(
            entries: [],
            stashes: [],
            lastTurnSnapshot: nil,
            filterQuery: "",
            isTreeMode: true,
            collapsedDirectoryKeys: [],
            isLastTurnCollapsed: false,
            isStashesCollapsed: false,
            stagingMode: .multiFile
        ))
        #expect(emptyRows == [.header("Working tree clean")])

        let entries = [
            GitStatusEntry(path: "Sources/A.swift", stagedStatus: .modified, unstagedStatus: nil),
            GitStatusEntry(path: "Sources/B.swift", stagedStatus: nil, unstagedStatus: .untracked),
        ]
        let stash = GitStashEntry(index: 0, reference: "stash@{0}", branch: "main", message: "WIP")
        let snapshot = GitTurnSnapshot(
            baselineTreeSHA: "abc",
            afterTreeSHA: "def",
            files: [GitTurnDiffFile(path: "Sources/A.swift", status: .modified, additions: 5, deletions: 2)]
        )

        let multiRows = GitChangesRowBuilder.buildRows(for: GitChangesRowsInput(
            entries: entries,
            stashes: [stash],
            lastTurnSnapshot: snapshot,
            filterQuery: "",
            isTreeMode: false,
            collapsedDirectoryKeys: [],
            isLastTurnCollapsed: false,
            isStashesCollapsed: false,
            stagingMode: .multiFile
        ))
        #expect(multiRows.contains(.lastTurnHeader(title: "Last Turn (1)", additions: 5, deletions: 2, isCollapsed: false)))
        #expect(multiRows.contains(.stashesHeader(count: 1, isCollapsed: false)))
        #expect(multiRows.contains(.stash(stash)))

        let singleRows = GitChangesRowBuilder.buildRows(for: GitChangesRowsInput(
            entries: entries,
            stashes: [],
            lastTurnSnapshot: nil,
            filterQuery: "A.swift",
            isTreeMode: false,
            collapsedDirectoryKeys: [],
            isLastTurnCollapsed: false,
            isStashesCollapsed: false,
            stagingMode: .singleFile
        ))
        #expect(singleRows.first == .header("Staged (1/1)"))
        #expect(singleRows.count == 2)
    }

    @Test("GitHistoryGrouping.buildRows expands commits and appends loadMore")
    func gitHistoryBuildRows() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let commit = GitCommitSummary(
            hash: "1234567890",
            shortHash: "1234567",
            authorName: "Alice",
            authorEmail: "alice@example.com",
            date: now,
            relativeDate: "just now",
            subject: "feat: initial"
        )
        let file = GitCommitFileChange(path: "Sources/App.swift", status: .modified)
        let state = GitHistoryViewState(
            commits: [commit],
            isLoading: false,
            hasMore: true,
            expandedCommitHash: commit.hash,
            commitFilesByHash: [commit.hash: [file]]
        )

        let rows = GitHistoryGrouping.buildRows(state: state, filterQuery: "", now: now, calendar: calendar)
        #expect(rows == [
            .dateHeader("Today"),
            .commit(commit, isExpanded: true),
            .commitDetails(commit),
            .commitFile(commit, file),
            .commitActions(commit),
            .loadMore(isLoading: false),
        ])
    }

    @Test("PushPreviewSelection, PushPreviewViewState, and GitDiffHelpers work as expected")
    func pushPreviewAndDiffHelpers() {
        #expect(PushPreviewSelection.allCommits.diffCacheKey(for: "a.swift") == "all:a.swift")
        #expect(PushPreviewSelection.commit(hash: "abc").diffCacheKey(for: "a.swift") == "abc:a.swift")

        let file = GitCommitFileChange(path: "a.swift", status: .modified)
        let preview = GitPushPreview(
            branch: "main",
            remote: "origin",
            remoteBranch: "main",
            hasUpstream: false,
            baseRef: nil,
            commits: [],
            aggregateFiles: [file]
        )
        let state = PushPreviewViewState(isLoading: false, isPushing: false, preview: preview)
        #expect(state.canPush)
        #expect(state.canForcePush)
        #expect(state.activeFiles == [file])

        let hunk = GitDiffHunk(
            header: "@@ -10,3 +20,4 @@",
            oldStart: 10,
            oldCount: 3,
            newStart: 20,
            newCount: 4,
            lines: [
                GitDiffLine(kind: .context, content: "let x = 1", oldLineNumber: 10, newLineNumber: 20),
                GitDiffLine(kind: .added, content: "let y = 2", oldLineNumber: nil, newLineNumber: 21),
                GitDiffLine(kind: .deleted, content: "let z = 3", oldLineNumber: 11, newLineNumber: nil),
            ]
        )
        let commentURL = URL(fileURLWithPath: "/tmp/a.swift")
        let commentIn = InlineReviewComment(
            fileURL: commentURL,
            relativePath: "a.swift",
            startLine: 21,
            endLine: 22,
            side: .new,
            body: "check"
        )
        let commentOut = InlineReviewComment(
            fileURL: commentURL,
            relativePath: "a.swift",
            startLine: 1,
            endLine: 5,
            side: .new,
            body: "out"
        )
        #expect(GitDiffHelpers.hunk(hunk, contains: commentIn))
        #expect(!GitDiffHelpers.hunk(hunk, contains: commentOut))
        #expect(GitDiffHelpers.formatSnippet(from: hunk.lines) == " let x = 1\n+let y = 2\n-let z = 3")
        #expect(GitDiffHelpers.formatSnippet(from: []) == nil)
    }

    @Test("SearchEverywhereEngine and QuickOpenEngine rank and mark agent-touched files")
    func searchEverywhereAndQuickOpen() {
        #expect(SearchEverywhereTab.all.next() == .classes)
        #expect(SearchEverywhereTab.files.next() == .all)
        #expect(SearchEverywhereTab.all.previous() == .files)

        let root = URL(fileURLWithPath: "/tmp/project")
        let fileURL = root.appendingPathComponent("Sources/Alpha.swift")
        let entry = ProjectFileEntry(url: fileURL, relativePath: "Sources/Alpha.swift", resolvedPath: fileURL.path)
        let symbol = ProjectSymbolEntry(
            name: "AlphaController",
            kind: .class,
            url: fileURL,
            relativePath: "Sources/Alpha.swift",
            line: 10,
            column: 1
        )

        let items = SearchEverywhereEngine.buildAllTabItems(
            query: "Alpha",
            files: [entry],
            symbols: [symbol],
            agentTouchedPaths: [fileURL.path]
        )
        #expect(items.count == 2)
        let hasTouchedFile = items.contains { item in
            if case .file(let f, let touched) = item {
                return f.relativePath == "Sources/Alpha.swift" && touched
            }
            return false
        }
        #expect(hasTouchedFile)

        let rel = QuickOpenEngine.displayRelativePath(
            for: fileURL,
            resolvedPath: "/tmp/project/Sources/Alpha.swift",
            resolvedRootPrefix: "/tmp/project/"
        )
        #expect(rel == "Sources/Alpha.swift")

        let quickItems = QuickOpenEngine.filterItems(
            mode: .projectFiles,
            query: "Alpha",
            projectEntries: [entry],
            recentEntries: [],
            agentTouchedPaths: [fileURL.path]
        )
        #expect(quickItems.count == 1)
        #expect(quickItems.first?.isAgentTouched == true)
    }

    @Test("FilePreviewReader reads lines, normalizes CRLF, enforces size limit, and FileLinesLRUCache evicts oldest")
    func filePreviewReaderAndCache() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-preview-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("sample.txt")
        try "first\r\nsecond\nthird".write(to: fileURL, atomically: true, encoding: .utf8)

        let ok = FilePreviewReader.readFileLines(at: fileURL, maxBytes: 1024)
        #expect(ok == .success(["first", "second", "third"]))

        let tooLarge = FilePreviewReader.readFileLines(at: fileURL, maxBytes: 4)
        #expect(tooLarge == .failure(.tooLarge))

        let missing = FilePreviewReader.readFileLines(at: dir.appendingPathComponent("missing.txt"), maxBytes: 1024)
        #expect(missing == .failure(.unreadable))

        var cache = FileLinesLRUCache(maxEntries: 2)
        let u1 = dir.appendingPathComponent("1.txt")
        let u2 = dir.appendingPathComponent("2.txt")
        let u3 = dir.appendingPathComponent("3.txt")
        cache.insert(["a"], for: u1)
        cache.insert(["b"], for: u2)
        cache.insert(["c"], for: u3)
        #expect(cache.count == 2)
        #expect(cache.lines(for: u1) == nil)
        #expect(cache.lines(for: u2) == ["b"])
        #expect(cache.lines(for: u3) == ["c"])
        cache.removeAll()
        #expect(cache.isEmpty)
    }

    @Test("AgentTimelineEntry, session helpers, and @-mention parser")
    func agentTimelineAndMentions() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let locale = Locale(identifier: "en_US_POSIX")

        let messages = [
            AgentThreadMessage(id: "1", role: .user, text: "  Fix bug  ", timestamp: now),
            AgentThreadMessage(
                id: "2",
                role: .assistant,
                text: "Done",
                timestamp: now,
                toolCalls: [AgentThreadToolCall(name: "read_file", detail: "App.swift")]
            ),
        ]
        let entries = AgentTimelineEntry.build(
            from: messages,
            agentKind: .claude,
            assistantName: AgentTimelineHelpers.assistantDisplayName(for: .claude)
        )
        #expect(entries.count == 3)
        #expect(entries[0].matches(query: "bug"))
        #expect(entries[1].matches(query: "app.swift"))
        #expect(entries[2].matches(query: "claude"))

        #expect(AgentTimelineHelpers.formatDateGroup(now, now: now, calendar: calendar, locale: locale) == "TODAY")
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        #expect(AgentTimelineHelpers.formatDateGroup(yesterday, now: now, calendar: calendar, locale: locale) == "YESTERDAY")
        #expect(AgentTimelineHelpers.formatSessionRowTimestamp(yesterday, now: now, calendar: calendar, locale: locale) == "Yesterday")
        #expect(AgentTimelineHelpers.assistantDisplayName(for: nil) == "Assistant")

        let token1 = AgentTimelineHelpers.currentMentionToken(in: "check @Sources/App", cursorLocation: 18)
        #expect(token1 == AgentMentionToken(range: NSRange(location: 6, length: 12), query: "Sources/App"))

        let tokenStart = AgentTimelineHelpers.currentMentionToken(in: "@foo", cursorLocation: 4)
        #expect(tokenStart == AgentMentionToken(range: NSRange(location: 0, length: 4), query: "foo"))

        let emailNotMention = AgentTimelineHelpers.currentMentionToken(in: "user@example.com", cursorLocation: 16)
        #expect(emailNotMention == nil)

        let afterSpace = AgentTimelineHelpers.currentMentionToken(in: "@foo ", cursorLocation: 5)
        #expect(afterSpace == nil)
    }

    @Test("GitFileTreeBuilder.computeDirectoryStatuses aggregates highest priority status")
    func directoryGitStatuses() {
        let entries = [
            GitStatusEntry(path: "Sources/Core/A.swift", stagedStatus: .added, unstagedStatus: nil),
            GitStatusEntry(path: "Sources/Core/B.swift", stagedStatus: nil, unstagedStatus: .modified),
            GitStatusEntry(path: "Sources/App/C.swift", stagedStatus: nil, unstagedStatus: .unmerged),
            GitStatusEntry(path: "README.md", stagedStatus: nil, unstagedStatus: .modified),
        ]
        let statuses = GitFileTreeBuilder.computeDirectoryStatuses(from: entries)
        #expect(statuses["Sources/Core"] == .modified)
        #expect(statuses["Sources/App"] == .unmerged)
        #expect(statuses["Sources"] == .unmerged)
        #expect(statuses["README.md"] == nil)
    }

    @Test("CommandPaletteCatalog and KeymapsCatalog filter queries accurately")
    func commandPaletteAndKeymaps() {
        let items = CommandPaletteCatalog.buildItems(
            actions: [PluginAction(id: "fmt", name: "Format Code", command: "swift-format", args: [], inTerminal: false)],
            themes: [],
            activeTheme: .dark,
            includeGitFileCommands: true,
            canNavigateBack: true
        )
        let emptyResult = CommandPaletteCatalog.filter(items: items, rawQuery: "")
        #expect(emptyResult.items.contains {
            if case .browseCookbook = $0 { return true }
            return false
        })

        let filtered = CommandPaletteCatalog.filter(items: items, rawQuery: "blame")
        #expect(filtered.items.contains {
            if case .gitBlameLine = $0 { return true }
            return false
        })

        let cookbookPrefix = CommandPaletteCatalog.filter(items: items, rawQuery: "?hooks", cookbookIndex: nil)
        #expect(cookbookPrefix.items.isEmpty)
        #expect(cookbookPrefix.emptyMessage == "No matching cookbook topics")

        let keymapMatches = KeymapsCatalog.filter(query: "cmd+shift+p")
        #expect(keymapMatches.count == 1)
        #expect(keymapMatches[0].items.contains { $0.action == "Command Palette" })
    }

    @Test("PluginAllowedOrigin and PluginPathResolver validate loopback origins and resolve paths")
    func pluginOriginAndPaths() {
        let localhost = PluginAllowedOrigin(urlString: "http://localhost:5173/index.html")
        #expect(localhost != nil)
        #expect(localhost?.matches(URL(string: "http://localhost:5173/other")!) == true)
        #expect(localhost?.matches(URL(string: "http://localhost:3000/other")!) == false)
        #expect(localhost?.matches(URL(string: "https://localhost:5173/other")!) == false)

        let ipv6 = PluginAllowedOrigin(urlString: "http://[::1]:8080")
        #expect(ipv6?.host == "::1")
        #expect(PluginAllowedOrigin(urlString: "https://example.com") == nil)
        #expect(PluginAllowedOrigin(urlString: "file:///tmp/index.html") == nil)

        let ws = URL(fileURLWithPath: "/tmp/ws")
        let pluginDir = URL(fileURLWithPath: "/tmp/plugin")
        #expect(PluginPathResolver.resolvePathURL("src/a.swift", workspaceRoot: ws, pluginDirectory: pluginDir).path == "/tmp/ws/src/a.swift")
        #expect(PluginPathResolver.resolvePathURL("src/a.swift", workspaceRoot: nil, pluginDirectory: pluginDir).path == "/tmp/plugin/src/a.swift")
        #expect(PluginPathResolver.resolvePathURL("/etc/hosts", workspaceRoot: ws, pluginDirectory: pluginDir).path == "/etc/hosts")
    }

    @Test("ColorField metadata and PhasmThemeDraftValidator build valid custom palettes")
    func colorFieldAndDraftValidator() {
        #expect(ColorField.uiFields.count + ColorField.syntaxFields.count == ColorField.allCases.count)
        let preset = PhasmThemePresets.all[0]
        #expect(ColorField.background.label == "Background")
        #expect(ColorField.background.value(in: preset) == preset.background)

        #expect(PhasmThemeDraftValidator.sanitizedThemeName("  My \n  Theme  ") == "My Theme")
        #expect(PhasmThemeDraftValidator.resolveThemeID(name: "Dark", initialName: "Custom", existingCustomID: nil) == "dark-custom")
        #expect(PhasmThemeDraftValidator.resolveThemeID(name: "My Theme", initialName: "my theme", existingCustomID: "existing-id") == "existing-id")

        var hexValues: [ColorField: String] = [:]
        for field in ColorField.allCases {
            hexValues[field] = field.value(in: preset)
        }
        let built = PhasmThemeDraftValidator.buildPalette(
            rawName: "Ocean Night",
            initialName: "Custom",
            existingCustomID: nil,
            hexValues: hexValues,
            invalidFields: []
        )
        #expect(built?.id == "ocean-night")
        #expect(built?.name == "Ocean Night")

        let invalid = PhasmThemeDraftValidator.buildPalette(
            rawName: "Ocean Night",
            initialName: "Custom",
            existingCustomID: nil,
            hexValues: hexValues,
            invalidFields: [.accent]
        )
        #expect(invalid == nil)
    }
}

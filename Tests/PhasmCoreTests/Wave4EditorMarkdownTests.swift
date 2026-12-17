import Foundation
import Testing
@testable import PhasmCore

@Suite("Wave 4 Editor Document Session & Markdown Preview Tests")
struct Wave4EditorMarkdownTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-wave4-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("EditorDocumentSession raw disk loading for text, binary, and image files")
    func rawDiskLoading() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let textURL = dir.appendingPathComponent("sample.swift")
        let textContent = "let greeting = \"hello\"\n"
        try textContent.write(to: textURL, atomically: true, encoding: .utf8)
        let loadedText = EditorDocumentSession.loadRawContentFromDisk(at: textURL)
        #expect(loadedText == .text(textContent, byteCount: textContent.utf8.count))

        let binaryURL = dir.appendingPathComponent("blob.bin")
        let binaryData = Data([0x00, 0x01, 0x02, 0xFF])
        try binaryData.write(to: binaryURL)
        let loadedBinary = EditorDocumentSession.loadRawContentFromDisk(at: binaryURL)
        #expect(loadedBinary == .binary(byteCount: binaryData.count))

        let imageURL = dir.appendingPathComponent("icon.png")
        let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try pngHeader.write(to: imageURL)
        let loadedImage = EditorDocumentSession.loadRawContentFromDisk(at: imageURL)
        #expect(loadedImage == .imageData(pngHeader, byteCount: pngHeader.count))
    }

    @Test("EditorDocumentSession large-file policy, banner state, and effective language info")
    @MainActor
    func largeFilePolicyAndLanguageInfo() {
        let session = EditorDocumentSession(fileURL: URL(fileURLWithPath: "/tmp/App.swift"))
        session.largeFileThresholdBytes = 100
        session.byteCount = 50

        #expect(!session.isLargeFile)
        #expect(session.shouldBuildLineIndexEagerly())
        #expect(session.bannerState() == .hidden)

        session.byteCount = 150
        #expect(session.isLargeFile)
        #expect(session.bannerState() == .largeFile(byteCount: 150))

        session.hasExternalUpdate = true
        #expect(session.bannerState() == .externalChange)

        #expect(!session.shouldBuildLineIndexEagerly(byteCount: EditorDocumentSession.eagerLineIndexByteLimit + 1))

        let detected = session.effectiveLanguageInfo(text: "import Foundation")
        #expect(detected.syntax == .swift)

        session.manualLanguageOverride = .plainText
        #expect(session.effectiveLanguageInfo(text: "import Foundation") == .plainText)

        let markdownSession = EditorDocumentSession(fileURL: URL(fileURLWithPath: "/tmp/README.md"))
        #expect(markdownSession.isMarkdownDocument)
        #expect(markdownSession.supportsDocumentPreview)
        markdownSession.isMarkdownPreviewActive = true
        #expect(markdownSession.isShowingMarkdownPreview)
    }

    @Test("EditorDocumentSession utf16Location, selection reference, action context, blame, and brackets")
    @MainActor
    func locationReferencesAndContexts() {
        let root = URL(fileURLWithPath: "/tmp/project")
        let file = root.appendingPathComponent("Sources/Main.swift")
        let session = EditorDocumentSession(fileURL: file)
        let text = "func demo() {\n    let x = (1 + 2)\n}\n"

        #expect(EditorDocumentSession.utf16Location(forLine: 1, column: 1, in: text) == 0)
        #expect(EditorDocumentSession.utf16Location(forLine: 2, column: 5, in: text) == 18)

        let selectedRange = NSRange(location: 18, length: 5)
        let reference = session.currentSelectionReference(
            text: text,
            selectedRange: selectedRange,
            workspaceRoot: root
        )
        #expect(reference == "@Sources/Main.swift:L2 ")

        let actionContext = session.currentActionContext(
            text: text,
            selectedRange: selectedRange,
            workspaceRoot: root,
            socketPath: "/tmp/phasm.sock"
        )
        #expect(actionContext.fileURL == file.standardizedFileURL)
        #expect(actionContext.line == 2)
        #expect(actionContext.selection == "let x")
        #expect(actionContext.socketPath == "/tmp/phasm.sock")

        let blame = session.blameContext(text: text, selectedRange: selectedRange)
        #expect(blame == EditorBlameContext(fileURL: file.standardizedFileURL, line: 2, content: text, caretOffset: 18))

        let openParenOffset = (text as NSString).range(of: "(").location
        let closeParenOffset = (text as NSString).range(of: ")").location
        let brackets = session.matchingBracketLocations(
            in: text,
            selectedRange: NSRange(location: openParenOffset, length: 0),
            selectionCount: 1,
            isFindBarOpen: false
        )
        #expect(brackets == [openParenOffset, closeParenOffset])

        let suppressedWhenFindOpen = session.matchingBracketLocations(
            in: text,
            selectedRange: NSRange(location: openParenOffset, length: 0),
            selectionCount: 1,
            isFindBarOpen: true
        )
        #expect(suppressedWhenFindOpen.isEmpty)

        session.displayKind = .binary
        #expect(session.currentSelectionReference(text: text, selectedRange: selectedRange, workspaceRoot: root) == nil)
        #expect(session.blameContext(text: text, selectedRange: selectedRange) == nil)
    }

    @Test("EditorDocumentSession find/replace orchestration and replaceAll stale-generation guard")
    @MainActor
    func findAndReplaceOrchestration() async {
        let session = EditorDocumentSession(fileURL: URL(fileURLWithPath: "/tmp/test.txt"))
        let text = "foo bar foo baz foo"

        var outcomes: [EditorFindSearchOutcome] = []
        session.scheduleFindSearch(
            initialQueryIsEmpty: false,
            anchorOffset: 0,
            debounceNanoseconds: 0,
            inputProvider: { ("foo", EditorSearchOptions(), text) },
            onEmptyQuery: {},
            onComplete: { outcomes.append($0) }
        )
        await session.waitForFindSearch()

        #expect(outcomes.count == 1)
        #expect(session.findMatches.count == 3)
        #expect(session.activeFindMatchIndex == 0)

        let second = session.stepFindNext(fallbackOffset: 0)
        #expect(second == NSRange(location: 8, length: 3))
        #expect(session.activeFindMatchIndex == 1)

        let backToFirst = session.stepFindPrevious(fallbackOffset: 0)
        #expect(backToFirst == NSRange(location: 0, length: 3))
        #expect(session.activeFindMatchIndex == 0)

        let singleEdit = session.replaceCurrentMatchEdit(
            in: text,
            query: "foo",
            replacement: "qux",
            options: EditorSearchOptions()
        )
        #expect(singleEdit?.replacementRange == NSRange(location: 0, length: 3))
        #expect(singleEdit?.replacementText == "qux")
        #expect(session.activeFindMatchIndex == nil)

        var replaceResults: [EditorReplaceAllOutcome] = []
        session.scheduleReplaceAll(
            query: "foo",
            replacement: "qux",
            options: EditorSearchOptions(),
            snapshotText: text,
            canApply: { $0 == text },
            onComplete: { replaceResults.append($0) }
        )
        await session.waitForReplaceAll()
        #expect(replaceResults.count == 1)
        #expect(replaceResults.first?.count == 3)
        #expect(replaceResults.first?.edit.replacementText == "qux bar qux baz qux")

        var staleApplied = false
        session.scheduleReplaceAll(
            query: "foo",
            replacement: "nope",
            options: EditorSearchOptions(),
            snapshotText: text,
            canApply: { $0 == text },
            onComplete: { _ in staleApplied = true }
        )
        session.bumpDocumentEditGeneration()
        await session.waitForReplaceAll()
        #expect(!staleApplied)
    }

    @Test("EditorDocumentSession folding recomputation, cursor escape, and multi-cursor transitions")
    @MainActor
    func foldingAndMultiCursor() async {
        let session = EditorDocumentSession(fileURL: URL(fileURLWithPath: "/tmp/Fold.swift"))
        let text = """
        func outer() {
            let a = 1
            let b = 2
        }
        let a = 3
        """

        var completedOutcome: EditorFoldingRecomputeOutcome?
        session.scheduleFoldingRecompute(
            debounceNanoseconds: 0,
            textProvider: { text },
            onComplete: { completedOutcome = $0 }
        )
        await session.waitForFoldingRecompute()

        #expect(completedOutcome != nil)
        #expect(session.lineIndex.lineCount == 5)
        #expect(session.foldState.region(atStartLine: 1) != nil)

        let didFold = session.foldState.fold(atLine: 1)
        #expect(didFold)
        let line2Offset = EditorDocumentSession.utf16Location(forLine: 2, column: 5, in: text)
        let escape = session.escapedCursorActions(
            for: [NSRange(location: line2Offset, length: 0)],
            in: text
        )
        #expect(escape.didMove)
        let expectedLine1End = session.lineIndex.contentEndUTF16Offset(forLine: 1, in: text)
        #expect(escape.actions == [.moveTo(utf16Offset: expectedLine1End)])

        let wordTransition = session.nextOccurrenceTransition(
            in: text,
            existingRanges: [NSRange(location: 19, length: 0)],
            fallbackRange: NSRange(location: 19, length: 0)
        )
        #expect(wordTransition == .selectWord(NSRange(location: 19, length: 3)))

        let vertical = session.verticalCursorTransition(
            direction: .down,
            existingOffsets: [0],
            in: text
        )
        #expect(vertical != nil)
        #expect(vertical?.didUnfold == true)
    }

    @Test("MarkdownPreviewPipeline deduplication and generation invalidation")
    @MainActor
    func markdownPreviewDeduplicationAndGeneration() async {
        let pipeline = MarkdownPreviewPipeline()
        let baseURL = URL(fileURLWithPath: "/tmp/docs/README.md")

        var renderedOutputs: [MarkdownPreviewPipeline.RenderOutput] = []
        let firstScheduled = pipeline.scheduleRender(
            kind: .markdown,
            content: "# Hello",
            baseURL: baseURL,
            isDark: true,
            palette: nil
        ) { output in
            renderedOutputs.append(output)
        }
        #expect(firstScheduled)

        let duplicateScheduled = pipeline.scheduleRender(
            kind: .markdown,
            content: "# Hello",
            baseURL: baseURL,
            isDark: true,
            palette: nil
        ) { output in
            renderedOutputs.append(output)
        }
        #expect(!duplicateScheduled)

        await pipeline.waitForPendingRender()
        #expect(renderedOutputs.count == 1)
        #expect(renderedOutputs[0].baseURL == baseURL.deletingLastPathComponent())
        #expect(renderedOutputs[0].html.contains("Hello"))
        #expect(!renderedOutputs[0].hasMermaid)

        var secondCount = 0
        var thirdOutputs: [MarkdownPreviewPipeline.RenderOutput] = []
        _ = pipeline.scheduleRender(
            kind: .markdown,
            content: "# Stale",
            baseURL: baseURL,
            isDark: true,
            palette: nil
        ) { _ in
            secondCount += 1
        }
        _ = pipeline.scheduleRender(
            kind: .mermaid,
            content: "graph TD\nA --> B",
            baseURL: baseURL,
            isDark: true,
            palette: nil
        ) { output in
            thirdOutputs.append(output)
        }
        await pipeline.waitForPendingRender()
        #expect(secondCount == 0)
        #expect(thirdOutputs.count == 1)
        #expect(thirdOutputs[0].hasMermaid)
        #expect(pipeline.currentHTMLHasMermaid)
    }

    @Test("MarkdownPreviewPipeline link navigation policy and mermaidThemeConfig JSON")
    func markdownPolicyAndMermaidThemeConfig() throws {
        let httpsURL = URL(string: "https://example.com")!
        let mailtoURL = URL(string: "mailto:test@example.com")!
        let anchorURL = URL(string: "file:///tmp/README.md#section")!
        let localFileURL = URL(string: "file:///tmp/other.md")!
        let customSchemeURL = URL(string: "javascript:alert(1)")!

        #expect(
            MarkdownPreviewPipeline.linkNavigationPolicy(isLinkActivated: true, url: httpsURL)
                == .openExternal(httpsURL)
        )
        #expect(
            MarkdownPreviewPipeline.linkNavigationPolicy(isLinkActivated: true, url: mailtoURL)
                == .openExternal(mailtoURL)
        )
        #expect(
            MarkdownPreviewPipeline.linkNavigationPolicy(isLinkActivated: true, url: anchorURL)
                == .allowInPage
        )
        #expect(
            MarkdownPreviewPipeline.linkNavigationPolicy(isLinkActivated: true, url: localFileURL)
                == .ignore
        )
        #expect(
            MarkdownPreviewPipeline.linkNavigationPolicy(isLinkActivated: true, url: customSchemeURL)
                == .ignore
        )
        #expect(
            MarkdownPreviewPipeline.linkNavigationPolicy(isLinkActivated: false, url: httpsURL)
                == .allowInPage
        )

        #expect(MarkdownPreviewPipeline.extractCopyMessageText(from: ["text": "svg"]) == "svg")
        #expect(MarkdownPreviewPipeline.extractCopyMessageText(from: "raw") == "raw")
        #expect(MarkdownPreviewPipeline.extractCopyMessageText(from: "") == nil)

        let darkJSON = try #require(MarkdownPreviewPipeline.mermaidThemeConfigJSON(isDark: true, palette: nil))
        let darkData = try #require(darkJSON.data(using: .utf8))
        let darkObject = try #require(JSONSerialization.jsonObject(with: darkData) as? [String: Any])
        let darkVars = try #require(darkObject["themeVariables"] as? [String: Any])
        #expect(darkVars["darkMode"] as? Bool == true)
        #expect(darkVars["background"] as? String == "#14161a")
        #expect(darkVars["primaryBorderColor"] as? String == "#5b9cf6")

        let lightJSON = try #require(MarkdownPreviewPipeline.mermaidThemeConfigJSON(isDark: false, palette: nil))
        let lightData = try #require(lightJSON.data(using: .utf8))
        let lightObject = try #require(JSONSerialization.jsonObject(with: lightData) as? [String: Any])
        let lightVars = try #require(lightObject["themeVariables"] as? [String: Any])
        #expect(lightVars["darkMode"] as? Bool == false)
        #expect(lightVars["background"] as? String == "#ffffff")
        #expect(lightVars["primaryBorderColor"] as? String == "#0969da")

        #expect(MarkdownPreviewPipeline.mermaidControllerScript.contains("mermaid.initialize"))
    }
}

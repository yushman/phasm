import Foundation
import XCTest
@testable import PhasmCore

final class CookbookIndexTests: XCTestCase {
    func testParsesPagesSectionsAndIgnoresHeadingsInCodeFences() {
        let index = CookbookIndex(documents: [
            (
                fileName: "agents.md",
                markdown: """
                # CLI AI Agents

                Connect your favorite CLI agents.

                ## Native Hooks

                Configure hooks in `config.toml`:

                ```bash
                # Not a heading
                ## Also not a heading
                phasm notify "done"
                ```

                ## Attention Jumping

                Press `⌘J` to jump to the next terminal needing input.
                """
            ),
        ])

        XCTAssertEqual(index.pages.count, 1)
        let page = index.pages[0]
        XCTAssertEqual(page.fileName, "agents.md")
        XCTAssertEqual(page.title, "CLI AI Agents")
        XCTAssertEqual(page.sidebarTitle, "CLI AI Agents")
        XCTAssertEqual(page.sections.count, 3)

        XCTAssertEqual(page.sections[0].level, 1)
        XCTAssertEqual(page.sections[0].title, "CLI AI Agents")
        XCTAssertEqual(page.sections[0].anchor, "cli-ai-agents")
        XCTAssertTrue(page.sections[0].snippet.contains("Connect your favorite CLI agents"))

        XCTAssertEqual(page.sections[1].level, 2)
        XCTAssertEqual(page.sections[1].title, "Native Hooks")
        XCTAssertEqual(page.sections[1].anchor, "native-hooks")
        XCTAssertTrue(page.sections[1].body.contains("phasm notify"))

        XCTAssertEqual(page.sections[2].level, 2)
        XCTAssertEqual(page.sections[2].title, "Attention Jumping")
        XCTAssertEqual(page.sections[2].anchor, "attention-jumping")
    }

    func testAnchorsMatchMarkdownRendererIncludingDuplicates() {
        let markdown = """
        # Setup Guide

        ## Setup

        First setup section.

        ### Setup

        Nested subsection with same title.

        ## Setup

        Second setup section.
        """
        let index = CookbookIndex(documents: [(fileName: "setup.md", markdown: markdown)])
        let html = MarkdownRenderer.renderBodyHTML(from: markdown)

        let sections = index.pages[0].sections
        XCTAssertEqual(sections.map(\.anchor), ["setup-guide", "setup", "setup-2"])

        for section in sections {
            XCTAssertTrue(
                html.contains(#"id="\#(section.anchor)""#),
                "Expected rendered HTML to contain id=\"\(section.anchor)\""
            )
        }
    }

    func testOrdersReadmeFirstThenLinkedOrderThenAlphabetical() {
        let index = CookbookIndex(documents: [
            (fileName: "zeta.md", markdown: "# Zeta\n\nLast page."),
            (fileName: "alpha.md", markdown: "# Alpha\n\nUnlinked page."),
            (fileName: "second.md", markdown: "# Second\n\nLinked second."),
            (fileName: "first.md", markdown: "# First\n\nLinked first."),
            (
                fileName: "README.md",
                markdown: """
                # Phasm Cookbook

                - [First](first.md)
                - [Second](second.md#details)
                """
            ),
        ])

        XCTAssertEqual(
            index.pages.map(\.fileName),
            ["README.md", "first.md", "second.md", "alpha.md", "zeta.md"]
        )
        XCTAssertEqual(index.pages[0].sidebarTitle, "Overview")
    }

    func testSearchRanksTitleMatchesAboveBodyAndSupportsMultiToken() {
        let index = CookbookIndex(documents: [
            (
                fileName: "general.md",
                markdown: """
                # General Tips

                ## Overview

                You can configure native hooks for terminal notifications.
                """
            ),
            (
                fileName: "agents.md",
                markdown: """
                # CLI Agents

                ## Native Hooks

                Automatic activity detection for Claude Code and Codex.

                ## Context Sharing

                Send editor lines to your active agent terminal.
                """
            ),
        ])

        let hookResults = index.search("native hooks", limit: 10)
        XCTAssertGreaterThanOrEqual(hookResults.count, 2)
        XCTAssertEqual(hookResults[0].section.title, "Native Hooks")
        XCTAssertEqual(hookResults[0].section.pageID, "agents.md")
        XCTAssertGreaterThan(hookResults[0].score, hookResults[1].score)

        let multiWord = index.search("claude codex", limit: 10)
        XCTAssertEqual(multiWord.count, 1)
        XCTAssertEqual(multiWord[0].section.title, "Native Hooks")

        let noMatch = index.search("nonexistent_token_xyz", limit: 10)
        XCTAssertTrue(noMatch.isEmpty)

        let emptyQuery = index.search("", limit: 2)
        XCTAssertEqual(emptyQuery.count, 2)
        XCTAssertTrue(emptyQuery.allSatisfy { $0.section.level == 1 })
    }

    func testResolvesInternalRelativeAndFragmentLinks() {
        let index = CookbookIndex(documents: [
            (fileName: "README.md", markdown: "# Phasm Cookbook\n\nIntro."),
            (fileName: "agents.md", markdown: "# Agents\n\n## Hooks\n\nDetails."),
        ])

        let samePage = index.resolveLink("#hooks", fromPageID: "agents.md")
        XCTAssertEqual(samePage?.pageID, "agents.md")
        XCTAssertEqual(samePage?.anchor, "hooks")

        let crossPage = index.resolveLink("./agents.md#hooks", fromPageID: "README.md")
        XCTAssertEqual(crossPage?.pageID, "agents.md")
        XCTAssertEqual(crossPage?.anchor, "hooks")

        let plainPage = index.resolveLink("README.md", fromPageID: "agents.md")
        XCTAssertEqual(plainPage?.pageID, "README.md")
        XCTAssertNil(plainPage?.anchor)

        XCTAssertNil(index.resolveLink("missing.md", fromPageID: "README.md"))
    }

    func testLoadsRepoCookbookAndAllSectionAnchorsExistInRenderedHTML() {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let cookbookDir = repoRoot.appendingPathComponent("docs/cookbook", isDirectory: true)

        let index = CookbookIndex.load(from: cookbookDir)
        XCTAssertGreaterThanOrEqual(index.pages.count, 8)
        XCTAssertEqual(index.pages.first?.fileName, "README.md")
        XCTAssertEqual(index.pages.first?.sidebarTitle, "Overview")

        for page in index.pages {
            let html = MarkdownRenderer.renderBodyHTML(from: page.markdown)
            XCTAssertFalse(page.sections.isEmpty, "Page \(page.fileName) should have at least one section")
            for section in page.sections {
                XCTAssertTrue(
                    html.contains(#"id="\#(section.anchor)""#),
                    "Missing anchor id=\"\(section.anchor)\" in rendered \(page.fileName)"
                )
            }
        }

        let results = index.search("hooks", limit: 5)
        XCTAssertFalse(results.isEmpty)
    }
}

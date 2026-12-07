import Foundation
import XCTest
@testable import PhasmCore

final class MarkdownRendererTests: XCTestCase {
    func testClassifiesMarkdownAndHTMLExtensions() {
        XCTAssertTrue(MarkdownRenderer.isMarkdownFile(URL(fileURLWithPath: "/tmp/README.md")))
        XCTAssertTrue(MarkdownRenderer.isMarkdownFile(URL(fileURLWithPath: "/tmp/NOTES.MD")))
        XCTAssertTrue(MarkdownRenderer.isMarkdownFile(URL(fileURLWithPath: "/tmp/doc.markdown")))
        XCTAssertFalse(MarkdownRenderer.isMarkdownFile(URL(fileURLWithPath: "/tmp/index.html")))
        XCTAssertFalse(MarkdownRenderer.isMarkdownFile(URL(fileURLWithPath: "/tmp/notes.txt")))

        XCTAssertTrue(MarkdownRenderer.isHTMLFile(URL(fileURLWithPath: "/tmp/index.html")))
        XCTAssertTrue(MarkdownRenderer.isHTMLFile(URL(fileURLWithPath: "/tmp/PAGE.HTM")))
        XCTAssertFalse(MarkdownRenderer.isHTMLFile(URL(fileURLWithPath: "/tmp/README.md")))
        XCTAssertFalse(MarkdownRenderer.isHTMLFile(URL(fileURLWithPath: "/tmp/app.swift")))
    }

    func testRendersHeadingsAndInlineStyles() {
        let md = """
        # Title
        ### Sub **bold**

        A paragraph with **bold**, *italic*, ~~strike~~, `code <x>`, and [Phasm](https://phasm.dev).
        """
        let html = MarkdownRenderer.renderBodyHTML(from: md)

        XCTAssertTrue(html.contains(#"<h1 id="title">Title</h1>"#))
        XCTAssertTrue(html.contains(#"<h3 id="sub-bold">Sub <strong>bold</strong></h3>"#))
        XCTAssertTrue(html.contains("<strong>bold</strong>"))
        XCTAssertTrue(html.contains("<em>italic</em>"))
        XCTAssertTrue(html.contains("<del>strike</del>"))
        XCTAssertTrue(html.contains("<code>code &lt;x&gt;</code>"))
        XCTAssertTrue(html.contains(#"<a href="https://phasm.dev">Phasm</a>"#))
    }

    func testDoesNotItalicizeSnakeCaseIdentifiers() {
        let html = MarkdownRenderer.renderBodyHTML(from: "Call foo_bar_baz now.")
        XCTAssertTrue(html.contains("foo_bar_baz"))
        XCTAssertFalse(html.contains("<em>bar</em>"))
    }

    func testRendersFencedCodeBlocksAndEscapesHTML() {
        let md = """
        ```swift
        let tag = "<div>&</div>"
        ```
        """
        let html = MarkdownRenderer.renderBodyHTML(from: md)

        XCTAssertTrue(html.contains(#"<pre><code class="language-swift">"#))
        XCTAssertTrue(html.contains("let tag = &quot;&lt;div&gt;&amp;&lt;/div&gt;&quot;"))
        XCTAssertTrue(html.contains("</code></pre>"))
    }

    func testRendersListsAndTaskLists() {
        let md = """
        - alpha
        - beta

        1. first
        2. second

        - [ ] todo item
        - [x] done item
        """
        let html = MarkdownRenderer.renderBodyHTML(from: md)

        XCTAssertTrue(html.contains("<ul>"))
        XCTAssertTrue(html.contains("<li>alpha</li>"))
        XCTAssertTrue(html.contains("<li>beta</li>"))
        XCTAssertTrue(html.contains("<ol>"))
        XCTAssertTrue(html.contains("<li>first</li>"))
        XCTAssertTrue(html.contains("<li>second</li>"))
        XCTAssertTrue(html.contains(#"<input type="checkbox" disabled>"#))
        XCTAssertTrue(html.contains(#"<input type="checkbox" checked disabled>"#))
        XCTAssertTrue(html.contains("todo item"))
        XCTAssertTrue(html.contains("done item"))
    }

    func testRendersGFMTablesWithAlignment() {
        let md = """
        | Name | Count | Notes |
        | :--- | :---: | ---: |
        | Alpha | 10 | **ok** |
        | Beta | 20 | `raw` |
        """
        let html = MarkdownRenderer.renderBodyHTML(from: md)

        XCTAssertTrue(html.contains("<table>"))
        XCTAssertTrue(html.contains("<thead>"))
        XCTAssertTrue(html.contains(#"<th style="text-align:left">Name</th>"#))
        XCTAssertTrue(html.contains(#"<th style="text-align:center">Count</th>"#))
        XCTAssertTrue(html.contains(#"<th style="text-align:right">Notes</th>"#))
        XCTAssertTrue(html.contains("<tbody>"))
        XCTAssertTrue(html.contains(#"<td style="text-align:right"><strong>ok</strong></td>"#))
        XCTAssertTrue(html.contains(#"<td style="text-align:right"><code>raw</code></td>"#))
    }

    func testRendersBlockquotesAndHorizontalRules() {
        let md = """
        > Quoted **line**

        ---
        """
        let html = MarkdownRenderer.renderBodyHTML(from: md)

        XCTAssertTrue(html.contains("<blockquote>"))
        XCTAssertTrue(html.contains("Quoted <strong>line</strong>"))
        XCTAssertTrue(html.contains("<hr>"))
    }

    func testEscapesRawHTMLAndBlocksJavascriptLinks() {
        let md = """
        <script>alert("xss")</script>

        [bad](javascript:alert(1))
        """
        let html = MarkdownRenderer.renderBodyHTML(from: md)

        XCTAssertFalse(html.contains("<script>"))
        XCTAssertTrue(html.contains("&lt;script&gt;alert(&quot;xss&quot;)&lt;/script&gt;"))
        XCTAssertFalse(html.contains("javascript:"))
    }

    func testRenderDocumentHTMLIncludesThemeColors() {
        let palette = PhasmThemePresets.all.first { $0.id == "tokyo-night" }!
        let doc = MarkdownRenderer.renderDocumentHTML(from: "# Hello", isDark: true, palette: palette)

        XCTAssertTrue(doc.contains("<!DOCTYPE html>"))
        XCTAssertTrue(doc.contains(palette.background))
        XCTAssertTrue(doc.contains(palette.foreground))
        XCTAssertTrue(doc.contains(palette.accent))
        XCTAssertTrue(doc.contains(#"<h1 id="hello">Hello</h1>"#))
        XCTAssertTrue(doc.contains(#"[align="center"] { text-align: center; }"#))
        XCTAssertTrue(doc.contains(#"table:has(td[width])"#))
    }

    func testRendersREADMEStyleHTMLBlocksWithoutDoubleWrapping() {
        let md = """
        <p align="center">
          <img src="Packaging/AppIcon.png" width="96" height="96" alt="Phasm Icon">
        </p>

        <h1 align="center">Phasm</h1>

        <p align="center">
          English | <a href="README.ru.md">Русский</a> · <a href="https://yushman.github.io/phasm/">Website</a>
        </p>

        <p align="center">
          AppKit &amp; Swift IDE with <a href="https://ghostty.org/">Ghostty</a>.
        </p>

        <table>
          <tr>
            <td align="center" width="50%">
              <img src="docs/assets/search-everywhere.png" alt="Search Everywhere (⇧⇧)">
              <br>
              <sub>Search Everywhere (<code>⇧⇧</code>)</sub>
            </td>
            <td align="center" width="50%">
              <img src="docs/assets/find-in-files.png" alt="Find in Files (⌘⇧F)">
              <br>
              <sub>Find in Files (<code>⌘⇧F</code>)</sub>
            </td>
          </tr>
        </table>
        """

        let html = MarkdownRenderer.renderBodyHTML(from: md)

        XCTAssertFalse(html.contains("<p><p align="))
        XCTAssertFalse(html.contains("&lt;p align="))
        XCTAssertFalse(html.contains("&lt;h1"))
        XCTAssertFalse(html.contains("&lt;table&gt;"))
        XCTAssertFalse(html.contains("&amp;amp;"))

        XCTAssertTrue(html.contains(#"<p align="center">"#))
        XCTAssertTrue(html.contains(#"<img src="Packaging/AppIcon.png" width="96" height="96" alt="Phasm Icon">"#))
        XCTAssertTrue(html.contains(#"<h1 align="center">Phasm</h1>"#))
        XCTAssertTrue(html.contains(#"<a href="README.ru.md">Русский</a>"#))
        XCTAssertTrue(html.contains("AppKit &amp; Swift IDE"))
        XCTAssertTrue(html.contains(#"<td align="center" width="50%">"#))
        XCTAssertTrue(html.contains("<br>"))
        XCTAssertTrue(html.contains("<sub>Search Everywhere (<code>⇧⇧</code>)</sub>"))
    }

    func testRendersInlineHTMLTagsAndEntities() {
        let md = """
        Press <kbd>⌘K</kbd> for <mark>quick</mark> <sub>sub</sub> &amp; <sup>sup</sup> &#8212; A & B &#x2014; `<code>&amp;</code>`
        """

        let html = MarkdownRenderer.renderBodyHTML(from: md)

        XCTAssertTrue(html.contains("<kbd>⌘K</kbd>"))
        XCTAssertTrue(html.contains("<mark>quick</mark>"))
        XCTAssertTrue(html.contains("<sub>sub</sub> &amp; <sup>sup</sup>"))
        XCTAssertTrue(html.contains("&#8212; A &amp; B &#x2014;"))
        XCTAssertTrue(html.contains("<code>&lt;code&gt;&amp;amp;&lt;/code&gt;</code>"))
    }

    func testStripsHTMLCommentsAndSanitizesUnsafeHTML() {
        let md = """
        <!-- top comment -->
        <!--
        multi-line comment
        -->

        <div align="center" style="color:red" onclick="evil()">
          <iframe src="https://evil.example"></iframe>
          <script>alert(1)</script>
          <a href="javascript:alert(1)" onclick="steal()" title="Safe Title">Bad Link</a>
          <a href="&#106;avascript:alert(1)">Encoded Bad</a>
          <img src="javascript:alert(1)" onerror="boom()" width="50%;x" alt="pic">
          <img src="data:image/png;base64,AAAA" width="120px" height="80" alt="ok">
        </div>

        Inline <iframe src="x"></iframe> and <span style="color:red" onclick="x">safe</span><!-- inline comment -->.
        """

        let html = MarkdownRenderer.renderBodyHTML(from: md)

        XCTAssertFalse(html.contains("top comment"))
        XCTAssertFalse(html.contains("multi-line comment"))
        XCTAssertFalse(html.contains("inline comment"))
        XCTAssertTrue(html.contains(#"<div align="center">"#))
        XCTAssertFalse(html.contains("style="))
        XCTAssertFalse(html.contains("onclick="))
        XCTAssertFalse(html.contains("onerror="))
        XCTAssertFalse(html.contains("javascript:"))
        XCTAssertFalse(html.contains("<iframe"))
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertTrue(html.contains("&lt;iframe"))
        XCTAssertTrue(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        XCTAssertTrue(html.contains(#"<a title="Safe Title">Bad Link</a>"#))
        XCTAssertTrue(html.contains("<a>Encoded Bad</a>"))
        XCTAssertTrue(html.contains(#"<img alt="pic">"#))
        XCTAssertTrue(html.contains(#"<img src="data:image/png;base64,AAAA" width="120px" height="80" alt="ok">"#))
        XCTAssertTrue(html.contains("<span>safe</span>."))
    }

    func testActualREADMERendersWithoutLeakingRawHTMLTags() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let readmeURL = repoRoot.appendingPathComponent("README.md")
        let readme = try String(contentsOf: readmeURL, encoding: .utf8)

        let html = MarkdownRenderer.renderBodyHTML(from: readme)

        XCTAssertFalse(html.contains("&lt;p align="))
        XCTAssertFalse(html.contains("&lt;h1 align="))
        XCTAssertFalse(html.contains("&lt;table&gt;"))
        XCTAssertFalse(html.contains("&lt;td align="))
        XCTAssertFalse(html.contains("&lt;img "))
        XCTAssertFalse(html.contains("&amp;amp;"))
        XCTAssertTrue(html.contains(#"<h1 align="center">Phasm</h1>"#))
        XCTAssertTrue(html.contains(#"<td align="center" width="50%">"#))
    }

    func testGeneratesDeterministicAndUniqueHeadingIDs() {
        let md = """
        # Configuration (`config.toml` & `.phasm.toml`)

        ## Hooks

        ### Hooks

        ## Hooks
        """
        let html = MarkdownRenderer.renderBodyHTML(from: md)

        XCTAssertTrue(html.contains(#"<h1 id="configuration-config-toml-phasm-toml">"#))
        XCTAssertTrue(html.contains(#"<h2 id="hooks">Hooks</h2>"#))
        XCTAssertTrue(html.contains(#"<h3 id="hooks-1">Hooks</h3>"#))
        XCTAssertTrue(html.contains(#"<h2 id="hooks-2">Hooks</h2>"#))
    }

    func testClassifiesMermaidFileExtensions() {
        XCTAssertTrue(MarkdownRenderer.isMermaidFile(URL(fileURLWithPath: "/tmp/arch.mmd")))
        XCTAssertTrue(MarkdownRenderer.isMermaidFile(URL(fileURLWithPath: "/tmp/FLOW.MERMAID")))
        XCTAssertFalse(MarkdownRenderer.isMermaidFile(URL(fileURLWithPath: "/tmp/README.md")))
        XCTAssertFalse(MarkdownRenderer.isMermaidFile(URL(fileURLWithPath: "/tmp/app.swift")))
    }

    func testRendersMermaidFencedCodeBlockAsContainerWithToolbarAndEscapedSource() {
        let md = """
        # Architecture

        ```mermaid
        graph TD
            A["Client <web>"] --> B["API & DB"]
        ```
        """
        let html = MarkdownRenderer.renderBodyHTML(from: md)

        XCTAssertTrue(html.contains(#"<div class="mermaid-block""#))
        XCTAssertTrue(html.contains(#"class="mermaid-toolbar""#))
        XCTAssertTrue(html.contains(#"data-action="toggle-mode""#))
        XCTAssertTrue(html.contains(#"data-action="copy-svg""#))
        XCTAssertTrue(html.contains(#"data-action="copy-source""#))
        XCTAssertTrue(html.contains(#"data-action="expand""#))
        XCTAssertTrue(html.contains(#"class="mermaid-diagram""#))
        XCTAssertTrue(html.contains(#"class="mermaid-error""#))
        XCTAssertTrue(html.contains(#"<pre class="mermaid-source"><code class="language-mermaid">"#))
        XCTAssertTrue(html.contains("A[&quot;Client &lt;web&gt;&quot;] --&gt; B[&quot;API &amp; DB&quot;]"))
    }

    func testRenderMermaidDocumentHTMLIncludesThemeStylesAndMermaidBlock() {
        let palette = PhasmThemePresets.all.first { $0.id == "tokyo-night" }!
        let doc = MarkdownRenderer.renderMermaidDocumentHTML(
            from: "sequenceDiagram\n  Alice->>Bob: Hello <world>",
            isDark: true,
            palette: palette
        )

        XCTAssertTrue(doc.contains("<!DOCTYPE html>"))
        XCTAssertTrue(doc.contains(palette.background))
        XCTAssertTrue(doc.contains(palette.foreground))
        XCTAssertTrue(doc.contains(".mermaid-block"))
        XCTAssertTrue(doc.contains(".mermaid-error"))
        XCTAssertTrue(doc.contains(".mermaid-overlay"))
        XCTAssertTrue(doc.contains(#"<main class="mermaid-standalone">"#))
        XCTAssertTrue(doc.contains("Alice-&gt;&gt;Bob: Hello &lt;world&gt;"))
    }
}

import Foundation

public enum MarkdownRenderer {
    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
    private static let htmlExtensions: Set<String> = ["html", "htm"]
    private static let mermaidExtensions: Set<String> = ["mmd", "mermaid"]

    public static func isMarkdownFile(_ url: URL) -> Bool {
        markdownExtensions.contains(url.pathExtension.lowercased())
    }

    public static func isHTMLFile(_ url: URL) -> Bool {
        htmlExtensions.contains(url.pathExtension.lowercased())
    }

    public static func isMermaidFile(_ url: URL) -> Bool {
        mermaidExtensions.contains(url.pathExtension.lowercased())
    }

    public static func renderDocumentHTML(
        from markdown: String,
        isDark: Bool,
        palette: PhasmColorPalette? = nil
    ) -> String {
        let body = renderBodyHTML(from: markdown)
        return renderHTMLDocument(body: body, mainClass: nil, isDark: isDark, palette: palette)
    }

    public static func renderMermaidDocumentHTML(
        from source: String,
        isDark: Bool,
        palette: PhasmColorPalette? = nil
    ) -> String {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let body = renderMermaidBlock(source: normalized)
        return renderHTMLDocument(body: body, mainClass: "mermaid-standalone", isDark: isDark, palette: palette)
    }

    private static func renderHTMLDocument(
        body: String,
        mainClass: String?,
        isDark: Bool,
        palette: PhasmColorPalette?
    ) -> String {
        let effectiveDark = palette.map { $0.appearance == .dark } ?? isDark
        let bg = palette?.background ?? (effectiveDark ? "#14161a" : "#ffffff")
        let surface = palette?.elevatedBackground ?? (effectiveDark ? "#1c1f26" : "#f6f8fa")
        let fg = palette?.foreground ?? (effectiveDark ? "#e6e8ec" : "#1f2328")
        let fgSecondary = palette?.secondaryForeground ?? (effectiveDark ? "#9aa1ae" : "#59636e")
        let accent = palette?.accent ?? (effectiveDark ? "#5b9cf6" : "#0969da")
        let border = effectiveDark ? "rgba(255,255,255,0.12)" : "rgba(0,0,0,0.12)"
        let subtleBorder = effectiveDark ? "rgba(255,255,255,0.08)" : "rgba(0,0,0,0.08)"
        let inlineCodeBg = effectiveDark ? "rgba(255,255,255,0.08)" : "rgba(175,184,193,0.22)"
        let tableStripe = effectiveDark ? "rgba(255,255,255,0.03)" : "rgba(0,0,0,0.025)"
        let buttonHoverBg = effectiveDark ? "rgba(255,255,255,0.09)" : "rgba(0,0,0,0.06)"
        let buttonActiveBg = effectiveDark ? "rgba(255,255,255,0.15)" : "rgba(0,0,0,0.11)"
        let errorBg = effectiveDark ? "rgba(248,81,73,0.14)" : "rgba(207,34,46,0.08)"
        let errorBorder = effectiveDark ? "rgba(248,81,73,0.38)" : "rgba(207,34,46,0.28)"
        let errorFg = effectiveDark ? "#ff7b72" : "#cf222e"
        let overlayBackdrop = effectiveDark ? "rgba(10,12,16,0.88)" : "rgba(245,247,250,0.92)"
        let colorScheme = effectiveDark ? "dark" : "light"
        let mainTag = mainClass.map { "<main class=\"\($0)\">" } ?? "<main>"

        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root { color-scheme: \(colorScheme); }
        * { box-sizing: border-box; }
        html, body {
          margin: 0;
          padding: 0;
          background: \(bg);
          color: \(fg);
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
          font-size: 14.5px;
          line-height: 1.65;
          -webkit-font-smoothing: antialiased;
        }
        main {
          max-width: 860px;
          margin: 0 auto;
          padding: 28px 36px 64px;
        }
        main.mermaid-standalone {
          max-width: 100%;
          padding: 20px 24px 36px;
        }
        h1, h2, h3, h4, h5, h6 {
          margin: 1.4em 0 0.55em;
          font-weight: 650;
          line-height: 1.28;
          color: \(fg);
          scroll-margin-top: 16px;
        }
        h1 { font-size: 1.9em; padding-bottom: 0.3em; border-bottom: 1px solid \(border); }
        h2 { font-size: 1.45em; padding-bottom: 0.25em; border-bottom: 1px solid \(subtleBorder); }
        h3 { font-size: 1.2em; }
        h4 { font-size: 1.05em; }
        h5 { font-size: 0.95em; }
        h6 { font-size: 0.9em; color: \(fgSecondary); }
        main > :first-child { margin-top: 0; }
        p { margin: 0 0 1em; }
        a { color: \(accent); text-decoration: none; }
        a:hover { text-decoration: underline; }
        hr { border: 0; border-top: 1px solid \(border); margin: 1.8em 0; }
        blockquote {
          margin: 0 0 1em;
          padding: 0.2em 1em;
          color: \(fgSecondary);
          border-left: 3px solid \(accent);
        }
        blockquote > :last-child { margin-bottom: 0; }
        code {
          font-family: "SF Mono", ui-monospace, Menlo, Consolas, monospace;
          font-size: 0.88em;
          background: \(inlineCodeBg);
          padding: 0.16em 0.38em;
          border-radius: 4px;
        }
        pre {
          margin: 0 0 1.1em;
          padding: 14px 16px;
          background: \(surface);
          border: 1px solid \(subtleBorder);
          border-radius: 7px;
          overflow-x: auto;
          line-height: 1.5;
        }
        pre code {
          background: transparent;
          padding: 0;
          border-radius: 0;
          font-size: 12.5px;
        }
        ul, ol {
          margin: 0 0 1em;
          padding-left: 1.6em;
        }
        li { margin: 0.25em 0; }
        ul.task-list { list-style: none; padding-left: 0.2em; }
        li.task-list-item input[type="checkbox"] {
          margin-right: 0.5em;
          vertical-align: middle;
          accent-color: \(accent);
        }
        table {
          border-collapse: collapse;
          width: max-content;
          max-width: 100%;
          margin: 0 0 1.2em;
          display: block;
          overflow-x: auto;
        }
        table:has(td[width]), table:has(th[width]) {
          display: table;
          width: 100%;
          table-layout: fixed;
        }
        th, td {
          border: 1px solid \(border);
          padding: 7px 12px;
          text-align: left;
        }
        th {
          background: \(surface);
          font-weight: 600;
        }
        tbody tr:nth-child(even) {
          background: \(tableStripe);
        }
        [align="left"] { text-align: left; }
        [align="center"] { text-align: center; }
        [align="right"] { text-align: right; }
        [align="justify"] { text-align: justify; }
        img {
          max-width: 100%;
          height: auto;
          border-radius: 6px;
        }
        del { color: \(fgSecondary); }
        .mermaid-block {
          margin: 0 0 1.2em;
          background: \(surface);
          border: 1px solid \(subtleBorder);
          border-radius: 8px;
          overflow: hidden;
        }
        .mermaid-toolbar {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 8px;
          padding: 6px 10px;
          border-bottom: 1px solid \(subtleBorder);
          background: \(bg);
          font-size: 11.5px;
        }
        .mermaid-label {
          color: \(fgSecondary);
          font-weight: 600;
          letter-spacing: 0.02em;
          user-select: none;
        }
        .mermaid-actions {
          display: flex;
          align-items: center;
          gap: 4px;
          flex-wrap: wrap;
        }
        .mermaid-btn {
          appearance: none;
          border: 1px solid \(subtleBorder);
          background: transparent;
          color: \(fgSecondary);
          font-family: inherit;
          font-size: 11.5px;
          font-weight: 500;
          line-height: 1.2;
          padding: 3px 8px;
          border-radius: 5px;
          cursor: pointer;
          user-select: none;
        }
        .mermaid-btn:hover:not(:disabled) {
          background: \(buttonHoverBg);
          color: \(fg);
        }
        .mermaid-btn:active:not(:disabled) {
          background: \(buttonActiveBg);
        }
        .mermaid-btn:disabled {
          opacity: 0.45;
          cursor: default;
        }
        .mermaid-error {
          padding: 8px 12px;
          background: \(errorBg);
          border-bottom: 1px solid \(errorBorder);
          color: \(errorFg);
          font-family: "SF Mono", ui-monospace, Menlo, Consolas, monospace;
          font-size: 12px;
          line-height: 1.45;
          white-space: pre-wrap;
        }
        .mermaid-diagram {
          padding: 16px;
          overflow-x: auto;
          display: flex;
          justify-content: center;
          align-items: center;
          cursor: zoom-in;
          min-height: 48px;
        }
        .mermaid-diagram svg {
          max-width: 100%;
          height: auto;
          display: block;
        }
        .mermaid-source {
          margin: 0;
          border: 0;
          border-radius: 0;
          background: transparent;
        }
        .mermaid-block:not([data-rendered="true"]) .mermaid-diagram {
          display: none;
        }
        .mermaid-block[data-rendered="true"][data-mode="diagram"] .mermaid-source {
          display: none;
        }
        .mermaid-block[data-rendered="true"][data-mode="source"] .mermaid-diagram {
          display: none;
        }
        .mermaid-overlay {
          position: fixed;
          inset: 0;
          z-index: 9999;
          background: \(overlayBackdrop);
          backdrop-filter: blur(6px);
          -webkit-backdrop-filter: blur(6px);
          display: flex;
          flex-direction: column;
        }
        .mermaid-overlay[hidden] {
          display: none;
        }
        .mermaid-overlay-bar {
          display: flex;
          align-items: center;
          justify-content: space-between;
          gap: 12px;
          padding: 10px 14px;
          background: \(surface);
          border-bottom: 1px solid \(border);
          font-size: 12px;
        }
        .mermaid-overlay-title {
          color: \(fgSecondary);
          font-weight: 600;
          user-select: none;
        }
        .mermaid-overlay-controls {
          display: flex;
          align-items: center;
          gap: 6px;
        }
        .mermaid-overlay-zoom {
          min-width: 44px;
          text-align: center;
          color: \(fg);
          font-variant-numeric: tabular-nums;
          font-size: 11.5px;
          user-select: none;
        }
        .mermaid-overlay-stage {
          flex: 1;
          position: relative;
          overflow: hidden;
          cursor: grab;
          user-select: none;
        }
        .mermaid-overlay-stage.is-dragging {
          cursor: grabbing;
        }
        .mermaid-overlay-canvas {
          position: absolute;
          top: 0;
          left: 0;
          transform-origin: 0 0;
          will-change: transform;
        }
        .mermaid-overlay-canvas svg {
          display: block;
          max-width: none;
          height: auto;
        }
        </style>
        </head>
        <body>
        \(mainTag)
        \(body)
        </main>
        </body>
        </html>
        """
    }

    private static func renderMermaidBlock(source: String) -> String {
        let escapedCode = escapeHTML(source)
        return """
        <div class="mermaid-block" data-mode="diagram">
        <div class="mermaid-toolbar">
        <span class="mermaid-label">Mermaid</span>
        <div class="mermaid-actions">
        <button type="button" class="mermaid-btn" data-action="toggle-mode" title="Show Source">Source</button>
        <button type="button" class="mermaid-btn" data-action="copy-svg" title="Copy SVG" disabled>Copy SVG</button>
        <button type="button" class="mermaid-btn" data-action="copy-source" title="Copy Source">Copy Source</button>
        <button type="button" class="mermaid-btn" data-action="expand" title="Expand Diagram" disabled>Expand</button>
        </div>
        </div>
        <div class="mermaid-error" hidden></div>
        <div class="mermaid-diagram" data-action="expand" title="Click to expand"></div>
        <pre class="mermaid-source"><code class="language-mermaid">\(escapedCode)</code></pre>
        </div>
        """
    }

    public static func renderBodyHTML(from markdown: String) -> String {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var usedHeadingSlugs: [String: Int] = [:]
        return renderBlocks(lines, usedHeadingSlugs: &usedHeadingSlugs)
    }

    public static func plainText(from inlineMarkdown: String) -> String {
        let chars = Array(inlineMarkdown)
        let count = chars.count
        var result = ""
        var i = 0

        while i < count {
            let ch = chars[i]

            if ch == "\\", i + 1 < count, isEscapable(chars[i + 1]) {
                result.append(chars[i + 1])
                i += 2
                continue
            }

            if ch == "`" {
                var tickCount = 0
                while i + tickCount < count && chars[i + tickCount] == "`" {
                    tickCount += 1
                }
                let contentStart = i + tickCount
                if let closeStart = findClosingTicks(chars, from: contentStart, count: tickCount) {
                    var codeText = String(chars[contentStart..<closeStart])
                    if codeText.count >= 2 && codeText.first == " " && codeText.last == " "
                        && !codeText.allSatisfy({ $0 == " " })
                    {
                        codeText = String(codeText.dropFirst().dropLast())
                    }
                    result.append(codeText)
                    i = closeStart + tickCount
                    continue
                }
            }

            if ch == "!", i + 1 < count, chars[i + 1] == "[",
               let link = parseLinkOrImage(chars, bracketStart: i + 1)
            {
                result.append(link.label)
                i = link.nextIndex
                continue
            }

            if ch == "[", let link = parseLinkOrImage(chars, bracketStart: i) {
                result.append(plainText(from: link.label))
                i = link.nextIndex
                continue
            }

            if ch == "<", let commentEnd = parseHTMLCommentEnd(chars, from: i) {
                i = commentEnd
                continue
            }

            if ch == "<", let tag = parseHTMLTag(chars, from: i) {
                i = tag.nextIndex
                continue
            }

            if ch == "~", i + 1 < count, chars[i + 1] == "~",
               let close = findClosingDelimiter(chars, from: i + 2, delimiter: ["~", "~"], wordBoundary: false)
            {
                let inner = String(chars[(i + 2)..<close])
                result.append(plainText(from: inner))
                i = close + 2
                continue
            }

            if (ch == "*" || ch == "_"), i + 1 < count, chars[i + 1] == ch {
                let needsBoundary = (ch == "_")
                let prevIsWord = i > 0 && isWordChar(chars[i - 1])
                if !needsBoundary || !prevIsWord {
                    if let close = findClosingDelimiter(
                        chars,
                        from: i + 2,
                        delimiter: [ch, ch],
                        wordBoundary: needsBoundary
                    ) {
                        let inner = String(chars[(i + 2)..<close])
                        result.append(plainText(from: inner))
                        i = close + 2
                        continue
                    }
                }
            }

            if ch == "*" || ch == "_" {
                let needsBoundary = (ch == "_")
                let prevIsWord = i > 0 && isWordChar(chars[i - 1])
                if !needsBoundary || !prevIsWord {
                    if let close = findClosingDelimiter(
                        chars,
                        from: i + 1,
                        delimiter: [ch],
                        wordBoundary: needsBoundary
                    ) {
                        let inner = String(chars[(i + 1)..<close])
                        result.append(plainText(from: inner))
                        i = close + 1
                        continue
                    }
                }
            }

            result.append(ch)
            i += 1
        }

        return result
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    public static func headingSlug(for headingText: String) -> String {
        let plain = plainText(from: headingText).lowercased()
        var slug = ""
        var lastWasDash = false

        for ch in plain {
            if ch.isLetter || ch.isNumber {
                slug.append(ch)
                lastWasDash = false
            } else if ch == " " || ch == "-" || ch == "_" || ch == "/" || ch == "." {
                if !slug.isEmpty && !lastWasDash {
                    slug.append("-")
                    lastWasDash = true
                }
            }
        }

        while slug.last == "-" {
            slug.removeLast()
        }

        return slug.isEmpty ? "section" : slug
    }

    public static func allocateHeadingSlug(
        for headingText: String,
        usedCounts: inout [String: Int]
    ) -> String {
        let base = headingSlug(for: headingText)
        let count = usedCounts[base, default: 0]
        usedCounts[base] = count + 1
        return count == 0 ? base : "\(base)-\(count)"
    }

    // MARK: - Block Parsing

    private static func renderBlocks(_ lines: [String], usedHeadingSlugs: inout [String: Int]) -> String {
        var html: [String] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // Fenced code block
            if let fence = parseFenceOpen(line) {
                i += 1
                var codeLines: [String] = []
                while i < lines.count {
                    if isFenceClose(lines[i], char: fence.char, minLength: fence.length) {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                let rawCode = codeLines.joined(separator: "\n")
                if let lang = fence.language, lang.lowercased() == "mermaid" {
                    html.append(renderMermaidBlock(source: rawCode))
                } else {
                    let escapedCode = escapeHTML(rawCode)
                    if let lang = fence.language, !lang.isEmpty {
                        let safeLang = escapeHTML(lang)
                        html.append("<pre><code class=\"language-\(safeLang)\">\(escapedCode)</code></pre>")
                    } else {
                        html.append("<pre><code>\(escapedCode)</code></pre>")
                    }
                }
                continue
            }

            // ATX heading
            if let heading = parseHeading(line) {
                let slug = allocateHeadingSlug(for: heading.text, usedCounts: &usedHeadingSlugs)
                html.append("<h\(heading.level) id=\"\(escapeHTML(slug))\">\(renderInline(heading.text))</h\(heading.level)>")
                i += 1
                continue
            }

            // Horizontal rule
            if isHorizontalRule(line) {
                html.append("<hr>")
                i += 1
                continue
            }

            // Blockquote
            if isBlockquoteLine(line) {
                var quoteLines: [String] = []
                while i < lines.count && isBlockquoteLine(lines[i]) {
                    quoteLines.append(stripBlockquotePrefix(lines[i]))
                    i += 1
                }
                let inner = renderBlocks(quoteLines, usedHeadingSlugs: &usedHeadingSlugs)
                html.append("<blockquote>\n\(inner)\n</blockquote>")
                continue
            }

            // GFM Table
            if i + 1 < lines.count,
               let alignments = parseTableDelimiterRow(lines[i + 1]),
               let headerCells = parseTableRow(line),
               !headerCells.isEmpty
            {
                i += 2
                var bodyRows: [[String]] = []
                while i < lines.count {
                    let rowLine = lines[i]
                    if rowLine.trimmingCharacters(in: .whitespaces).isEmpty || !rowLine.contains("|") {
                        break
                    }
                    if let cells = parseTableRow(rowLine) {
                        bodyRows.append(cells)
                    } else {
                        break
                    }
                    i += 1
                }
                html.append(renderTable(headers: headerCells, alignments: alignments, rows: bodyRows))
                continue
            }

            // List (unordered / ordered / task)
            if let firstItem = parseListItem(line) {
                let ordered = firstItem.isOrdered
                var items: [ListItem] = []
                while i < lines.count {
                    if let item = parseListItem(lines[i]), item.isOrdered == ordered {
                        items.append(item)
                        i += 1
                    } else {
                        break
                    }
                }
                let isTaskList = !ordered && items.allSatisfy { $0.taskChecked != nil }
                let openTag = ordered ? "<ol>" : (isTaskList ? "<ul class=\"task-list\">" : "<ul>")
                let closeTag = ordered ? "</ol>" : "</ul>"
                var listParts = [openTag]
                for item in items {
                    if let checked = item.taskChecked {
                        let checkbox = checked
                            ? "<input type=\"checkbox\" checked disabled>"
                            : "<input type=\"checkbox\" disabled>"
                        listParts.append("<li class=\"task-list-item\">\(checkbox) \(renderInline(item.text))</li>")
                    } else {
                        listParts.append("<li>\(renderInline(item.text))</li>")
                    }
                }
                listParts.append(closeTag)
                html.append(listParts.joined(separator: "\n"))
                continue
            }

            // HTML comment block
            if trimmed.hasPrefix("<!--") {
                if let closeRange = trimmed.range(of: "-->") {
                    let after = String(trimmed[closeRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                    i += 1
                    if !after.isEmpty {
                        html.append(sanitizeHTMLBlock(after))
                    }
                } else {
                    i += 1
                    while i < lines.count {
                        if let closeRange = lines[i].range(of: "-->") {
                            let after = String(lines[i][closeRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                            i += 1
                            if !after.isEmpty {
                                html.append(sanitizeHTMLBlock(after))
                            }
                            break
                        }
                        i += 1
                    }
                }
                continue
            }

            // Safe HTML block
            if let rootTag = leadingSafeBlockTag(line) {
                if rootTag.isClosing || rootTag.isSelfClosing || voidHTMLTags.contains(rootTag.name) {
                    html.append(sanitizeHTMLBlock(line))
                    i += 1
                    continue
                }

                var blockLines: [String] = []
                var depth = 0
                while i < lines.count {
                    let current = lines[i]
                    if !blockLines.isEmpty && current.trimmingCharacters(in: .whitespaces).isEmpty {
                        break
                    }
                    blockLines.append(current)
                    depth += tagDepthDelta(in: current, tagName: rootTag.name)
                    i += 1
                    if depth <= 0 {
                        break
                    }
                }
                html.append(sanitizeHTMLBlock(blockLines.joined(separator: "\n")))
                continue
            }

            // Paragraph
            var paragraphLines: [String] = []
            while i < lines.count {
                let candidate = lines[i]
                if candidate.trimmingCharacters(in: .whitespaces).isEmpty {
                    break
                }
                if !paragraphLines.isEmpty && startsNewBlock(lines, at: i) {
                    break
                }
                paragraphLines.append(candidate.trimmingCharacters(in: .whitespaces))
                i += 1
            }
            let joined = paragraphLines.joined(separator: " ")
            html.append("<p>\(renderInline(joined))</p>")
        }

        return html.joined(separator: "\n")
    }

    private static func startsNewBlock(_ lines: [String], at index: Int) -> Bool {
        let line = lines[index]
        if parseFenceOpen(line) != nil { return true }
        if parseHeading(line) != nil { return true }
        if isHorizontalRule(line) { return true }
        if isBlockquoteLine(line) { return true }
        if parseListItem(line) != nil { return true }
        if line.trimmingCharacters(in: .whitespaces).hasPrefix("<!--") { return true }
        if leadingSafeBlockTag(line) != nil { return true }
        if index + 1 < lines.count,
           parseTableDelimiterRow(lines[index + 1]) != nil,
           parseTableRow(line) != nil
        {
            return true
        }
        return false
    }

    private struct FenceOpen {
        let char: Character
        let length: Int
        let language: String?
    }

    private static func parseFenceOpen(_ line: String) -> FenceOpen? {
        let trimmed = line.drop(while: { $0 == " " })
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let fenceCount = trimmed.prefix(while: { $0 == first }).count
        guard fenceCount >= 3 else { return nil }
        let rest = String(trimmed.dropFirst(fenceCount)).trimmingCharacters(in: .whitespaces)
        if first == "`" && rest.contains("`") { return nil }
        let lang = rest.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)
        return FenceOpen(char: first, length: fenceCount, language: lang)
    }

    private static func isFenceClose(_ line: String, char: Character, minLength: Int) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= minLength else { return false }
        return trimmed.allSatisfy { $0 == char }
    }

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        let trimmed = line.drop(while: { $0 == " " })
        var level = 0
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex && trimmed[idx] == "#" && level < 6 {
            level += 1
            idx = trimmed.index(after: idx)
        }
        guard level >= 1 else { return nil }
        if idx < trimmed.endIndex && trimmed[idx] != " " && trimmed[idx] != "\t" {
            return nil
        }
        var content = String(trimmed[idx...]).trimmingCharacters(in: .whitespaces)
        while content.hasSuffix("#") {
            let withoutHash = content.dropLast()
            if withoutHash.isEmpty || withoutHash.last == " " || withoutHash.last == "\t" {
                content = String(withoutHash).trimmingCharacters(in: .whitespaces)
            } else {
                break
            }
        }
        return (level, content)
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        let compact = line.filter { $0 != " " && $0 != "\t" }
        guard compact.count >= 3, let first = compact.first else { return false }
        guard first == "-" || first == "*" || first == "_" else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func isBlockquoteLine(_ line: String) -> Bool {
        let trimmed = line.drop(while: { $0 == " " })
        return trimmed.first == ">"
    }

    private static func stripBlockquotePrefix(_ line: String) -> String {
        var slice = line.drop(while: { $0 == " " })
        if slice.first == ">" {
            slice = slice.dropFirst()
            if slice.first == " " {
                slice = slice.dropFirst()
            }
        }
        return String(slice)
    }

    private struct ListItem {
        let isOrdered: Bool
        let text: String
        let taskChecked: Bool?
    }

    private static func parseListItem(_ line: String) -> ListItem? {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        guard let first = trimmed.first else { return nil }

        // Unordered: - , * , +
        if first == "-" || first == "*" || first == "+" {
            let afterMarker = trimmed.dropFirst()
            guard afterMarker.first == " " || afterMarker.first == "\t" else { return nil }
            let rawText = String(afterMarker.dropFirst()).trimmingCharacters(in: .whitespaces)
            if rawText.hasPrefix("[ ] ") || rawText == "[ ]" {
                let text = rawText.count > 4 ? String(rawText.dropFirst(4)) : ""
                return ListItem(isOrdered: false, text: text, taskChecked: false)
            }
            if rawText.hasPrefix("[x] ") || rawText.hasPrefix("[X] ") || rawText == "[x]" || rawText == "[X]" {
                let text = rawText.count > 4 ? String(rawText.dropFirst(4)) : ""
                return ListItem(isOrdered: false, text: text, taskChecked: true)
            }
            return ListItem(isOrdered: false, text: rawText, taskChecked: nil)
        }

        // Ordered: 1. or 1)
        var idx = trimmed.startIndex
        var digits = 0
        while idx < trimmed.endIndex && trimmed[idx].isNumber && digits < 9 {
            digits += 1
            idx = trimmed.index(after: idx)
        }
        guard digits > 0, idx < trimmed.endIndex, trimmed[idx] == "." || trimmed[idx] == ")" else {
            return nil
        }
        let nextIdx = trimmed.index(after: idx)
        guard nextIdx < trimmed.endIndex, trimmed[nextIdx] == " " || trimmed[nextIdx] == "\t" else {
            return nil
        }
        let text = String(trimmed[trimmed.index(after: nextIdx)...]).trimmingCharacters(in: .whitespaces)
        return ListItem(isOrdered: true, text: text, taskChecked: nil)
    }

    // MARK: - Tables

    private enum TableAlignment: String {
        case left
        case center
        case right
    }

    private static func parseTableRow(_ line: String) -> [String]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") else { return nil }
        var slice = trimmed
        if slice.hasPrefix("|") { slice.removeFirst() }
        if slice.hasSuffix("|") && !slice.hasSuffix("\\|") { slice.removeLast() }

        var cells: [String] = []
        var current = ""
        var escaped = false
        for ch in slice {
            if escaped {
                current.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func parseTableDelimiterRow(_ line: String) -> [TableAlignment?]? {
        guard let cells = parseTableRow(line), !cells.isEmpty else { return nil }
        var alignments: [TableAlignment?] = []
        for cell in cells {
            guard !cell.isEmpty else { return nil }
            let leftColon = cell.hasPrefix(":")
            let rightColon = cell.hasSuffix(":")
            var inner = Substring(cell)
            if leftColon { inner = inner.dropFirst() }
            if rightColon && !inner.isEmpty { inner = inner.dropLast() }
            guard !inner.isEmpty, inner.allSatisfy({ $0 == "-" }) else { return nil }
            if leftColon && rightColon {
                alignments.append(.center)
            } else if rightColon {
                alignments.append(.right)
            } else if leftColon {
                alignments.append(.left)
            } else {
                alignments.append(nil)
            }
        }
        return alignments
    }

    private static func renderTable(
        headers: [String],
        alignments: [TableAlignment?],
        rows: [[String]]
    ) -> String {
        let colCount = max(headers.count, alignments.count)
        func alignAttr(_ index: Int) -> String {
            guard index < alignments.count, let align = alignments[index] else { return "" }
            return " style=\"text-align:\(align.rawValue)\""
        }

        var parts: [String] = ["<table>", "<thead>", "<tr>"]
        for c in 0..<colCount {
            let text = c < headers.count ? headers[c] : ""
            parts.append("<th\(alignAttr(c))>\(renderInline(text))</th>")
        }
        parts.append("</tr>")
        parts.append("</thead>")

        if !rows.isEmpty {
            parts.append("<tbody>")
            for row in rows {
                parts.append("<tr>")
                for c in 0..<colCount {
                    let text = c < row.count ? row[c] : ""
                    parts.append("<td\(alignAttr(c))>\(renderInline(text))</td>")
                }
                parts.append("</tr>")
            }
            parts.append("</tbody>")
        }
        parts.append("</table>")
        return parts.joined(separator: "\n")
    }

    // MARK: - Inline Parsing

    private static func renderInline(_ text: String) -> String {
        let chars = Array(text)
        let count = chars.count
        var result = ""
        var i = 0

        while i < count {
            let ch = chars[i]

            // Backslash escape for ASCII punctuation
            if ch == "\\", i + 1 < count, isEscapable(chars[i + 1]) {
                result.append(escapeHTMLChar(chars[i + 1]))
                i += 2
                continue
            }

            // Inline code span
            if ch == "`" {
                var tickCount = 0
                while i + tickCount < count && chars[i + tickCount] == "`" {
                    tickCount += 1
                }
                let contentStart = i + tickCount
                if let closeStart = findClosingTicks(chars, from: contentStart, count: tickCount) {
                    var codeText = String(chars[contentStart..<closeStart])
                    if codeText.count >= 2 && codeText.first == " " && codeText.last == " "
                        && !codeText.allSatisfy({ $0 == " " })
                    {
                        codeText = String(codeText.dropFirst().dropLast())
                    }
                    result.append("<code>\(escapeHTML(codeText))</code>")
                    i = closeStart + tickCount
                    continue
                }
            }

            // Image: ![alt](url)
            if ch == "!", i + 1 < count, chars[i + 1] == "[",
               let link = parseLinkOrImage(chars, bracketStart: i + 1)
            {
                if let safeURL = sanitizeURL(link.url, allowDataImage: true) {
                    result.append("<img src=\"\(escapeHTML(safeURL))\" alt=\"\(escapeHTML(link.label))\">")
                } else {
                    result.append(escapeHTML(link.label))
                }
                i = link.nextIndex
                continue
            }

            // Link: [label](url)
            if ch == "[", let link = parseLinkOrImage(chars, bracketStart: i) {
                let inner = renderInline(link.label)
                if let safeURL = sanitizeURL(link.url, allowDataImage: false) {
                    result.append("<a href=\"\(escapeHTML(safeURL))\">\(inner)</a>")
                } else {
                    result.append(inner)
                }
                i = link.nextIndex
                continue
            }

            // Inline HTML comment: <!-- ... -->
            if ch == "<", let commentEnd = parseHTMLCommentEnd(chars, from: i) {
                i = commentEnd
                continue
            }

            // Safe inline HTML tag
            if ch == "<", let tag = parseHTMLTag(chars, from: i), safeInlineTags.contains(tag.name) {
                result.append(renderSanitizedTag(tag))
                i = tag.nextIndex
                continue
            }

            // Valid HTML entity
            if ch == "&", let entityEnd = parseHTMLEntity(chars, from: i) {
                result.append(String(chars[i..<entityEnd]))
                i = entityEnd
                continue
            }

            // Strikethrough: ~~text~~
            if ch == "~", i + 1 < count, chars[i + 1] == "~",
               let close = findClosingDelimiter(chars, from: i + 2, delimiter: ["~", "~"], wordBoundary: false)
            {
                let inner = String(chars[(i + 2)..<close])
                result.append("<del>\(renderInline(inner))</del>")
                i = close + 2
                continue
            }

            // Bold: **text** or __text__
            if (ch == "*" || ch == "_"), i + 1 < count, chars[i + 1] == ch {
                let needsBoundary = (ch == "_")
                let prevIsWord = i > 0 && isWordChar(chars[i - 1])
                if !needsBoundary || !prevIsWord {
                    if let close = findClosingDelimiter(
                        chars,
                        from: i + 2,
                        delimiter: [ch, ch],
                        wordBoundary: needsBoundary
                    ) {
                        let inner = String(chars[(i + 2)..<close])
                        result.append("<strong>\(renderInline(inner))</strong>")
                        i = close + 2
                        continue
                    }
                }
            }

            // Italic: *text* or _text_
            if ch == "*" || ch == "_" {
                let needsBoundary = (ch == "_")
                let prevIsWord = i > 0 && isWordChar(chars[i - 1])
                if !needsBoundary || !prevIsWord {
                    if let close = findClosingDelimiter(
                        chars,
                        from: i + 1,
                        delimiter: [ch],
                        wordBoundary: needsBoundary
                    ) {
                        let inner = String(chars[(i + 1)..<close])
                        result.append("<em>\(renderInline(inner))</em>")
                        i = close + 1
                        continue
                    }
                }
            }

            result.append(escapeHTMLChar(ch))
            i += 1
        }

        return result
    }

    private static func findClosingTicks(_ chars: [Character], from start: Int, count tickCount: Int) -> Int? {
        var i = start
        while i < chars.count {
            if chars[i] == "`" {
                var run = 0
                while i + run < chars.count && chars[i + run] == "`" {
                    run += 1
                }
                if run == tickCount {
                    return i
                }
                i += run
            } else {
                i += 1
            }
        }
        return nil
    }

    private static func findClosingDelimiter(
        _ chars: [Character],
        from start: Int,
        delimiter: [Character],
        wordBoundary: Bool
    ) -> Int? {
        let dLen = delimiter.count
        guard start < chars.count else { return nil }
        if chars[start].isWhitespace { return nil }

        var i = start
        while i + dLen <= chars.count {
            if chars[i] == "\\", i + 1 < chars.count {
                i += 2
                continue
            }
            var matched = true
            for k in 0..<dLen where chars[i + k] != delimiter[k] {
                matched = false
                break
            }
            if matched && i > start && !chars[i - 1].isWhitespace {
                if wordBoundary {
                    let afterIdx = i + dLen
                    if afterIdx < chars.count && isWordChar(chars[afterIdx]) {
                        i += 1
                        continue
                    }
                }
                return i
            }
            i += 1
        }
        return nil
    }

    private struct ParsedLink {
        let label: String
        let url: String
        let nextIndex: Int
    }

    private static func parseLinkOrImage(_ chars: [Character], bracketStart: Int) -> ParsedLink? {
        guard bracketStart < chars.count && chars[bracketStart] == "[" else { return nil }
        var depth = 0
        var i = bracketStart
        var labelEnd: Int?
        while i < chars.count {
            if chars[i] == "\\", i + 1 < chars.count {
                i += 2
                continue
            }
            if chars[i] == "[" {
                depth += 1
            } else if chars[i] == "]" {
                depth -= 1
                if depth == 0 {
                    labelEnd = i
                    break
                }
            }
            i += 1
        }
        guard let closeBracket = labelEnd,
              closeBracket + 1 < chars.count,
              chars[closeBracket + 1] == "("
        else { return nil }

        var parenDepth = 0
        var j = closeBracket + 1
        var urlEnd: Int?
        while j < chars.count {
            if chars[j] == "\\", j + 1 < chars.count {
                j += 2
                continue
            }
            if chars[j] == "(" {
                parenDepth += 1
            } else if chars[j] == ")" {
                parenDepth -= 1
                if parenDepth == 0 {
                    urlEnd = j
                    break
                }
            }
            j += 1
        }
        guard let closeParen = urlEnd else { return nil }

        let label = String(chars[(bracketStart + 1)..<closeBracket])
        var rawURL = String(chars[(closeBracket + 2)..<closeParen]).trimmingCharacters(in: .whitespaces)
        // Strip optional title in quotes after whitespace
        if let spaceIdx = rawURL.firstIndex(where: { $0.isWhitespace }) {
            rawURL = String(rawURL[..<spaceIdx])
        }
        if rawURL.hasPrefix("<") && rawURL.hasSuffix(">") && rawURL.count >= 2 {
            rawURL = String(rawURL.dropFirst().dropLast())
        }
        return ParsedLink(label: label, url: rawURL, nextIndex: closeParen + 1)
    }

    private static func sanitizeURL(_ rawURL: String, allowDataImage: Bool) -> String? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") || lowered.hasPrefix("mailto:") {
            return trimmed
        }
        if allowDataImage && lowered.hasPrefix("data:image/") {
            return trimmed
        }
        // Allow relative URLs and fragment anchors without a scheme
        if !lowered.contains(":") {
            return trimmed
        }
        if let colonIdx = lowered.firstIndex(of: ":"),
           let slashIdx = lowered.firstIndex(of: "/"),
           slashIdx < colonIdx
        {
            return trimmed
        }
        return nil
    }

    // MARK: - HTML Sanitization

    private static let safeBlockTags: Set<String> = [
        "p", "div", "h1", "h2", "h3", "h4", "h5", "h6",
        "table", "thead", "tbody", "tfoot", "tr", "th", "td",
        "ul", "ol", "li", "blockquote", "details", "summary",
        "figure", "figcaption", "picture", "center",
        "dl", "dt", "dd", "hr", "pre"
    ]

    private static let safeInlineTags: Set<String> = [
        "a", "img", "br", "code", "sub", "sup",
        "strong", "b", "em", "i", "del", "s", "u",
        "kbd", "span", "mark", "abbr", "small", "wbr",
        "source", "picture"
    ]

    private static let safeAllTags: Set<String> = safeBlockTags.union(safeInlineTags)
    private static let voidHTMLTags: Set<String> = ["img", "br", "hr", "wbr", "source"]
    private static let allowedAlignValues: Set<String> = ["left", "center", "right", "justify"]
    private static let allowedValignValues: Set<String> = ["top", "middle", "bottom", "baseline"]
    private static let allowedDirValues: Set<String> = ["ltr", "rtl", "auto"]
    private static let allowedOLTypes: Set<String> = ["1", "a", "A", "i", "I"]
    private static let tableCellAndRowTags: Set<String> = ["table", "tr", "th", "td"]

    private struct HTMLAttribute {
        let name: String
        let value: String?
    }

    private struct ParsedHTMLTag {
        let name: String
        let isClosing: Bool
        let isSelfClosing: Bool
        let attributes: [HTMLAttribute]
        let nextIndex: Int
    }

    private static func leadingSafeBlockTag(_ line: String) -> ParsedHTMLTag? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("<") else { return nil }
        let chars = Array(trimmed)
        guard let tag = parseHTMLTag(chars, from: 0), safeBlockTags.contains(tag.name) else {
            return nil
        }
        return tag
    }

    private static func tagDepthDelta(in line: String, tagName: String) -> Int {
        let chars = Array(line)
        var i = 0
        var delta = 0
        while i < chars.count {
            if chars[i] == "<" {
                if let commentEnd = parseHTMLCommentEnd(chars, from: i) {
                    i = commentEnd
                    continue
                }
                if let tag = parseHTMLTag(chars, from: i) {
                    if tag.name == tagName {
                        if tag.isClosing {
                            delta -= 1
                        } else if !tag.isSelfClosing && !voidHTMLTags.contains(tag.name) {
                            delta += 1
                        }
                    }
                    i = tag.nextIndex
                    continue
                }
            }
            i += 1
        }
        return delta
    }

    private static func sanitizeHTMLBlock(_ rawHTML: String) -> String {
        let chars = Array(rawHTML)
        let count = chars.count
        var result = ""
        result.reserveCapacity(count)
        var i = 0

        while i < count {
            let ch = chars[i]

            if ch == "<" {
                if let commentEnd = parseHTMLCommentEnd(chars, from: i) {
                    i = commentEnd
                    continue
                }
                if let tag = parseHTMLTag(chars, from: i), safeAllTags.contains(tag.name) {
                    result.append(renderSanitizedTag(tag))
                    i = tag.nextIndex
                    continue
                }
                result.append("&lt;")
                i += 1
                continue
            }

            if ch == "&" {
                if let entityEnd = parseHTMLEntity(chars, from: i) {
                    result.append(String(chars[i..<entityEnd]))
                    i = entityEnd
                    continue
                }
                result.append("&amp;")
                i += 1
                continue
            }

            result.append(escapeHTMLChar(ch))
            i += 1
        }

        return result
    }

    private static func parseHTMLCommentEnd(_ chars: [Character], from start: Int) -> Int? {
        let count = chars.count
        guard start + 3 < count,
              chars[start] == "<",
              chars[start + 1] == "!",
              chars[start + 2] == "-",
              chars[start + 3] == "-"
        else { return nil }

        var i = start + 4
        while i + 2 < count {
            if chars[i] == "-" && chars[i + 1] == "-" && chars[i + 2] == ">" {
                return i + 3
            }
            i += 1
        }
        return nil
    }

    private static func parseHTMLTag(_ chars: [Character], from start: Int) -> ParsedHTMLTag? {
        let count = chars.count
        guard start < count && chars[start] == "<" else { return nil }
        var i = start + 1
        guard i < count else { return nil }

        var isClosing = false
        if chars[i] == "/" {
            isClosing = true
            i += 1
            guard i < count else { return nil }
        }

        guard isASCIILetter(chars[i]) else { return nil }
        let nameStart = i
        i += 1
        while i < count && (isASCIILetter(chars[i]) || isASCIIDigit(chars[i])) {
            i += 1
        }
        let name = String(chars[nameStart..<i]).lowercased()

        guard i < count else { return nil }
        if !chars[i].isWhitespace && chars[i] != ">" && chars[i] != "/" {
            return nil
        }

        if isClosing {
            while i < count && chars[i].isWhitespace {
                i += 1
            }
            guard i < count && chars[i] == ">" else { return nil }
            return ParsedHTMLTag(name: name, isClosing: true, isSelfClosing: false, attributes: [], nextIndex: i + 1)
        }

        var attributes: [HTMLAttribute] = []
        while i < count {
            while i < count && chars[i].isWhitespace {
                i += 1
            }
            guard i < count else { return nil }

            if chars[i] == ">" {
                return ParsedHTMLTag(
                    name: name,
                    isClosing: false,
                    isSelfClosing: false,
                    attributes: attributes,
                    nextIndex: i + 1
                )
            }

            if chars[i] == "/" {
                guard i + 1 < count && chars[i + 1] == ">" else { return nil }
                return ParsedHTMLTag(
                    name: name,
                    isClosing: false,
                    isSelfClosing: true,
                    attributes: attributes,
                    nextIndex: i + 2
                )
            }

            guard isASCIILetter(chars[i]) || chars[i] == "_" else { return nil }
            let attrStart = i
            i += 1
            while i < count && (isASCIILetter(chars[i]) || isASCIIDigit(chars[i]) || chars[i] == "-" || chars[i] == "_" || chars[i] == ":") {
                i += 1
            }
            let attrName = String(chars[attrStart..<i]).lowercased()

            while i < count && chars[i].isWhitespace {
                i += 1
            }

            var attrValue: String?
            if i < count && chars[i] == "=" {
                i += 1
                while i < count && chars[i].isWhitespace {
                    i += 1
                }
                guard i < count else { return nil }

                if chars[i] == "\"" || chars[i] == "'" {
                    let quote = chars[i]
                    i += 1
                    let valStart = i
                    while i < count && chars[i] != quote {
                        i += 1
                    }
                    guard i < count else { return nil }
                    attrValue = String(chars[valStart..<i])
                    i += 1
                } else {
                    let valStart = i
                    while i < count && !chars[i].isWhitespace && chars[i] != ">" {
                        if chars[i] == "/" && i + 1 < count && chars[i + 1] == ">" {
                            break
                        }
                        i += 1
                    }
                    guard i > valStart else { return nil }
                    attrValue = String(chars[valStart..<i])
                }
            }

            attributes.append(HTMLAttribute(name: attrName, value: attrValue))
        }

        return nil
    }

    private static func renderSanitizedTag(_ tag: ParsedHTMLTag) -> String {
        if tag.isClosing {
            if voidHTMLTags.contains(tag.name) {
                return ""
            }
            return "</\(tag.name)>"
        }

        var renderedAttrs: [String] = []
        var seenAttrs: Set<String> = []

        for attr in tag.attributes {
            if seenAttrs.contains(attr.name) { continue }
            guard let sanitized = sanitizeAttribute(name: attr.name, value: attr.value, forTag: tag.name) else {
                continue
            }
            seenAttrs.insert(attr.name)
            if let val = sanitized {
                renderedAttrs.append("\(attr.name)=\"\(escapeHTML(val))\"")
            } else {
                renderedAttrs.append(attr.name)
            }
        }

        if renderedAttrs.isEmpty {
            return "<\(tag.name)>"
        }
        return "<\(tag.name) \(renderedAttrs.joined(separator: " "))>"
    }

    /// Returns `.some(value)` for a sanitized value attribute, `.some(nil)` for a boolean attribute,
    /// or `nil` if the attribute should be dropped.
    private static func sanitizeAttribute(name: String, value: String?, forTag tag: String) -> String?? {
        if name.hasPrefix("on") || name == "style" {
            return nil
        }

        let decoded = value.map(decodeHTMLEntities)

        switch name {
        case "align":
            guard let raw = decoded?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  allowedAlignValues.contains(raw)
            else { return nil }
            return .some(raw)

        case "dir":
            guard let raw = decoded?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  allowedDirValues.contains(raw)
            else { return nil }
            return .some(raw)

        case "title", "lang":
            guard let raw = decoded else { return nil }
            return .some(raw)

        case "href":
            guard tag == "a", let raw = decoded,
                  let safeURL = sanitizeURL(raw, allowDataImage: false)
            else { return nil }
            return .some(safeURL)

        case "src":
            guard tag == "img", let raw = decoded,
                  let safeURL = sanitizeURL(raw, allowDataImage: true)
            else { return nil }
            return .some(safeURL)

        case "alt":
            guard tag == "img", let raw = decoded else { return nil }
            return .some(raw)

        case "width":
            guard tag == "img" || tableCellAndRowTags.contains(tag),
                  let raw = decoded,
                  let safeDim = sanitizeDimension(raw)
            else { return nil }
            return .some(safeDim)

        case "height":
            guard tag == "img",
                  let raw = decoded,
                  let safeDim = sanitizeDimension(raw)
            else { return nil }
            return .some(safeDim)

        case "srcset":
            guard tag == "source", let raw = decoded,
                  let safeSrcset = sanitizeSrcset(raw)
            else { return nil }
            return .some(safeSrcset)

        case "media":
            guard tag == "source", let raw = decoded else { return nil }
            return .some(raw)

        case "type":
            guard let raw = decoded?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
            if tag == "ol" {
                guard allowedOLTypes.contains(raw) else { return nil }
                return .some(raw)
            }
            if tag == "source" {
                guard !raw.isEmpty,
                      raw.allSatisfy({ isASCIILetter($0) || isASCIIDigit($0) || $0 == "/" || $0 == "+" || $0 == "-" || $0 == "." })
                else { return nil }
                return .some(raw)
            }
            return nil

        case "valign":
            guard tableCellAndRowTags.contains(tag),
                  let raw = decoded?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  allowedValignValues.contains(raw)
            else { return nil }
            return .some(raw)

        case "colspan", "rowspan":
            guard tag == "th" || tag == "td",
                  let raw = decoded?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty,
                  raw.allSatisfy(isASCIIDigit)
            else { return nil }
            return .some(raw)

        case "open":
            guard tag == "details" else { return nil }
            return .some(nil)

        case "start":
            guard tag == "ol",
                  let raw = decoded?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty
            else { return nil }
            let digits = raw.hasPrefix("-") ? Substring(raw.dropFirst()) : Substring(raw)
            guard !digits.isEmpty, digits.allSatisfy(isASCIIDigit) else { return nil }
            return .some(raw)

        default:
            return nil
        }
    }

    private static func sanitizeDimension(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        let numberPart: Substring
        let suffix: String
        if trimmed.hasSuffix("%") {
            numberPart = trimmed.dropLast()
            suffix = "%"
        } else if trimmed.hasSuffix("px") {
            numberPart = trimmed.dropLast(2)
            suffix = "px"
        } else {
            numberPart = Substring(trimmed)
            suffix = ""
        }

        guard !numberPart.isEmpty, numberPart.allSatisfy(isASCIIDigit) else { return nil }
        return String(numberPart) + suffix
    }

    private static func sanitizeSrcset(_ raw: String) -> String? {
        let entries = raw.split(separator: ",")
        var safeEntries: [String] = []
        for entry in entries {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard let urlPart = parts.first,
                  let safeURL = sanitizeURL(String(urlPart), allowDataImage: true)
            else { continue }
            if parts.count > 1 {
                let descriptor = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                safeEntries.append("\(safeURL) \(descriptor)")
            } else {
                safeEntries.append(safeURL)
            }
        }
        return safeEntries.isEmpty ? nil : safeEntries.joined(separator: ", ")
    }

    private static func parseHTMLEntity(_ chars: [Character], from start: Int) -> Int? {
        let count = chars.count
        guard start + 2 < count && chars[start] == "&" else { return nil }
        var i = start + 1

        if chars[i] == "#" {
            i += 1
            guard i < count else { return nil }
            if chars[i] == "x" || chars[i] == "X" {
                i += 1
                let hexStart = i
                while i < count && isASCIIHexDigit(chars[i]) && (i - hexStart) < 6 {
                    i += 1
                }
                guard i > hexStart, i < count, chars[i] == ";" else { return nil }
                return i + 1
            } else {
                let decStart = i
                while i < count && isASCIIDigit(chars[i]) && (i - decStart) < 7 {
                    i += 1
                }
                guard i > decStart, i < count, chars[i] == ";" else { return nil }
                return i + 1
            }
        } else {
            guard isASCIILetter(chars[i]) else { return nil }
            let nameStart = i
            i += 1
            while i < count && (isASCIILetter(chars[i]) || isASCIIDigit(chars[i])) && (i - nameStart) < 32 {
                i += 1
            }
            guard (i - nameStart) >= 2, i < count, chars[i] == ";" else { return nil }
            return i + 1
        }
    }

    private static func decodeHTMLEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let chars = Array(text)
        var result = ""
        result.reserveCapacity(chars.count)
        var i = 0

        while i < chars.count {
            if chars[i] == "&", let end = parseHTMLEntity(chars, from: i) {
                let inner = String(chars[(i + 1)..<(end - 1)])
                if inner.hasPrefix("#x") || inner.hasPrefix("#X"),
                   let code = UInt32(inner.dropFirst(2), radix: 16),
                   let scalar = UnicodeScalar(code)
                {
                    result.append(Character(scalar))
                } else if inner.hasPrefix("#"),
                          let code = UInt32(inner.dropFirst(1), radix: 10),
                          let scalar = UnicodeScalar(code)
                {
                    result.append(Character(scalar))
                } else {
                    switch inner {
                    case "amp": result.append("&")
                    case "lt": result.append("<")
                    case "gt": result.append(">")
                    case "quot": result.append("\"")
                    case "apos": result.append("'")
                    case "nbsp": result.append("\u{00A0}")
                    case "colon": result.append(":")
                    case "tab": result.append("\t")
                    case "newline": result.append("\n")
                    default: result.append(String(chars[i..<end]))
                    }
                }
                i = end
            } else {
                result.append(chars[i])
                i += 1
            }
        }
        return result
    }

    private static func isASCIILetter(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        return (scalar.value >= 65 && scalar.value <= 90) || (scalar.value >= 97 && scalar.value <= 122)
    }

    private static func isASCIIDigit(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        return scalar.value >= 48 && scalar.value <= 57
    }

    private static func isASCIIHexDigit(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        return (scalar.value >= 48 && scalar.value <= 57)
            || (scalar.value >= 65 && scalar.value <= 70)
            || (scalar.value >= 97 && scalar.value <= 102)
    }

    private static func isWordChar(_ ch: Character) -> Bool {
        ch.isLetter || ch.isNumber
    }

    private static func isEscapable(_ ch: Character) -> Bool {
        #"\\`*_{}[]()#+-.!|~"#.contains(ch)
    }

    private static func escapeHTML(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for ch in text {
            result.append(escapeHTMLChar(ch))
        }
        return result
    }

    private static func escapeHTMLChar(_ ch: Character) -> String {
        switch ch {
        case "&": return "&amp;"
        case "<": return "&lt;"
        case ">": return "&gt;"
        case "\"": return "&quot;"
        case "'": return "&#39;"
        default: return String(ch)
        }
    }
}

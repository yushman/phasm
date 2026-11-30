import Foundation

public enum MarkdownRenderer {
    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
    private static let htmlExtensions: Set<String> = ["html", "htm"]

    public static func isMarkdownFile(_ url: URL) -> Bool {
        markdownExtensions.contains(url.pathExtension.lowercased())
    }

    public static func isHTMLFile(_ url: URL) -> Bool {
        htmlExtensions.contains(url.pathExtension.lowercased())
    }

    public static func renderDocumentHTML(
        from markdown: String,
        isDark: Bool,
        palette: PhasmColorPalette? = nil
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
        let colorScheme = effectiveDark ? "dark" : "light"
        let body = renderBodyHTML(from: markdown)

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
        h1, h2, h3, h4, h5, h6 {
          margin: 1.4em 0 0.55em;
          font-weight: 650;
          line-height: 1.28;
          color: \(fg);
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
        img {
          max-width: 100%;
          height: auto;
          border-radius: 6px;
        }
        del { color: \(fgSecondary); }
        </style>
        </head>
        <body>
        <main>
        \(body)
        </main>
        </body>
        </html>
        """
    }

    public static func renderBodyHTML(from markdown: String) -> String {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        return renderBlocks(lines)
    }

    // MARK: - Block Parsing

    private static func renderBlocks(_ lines: [String]) -> String {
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
                let escapedCode = escapeHTML(codeLines.joined(separator: "\n"))
                if let lang = fence.language, !lang.isEmpty {
                    let safeLang = escapeHTML(lang)
                    html.append("<pre><code class=\"language-\(safeLang)\">\(escapedCode)</code></pre>")
                } else {
                    html.append("<pre><code>\(escapedCode)</code></pre>")
                }
                continue
            }

            // ATX heading
            if let heading = parseHeading(line) {
                html.append("<h\(heading.level)>\(renderInline(heading.text))</h\(heading.level)>")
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
                let inner = renderBlocks(quoteLines)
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

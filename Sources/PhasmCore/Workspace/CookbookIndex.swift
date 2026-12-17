import Foundation

public struct CookbookSection: Sendable, Equatable, Identifiable {
    public let id: String
    public let pageID: String
    public let pageTitle: String
    public let title: String
    public let anchor: String
    public let level: Int
    public let body: String
    public let snippet: String

    public init(
        pageID: String,
        pageTitle: String,
        title: String,
        anchor: String,
        level: Int,
        body: String,
        snippet: String
    ) {
        self.id = "\(pageID)#\(anchor)"
        self.pageID = pageID
        self.pageTitle = pageTitle
        self.title = title
        self.anchor = anchor
        self.level = level
        self.body = body
        self.snippet = snippet
    }
}

public struct CookbookPage: Sendable, Equatable, Identifiable {
    public let id: String
    public let fileName: String
    public let title: String
    public let sidebarTitle: String
    public let summary: String
    public let markdown: String
    public let sections: [CookbookSection]

    public init(
        fileName: String,
        title: String,
        sidebarTitle: String? = nil,
        summary: String,
        markdown: String,
        sections: [CookbookSection]
    ) {
        self.id = fileName
        self.fileName = fileName
        self.title = title
        self.sidebarTitle = sidebarTitle ?? title
        self.summary = summary
        self.markdown = markdown
        self.sections = sections
    }
}

public struct CookbookSearchResult: Sendable, Equatable {
    public let section: CookbookSection
    public let score: Int

    public init(section: CookbookSection, score: Int) {
        self.section = section
        self.score = score
    }
}

public struct CookbookIndex: Sendable, Equatable {
    public let directoryURL: URL?
    public let pages: [CookbookPage]
    public let sections: [CookbookSection]

    private let pagesByLowerID: [String: CookbookPage]
    private let indexedSections: [IndexedSection]

    private struct IndexedSection: Sendable, Equatable {
        let section: CookbookSection
        let order: Int
        let lowerTitle: String
        let titleWords: [String]
        let lowerPageTitle: String
        let lowerBody: String
        let combinedLower: String
    }

    public static let empty = CookbookIndex(directoryURL: nil, documents: [])

    public var isEmpty: Bool {
        pages.isEmpty
    }

    public static func load(from directoryURL: URL) -> CookbookIndex {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return CookbookIndex(directoryURL: directoryURL, documents: [])
        }

        var documents: [(fileName: String, markdown: String)] = []
        for url in entries where url.pathExtension.lowercased() == "md" {
            guard let markdown = try? String(contentsOf: url, encoding: .utf8) else { continue }
            documents.append((fileName: url.lastPathComponent, markdown: markdown))
        }

        return CookbookIndex(directoryURL: directoryURL, documents: documents)
    }

    public init(directoryURL: URL? = nil, documents: [(fileName: String, markdown: String)]) {
        self.directoryURL = directoryURL

        let parsedPages = documents.map { Self.parsePage(fileName: $0.fileName, markdown: $0.markdown) }
        let orderedPages = Self.sortPages(parsedPages)

        self.pages = orderedPages
        self.sections = orderedPages.flatMap(\.sections)

        var byLowerID: [String: CookbookPage] = [:]
        for page in orderedPages {
            byLowerID[page.id.lowercased()] = page
        }
        self.pagesByLowerID = byLowerID

        self.indexedSections = self.sections.enumerated().map { idx, section in
            let lowerTitle = section.title.lowercased()
            let lowerPageTitle = section.pageTitle.lowercased()
            let lowerBody = section.body.lowercased()
            return IndexedSection(
                section: section,
                order: idx,
                lowerTitle: lowerTitle,
                titleWords: Self.tokenize(lowerTitle),
                lowerPageTitle: lowerPageTitle,
                lowerBody: lowerBody,
                combinedLower: "\(lowerTitle)\n\(lowerPageTitle)\n\(lowerBody)"
            )
        }
    }

    public func page(withID id: String) -> CookbookPage? {
        pagesByLowerID[id.lowercased()]
    }

    public func resolveLink(_ href: String, fromPageID currentPageID: String) -> (pageID: String, anchor: String?)? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let rawPath = String(parts[0])
        let rawAnchor = parts.count > 1 ? String(parts[1]) : nil
        let decodedAnchor = rawAnchor.flatMap {
            let decoded = $0.removingPercentEncoding ?? $0
            return decoded.isEmpty ? nil : decoded
        }

        if rawPath.isEmpty {
            guard let current = page(withID: currentPageID) else { return nil }
            return (current.id, decodedAnchor)
        }

        let normalizedPath = (rawPath.removingPercentEncoding ?? rawPath)
            .split(separator: "/")
            .last
            .map(String.init) ?? rawPath

        guard let target = page(withID: normalizedPath) else { return nil }
        return (target.id, decodedAnchor)
    }

    public func search(_ query: String, limit: Int = 20) -> [CookbookSearchResult] {
        guard limit > 0, !indexedSections.isEmpty else { return [] }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tokens = Self.tokenize(trimmed)

        if tokens.isEmpty {
            let pageOverviews = indexedSections.filter { $0.section.level == 1 }
            let subSections = indexedSections.filter { $0.section.level > 1 }
            let ordered = (pageOverviews + subSections).prefix(limit)
            return ordered.map { CookbookSearchResult(section: $0.section, score: 1) }
        }

        var scored: [(entry: IndexedSection, score: Int)] = []
        scored.reserveCapacity(min(indexedSections.count, 32))

        for entry in indexedSections {
            guard tokens.allSatisfy({ entry.combinedLower.contains($0) }) else {
                continue
            }

            var score = 0

            if entry.lowerTitle == trimmed {
                score += 240
            } else if entry.lowerTitle.hasPrefix(trimmed) {
                score += 150
            } else if entry.lowerTitle.contains(trimmed) {
                score += 100
            }

            if entry.lowerPageTitle == trimmed {
                score += 70
            } else if entry.lowerPageTitle.contains(trimmed) {
                score += 45
            }

            if entry.lowerBody.contains(trimmed) {
                score += 25
            }

            for token in tokens {
                if entry.lowerTitle.contains(token) {
                    score += 45
                    if entry.titleWords.contains(where: { $0.hasPrefix(token) }) {
                        score += 15
                    }
                }
                if entry.lowerPageTitle.contains(token) {
                    score += 20
                }
                if let range = entry.lowerBody.range(of: token) {
                    score += 10
                    let distance = entry.lowerBody.distance(from: entry.lowerBody.startIndex, to: range.lowerBound)
                    if distance < 160 {
                        score += 4
                    }
                }
            }

            if entry.section.level == 2 {
                score += 5
            }

            scored.append((entry: entry, score: score))
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            if lhs.entry.section.title.count != rhs.entry.section.title.count {
                return lhs.entry.section.title.count < rhs.entry.section.title.count
            }
            return lhs.entry.order < rhs.entry.order
        }

        return scored.prefix(limit).map { CookbookSearchResult(section: $0.entry.section, score: $0.score) }
    }

    // MARK: - Parsing

    private static func parsePage(fileName: String, markdown: String) -> CookbookPage {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var usedHeadingSlugs: [String: Int] = [:]
        var inFence: (char: Character, length: Int)?

        var pageTitle: String?
        var pageAnchor: String?
        var currentTitle: String?
        var currentAnchor: String?
        var currentLevel = 1
        var currentBodyLines: [String] = []
        var rawSections: [(title: String, anchor: String, level: Int, lines: [String])] = []

        for line in lines {
            if let fence = inFence {
                if MarkdownBlockSyntax.isFenceClose(line, char: fence.char, minLength: fence.length) {
                    inFence = nil
                } else {
                    currentBodyLines.append(line)
                }
                continue
            }

            if let fence = MarkdownBlockSyntax.parseFenceOpen(line) {
                inFence = (fence.char, fence.length)
                continue
            }

            if let heading = MarkdownBlockSyntax.parseATXHeading(line) {
                let slug = MarkdownRenderer.allocateHeadingSlug(for: heading.text, usedCounts: &usedHeadingSlugs)
                let cleanHeading = MarkdownRenderer.plainText(from: heading.text)

                if heading.level == 1, pageTitle == nil {
                    pageTitle = cleanHeading.isEmpty ? humanizedTitle(from: fileName) : cleanHeading
                    pageAnchor = slug
                    currentTitle = pageTitle
                    currentAnchor = slug
                    currentLevel = 1
                    continue
                }

                if heading.level == 2 {
                    if let activeTitle = currentTitle, let activeAnchor = currentAnchor {
                        rawSections.append((activeTitle, activeAnchor, currentLevel, currentBodyLines))
                    } else if !currentBodyLines.isEmpty {
                        let fallbackTitle = pageTitle ?? humanizedTitle(from: fileName)
                        let fallbackAnchor = pageAnchor ?? MarkdownRenderer.headingSlug(for: fallbackTitle)
                        rawSections.append((fallbackTitle, fallbackAnchor, 1, currentBodyLines))
                    }
                    currentTitle = cleanHeading.isEmpty ? "Section" : cleanHeading
                    currentAnchor = slug
                    currentLevel = 2
                    currentBodyLines = []
                    continue
                }

                // Include h3..h6 text in the current section's searchable body.
                if !cleanHeading.isEmpty {
                    currentBodyLines.append(cleanHeading)
                }
                continue
            }

            currentBodyLines.append(line)
        }

        let resolvedPageTitle = pageTitle ?? humanizedTitle(from: fileName)
        let resolvedPageAnchor = pageAnchor ?? MarkdownRenderer.headingSlug(for: resolvedPageTitle)

        if let activeTitle = currentTitle, let activeAnchor = currentAnchor {
            rawSections.append((activeTitle, activeAnchor, currentLevel, currentBodyLines))
        } else {
            rawSections.append((resolvedPageTitle, resolvedPageAnchor, 1, currentBodyLines))
        }

        let builtSections: [CookbookSection] = rawSections.map { raw in
            let plainBody = buildPlainBody(from: raw.lines)
            let snippet = buildSnippet(from: raw.lines, fallback: plainBody)
            return CookbookSection(
                pageID: fileName,
                pageTitle: resolvedPageTitle,
                title: raw.title,
                anchor: raw.anchor,
                level: raw.level,
                body: plainBody,
                snippet: snippet
            )
        }

        let summary = builtSections.first?.snippet ?? ""
        let sidebarTitle = fileName.caseInsensitiveCompare("README.md") == .orderedSame
            ? "Overview"
            : resolvedPageTitle

        return CookbookPage(
            fileName: fileName,
            title: resolvedPageTitle,
            sidebarTitle: sidebarTitle,
            summary: summary,
            markdown: normalized,
            sections: builtSections
        )
    }

    private static func sortPages(_ pages: [CookbookPage]) -> [CookbookPage] {
        guard !pages.isEmpty else { return [] }

        let readme = pages.first { $0.fileName.caseInsensitiveCompare("README.md") == .orderedSame }
        var preferredOrder: [String: Int] = [:]

        if let readme {
            preferredOrder[readme.fileName.lowercased()] = 0
            let linkedFiles = extractLinkedMarkdownFileNames(from: readme.markdown)
            for (idx, fileName) in linkedFiles.enumerated() {
                let key = fileName.lowercased()
                if preferredOrder[key] == nil {
                    preferredOrder[key] = idx + 1
                }
            }
        }

        return pages.sorted { lhs, rhs in
            let lRank = preferredOrder[lhs.fileName.lowercased()] ?? Int.max
            let rRank = preferredOrder[rhs.fileName.lowercased()] ?? Int.max
            if lRank != rRank {
                return lRank < rRank
            }
            return lhs.sidebarTitle.localizedCaseInsensitiveCompare(rhs.sidebarTitle) == .orderedAscending
        }
    }

    private static func extractLinkedMarkdownFileNames(from markdown: String) -> [String] {
        var result: [String] = []
        var searchStart = markdown.startIndex

        while let openParen = markdown[searchStart...].firstIndex(of: "("),
              let closeParen = markdown[openParen...].firstIndex(of: ")")
        {
            let inner = String(markdown[markdown.index(after: openParen)..<closeParen])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let pathPart = inner.split(separator: "#", maxSplits: 1).first.map(String.init) ?? ""
            if !pathPart.contains("://"), pathPart.lowercased().hasSuffix(".md") {
                let fileName = pathPart.split(separator: "/").last.map(String.init) ?? pathPart
                if !fileName.isEmpty && !result.contains(where: { $0.caseInsensitiveCompare(fileName) == .orderedSame }) {
                    result.append(fileName)
                }
            }
            searchStart = markdown.index(after: closeParen)
        }

        return result
    }

    private static func buildPlainBody(from lines: [String]) -> String {
        var parts: [String] = []
        parts.reserveCapacity(lines.count)

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || MarkdownBlockSyntax.isTableDelimiterLine(trimmed) || MarkdownBlockSyntax.isHorizontalRule(trimmed) {
                continue
            }
            let cleaned = stripLineMarkers(trimmed)
            let plain = MarkdownRenderer.plainText(from: cleaned)
            if !plain.isEmpty {
                parts.append(plain)
            }
        }

        return parts.joined(separator: " ")
    }

    private static func buildSnippet(from lines: [String], fallback: String) -> String {
        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty
                || MarkdownBlockSyntax.isTableDelimiterLine(trimmed)
                || MarkdownBlockSyntax.isHorizontalRule(trimmed)
                || trimmed.hasPrefix("|")
            {
                continue
            }
            let cleaned = stripLineMarkers(trimmed)
            let plain = MarkdownRenderer.plainText(from: cleaned)
            if !plain.isEmpty {
                return truncateSnippet(plain, maxLength: 110)
            }
        }
        return truncateSnippet(fallback, maxLength: 110)
    }

    private static func stripLineMarkers(_ line: String) -> String {
        var s = line
        while s.hasPrefix(">") {
            s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        if s.hasPrefix("- ") || s.hasPrefix("* ") || s.hasPrefix("+ ") {
            s = String(s.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        } else if let dotRange = s.range(of: #"^\d+[\.\)]\s+"#, options: .regularExpression) {
            s = String(s[dotRange.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        if s.hasPrefix("|") || s.hasSuffix("|") {
            s = s.replacingOccurrences(of: "|", with: " ")
        }
        return s
    }

    private static func truncateSnippet(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let cutoff = text.index(text.startIndex, offsetBy: maxLength)
        let prefix = text[..<cutoff]
        if let lastSpace = prefix.lastIndex(of: " "), lastSpace > text.startIndex {
            return String(prefix[..<lastSpace]) + "…"
        }
        return String(prefix) + "…"
    }

    private static func tokenize(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { ch in
                !(ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == ".")
            })
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    private static func humanizedTitle(from fileName: String) -> String {
        let stem = (fileName as NSString).deletingPathExtension
        return stem
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
    }
}

public enum CookbookResourceLocator {
    public static func resolveDirectoryURL(
        bundle: Bundle = .main,
        fileManager: FileManager = .default
    ) -> URL? {
        if let bundledURL = bundle.resourceURL?.appendingPathComponent("Cookbook", isDirectory: true),
           containsMarkdownFiles(at: bundledURL, fileManager: fileManager)
        {
            return bundledURL
        }

        var searchBases: [URL] = []
        if let executableDir = bundle.executableURL?.deletingLastPathComponent() {
            searchBases.append(executableDir)
        }
        searchBases.append(bundle.bundleURL)
        searchBases.append(URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true))

        var visited: Set<String> = []
        for base in searchBases {
            var current = base.standardizedFileURL
            for _ in 0..<7 {
                let candidate = current.appendingPathComponent("docs/cookbook", isDirectory: true)
                let key = candidate.path
                if visited.insert(key).inserted, containsMarkdownFiles(at: candidate, fileManager: fileManager) {
                    return candidate
                }
                let parent = current.deletingLastPathComponent()
                if parent.path == current.path {
                    break
                }
                current = parent
            }
        }

        return nil
    }

    public static func loadBundledIndex(
        bundle: Bundle = .main,
        fileManager: FileManager = .default
    ) -> CookbookIndex {
        guard let dirURL = resolveDirectoryURL(bundle: bundle, fileManager: fileManager) else {
            return .empty
        }
        return CookbookIndex.load(from: dirURL)
    }

    public static func containsMarkdownFiles(at url: URL, fileManager: FileManager = .default) -> Bool {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        guard let items = try? fileManager.contentsOfDirectory(atPath: url.path) else {
            return false
        }
        return items.contains { $0.lowercased().hasSuffix(".md") }
    }
}

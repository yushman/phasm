import Foundation

public enum SearchEverywhereTab: Int, CaseIterable, Sendable {
    case all = 0
    case classes = 1
    case files = 2

    public var title: String {
        switch self {
        case .all: return "All"
        case .classes: return "Classes"
        case .files: return "Files"
        }
    }

    public var placeholder: String {
        switch self {
        case .all: return "Search classes, types, and files..."
        case .classes: return "Search classes, structs, protocols, types..."
        case .files: return "Search project files..."
        }
    }

    public func next() -> SearchEverywhereTab {
        let all = Self.allCases
        return all[(rawValue + 1) % all.count]
    }

    public func previous() -> SearchEverywhereTab {
        let all = Self.allCases
        return all[(rawValue - 1 + all.count) % all.count]
    }
}

public enum SearchEverywhereItem: Sendable {
    case symbol(ProjectSymbolEntry)
    case file(ProjectFileEntry, isAgentTouched: Bool)
}

public enum SearchEverywhereEngine {
    public static func items(
        for tab: SearchEverywhereTab,
        query: String,
        files: [ProjectFileEntry],
        symbols: [ProjectSymbolEntry],
        agentTouchedPaths: Set<String>
    ) -> [SearchEverywhereItem] {
        switch tab {
        case .all:
            return buildAllTabItems(
                query: query,
                files: files,
                symbols: symbols,
                agentTouchedPaths: agentTouchedPaths
            )
        case .classes:
            let ranked = ProjectSymbolIndex.filterAndRank(query: query, symbols: symbols, limit: 100)
            return ranked.map { .symbol($0) }
        case .files:
            let ranked = FuzzyMatcher.filterAndRank(query: query, entries: files, limit: 100)
            return ranked.map { makeFileItem($0, agentTouchedPaths: agentTouchedPaths) }
        }
    }

    public static func buildAllTabItems(
        query: String,
        files: [ProjectFileEntry],
        symbols: [ProjectSymbolEntry],
        agentTouchedPaths: Set<String>
    ) -> [SearchEverywhereItem] {
        if query.isEmpty {
            var items: [SearchEverywhereItem] = []
            items.reserveCapacity(100)
            for symbol in symbols.prefix(30) {
                items.append(.symbol(symbol))
            }
            for file in files.prefix(70) {
                items.append(makeFileItem(file, agentTouchedPaths: agentTouchedPaths))
            }
            return items
        }

        var scored: [(item: SearchEverywhereItem, score: Int, isSymbol: Bool, nameLength: Int, sortKey: String)] = []
        scored.reserveCapacity(160)

        for symbol in symbols {
            if let s = ProjectSymbolIndex.score(query: query, symbol: symbol) {
                scored.append((.symbol(symbol), s, true, symbol.name.count, symbol.relativePath))
            }
        }

        guard !Task.isCancelled else { return [] }

        for file in files {
            if let s = FuzzyMatcher.score(query: query, entry: file) {
                scored.append((makeFileItem(file, agentTouchedPaths: agentTouchedPaths), s, false, file.fileName.count, file.relativePath))
            }
        }

        guard !Task.isCancelled else { return [] }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            if lhs.isSymbol != rhs.isSymbol {
                return lhs.isSymbol
            }
            if lhs.nameLength != rhs.nameLength {
                return lhs.nameLength < rhs.nameLength
            }
            return lhs.sortKey.localizedCaseInsensitiveCompare(rhs.sortKey) == .orderedAscending
        }

        return scored.prefix(100).map(\.item)
    }

    public static func makeFileItem(
        _ entry: ProjectFileEntry,
        agentTouchedPaths: Set<String>
    ) -> SearchEverywhereItem {
        if agentTouchedPaths.isEmpty {
            return .file(entry, isAgentTouched: false)
        }
        return .file(entry, isAgentTouched: agentTouchedPaths.contains(entry.resolvedPath))
    }
}

public enum QuickOpenMode: Sendable, Equatable {
    case projectFiles
    case recentAndAgent
}

public struct QuickOpenItem: Sendable {
    public let entry: ProjectFileEntry
    public let isAgentTouched: Bool

    public init(entry: ProjectFileEntry, isAgentTouched: Bool) {
        self.entry = entry
        self.isAgentTouched = isAgentTouched
    }
}

public enum QuickOpenEngine {
    public static func displayRelativePath(for url: URL, resolvedPath: String, resolvedRootPrefix: String?) -> String {
        if let resolvedRootPrefix, resolvedPath.hasPrefix(resolvedRootPrefix) {
            return String(resolvedPath.dropFirst(resolvedRootPrefix.count))
        }
        return url.standardizedFileURL.path
    }

    public static func makeRecentItems(
        from files: [(url: URL, isAgentTouched: Bool)],
        rootURL: URL?
    ) -> [QuickOpenItem] {
        let resolvedRootPrefix: String? = rootURL.map { root in
            let resolvedRoot = root.resolvingSymlinksInPath().path
            return resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
        }
        return files.map { item in
            let resolved = item.url.standardizedFileURL.resolvingSymlinksInPath().path
            let relPath = displayRelativePath(
                for: item.url,
                resolvedPath: resolved,
                resolvedRootPrefix: resolvedRootPrefix
            )
            let entry = ProjectFileEntry(url: item.url, relativePath: relPath, resolvedPath: resolved)
            return QuickOpenItem(entry: entry, isAgentTouched: item.isAgentTouched)
        }
    }

    public static func filterItems(
        mode: QuickOpenMode,
        query: String,
        projectEntries: [ProjectFileEntry],
        recentEntries: [QuickOpenItem],
        agentTouchedPaths: Set<String>,
        limit: Int = 100
    ) -> [QuickOpenItem] {
        switch mode {
        case .projectFiles:
            let ranked = FuzzyMatcher.filterAndRank(query: query, entries: projectEntries, limit: limit)
            if agentTouchedPaths.isEmpty {
                return ranked.map { QuickOpenItem(entry: $0, isAgentTouched: false) }
            }
            return ranked.map { entry in
                QuickOpenItem(entry: entry, isAgentTouched: agentTouchedPaths.contains(entry.resolvedPath))
            }

        case .recentAndAgent:
            if query.isEmpty {
                return recentEntries
            }
            let scored = recentEntries.compactMap { item -> (item: QuickOpenItem, score: Int)? in
                guard let s = FuzzyMatcher.score(query: query, entry: item.entry) else { return nil }
                return (item, s)
            }
            return scored
                .sorted { lhs, rhs in
                    if lhs.score != rhs.score { return lhs.score > rhs.score }
                    return lhs.item.entry.fileName.count < rhs.item.entry.fileName.count
                }
                .map(\.item)
        }
    }
}

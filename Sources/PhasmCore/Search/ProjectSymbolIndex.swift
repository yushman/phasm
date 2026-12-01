import Foundation

public enum ProjectSymbolKind: String, Sendable, Equatable, CaseIterable {
    case `class`
    case `struct`
    case `enum`
    case `protocol`
    case actor
    case interface
    case trait
    case type
    case object
    case module
    case record
    case union
}

public struct ProjectSymbolEntry: Sendable, Equatable {
    public let name: String
    public let kind: ProjectSymbolKind
    public let url: URL
    public let relativePath: String
    public let line: Int
    public let column: Int

    public init(
        name: String,
        kind: ProjectSymbolKind,
        url: URL,
        relativePath: String,
        line: Int,
        column: Int
    ) {
        self.name = name
        self.kind = kind
        self.url = url.standardizedFileURL
        self.relativePath = relativePath
        self.line = line
        self.column = column
    }
}

public enum ProjectSymbolIndex {
    private static let maxFileSizeBytes = 1_048_576
    private static let binaryCheckPrefixBytes = 4_096

    private enum LanguageFamily {
        case swift
        case jvmAndCSharp
        case tsJs
        case python
        case go
        case rust
        case cFamily
        case ruby
        case elixir
        case php

        var supportsBlockComments: Bool {
            switch self {
            case .python, .ruby, .elixir:
                return false
            case .swift, .jvmAndCSharp, .tsJs, .go, .rust, .cFamily, .php:
                return true
            }
        }

        var supportsHashComments: Bool {
            switch self {
            case .python, .ruby, .elixir, .php, .cFamily:
                return true
            case .swift, .jvmAndCSharp, .tsJs, .go, .rust:
                return false
            }
        }
    }

    public static func collectSymbols(
        in rootURL: URL,
        files: [ProjectFileEntry]? = nil,
        ignoredNames: Set<String> = FileTreeScanner.defaultIgnoredNames,
        limit: Int = 20_000
    ) -> [ProjectSymbolEntry] {
        guard limit > 0 else { return [] }
        let fileEntries = files ?? ProjectFileIndex.collectFiles(in: rootURL, ignoredNames: ignoredNames)
        var results: [ProjectSymbolEntry] = []
        results.reserveCapacity(min(fileEntries.count * 2, limit))

        for entry in fileEntries {
            if results.count >= limit {
                break
            }
            let ext = entry.url.pathExtension.lowercased()
            guard languageFamily(for: ext) != nil else {
                continue
            }
            if let values = try? entry.url.resourceValues(forKeys: [.fileSizeKey]),
               let fileSize = values.fileSize,
               fileSize > maxFileSizeBytes {
                continue
            }
            guard let data = try? Data(contentsOf: entry.url, options: [.mappedIfSafe]),
                  data.count <= maxFileSizeBytes,
                  !isLikelyBinary(data),
                  let content = String(data: data, encoding: .utf8) else {
                continue
            }

            let extracted = extractSymbols(
                from: content,
                url: entry.url,
                relativePath: entry.relativePath,
                fileExtension: ext
            )
            if extracted.isEmpty {
                continue
            }
            let remaining = limit - results.count
            if extracted.count <= remaining {
                results.append(contentsOf: extracted)
            } else {
                results.append(contentsOf: extracted.prefix(remaining))
                break
            }
        }

        return results
    }

    public static func extractSymbols(
        from content: String,
        url: URL,
        relativePath: String,
        fileExtension: String
    ) -> [ProjectSymbolEntry] {
        let normalizedExt = fileExtension.hasPrefix(".")
            ? String(fileExtension.dropFirst()).lowercased()
            : fileExtension.lowercased()
        guard let family = languageFamily(for: normalizedExt) else {
            return []
        }

        var results: [ProjectSymbolEntry] = []
        var inBlockComment = false
        var lineNumber = 0

        content.enumerateLines { rawLine, _ in
            lineNumber += 1
            let chars = Array(rawLine)
            let count = chars.count
            var idx = 0

            if inBlockComment {
                while idx + 1 < count {
                    if chars[idx] == "*" && chars[idx + 1] == "/" {
                        inBlockComment = false
                        idx += 2
                        break
                    }
                    idx += 1
                }
                if inBlockComment {
                    return
                }
            }

            skipWhitespace(chars, &idx)
            guard idx < count else { return }

            if startsWith(chars, at: idx, "//") {
                return
            }

            if chars[idx] == "*" && (idx + 1 == count || chars[idx + 1] == " " || chars[idx + 1] == "\t") {
                return
            }

            if chars[idx] == "#" {
                if family == .rust && (startsWith(chars, at: idx, "#[") || startsWith(chars, at: idx, "#![")) {
                    // Rust attribute on same line as declaration; handled below.
                } else {
                    return
                }
            }

            if family.supportsBlockComments && startsWith(chars, at: idx, "/*") {
                idx += 2
                var closed = false
                while idx + 1 < count {
                    if chars[idx] == "*" && chars[idx + 1] == "/" {
                        idx += 2
                        closed = true
                        break
                    }
                    idx += 1
                }
                if !closed {
                    inBlockComment = true
                    return
                }
                skipWhitespace(chars, &idx)
                guard idx < count else { return }
            }

            if let match = parseDeclaration(chars: chars, startIndex: idx, family: family) {
                results.append(
                    ProjectSymbolEntry(
                        name: match.name,
                        kind: match.kind,
                        url: url,
                        relativePath: relativePath,
                        line: lineNumber,
                        column: match.column
                    )
                )
            }

            if family.supportsBlockComments && opensUnclosedBlockComment(chars, from: idx) {
                inBlockComment = true
            }
        }

        return results
    }

    public static func score(query: String, symbol: ProjectSymbolEntry) -> Int? {
        FuzzyMatcher.score(query: query, candidate: symbol.name)
    }

    public static func filterAndRank(
        query: String,
        symbols: [ProjectSymbolEntry],
        limit: Int = 100
    ) -> [ProjectSymbolEntry] {
        guard limit > 0 else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Array(symbols.prefix(limit))
        }

        var scored: [(symbol: ProjectSymbolEntry, score: Int)] = []
        scored.reserveCapacity(min(symbols.count, limit * 2))
        for symbol in symbols {
            if let s = FuzzyMatcher.score(query: trimmed, candidate: symbol.name) {
                scored.append((symbol, s))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            if lhs.symbol.name.count != rhs.symbol.name.count {
                return lhs.symbol.name.count < rhs.symbol.name.count
            }
            let nameCmp = lhs.symbol.name.localizedCaseInsensitiveCompare(rhs.symbol.name)
            if nameCmp != .orderedSame {
                return nameCmp == .orderedAscending
            }
            let pathCmp = lhs.symbol.relativePath.localizedCaseInsensitiveCompare(rhs.symbol.relativePath)
            if pathCmp != .orderedSame {
                return pathCmp == .orderedAscending
            }
            return lhs.symbol.line < rhs.symbol.line
        }

        return scored.prefix(limit).map(\.symbol)
    }

    private static func languageFamily(for ext: String) -> LanguageFamily? {
        switch ext {
        case "swift":
            return .swift
        case "kt", "kts", "java", "scala", "sc", "cs":
            return .jvmAndCSharp
        case "ts", "tsx", "mts", "cts", "js", "jsx", "mjs", "cjs":
            return .tsJs
        case "py", "pyi":
            return .python
        case "go":
            return .go
        case "rs":
            return .rust
        case "c", "h", "cc", "cpp", "cxx", "hh", "hpp", "hxx", "m", "mm":
            return .cFamily
        case "rb", "rake", "gemspec":
            return .ruby
        case "ex", "exs":
            return .elixir
        case "php":
            return .php
        default:
            return nil
        }
    }

    private static func isLikelyBinary(_ data: Data) -> Bool {
        let checkCount = min(data.count, binaryCheckPrefixBytes)
        return data.prefix(checkCount).contains(0)
    }

    private static func parseDeclaration(
        chars: [Character],
        startIndex: Int,
        family: LanguageFamily
    ) -> (kind: ProjectSymbolKind, name: String, column: Int)? {
        var idx = startIndex
        skipLeadingAttributes(chars, &idx, family: family)
        guard idx < chars.count else { return nil }

        switch family {
        case .swift:
            return parseSwift(chars: chars, idx: &idx)
        case .jvmAndCSharp:
            return parseJvmAndCSharp(chars: chars, idx: &idx)
        case .tsJs:
            return parseTsJs(chars: chars, idx: &idx)
        case .python:
            return parsePython(chars: chars, idx: &idx)
        case .go:
            return parseGo(chars: chars, idx: &idx)
        case .rust:
            return parseRust(chars: chars, idx: &idx)
        case .cFamily:
            return parseCFamily(chars: chars, idx: &idx)
        case .ruby:
            return parseRuby(chars: chars, idx: &idx)
        case .elixir:
            return parseElixir(chars: chars, idx: &idx)
        case .php:
            return parsePHP(chars: chars, idx: &idx)
        }
    }

    private static let swiftModifiers: Set<String> = [
        "public", "private", "fileprivate", "internal", "open", "package",
        "final", "indirect", "nonisolated", "distributed", "static",
        "override", "convenience", "required", "borrowing", "consuming"
    ]

    private static let swiftNonClassNextTokens: Set<String> = [
        "func", "var", "let", "subscript", "init", "deinit", "typealias"
    ]

    private static func parseSwift(
        chars: [Character],
        idx: inout Int
    ) -> (ProjectSymbolKind, String, Int)? {
        while true {
            skipLeadingAttributes(chars, &idx, family: .swift)
            guard let (token, _) = readIdentifier(chars, &idx) else { return nil }
            if swiftModifiers.contains(token) {
                skipWhitespace(chars, &idx)
                continue
            }

            let kind: ProjectSymbolKind
            switch token {
            case "class": kind = .class
            case "struct": kind = .struct
            case "enum": kind = .enum
            case "protocol": kind = .protocol
            case "actor": kind = .actor
            case "typealias": kind = .type
            default: return nil
            }

            skipWhitespace(chars, &idx)
            guard let (name, col) = readIdentifier(chars, &idx) else { return nil }
            if kind == .class && swiftNonClassNextTokens.contains(name) {
                return nil
            }
            return (kind, name, col)
        }
    }

    private static let jvmModifiers: Set<String> = [
        "public", "private", "protected", "internal", "abstract", "final",
        "sealed", "open", "data", "inner", "value", "inline", "static",
        "partial", "readonly", "ref", "unsafe", "new", "case", "companion",
        "expect", "actual", "annotation", "fun", "external", "override",
        "const", "strictfp", "implicit", "file", "scoped"
    ]

    private static func parseJvmAndCSharp(
        chars: [Character],
        idx: inout Int
    ) -> (ProjectSymbolKind, String, Int)? {
        while true {
            skipLeadingAttributes(chars, &idx, family: .jvmAndCSharp)
            guard let (token, _) = readIdentifier(chars, &idx) else { return nil }
            if jvmModifiers.contains(token) {
                skipWhitespace(chars, &idx)
                continue
            }

            let kind: ProjectSymbolKind
            switch token {
            case "class": kind = .class
            case "interface": kind = .interface
            case "enum":
                kind = .enum
                skipWhitespace(chars, &idx)
                let saved = idx
                if let (next, _) = readIdentifier(chars, &idx), next == "class" || next == "struct" {
                    // Kotlin `enum class` / C# style
                } else {
                    idx = saved
                }
            case "object": kind = .object
            case "record":
                kind = .record
                skipWhitespace(chars, &idx)
                let saved = idx
                if let (next, _) = readIdentifier(chars, &idx), next == "class" || next == "struct" {
                    // C# `record struct` / `record class`
                } else {
                    idx = saved
                }
            case "trait": kind = .trait
            case "struct": kind = .struct
            default: return nil
            }

            skipWhitespace(chars, &idx)
            guard let (name, col) = readIdentifier(chars, &idx) else { return nil }
            return (kind, name, col)
        }
    }

    private static let tsModifiers: Set<String> = [
        "export", "default", "declare", "abstract", "const"
    ]

    private static func parseTsJs(
        chars: [Character],
        idx: inout Int
    ) -> (ProjectSymbolKind, String, Int)? {
        while true {
            guard let (token, _) = readIdentifier(chars, &idx) else { return nil }
            if token == "import" {
                return nil
            }
            if tsModifiers.contains(token) {
                skipWhitespace(chars, &idx)
                continue
            }

            let kind: ProjectSymbolKind
            switch token {
            case "class": kind = .class
            case "interface": kind = .interface
            case "type": kind = .type
            case "enum": kind = .enum
            default: return nil
            }

            skipWhitespace(chars, &idx)
            guard let (name, col) = readIdentifier(chars, &idx) else { return nil }
            if kind == .type {
                skipWhitespace(chars, &idx)
                guard idx < chars.count else { return nil }
                let next = chars[idx]
                if next != "=" && next != "<" {
                    return nil
                }
            }
            return (kind, name, col)
        }
    }

    private static func parsePython(
        chars: [Character],
        idx: inout Int
    ) -> (ProjectSymbolKind, String, Int)? {
        guard let (token, _) = readIdentifier(chars, &idx), token == "class" else { return nil }
        skipWhitespace(chars, &idx)
        guard let (name, col) = readIdentifier(chars, &idx) else { return nil }
        return (.class, name, col)
    }

    private static func parseGo(
        chars: [Character],
        idx: inout Int
    ) -> (ProjectSymbolKind, String, Int)? {
        guard let (token, _) = readIdentifier(chars, &idx), token == "type" else { return nil }
        skipWhitespace(chars, &idx)
        guard let (name, col) = readIdentifier(chars, &idx) else { return nil }
        skipWhitespace(chars, &idx)
        if idx < chars.count && chars[idx] == "[" {
            skipBalanced(chars, &idx, open: "[", close: "]")
            skipWhitespace(chars, &idx)
        }
        let saved = idx
        if let (next, _) = readIdentifier(chars, &idx) {
            if next == "struct" {
                return (.struct, name, col)
            } else if next == "interface" {
                return (.interface, name, col)
            }
        }
        idx = saved
        return (.type, name, col)
    }

    private static let rustModifiers: Set<String> = [
        "pub", "unsafe", "default", "const", "async"
    ]

    private static func parseRust(
        chars: [Character],
        idx: inout Int
    ) -> (ProjectSymbolKind, String, Int)? {
        while true {
            skipLeadingAttributes(chars, &idx, family: .rust)
            guard let (token, _) = readIdentifier(chars, &idx) else { return nil }
            if rustModifiers.contains(token) {
                skipWhitespace(chars, &idx)
                if token == "pub" && idx < chars.count && chars[idx] == "(" {
                    skipBalanced(chars, &idx, open: "(", close: ")")
                    skipWhitespace(chars, &idx)
                }
                continue
            }

            let kind: ProjectSymbolKind
            switch token {
            case "struct": kind = .struct
            case "enum": kind = .enum
            case "trait": kind = .trait
            case "type": kind = .type
            case "union": kind = .union
            default: return nil
            }

            skipWhitespace(chars, &idx)
            guard let (name, col) = readIdentifier(chars, &idx) else { return nil }
            return (kind, name, col)
        }
    }

    private static let cModifiers: Set<String> = [
        "typedef", "inline", "static", "extern"
    ]

    private static func parseCFamily(
        chars: [Character],
        idx: inout Int
    ) -> (ProjectSymbolKind, String, Int)? {
        if startsWith(chars, at: idx, "@interface") {
            idx += "@interface".count
            skipWhitespace(chars, &idx)
            guard let (name, col) = readIdentifier(chars, &idx) else { return nil }
            return (.class, name, col)
        }
        if startsWith(chars, at: idx, "@protocol") {
            idx += "@protocol".count
            skipWhitespace(chars, &idx)
            guard let (name, col) = readIdentifier(chars, &idx) else { return nil }
            skipWhitespace(chars, &idx)
            if idx < chars.count && (chars[idx] == ";" || chars[idx] == ",") {
                return nil
            }
            return (.protocol, name, col)
        }

        while true {
            skipWhitespace(chars, &idx)
            guard let (token, _) = readIdentifier(chars, &idx) else { return nil }
            if token == "template" {
                skipWhitespace(chars, &idx)
                if idx < chars.count && chars[idx] == "<" {
                    skipBalanced(chars, &idx, open: "<", close: ">")
                }
                skipWhitespace(chars, &idx)
                continue
            }
            if cModifiers.contains(token) {
                skipWhitespace(chars, &idx)
                continue
            }

            let kind: ProjectSymbolKind
            switch token {
            case "class": kind = .class
            case "struct": kind = .struct
            case "union": kind = .union
            case "enum":
                kind = .enum
                skipWhitespace(chars, &idx)
                let saved = idx
                if let (next, _) = readIdentifier(chars, &idx), next == "class" || next == "struct" {
                    // C++ scoped enum
                } else {
                    idx = saved
                }
            default: return nil
            }

            skipWhitespace(chars, &idx)
            guard let (name, col) = readIdentifier(chars, &idx) else { return nil }
            skipWhitespace(chars, &idx)
            if idx < chars.count {
                let next = chars[idx]
                if next == "{" || next == ":" || startsWith(chars, at: idx, "//") || startsWith(chars, at: idx, "/*") {
                    return (kind, name, col)
                }
                let saved = idx
                if let (after, _) = readIdentifier(chars, &idx), after == "final" {
                    return (kind, name, col)
                }
                idx = saved
                return nil
            }
            return (kind, name, col)
        }
    }

    private static func parseRuby(
        chars: [Character],
        idx: inout Int
    ) -> (ProjectSymbolKind, String, Int)? {
        guard let (token, _) = readIdentifier(chars, &idx) else { return nil }
        let kind: ProjectSymbolKind
        switch token {
        case "class": kind = .class
        case "module": kind = .module
        default: return nil
        }
        skipWhitespace(chars, &idx)
        guard let (name, col) = readQualifiedIdentifier(chars, &idx, separator: "::") else { return nil }
        return (kind, name, col)
    }

    private static func parseElixir(
        chars: [Character],
        idx: inout Int
    ) -> (ProjectSymbolKind, String, Int)? {
        guard let (token, _) = readIdentifier(chars, &idx) else { return nil }
        let kind: ProjectSymbolKind
        switch token {
        case "defmodule": kind = .module
        case "defprotocol": kind = .protocol
        default: return nil
        }
        skipWhitespace(chars, &idx)
        guard let (name, col) = readQualifiedIdentifier(chars, &idx, separator: ".") else { return nil }
        return (kind, name, col)
    }

    private static let phpModifiers: Set<String> = [
        "abstract", "final", "readonly"
    ]

    private static func parsePHP(
        chars: [Character],
        idx: inout Int
    ) -> (ProjectSymbolKind, String, Int)? {
        while true {
            guard let (token, _) = readIdentifier(chars, &idx) else { return nil }
            if phpModifiers.contains(token) {
                skipWhitespace(chars, &idx)
                continue
            }
            let kind: ProjectSymbolKind
            switch token {
            case "class": kind = .class
            case "interface": kind = .interface
            case "trait": kind = .trait
            case "enum": kind = .enum
            default: return nil
            }
            skipWhitespace(chars, &idx)
            guard let (name, col) = readIdentifier(chars, &idx) else { return nil }
            return (kind, name, col)
        }
    }

    private static func skipLeadingAttributes(
        _ chars: [Character],
        _ idx: inout Int,
        family: LanguageFamily
    ) {
        while idx < chars.count {
            skipWhitespace(chars, &idx)
            guard idx < chars.count else { break }

            if chars[idx] == "@" {
                if family == .cFamily && (startsWith(chars, at: idx, "@interface") || startsWith(chars, at: idx, "@protocol")) {
                    break
                }
                idx += 1
                _ = readIdentifier(chars, &idx)
                if idx < chars.count && chars[idx] == "(" {
                    skipBalanced(chars, &idx, open: "(", close: ")")
                }
                continue
            }

            if family == .rust && (startsWith(chars, at: idx, "#[") || startsWith(chars, at: idx, "#![")) {
                idx += chars[idx + 1] == "!" ? 2 : 1
                skipBalanced(chars, &idx, open: "[", close: "]")
                continue
            }

            if family == .jvmAndCSharp && chars[idx] == "[" {
                skipBalanced(chars, &idx, open: "[", close: "]")
                continue
            }

            break
        }
    }

    private static func skipWhitespace(_ chars: [Character], _ idx: inout Int) {
        while idx < chars.count && (chars[idx] == " " || chars[idx] == "\t") {
            idx += 1
        }
    }

    private static func startsWith(_ chars: [Character], at idx: Int, _ needle: String) -> Bool {
        let needleChars = Array(needle)
        guard idx + needleChars.count <= chars.count else { return false }
        for offset in 0..<needleChars.count {
            if chars[idx + offset] != needleChars[offset] {
                return false
            }
        }
        return true
    }

    private static func readIdentifier(_ chars: [Character], _ idx: inout Int) -> (String, Int)? {
        guard idx < chars.count, isIdentStart(chars[idx]) else { return nil }
        let start = idx
        idx += 1
        while idx < chars.count && isIdentContinue(chars[idx]) {
            idx += 1
        }
        return (String(chars[start..<idx]), start + 1)
    }

    private static func readQualifiedIdentifier(
        _ chars: [Character],
        _ idx: inout Int,
        separator: String
    ) -> (String, Int)? {
        guard let (first, col) = readIdentifier(chars, &idx) else { return nil }
        var name = first
        while startsWith(chars, at: idx, separator) {
            let saved = idx
            idx += separator.count
            if let (part, _) = readIdentifier(chars, &idx) {
                name += separator + part
            } else {
                idx = saved
                break
            }
        }
        return (name, col)
    }

    private static func skipBalanced(
        _ chars: [Character],
        _ idx: inout Int,
        open: Character,
        close: Character
    ) {
        guard idx < chars.count, chars[idx] == open else { return }
        var depth = 0
        while idx < chars.count {
            let ch = chars[idx]
            idx += 1
            if ch == open {
                depth += 1
            } else if ch == close {
                depth -= 1
                if depth == 0 {
                    break
                }
            }
        }
    }

    private static func isIdentStart(_ ch: Character) -> Bool {
        ch == "_" || ch.isLetter
    }

    private static func isIdentContinue(_ ch: Character) -> Bool {
        ch == "_" || ch.isLetter || ch.isNumber
    }

    private static func opensUnclosedBlockComment(_ chars: [Character], from start: Int) -> Bool {
        var idx = start
        var inComment = false
        var inString: Character?
        while idx < chars.count {
            let ch = chars[idx]
            if let quote = inString {
                if ch == "\\" {
                    idx += 2
                    continue
                }
                if ch == quote {
                    inString = nil
                }
                idx += 1
                continue
            }
            if inComment {
                if ch == "*" && idx + 1 < chars.count && chars[idx + 1] == "/" {
                    inComment = false
                    idx += 2
                    continue
                }
                idx += 1
                continue
            }
            if ch == "\"" || ch == "'" {
                inString = ch
                idx += 1
                continue
            }
            if ch == "/" && idx + 1 < chars.count {
                if chars[idx + 1] == "/" {
                    break
                }
                if chars[idx + 1] == "*" {
                    inComment = true
                    idx += 2
                    continue
                }
            }
            idx += 1
        }
        return inComment
    }
}

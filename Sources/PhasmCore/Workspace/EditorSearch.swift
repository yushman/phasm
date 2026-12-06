import Foundation

public struct EditorSearchOptions: Sendable, Equatable {
    public var isCaseSensitive: Bool
    public var isWholeWord: Bool
    public var isRegex: Bool

    public init(
        isCaseSensitive: Bool = false,
        isWholeWord: Bool = false,
        isRegex: Bool = false
    ) {
        self.isCaseSensitive = isCaseSensitive
        self.isWholeWord = isWholeWord
        self.isRegex = isRegex
    }
}

public struct EditorSearchResult: Sendable, Equatable {
    public let matches: [NSRange]
    public let regexError: String?

    public init(matches: [NSRange], regexError: String? = nil) {
        self.matches = matches
        self.regexError = regexError
    }
}

public struct GoToLineTarget: Sendable, Equatable {
    public let line: Int
    public let column: Int

    public init(line: Int, column: Int = 1) {
        self.line = line
        self.column = column
    }
}

public enum EditorSearch {
    public static func findMatches(
        query: String,
        in text: String,
        options: EditorSearchOptions = EditorSearchOptions()
    ) -> EditorSearchResult {
        guard !query.isEmpty else {
            return EditorSearchResult(matches: [])
        }
        let nsText = text as NSString
        let length = nsText.length

        if options.isRegex {
            var regexOptions: NSRegularExpression.Options = [.anchorsMatchLines]
            if !options.isCaseSensitive {
                regexOptions.insert(.caseInsensitive)
            }
            let regex: NSRegularExpression
            do {
                regex = try NSRegularExpression(pattern: query, options: regexOptions)
            } catch {
                return EditorSearchResult(matches: [], regexError: error.localizedDescription)
            }

            let rawMatches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: length))
            var ranges: [NSRange] = []
            ranges.reserveCapacity(rawMatches.count)
            for match in rawMatches {
                let range = match.range
                guard range.length > 0 else { continue }
                if options.isWholeWord, !isWholeWordBoundary(range, in: nsText) {
                    continue
                }
                ranges.append(range)
            }
            return EditorSearchResult(matches: ranges)
        }

        var compareOptions: NSString.CompareOptions = [.literal]
        if !options.isCaseSensitive {
            compareOptions.insert(.caseInsensitive)
        }

        var matches: [NSRange] = []
        var searchLocation = 0
        while searchLocation < length {
            let searchRange = NSRange(location: searchLocation, length: length - searchLocation)
            let found = nsText.range(of: query, options: compareOptions, range: searchRange)
            if found.location == NSNotFound || found.length == 0 {
                break
            }
            if !options.isWholeWord || isWholeWordBoundary(found, in: nsText) {
                matches.append(found)
            }
            searchLocation = NSMaxRange(found)
        }
        return EditorSearchResult(matches: matches)
    }

    public static func nextMatchIndex(in matches: [NSRange], fromOffset offset: Int) -> Int? {
        guard !matches.isEmpty else { return nil }
        let index = lowerBound(in: matches, location: offset)
        return index < matches.count ? index : 0
    }

    public static func previousMatchIndex(in matches: [NSRange], beforeOffset offset: Int) -> Int? {
        guard !matches.isEmpty else { return nil }
        let index = lowerBound(in: matches, location: offset)
        return index > 0 ? (index - 1) : (matches.count - 1)
    }

    public static func matchIndexRange(in matches: [NSRange], intersecting visibleRange: NSRange) -> Range<Int> {
        guard !matches.isEmpty,
              visibleRange.location != NSNotFound,
              visibleRange.length > 0
        else {
            return 0..<0
        }

        let vStart = visibleRange.location
        let vEnd = NSMaxRange(visibleRange)
        guard vEnd > vStart else { return 0..<0 }

        var low = 0
        var high = matches.count
        while low < high {
            let mid = low + (high - low) / 2
            if NSMaxRange(matches[mid]) <= vStart {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let startIndex = low
        let endIndex = lowerBound(in: matches, location: vEnd, from: startIndex)
        return startIndex < endIndex ? startIndex..<endIndex : 0..<0
    }

    private static func lowerBound(in matches: [NSRange], location: Int, from start: Int = 0) -> Int {
        var low = start
        var high = matches.count
        while low < high {
            let mid = low + (high - low) / 2
            if matches[mid].location < location {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    public static func replaceMatch(
        at matchRange: NSRange,
        with replacement: String,
        in text: String,
        query: String,
        options: EditorSearchOptions = EditorSearchOptions()
    ) -> EditorEdit? {
        let nsText = text as NSString
        guard matchRange.location != NSNotFound,
              matchRange.location >= 0,
              NSMaxRange(matchRange) <= nsText.length
        else {
            return nil
        }

        let resolvedReplacement: String
        if options.isRegex {
            var regexOptions: NSRegularExpression.Options = [.anchorsMatchLines]
            if !options.isCaseSensitive {
                regexOptions.insert(.caseInsensitive)
            }
            guard let regex = try? NSRegularExpression(pattern: query, options: regexOptions),
                  let match = regex.firstMatch(in: text, options: [.withTransparentBounds], range: matchRange),
                  match.range == matchRange
            else {
                return nil
            }
            resolvedReplacement = regex.replacementString(
                for: match,
                in: text,
                offset: 0,
                template: replacement
            )
        } else {
            resolvedReplacement = replacement
        }

        return EditorEdit(
            replacementRange: matchRange,
            replacementText: resolvedReplacement,
            selectedRange: NSRange(
                location: matchRange.location + resolvedReplacement.utf16.count,
                length: 0
            )
        )
    }

    public static func replaceAll(
        query: String,
        with replacement: String,
        in text: String,
        options: EditorSearchOptions = EditorSearchOptions()
    ) -> (edit: EditorEdit, count: Int)? {
        guard !query.isEmpty else { return nil }
        let nsText = text as NSString

        if options.isRegex {
            var regexOptions: NSRegularExpression.Options = [.anchorsMatchLines]
            if !options.isCaseSensitive {
                regexOptions.insert(.caseInsensitive)
            }
            guard let regex = try? NSRegularExpression(pattern: query, options: regexOptions) else {
                return nil
            }

            let rawMatches = regex.matches(in: text, options: [], range: NSRange(location: 0, length: nsText.length))
            var validMatches: [NSTextCheckingResult] = []
            validMatches.reserveCapacity(rawMatches.count)
            for match in rawMatches {
                let range = match.range
                guard range.length > 0 else { continue }
                if options.isWholeWord, !isWholeWordBoundary(range, in: nsText) {
                    continue
                }
                validMatches.append(match)
            }
            guard let firstMatch = validMatches.first, let lastMatch = validMatches.last else {
                return nil
            }

            let span = NSRange(
                location: firstMatch.range.location,
                length: NSMaxRange(lastMatch.range) - firstMatch.range.location
            )
            var output = String()
            output.reserveCapacity(span.length)
            var cursor = span.location

            for match in validMatches {
                let matchRange = match.range
                if matchRange.location > cursor {
                    output.append(nsText.substring(with: NSRange(location: cursor, length: matchRange.location - cursor)))
                }
                output.append(
                    regex.replacementString(
                        for: match,
                        in: text,
                        offset: 0,
                        template: replacement
                    )
                )
                cursor = NSMaxRange(matchRange)
            }

            if cursor < NSMaxRange(span) {
                output.append(nsText.substring(with: NSRange(location: cursor, length: NSMaxRange(span) - cursor)))
            }

            let edit = EditorEdit(
                replacementRange: span,
                replacementText: output,
                selectedRange: NSRange(location: span.location, length: 0)
            )
            return (edit: edit, count: validMatches.count)
        }

        let result = findMatches(query: query, in: text, options: options)
        guard result.regexError == nil, !result.matches.isEmpty else {
            return nil
        }

        let firstMatch = result.matches[0]
        let lastMatch = result.matches[result.matches.count - 1]
        let span = NSRange(
            location: firstMatch.location,
            length: NSMaxRange(lastMatch) - firstMatch.location
        )

        var output = String()
        output.reserveCapacity(span.length)
        var cursor = span.location

        for matchRange in result.matches {
            if matchRange.location > cursor {
                output.append(nsText.substring(with: NSRange(location: cursor, length: matchRange.location - cursor)))
            }
            output.append(replacement)
            cursor = NSMaxRange(matchRange)
        }

        if cursor < NSMaxRange(span) {
            output.append(nsText.substring(with: NSRange(location: cursor, length: NSMaxRange(span) - cursor)))
        }

        let edit = EditorEdit(
            replacementRange: span,
            replacementText: output,
            selectedRange: NSRange(location: span.location, length: 0)
        )
        return (edit: edit, count: result.matches.count)
    }

    public static func parseGoToLine(_ input: String) -> GoToLineTarget? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }

        let linePart = parts[0].trimmingCharacters(in: .whitespaces)
        guard !linePart.isEmpty,
              linePart.allSatisfy(\.isASCII),
              linePart.allSatisfy(\.isNumber),
              let rawLine = Int(linePart)
        else {
            return nil
        }

        let column: Int
        if parts.count == 2 {
            let colPart = parts[1].trimmingCharacters(in: .whitespaces)
            if colPart.isEmpty {
                column = 1
            } else {
                guard colPart.allSatisfy(\.isASCII),
                      colPart.allSatisfy(\.isNumber),
                      let rawCol = Int(colPart)
                else {
                    return nil
                }
                column = max(1, rawCol)
            }
        } else {
            column = 1
        }

        return GoToLineTarget(line: max(1, rawLine), column: column)
    }

    public static func utf16Location(forLine line: Int, column: Int, in text: String) -> Int {
        let nsText = text as NSString
        guard nsText.length > 0 else { return 0 }

        let targetLine = max(1, line)
        let targetColumn = max(1, column)

        var currentLine = 1
        var index = 0
        while currentLine < targetLine && index < nsText.length {
            let lineRange = nsText.lineRange(for: NSRange(location: index, length: 0))
            index = NSMaxRange(lineRange)
            currentLine += 1
        }

        if currentLine < targetLine {
            return nsText.length
        }

        let targetLineRange = nsText.lineRange(for: NSRange(location: min(index, nsText.length), length: 0))
        var lineEnd = NSMaxRange(targetLineRange)
        while lineEnd > targetLineRange.location {
            let ch = nsText.character(at: lineEnd - 1)
            if ch == 0x0A || ch == 0x0D {
                lineEnd -= 1
            } else {
                break
            }
        }
        let colOffset = targetColumn - 1
        return min(targetLineRange.location + colOffset, lineEnd)
    }

    public static func isWordCodeUnit(_ codeUnit: unichar) -> Bool {
        if codeUnit == 0x005F { // '_'
            return true
        }
        guard let scalar = UnicodeScalar(codeUnit) else { return false }
        return CharacterSet.alphanumerics.contains(scalar)
    }

    private static func isWholeWordBoundary(_ range: NSRange, in text: NSString) -> Bool {
        if range.location > 0, isWordCodeUnit(text.character(at: range.location - 1)) {
            return false
        }
        let end = NSMaxRange(range)
        if end < text.length, isWordCodeUnit(text.character(at: end)) {
            return false
        }
        return true
    }
}

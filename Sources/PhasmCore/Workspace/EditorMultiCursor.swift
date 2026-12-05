import Foundation

public enum EditorMultiCursor {
    public static func wordRange(at offset: Int, in text: String) -> NSRange? {
        let nsText = text as NSString
        let length = nsText.length
        guard length > 0 else { return nil }

        let clamped = min(max(0, offset), length)
        let anchor: Int
        if clamped < length, EditorSearch.isWordCodeUnit(nsText.character(at: clamped)) {
            anchor = clamped
        } else if clamped > 0, EditorSearch.isWordCodeUnit(nsText.character(at: clamped - 1)) {
            anchor = clamped - 1
        } else {
            return nil
        }

        var start = anchor
        while start > 0, EditorSearch.isWordCodeUnit(nsText.character(at: start - 1)) {
            start -= 1
        }
        var end = anchor + 1
        while end < length, EditorSearch.isWordCodeUnit(nsText.character(at: end)) {
            end += 1
        }
        return NSRange(location: start, length: end - start)
    }

    public static func nextOccurrenceRange(
        of query: String,
        in text: String,
        existingRanges: [NSRange],
        after offset: Int
    ) -> NSRange? {
        guard !query.isEmpty else { return nil }
        let nsText = text as NSString
        let length = nsText.length
        guard length > 0 else { return nil }

        let startOffset = min(max(0, offset), length)
        let normalizedExisting = existingRanges.filter { $0.location != NSNotFound }

        if let forward = findNonOverlappingOccurrence(
            of: query,
            in: nsText,
            searchRange: NSRange(location: startOffset, length: length - startOffset),
            existingRanges: normalizedExisting
        ) {
            return forward
        }

        guard startOffset > 0 else { return nil }
        return findNonOverlappingOccurrence(
            of: query,
            in: nsText,
            searchRange: NSRange(location: 0, length: startOffset),
            existingRanges: normalizedExisting
        )
    }

    public static func verticalCursorOffset(
        from offset: Int,
        direction: LineMoveDirection,
        in text: String,
        preferredColumn: Int? = nil
    ) -> Int? {
        let nsText = text as NSString
        let length = nsText.length
        let clamped = min(max(0, offset), length)
        let currentLineRange = lineRange(at: clamped, in: nsText)
        let column = preferredColumn ?? (clamped - currentLineRange.location)

        switch direction {
        case .up:
            guard currentLineRange.location > 0 else { return nil }
            let prevLineRange = lineRange(at: currentLineRange.location - 1, in: nsText)
            let prevContentEnd = contentEnd(of: prevLineRange, in: nsText)
            return min(prevLineRange.location + max(0, column), prevContentEnd)

        case .down:
            let nextLineStart = NSMaxRange(currentLineRange)
            if nextLineStart < length {
                let nextLineRange = lineRange(at: nextLineStart, in: nsText)
                let nextContentEnd = contentEnd(of: nextLineRange, in: nsText)
                return min(nextLineRange.location + max(0, column), nextContentEnd)
            }
            if hasTrailingNewline(in: currentLineRange, text: nsText), clamped < length {
                return length
            }
            return nil
        }
    }

    public static func smartLineStartOffset(for utf16Offset: Int, in text: String) -> Int {
        let nsText = text as NSString
        let clamped = min(max(0, utf16Offset), nsText.length)
        let range = lineRange(at: clamped, in: nsText)
        let lineStart = range.location
        let lineEnd = contentEnd(of: range, in: nsText)

        var firstNonWhitespace = lineStart
        while firstNonWhitespace < lineEnd {
            let ch = nsText.character(at: firstNonWhitespace)
            if ch == 0x0020 || ch == 0x0009 {
                firstNonWhitespace += 1
            } else {
                break
            }
        }

        if firstNonWhitespace == lineEnd {
            return lineStart
        }
        return clamped == firstNonWhitespace ? lineStart : firstNonWhitespace
    }

    private static func findNonOverlappingOccurrence(
        of query: String,
        in text: NSString,
        searchRange: NSRange,
        existingRanges: [NSRange]
    ) -> NSRange? {
        guard searchRange.length > 0 else { return nil }
        var cursor = searchRange.location
        let limit = NSMaxRange(searchRange)

        while cursor < limit {
            let found = text.range(
                of: query,
                options: [.literal],
                range: NSRange(location: cursor, length: limit - cursor)
            )
            if found.location == NSNotFound || found.length == 0 {
                return nil
            }
            let overlaps = existingRanges.contains { existing in
                rangesOverlap(found, existing)
            }
            if !overlaps {
                return found
            }
            cursor = found.location + 1
        }
        return nil
    }

    private static func rangesOverlap(_ lhs: NSRange, _ rhs: NSRange) -> Bool {
        if lhs.length == 0 && rhs.length == 0 {
            return lhs.location == rhs.location
        }
        if lhs.length == 0 {
            return lhs.location >= rhs.location && lhs.location < NSMaxRange(rhs)
        }
        if rhs.length == 0 {
            return rhs.location >= lhs.location && rhs.location < NSMaxRange(lhs)
        }
        return lhs.location < NSMaxRange(rhs) && rhs.location < NSMaxRange(lhs)
    }

    private static func lineRange(at offset: Int, in text: NSString) -> NSRange {
        guard text.length > 0 else { return NSRange(location: 0, length: 0) }
        if offset >= text.length {
            let lastChar = text.character(at: text.length - 1)
            if lastChar == 0x0A || lastChar == 0x0D {
                return NSRange(location: text.length, length: 0)
            }
            return text.lineRange(for: NSRange(location: text.length - 1, length: 0))
        }
        return text.lineRange(for: NSRange(location: offset, length: 0))
    }

    private static func contentEnd(of lineRange: NSRange, in text: NSString) -> Int {
        var end = NSMaxRange(lineRange)
        while end > lineRange.location {
            let ch = text.character(at: end - 1)
            if ch == 0x0A || ch == 0x0D {
                end -= 1
            } else {
                break
            }
        }
        return end
    }

    private static func hasTrailingNewline(in lineRange: NSRange, text: NSString) -> Bool {
        guard lineRange.length > 0 else { return false }
        let last = text.character(at: NSMaxRange(lineRange) - 1)
        return last == 0x0A || last == 0x0D
    }
}

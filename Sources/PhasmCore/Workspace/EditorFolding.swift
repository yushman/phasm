import Foundation

public struct EditorLineIndex: Sendable, Equatable {
    public private(set) var lineStarts: [Int]
    public private(set) var totalUTF16Length: Int
    private var hasCR: Bool

    public var lineCount: Int {
        lineStarts.count
    }

    public static func == (lhs: EditorLineIndex, rhs: EditorLineIndex) -> Bool {
        lhs.totalUTF16Length == rhs.totalUTF16Length && lhs.lineStarts == rhs.lineStarts
    }

    public init(text: String) {
        let utf16 = text.utf16
        let count = utf16.count
        var starts: [Int] = [0]
        starts.reserveCapacity(max(16, count / 40))
        var foundCR = false

        var index = utf16.startIndex
        var offset = 0
        while index < utf16.endIndex {
            let unit = utf16[index]
            let nextIndex = utf16.index(after: index)
            if unit == 0x0A {
                starts.append(offset + 1)
            } else if unit == 0x0D {
                foundCR = true
                if nextIndex == utf16.endIndex || utf16[nextIndex] != 0x0A {
                    starts.append(offset + 1)
                }
            }
            index = nextIndex
            offset += 1
        }

        self.lineStarts = starts
        self.totalUTF16Length = count
        self.hasCR = foundCR
    }

    /// Incrementally updates the line index for a UTF-16 replacement edit.
    /// Returns `false` if a full rebuild is required (e.g. out-of-bounds range or ambiguous `\r\n` boundary).
    @discardableResult
    public mutating func applyEdit(utf16Range: NSRange, replacement: String) -> Bool {
        let loc = utf16Range.location
        let len = utf16Range.length
        guard loc != NSNotFound,
              loc >= 0,
              len >= 0,
              loc <= totalUTF16Length,
              len <= totalUTF16Length - loc
        else {
            return false
        }
        let end = loc + len
        let repUTF16 = replacement.utf16
        let repLen = repUTF16.count
        let delta = repLen - len

        var repStartsWithLF = false
        var repEndsWithCR = false
        var repHasCR = false
        var newStarts: [Int] = []

        if repLen > 0 {
            var idx = repUTF16.startIndex
            var offset = 0
            if repUTF16[idx] == 0x0A {
                repStartsWithLF = true
            }
            while idx < repUTF16.endIndex {
                let unit = repUTF16[idx]
                let nextIdx = repUTF16.index(after: idx)
                if unit == 0x0A {
                    newStarts.append(loc + offset + 1)
                } else if unit == 0x0D {
                    repHasCR = true
                    if nextIdx == repUTF16.endIndex {
                        repEndsWithCR = true
                        newStarts.append(loc + offset + 1)
                    } else if repUTF16[nextIdx] != 0x0A {
                        newStarts.append(loc + offset + 1)
                    }
                }
                idx = nextIdx
                offset += 1
            }
        }

        if repEndsWithCR && end < totalUTF16Length {
            return false
        }

        let firstAfterLoc = firstLineStartIndex(strictlyAfter: loc)
        let firstAfterEnd = (len == 0) ? firstAfterLoc : firstLineStartIndex(strictlyAfter: end)

        if hasCR && loc > 0 {
            if repStartsWithLF {
                return false
            }
            if firstAfterLoc < lineStarts.count && lineStarts[firstAfterLoc] == loc + 1 {
                return false
            }
            if repLen == 0,
               len > 0,
               end < totalUTF16Length,
               firstAfterEnd < lineStarts.count,
               lineStarts[firstAfterEnd] == end + 1
            {
                return false
            }
        }

        if newStarts.isEmpty && firstAfterLoc == firstAfterEnd {
            if delta != 0 {
                for i in firstAfterLoc..<lineStarts.count {
                    lineStarts[i] += delta
                }
            }
        } else {
            if delta != 0 {
                for i in firstAfterEnd..<lineStarts.count {
                    lineStarts[i] += delta
                }
            }
            lineStarts.replaceSubrange(firstAfterLoc..<firstAfterEnd, with: newStarts)
        }

        totalUTF16Length += delta
        if repHasCR {
            hasCR = true
        }
        return true
    }

    private func firstLineStartIndex(strictlyAfter offset: Int) -> Int {
        var low = 1
        var high = lineStarts.count
        while low < high {
            let mid = (low + high) / 2
            if lineStarts[mid] <= offset {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    /// Returns the 1-based line number containing `offset` (UTF-16).
    public func lineNumber(forUTF16Offset offset: Int) -> Int {
        let clamped = max(0, min(offset, totalUTF16Length))
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= clamped {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low + 1
    }

    /// Returns the 1-based line and column (UTF-16) for `offset`.
    public func lineAndColumn(forUTF16Offset offset: Int) -> (line: Int, column: Int) {
        let clamped = max(0, min(offset, totalUTF16Length))
        let line = lineNumber(forUTF16Offset: clamped)
        let column = clamped - lineStarts[line - 1] + 1
        return (line, column)
    }

    /// Returns the full UTF-16 range (including trailing newline if any) for the 1-based `line`.
    public func utf16Range(forLine line: Int) -> NSRange {
        let clampedLine = max(1, min(line, lineStarts.count))
        let start = lineStarts[clampedLine - 1]
        let end = (clampedLine < lineStarts.count) ? lineStarts[clampedLine] : totalUTF16Length
        return NSRange(location: start, length: max(0, end - start))
    }

    /// Returns the UTF-16 offset at the end of the 1-based `line`'s content (excluding `\r` and `\n`).
    public func contentEndUTF16Offset(forLine line: Int, in text: String) -> Int {
        let range = utf16Range(forLine: line)
        let nsText = text as NSString
        var end = min(NSMaxRange(range), nsText.length)
        let start = min(range.location, end)
        while end > start {
            let ch = nsText.character(at: end - 1)
            if ch == 0x0A || ch == 0x0D {
                end -= 1
            } else {
                break
            }
        }
        return end
    }
}

public struct EditorFoldRegion: Sendable, Equatable, Hashable {
    public let startLine: Int
    public let endLine: Int

    public var hiddenLineRange: ClosedRange<Int> {
        (startLine + 1)...endLine
    }

    public init(startLine: Int, endLine: Int) {
        self.startLine = startLine
        self.endLine = endLine
    }
}

public enum EditorFolding {
    private struct LineInfo {
        let indent: Int
        let isBlank: Bool
        let startsBlockComment: Bool
        let closesBlockComment: Bool
    }

    public static func computeFoldRegions(in text: String, tabWidth: Int = 4) -> [EditorFoldRegion] {
        let effectiveTabWidth = max(1, tabWidth)
        let utf8 = Array(text.utf8)
        let totalBytes = utf8.count
        if totalBytes == 0 {
            return []
        }

        var lines: [LineInfo] = []
        lines.reserveCapacity(max(16, totalBytes / 40))

        var i = 0
        while i <= totalBytes {
            let lineStart = i
            while i < totalBytes && utf8[i] != 0x0A && utf8[i] != 0x0D {
                i += 1
            }
            let lineEnd = i

            var indent = 0
            var firstNonWS = lineStart
            while firstNonWS < lineEnd {
                let byte = utf8[firstNonWS]
                if byte == 0x20 { // space
                    indent += 1
                    firstNonWS += 1
                } else if byte == 0x09 { // tab
                    indent += effectiveTabWidth - (indent % effectiveTabWidth)
                    firstNonWS += 1
                } else {
                    break
                }
            }

            let isBlank = (firstNonWS == lineEnd)
            var startsBlockComment = false
            var closesBlockComment = false

            if !isBlank {
                if firstNonWS + 1 < lineEnd && utf8[firstNonWS] == 0x2F && utf8[firstNonWS + 1] == 0x2A { // "/*"
                    startsBlockComment = true
                }
                // Check for "*/" anywhere after opening "/*" (if present) or anywhere on the line
                let searchStart = startsBlockComment ? (firstNonWS + 2) : firstNonWS
                if searchStart + 1 < lineEnd {
                    var k = searchStart
                    while k + 1 < lineEnd {
                        if utf8[k] == 0x2A && utf8[k + 1] == 0x2F { // "*/"
                            closesBlockComment = true
                            break
                        }
                        k += 1
                    }
                }
            }

            lines.append(
                LineInfo(
                    indent: indent,
                    isBlank: isBlank,
                    startsBlockComment: startsBlockComment,
                    closesBlockComment: closesBlockComment
                )
            )

            if i >= totalBytes {
                break
            }
            if utf8[i] == 0x0D {
                if i + 1 < totalBytes && utf8[i + 1] == 0x0A {
                    i += 2
                } else {
                    i += 1
                }
            } else if utf8[i] == 0x0A {
                i += 1
            }
        }

        let lineCount = lines.count
        var regionsByStart: [Int: Int] = [:]
        var stack: [(lineIndex: Int, indent: Int)] = []
        var lastNonEmptyLineIndex = -1

        var lineIdx = 0
        while lineIdx < lineCount {
            let info = lines[lineIdx]
            if info.isBlank {
                lineIdx += 1
                continue
            }

            while let top = stack.last, top.indent >= info.indent {
                stack.removeLast()
                if lastNonEmptyLineIndex > top.lineIndex {
                    let start = top.lineIndex + 1
                    let end = lastNonEmptyLineIndex + 1
                    if let existing = regionsByStart[start] {
                        regionsByStart[start] = max(existing, end)
                    } else {
                        regionsByStart[start] = end
                    }
                }
            }

            if info.startsBlockComment && !info.closesBlockComment {
                var closeIdx = lineIdx + 1
                while closeIdx < lineCount && !lines[closeIdx].closesBlockComment {
                    closeIdx += 1
                }
                if closeIdx < lineCount {
                    let start = lineIdx + 1
                    let end = closeIdx + 1
                    if end > start {
                        if let existing = regionsByStart[start] {
                            regionsByStart[start] = max(existing, end)
                        } else {
                            regionsByStart[start] = end
                        }
                    }
                    lastNonEmptyLineIndex = closeIdx
                    lineIdx = closeIdx + 1
                    continue
                }
            }

            stack.append((lineIdx, info.indent))
            lastNonEmptyLineIndex = lineIdx
            lineIdx += 1
        }

        while let top = stack.popLast() {
            if lastNonEmptyLineIndex > top.lineIndex {
                let start = top.lineIndex + 1
                let end = lastNonEmptyLineIndex + 1
                if let existing = regionsByStart[start] {
                    regionsByStart[start] = max(existing, end)
                } else {
                    regionsByStart[start] = end
                }
            }
        }

        return regionsByStart
            .filter { $0.value > $0.key }
            .sorted { $0.key < $1.key }
            .map { EditorFoldRegion(startLine: $0.key, endLine: $0.value) }
    }
}

public struct EditorFoldState: Sendable, Equatable {
    public private(set) var regions: [EditorFoldRegion]
    public private(set) var foldedStartLines: Set<Int>
    public private(set) var hiddenLineRanges: [ClosedRange<Int>]
    private var regionsByStartLine: [Int: EditorFoldRegion]

    public init(regions: [EditorFoldRegion] = [], foldedStartLines: Set<Int> = []) {
        let sorted = regions.sorted { $0.startLine < $1.startLine }
        var map: [Int: EditorFoldRegion] = [:]
        map.reserveCapacity(sorted.count)
        for region in sorted where region.endLine > region.startLine {
            map[region.startLine] = region
        }
        self.regions = sorted.filter { $0.endLine > $0.startLine }
        self.regionsByStartLine = map
        self.foldedStartLines = foldedStartLines.filter { map[$0] != nil }
        self.hiddenLineRanges = []
        self.hiddenLineRanges = Self.computeHiddenRanges(
            foldedStartLines: self.foldedStartLines,
            regionsByStartLine: self.regionsByStartLine
        )
    }

    public func region(atStartLine line: Int) -> EditorFoldRegion? {
        regionsByStartLine[line]
    }

    public func isFoldable(line: Int) -> Bool {
        regionsByStartLine[line] != nil
    }

    public func isFolded(line: Int) -> Bool {
        foldedStartLines.contains(line)
    }

    public func isLineHidden(_ line: Int) -> Bool {
        if hiddenLineRanges.isEmpty {
            return false
        }
        var low = 0
        var high = hiddenLineRanges.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let range = hiddenLineRanges[mid]
            if line < range.lowerBound {
                high = mid - 1
            } else if line > range.upperBound {
                low = mid + 1
            } else {
                return true
            }
        }
        return false
    }

    /// Returns the innermost fold region containing `line` (`startLine <= line <= endLine`).
    /// Returns the innermost unfolded region containing `line`.
    public func innermostUnfoldedRegion(containingLine line: Int) -> EditorFoldRegion? {
        if let direct = regionsByStartLine[line], !foldedStartLines.contains(line) {
            return direct
        }
        var best: EditorFoldRegion?
        for region in regions {
            if region.startLine > line {
                break
            }
            if region.endLine >= line, !foldedStartLines.contains(region.startLine) {
                best = region
            }
        }
        return best
    }

    /// Returns the outermost folded region whose hidden range contains `line`.
    public func outermostFoldedRegion(hidingLine line: Int) -> EditorFoldRegion? {
        var best: EditorFoldRegion?
        for startLine in foldedStartLines.sorted() {
            guard let region = regionsByStartLine[startLine] else { continue }
            if region.startLine >= line {
                break
            }
            if region.hiddenLineRange.contains(line) {
                best = region
                break
            }
        }
        return best
    }

    @discardableResult
    public mutating func toggleFold(atLine line: Int) -> Bool {
        if foldedStartLines.contains(line) {
            return unfold(atLine: line)
        } else {
            return fold(atLine: line)
        }
    }

    @discardableResult
    public mutating func fold(atLine line: Int) -> Bool {
        guard regionsByStartLine[line] != nil, !foldedStartLines.contains(line) else {
            return false
        }
        foldedStartLines.insert(line)
        rebuildHiddenRanges()
        return true
    }

    @discardableResult
    public mutating func unfold(atLine line: Int) -> Bool {
        guard foldedStartLines.remove(line) != nil else {
            return false
        }
        rebuildHiddenRanges()
        return true
    }

    @discardableResult
    public mutating func foldAll() -> Bool {
        let allStarts = Set(regionsByStartLine.keys)
        guard foldedStartLines != allStarts else {
            return false
        }
        foldedStartLines = allStarts
        rebuildHiddenRanges()
        return true
    }

    @discardableResult
    public mutating func unfoldAll() -> Bool {
        guard !foldedStartLines.isEmpty else {
            return false
        }
        foldedStartLines.removeAll()
        hiddenLineRanges = []
        return true
    }

    @discardableResult
    public mutating func unfoldContaining(line: Int) -> Bool {
        guard !foldedStartLines.isEmpty else { return false }
        var removed = false
        for startLine in Array(foldedStartLines) {
            guard let region = regionsByStartLine[startLine] else { continue }
            if region.hiddenLineRange.contains(line) {
                foldedStartLines.remove(startLine)
                removed = true
            }
        }
        if removed {
            rebuildHiddenRanges()
        }
        return removed
    }

    @discardableResult
    public mutating func unfoldIntersecting(utf16Range: NSRange, in lineIndex: EditorLineIndex) -> Bool {
        guard !foldedStartLines.isEmpty, utf16Range.location != NSNotFound else { return false }
        let startLine = lineIndex.lineNumber(forUTF16Offset: utf16Range.location)
        let endOffset = utf16Range.length > 0 ? max(utf16Range.location, NSMaxRange(utf16Range) - 1) : utf16Range.location
        let endLine = lineIndex.lineNumber(forUTF16Offset: endOffset)
        let targetRange = min(startLine, endLine)...max(startLine, endLine)

        var removed = false
        for startLine in Array(foldedStartLines) {
            guard let region = regionsByStartLine[startLine] else { continue }
            if region.hiddenLineRange.overlaps(targetRange) {
                foldedStartLines.remove(startLine)
                removed = true
            }
        }
        if removed {
            rebuildHiddenRanges()
        }
        return removed
    }

    /// Shifts folded start lines and fold regions after `afterLine` by `delta` (used when lines are inserted/deleted above).
    public mutating func shiftFoldedLines(afterLine: Int, delta: Int) {
        guard delta != 0, !foldedStartLines.isEmpty || !regions.isEmpty else { return }

        var shiftedRegions: [EditorFoldRegion] = []
        shiftedRegions.reserveCapacity(regions.count)
        var shiftedMap: [Int: EditorFoldRegion] = [:]
        shiftedMap.reserveCapacity(regions.count)

        for region in regions {
            let newStart: Int
            let newEnd: Int
            if region.startLine > afterLine {
                newStart = region.startLine + delta
                newEnd = region.endLine + delta
            } else if region.endLine >= afterLine {
                newStart = region.startLine
                newEnd = region.endLine + delta
            } else {
                newStart = region.startLine
                newEnd = region.endLine
            }
            guard newStart >= 1, newEnd > newStart else { continue }
            let shifted = EditorFoldRegion(startLine: newStart, endLine: newEnd)
            shiftedRegions.append(shifted)
            shiftedMap[newStart] = shifted
        }

        var shiftedFolded: Set<Int> = []
        shiftedFolded.reserveCapacity(foldedStartLines.count)
        for line in foldedStartLines {
            let next = line > afterLine ? (line + delta) : line
            if next >= 1, shiftedMap[next] != nil {
                shiftedFolded.insert(next)
            }
        }

        regions = shiftedRegions
        regionsByStartLine = shiftedMap
        foldedStartLines = shiftedFolded
        rebuildHiddenRanges()
    }

    /// Updates regions and keeps still-valid folded start lines. Returns true if hidden ranges changed.
    @discardableResult
    public mutating func reconcile(with newRegions: [EditorFoldRegion]) -> Bool {
        let sorted = newRegions.filter { $0.endLine > $0.startLine }.sorted { $0.startLine < $1.startLine }
        var map: [Int: EditorFoldRegion] = [:]
        map.reserveCapacity(sorted.count)
        for region in sorted {
            map[region.startLine] = region
        }

        let oldHidden = hiddenLineRanges
        self.regions = sorted
        self.regionsByStartLine = map
        self.foldedStartLines = foldedStartLines.filter { map[$0] != nil }
        rebuildHiddenRanges()
        return oldHidden != hiddenLineRanges
    }

    private mutating func rebuildHiddenRanges() {
        hiddenLineRanges = Self.computeHiddenRanges(
            foldedStartLines: foldedStartLines,
            regionsByStartLine: regionsByStartLine
        )
    }

    private static func computeHiddenRanges(
        foldedStartLines: Set<Int>,
        regionsByStartLine: [Int: EditorFoldRegion]
    ) -> [ClosedRange<Int>] {
        guard !foldedStartLines.isEmpty else { return [] }
        let rawRanges = foldedStartLines
            .compactMap { regionsByStartLine[$0]?.hiddenLineRange }
            .sorted { $0.lowerBound < $1.lowerBound }

        var merged: [ClosedRange<Int>] = []
        merged.reserveCapacity(rawRanges.count)
        for range in rawRanges {
            if let last = merged.last, range.lowerBound <= last.upperBound + 1 {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }
}

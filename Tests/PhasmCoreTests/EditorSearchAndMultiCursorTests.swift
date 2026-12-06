import Foundation
import Testing
@testable import PhasmCore

@Suite("EditorSearch and EditorMultiCursor")
struct EditorSearchAndMultiCursorTests {

    @Test("EditorSearch finds literal matches with case sensitivity and whole word options")
    func literalSearchOptions() {
        let text = "foo Foo foobar _foo foo2 foo"

        let insensitive = EditorSearch.findMatches(query: "foo", in: text)
        #expect(insensitive.regexError == nil)
        #expect(insensitive.matches.count == 6)

        let sensitive = EditorSearch.findMatches(
            query: "foo",
            in: text,
            options: EditorSearchOptions(isCaseSensitive: true)
        )
        #expect(sensitive.matches.count == 5)

        let wholeWord = EditorSearch.findMatches(
            query: "foo",
            in: text,
            options: EditorSearchOptions(isCaseSensitive: false, isWholeWord: true)
        )
        #expect(wholeWord.matches.count == 3)
        #expect(wholeWord.matches.map(\.location) == [0, 4, 25])

        let wholeWordCaseSensitive = EditorSearch.findMatches(
            query: "foo",
            in: text,
            options: EditorSearchOptions(isCaseSensitive: true, isWholeWord: true)
        )
        #expect(wholeWordCaseSensitive.matches.map(\.location) == [0, 25])
    }

    @Test("EditorSearch handles regex, capture groups, anchors, and invalid regex safely")
    func regexSearchAndErrors() {
        let text = "let a1 = 10\nlet b22 = 20\nconst c3 = 30"

        let result = EditorSearch.findMatches(
            query: "^let ([a-z]+\\d+)",
            in: text,
            options: EditorSearchOptions(isCaseSensitive: true, isRegex: true)
        )
        #expect(result.regexError == nil)
        #expect(result.matches.count == 2)

        let invalid = EditorSearch.findMatches(
            query: "[unterminated",
            in: text,
            options: EditorSearchOptions(isRegex: true)
        )
        #expect(invalid.matches.isEmpty)
        #expect(invalid.regexError != nil)

        let empty = EditorSearch.findMatches(query: "", in: text)
        #expect(empty.matches.isEmpty)
        #expect(empty.regexError == nil)
    }

    @Test("EditorSearch nextMatchIndex and previousMatchIndex wrap around")
    func matchIndexNavigation() {
        let matches = [
            NSRange(location: 2, length: 3),
            NSRange(location: 10, length: 3),
            NSRange(location: 20, length: 3),
        ]

        #expect(EditorSearch.nextMatchIndex(in: matches, fromOffset: 0) == 0)
        #expect(EditorSearch.nextMatchIndex(in: matches, fromOffset: 2) == 0)
        #expect(EditorSearch.nextMatchIndex(in: matches, fromOffset: 3) == 1)
        #expect(EditorSearch.nextMatchIndex(in: matches, fromOffset: 25) == 0)

        #expect(EditorSearch.previousMatchIndex(in: matches, beforeOffset: 25) == 2)
        #expect(EditorSearch.previousMatchIndex(in: matches, beforeOffset: 10) == 0)
        #expect(EditorSearch.previousMatchIndex(in: matches, beforeOffset: 2) == 2)

        #expect(EditorSearch.nextMatchIndex(in: [], fromOffset: 0) == nil)
        #expect(EditorSearch.previousMatchIndex(in: [], beforeOffset: 0) == nil)
    }

    @Test("EditorSearch matchIndexRange finds intersecting matches via binary search")
    func matchIndexRangeIntersecting() {
        let matches = [
            NSRange(location: 2, length: 3),   // [2, 5)
            NSRange(location: 10, length: 3),  // [10, 13)
            NSRange(location: 20, length: 4),  // [20, 24)
            NSRange(location: 30, length: 2),  // [30, 32)
        ]

        #expect(EditorSearch.matchIndexRange(in: [], intersecting: NSRange(location: 0, length: 100)).isEmpty)
        #expect(EditorSearch.matchIndexRange(in: matches, intersecting: NSRange(location: 0, length: 0)).isEmpty)
        #expect(EditorSearch.matchIndexRange(in: matches, intersecting: NSRange(location: NSNotFound, length: 10)).isEmpty)

        // Before all, touching start boundary, after all
        #expect(EditorSearch.matchIndexRange(in: matches, intersecting: NSRange(location: 0, length: 2)).isEmpty)
        #expect(EditorSearch.matchIndexRange(in: matches, intersecting: NSRange(location: 5, length: 5)).isEmpty)
        #expect(EditorSearch.matchIndexRange(in: matches, intersecting: NSRange(location: 32, length: 10)).isEmpty)

        // Partial overlap at boundaries
        #expect(EditorSearch.matchIndexRange(in: matches, intersecting: NSRange(location: 0, length: 3)) == 0..<1)
        #expect(EditorSearch.matchIndexRange(in: matches, intersecting: NSRange(location: 4, length: 1)) == 0..<1)
        #expect(EditorSearch.matchIndexRange(in: matches, intersecting: NSRange(location: 12, length: 9)) == 1..<3)
        #expect(EditorSearch.matchIndexRange(in: matches, intersecting: NSRange(location: 10, length: 20)) == 1..<3)
        #expect(EditorSearch.matchIndexRange(in: matches, intersecting: NSRange(location: 10, length: 21)) == 1..<4)
        #expect(EditorSearch.matchIndexRange(in: matches, intersecting: NSRange(location: 0, length: 100)) == 0..<4)
    }

    @Test("EditorSearch replaceMatch and replaceAll work for literal and regex templates")
    func replaceSingleAndAll() {
        let text = "foo_1 foo_2 foo_3"
        let single = EditorSearch.replaceMatch(
            at: NSRange(location: 6, length: 5),
            with: "bar_2",
            in: text,
            query: "foo_2"
        )
        #expect(single != nil)
        #expect(single?.applying(to: text) == "foo_1 bar_2 foo_3")

        let regexSingle = EditorSearch.replaceMatch(
            at: NSRange(location: 6, length: 5),
            with: "num=$1",
            in: text,
            query: "foo_(\\d+)",
            options: EditorSearchOptions(isRegex: true)
        )
        #expect(regexSingle?.applying(to: text) == "foo_1 num=2 foo_3")

        let allLiteral = EditorSearch.replaceAll(
            query: "foo",
            with: "baz",
            in: text
        )
        #expect(allLiteral?.count == 3)
        #expect(allLiteral?.edit.applying(to: text) == "baz_1 baz_2 baz_3")

        let allRegex = EditorSearch.replaceAll(
            query: "foo_(\\d+)",
            with: "[$1]",
            in: text,
            options: EditorSearchOptions(isRegex: true)
        )
        #expect(allRegex?.count == 3)
        #expect(allRegex?.edit.applying(to: text) == "[1] [2] [3]")
    }

    @Test("EditorSearch replaceMatch and replaceAll support regex lookbehind and lookahead assertions")
    func regexLookaroundReplace() {
        let text = "id=10, count=20, id=30"
        let pattern = "(?<=id=)\\d+(?=,|$)"
        let options = EditorSearchOptions(isRegex: true)

        let found = EditorSearch.findMatches(query: pattern, in: text, options: options)
        #expect(found.regexError == nil)
        #expect(found.matches.count == 2)

        let single = EditorSearch.replaceMatch(
            at: found.matches[0],
            with: "99",
            in: text,
            query: pattern,
            options: options
        )
        #expect(single != nil)
        #expect(single?.applying(to: text) == "id=99, count=20, id=30")

        let all = EditorSearch.replaceAll(
            query: pattern,
            with: "<$0>",
            in: text,
            options: options
        )
        #expect(all?.count == 2)
        #expect(all?.edit.applying(to: text) == "id=<10>, count=20, id=<30>")
    }

    @Test("EditorSearch parseGoToLine and utf16Location handle bounds and formats")
    func goToLineParsingAndLocation() {
        #expect(EditorSearch.parseGoToLine("42") == GoToLineTarget(line: 42, column: 1))
        #expect(EditorSearch.parseGoToLine("42:10") == GoToLineTarget(line: 42, column: 10))
        #expect(EditorSearch.parseGoToLine(" 7 : 3 ") == GoToLineTarget(line: 7, column: 3))
        #expect(EditorSearch.parseGoToLine("12:") == GoToLineTarget(line: 12, column: 1))
        #expect(EditorSearch.parseGoToLine("0:0") == GoToLineTarget(line: 1, column: 1))
        #expect(EditorSearch.parseGoToLine("") == nil)
        #expect(EditorSearch.parseGoToLine(":10") == nil)
        #expect(EditorSearch.parseGoToLine("abc") == nil)
        #expect(EditorSearch.parseGoToLine("1:2:3") == nil)
        #expect(EditorSearch.parseGoToLine("-5") == nil)

        let text = "abc\ndefg\nhi"
        #expect(EditorSearch.utf16Location(forLine: 1, column: 1, in: text) == 0)
        #expect(EditorSearch.utf16Location(forLine: 1, column: 99, in: text) == 3)
        #expect(EditorSearch.utf16Location(forLine: 2, column: 3, in: text) == 6)
        #expect(EditorSearch.utf16Location(forLine: 3, column: 2, in: text) == 10)
        #expect(EditorSearch.utf16Location(forLine: 99, column: 1, in: text) == (text as NSString).length)
    }

    @Test("EditorMultiCursor wordRange expands around caret inside and at end of word")
    func multiCursorWordRange() {
        let text = "let foo_bar = 123"
        #expect(EditorMultiCursor.wordRange(at: 4, in: text) == NSRange(location: 4, length: 7))
        #expect(EditorMultiCursor.wordRange(at: 7, in: text) == NSRange(location: 4, length: 7))
        #expect(EditorMultiCursor.wordRange(at: 11, in: text) == NSRange(location: 4, length: 7))
        #expect(EditorMultiCursor.wordRange(at: 12, in: text) == nil)
        #expect(EditorMultiCursor.wordRange(at: 0, in: "") == nil)
    }

    @Test("EditorMultiCursor nextOccurrenceRange finds next non-overlapping match and wraps around")
    func multiCursorNextOccurrence() {
        let text = "alpha beta alpha gamma alpha"
        let first = NSRange(location: 11, length: 5)

        let second = EditorMultiCursor.nextOccurrenceRange(
            of: "alpha",
            in: text,
            existingRanges: [first],
            after: NSMaxRange(first)
        )
        #expect(second == NSRange(location: 23, length: 5))

        let wrapped = EditorMultiCursor.nextOccurrenceRange(
            of: "alpha",
            in: text,
            existingRanges: [first, second!],
            after: NSMaxRange(second!)
        )
        #expect(wrapped == NSRange(location: 0, length: 5))

        let exhausted = EditorMultiCursor.nextOccurrenceRange(
            of: "alpha",
            in: text,
            existingRanges: [first, second!, wrapped!],
            after: NSMaxRange(wrapped!)
        )
        #expect(exhausted == nil)
    }

    @Test("EditorMultiCursor verticalCursorOffset moves above and below clamping to line length")
    func multiCursorVerticalOffset() {
        let text = "123456\n12\n12345"
        // Line 1 col 5 (offset 5) -> Line 2 has len 2 -> offset 9 (end of "12")
        let down1 = EditorMultiCursor.verticalCursorOffset(from: 5, direction: .down, in: text, preferredColumn: 5)
        #expect(down1 == 9)

        // From line 2 with preferredColumn 5 -> Line 3 col 5 -> offset 15 (end of "12345")
        let down2 = EditorMultiCursor.verticalCursorOffset(from: 9, direction: .down, in: text, preferredColumn: 5)
        #expect(down2 == 15)

        // Already at last line -> nil
        #expect(EditorMultiCursor.verticalCursorOffset(from: 15, direction: .down, in: text, preferredColumn: 5) == nil)

        // Line 3 offset 12 (col 2) -> Line 2 col 2 -> offset 9
        let up1 = EditorMultiCursor.verticalCursorOffset(from: 12, direction: .up, in: text, preferredColumn: 2)
        #expect(up1 == 9)

        // Line 1 -> up is nil
        #expect(EditorMultiCursor.verticalCursorOffset(from: 2, direction: .up, in: text, preferredColumn: 2) == nil)
    }

    @Test("EditorMultiCursor smartLineStartOffset handles indented, unindented, whitespace-only, empty, and multi-line text")
    func smartLineStartOffset() {
        // Indented line with spaces: "    hello" (firstNonWhitespace = 4)
        let indented = "    hello"
        #expect(EditorMultiCursor.smartLineStartOffset(for: 7, in: indented) == 4)  // middle -> first non-ws
        #expect(EditorMultiCursor.smartLineStartOffset(for: 9, in: indented) == 4)  // end -> first non-ws
        #expect(EditorMultiCursor.smartLineStartOffset(for: 4, in: indented) == 0)  // at first non-ws -> col 0
        #expect(EditorMultiCursor.smartLineStartOffset(for: 0, in: indented) == 4)  // at col 0 -> first non-ws
        #expect(EditorMultiCursor.smartLineStartOffset(for: 2, in: indented) == 4)  // inside leading ws -> first non-ws

        // Unindented line: "hello"
        let unindented = "hello"
        #expect(EditorMultiCursor.smartLineStartOffset(for: 3, in: unindented) == 0)
        #expect(EditorMultiCursor.smartLineStartOffset(for: 0, in: unindented) == 0)

        // Whitespace-only & empty lines
        #expect(EditorMultiCursor.smartLineStartOffset(for: 3, in: "    ") == 0)
        #expect(EditorMultiCursor.smartLineStartOffset(for: 0, in: "    ") == 0)
        #expect(EditorMultiCursor.smartLineStartOffset(for: 0, in: "") == 0)

        // Multi-line text with tabs, spaces, CRLF, and empty middle line
        let multiline = "\t  first\n    \n\t\tsecond\r\nthird"
        // Line 1: "\t  first" -> range [0, 8), firstNonWhitespace = 3
        #expect(EditorMultiCursor.smartLineStartOffset(for: 6, in: multiline) == 3)
        #expect(EditorMultiCursor.smartLineStartOffset(for: 3, in: multiline) == 0)
        #expect(EditorMultiCursor.smartLineStartOffset(for: 1, in: multiline) == 3)
        // Line 2: "    " -> range [9, 13), whitespace-only -> 9
        #expect(EditorMultiCursor.smartLineStartOffset(for: 11, in: multiline) == 9)
        // Line 3: "\t\tsecond\r\n" -> lineStart = 14, firstNonWhitespace = 16
        #expect(EditorMultiCursor.smartLineStartOffset(for: 20, in: multiline) == 16)
        #expect(EditorMultiCursor.smartLineStartOffset(for: 16, in: multiline) == 14)
        #expect(EditorMultiCursor.smartLineStartOffset(for: 14, in: multiline) == 16)
        #expect(EditorMultiCursor.smartLineStartOffset(for: 15, in: multiline) == 16)
        // Line 4 (last line): "third" -> lineStart = 24
        #expect(EditorMultiCursor.smartLineStartOffset(for: 27, in: multiline) == 24)
        #expect(EditorMultiCursor.smartLineStartOffset(for: 24, in: multiline) == 24)

        // Trailing newline empty last line
        let trailingNewline = "  abc\n"
        #expect(EditorMultiCursor.smartLineStartOffset(for: 6, in: trailingNewline) == 6)
    }
}

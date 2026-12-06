import Foundation
import Testing
@testable import PhasmCore

@Suite("EditorFolding")
struct EditorFoldingTests {

    @Test("EditorLineIndex maps UTF-16 offsets and line ranges accurately")
    func lineIndexBasics() {
        let empty = EditorLineIndex(text: "")
        #expect(empty.lineCount == 1)
        #expect(empty.lineNumber(forUTF16Offset: 0) == 1)
        #expect(empty.utf16Range(forLine: 1) == NSRange(location: 0, length: 0))

        // Includes multi-unit UTF-16 emoji ("😀" = 2 UTF-16 units) and CRLF
        let text = "abc\n😀def\r\nghi\n"
        let index = EditorLineIndex(text: text)
        #expect(index.lineCount == 4)
        #expect(index.lineStarts == [0, 4, 11, 15])

        #expect(index.lineNumber(forUTF16Offset: 0) == 1)
        #expect(index.lineNumber(forUTF16Offset: 3) == 1) // '\n' on line 1
        #expect(index.lineNumber(forUTF16Offset: 4) == 2) // start of 😀
        #expect(index.lineNumber(forUTF16Offset: 10) == 2) // '\n' of CRLF on line 2
        #expect(index.lineNumber(forUTF16Offset: 11) == 3) // 'g'
        #expect(index.lineNumber(forUTF16Offset: 15) == 4) // trailing empty line
        #expect(index.lineNumber(forUTF16Offset: 999) == 4)

        let lc1 = index.lineAndColumn(forUTF16Offset: 0)
        #expect(lc1.line == 1 && lc1.column == 1)
        let lc2 = index.lineAndColumn(forUTF16Offset: 6) // 'd' after 2-unit emoji on line 2
        #expect(lc2.line == 2 && lc2.column == 3)
        let lc3 = index.lineAndColumn(forUTF16Offset: 12) // 'h' on line 3
        #expect(lc3.line == 3 && lc3.column == 2)
        let lcEnd = index.lineAndColumn(forUTF16Offset: 999)
        #expect(lcEnd.line == 4 && lcEnd.column == 1)

        #expect(index.utf16Range(forLine: 1) == NSRange(location: 0, length: 4))
        #expect(index.utf16Range(forLine: 2) == NSRange(location: 4, length: 7))
        #expect(index.utf16Range(forLine: 3) == NSRange(location: 11, length: 4))
        #expect(index.utf16Range(forLine: 4) == NSRange(location: 15, length: 0))

        #expect(index.contentEndUTF16Offset(forLine: 1, in: text) == 3)
        #expect(index.contentEndUTF16Offset(forLine: 2, in: text) == 9)
        #expect(index.contentEndUTF16Offset(forLine: 3, in: text) == 14)
        #expect(index.contentEndUTF16Offset(forLine: 4, in: text) == 15)
    }

    @Test("computeFoldRegions handles Swift/JS braces and leaves closing brace visible")
    func swiftBraceFolding() {
        let code = """
        struct Foo {
            func bar() {
                if true {
                    print("hi")
                }
            }
        }
        """
        let regions = EditorFolding.computeFoldRegions(in: code)
        #expect(regions == [
            EditorFoldRegion(startLine: 1, endLine: 6),
            EditorFoldRegion(startLine: 2, endLine: 5),
            EditorFoldRegion(startLine: 3, endLine: 4),
        ])
    }

    @Test("computeFoldRegions handles Python/YAML indent blocks and blank lines")
    func pythonAndYAMLIndentFolding() {
        let code = """
        def first():
            x = 1

            y = 2

        def second():
            if x:
                return y
        """
        let regions = EditorFolding.computeFoldRegions(in: code)
        // Line 5 is a trailing blank line before `def second()`, so `first()` ends at line 4
        #expect(regions == [
            EditorFoldRegion(startLine: 1, endLine: 4),
            EditorFoldRegion(startLine: 6, endLine: 8),
            EditorFoldRegion(startLine: 7, endLine: 8),
        ])
    }

    @Test("computeFoldRegions respects tab width for mixed tabs and spaces")
    func tabWidthHandling() {
        let code = "root:\n\tchild:\n\t\tleaf\n    sibling\n"
        // With tabWidth=4, '\t' (4) == 4 spaces, so sibling is at same indent as child
        let regionsTab4 = EditorFolding.computeFoldRegions(in: code, tabWidth: 4)
        #expect(regionsTab4 == [
            EditorFoldRegion(startLine: 1, endLine: 4),
            EditorFoldRegion(startLine: 2, endLine: 3),
        ])

        // With tabWidth=2, '\t' (2) < 4 spaces, so sibling (4) is nested under child (2)
        let regionsTab2 = EditorFolding.computeFoldRegions(in: code, tabWidth: 2)
        #expect(regionsTab2 == [
            EditorFoldRegion(startLine: 1, endLine: 4),
            EditorFoldRegion(startLine: 2, endLine: 4),
        ])
    }

    @Test("computeFoldRegions handles multi-line block comments")
    func blockCommentFolding() {
        let code = """
        /*
         * Header comment
         * line 2
         */
        func test() {
            /*
             inner comment
            */
            return
        }
        """
        let regions = EditorFolding.computeFoldRegions(in: code)
        #expect(regions == [
            EditorFoldRegion(startLine: 1, endLine: 4),
            EditorFoldRegion(startLine: 5, endLine: 9),
            EditorFoldRegion(startLine: 6, endLine: 8),
        ])
    }

    @Test("EditorFoldState fold, unfold, nested folds, foldAll, and unfoldAll")
    func foldStateOperations() {
        let regions = [
            EditorFoldRegion(startLine: 1, endLine: 10),
            EditorFoldRegion(startLine: 3, endLine: 7),
            EditorFoldRegion(startLine: 12, endLine: 15),
        ]
        var state = EditorFoldState(regions: regions)

        #expect(state.hiddenLineRanges.isEmpty)
        #expect(!state.isLineHidden(5))
        #expect(state.isFoldable(line: 1))
        #expect(!state.isFoldable(line: 2))

        // Fold inner region first
        let foldedInner = state.fold(atLine: 3)
        #expect(foldedInner)
        #expect(state.hiddenLineRanges == [4...7])
        #expect(!state.isLineHidden(3))
        #expect(state.isLineHidden(4))
        #expect(state.isLineHidden(7))
        #expect(!state.isLineHidden(8))

        // Fold outer region merges hidden ranges
        let foldedOuter = state.fold(atLine: 1)
        #expect(foldedOuter)
        #expect(state.hiddenLineRanges == [2...10])
        #expect(!state.isLineHidden(1))
        #expect(state.isLineHidden(2))
        #expect(state.isLineHidden(10))
        #expect(!state.isLineHidden(11))

        // Unfolding outer leaves inner still folded
        let unfoldedOuter = state.unfold(atLine: 1)
        #expect(unfoldedOuter)
        #expect(state.hiddenLineRanges == [4...7])
        #expect(!state.isLineHidden(2))
        #expect(state.isLineHidden(5))

        // Fold all
        let foldedAll = state.foldAll()
        #expect(foldedAll)
        #expect(state.hiddenLineRanges == [2...10, 13...15])

        // Unfold all
        let unfoldedAll = state.unfoldAll()
        #expect(unfoldedAll)
        #expect(state.hiddenLineRanges.isEmpty)
        let unfoldedAllAgain = state.unfoldAll()
        #expect(!unfoldedAllAgain)
    }

    @Test("EditorFoldState auto-unfolds containing line and intersecting UTF-16 range")
    func autoUnfoldContainingAndIntersecting() {
        let text = (1...12).map { "line \($0)" }.joined(separator: "\n")
        let lineIndex = EditorLineIndex(text: text)
        let regions = [
            EditorFoldRegion(startLine: 1, endLine: 10),
            EditorFoldRegion(startLine: 3, endLine: 7),
        ]
        var state = EditorFoldState(regions: regions, foldedStartLines: [1, 3])
        #expect(state.isLineHidden(5))

        // unfoldContaining(line: 5) should unfold BOTH outer (1..10) and inner (3..7)
        let unfoldedLine5 = state.unfoldContaining(line: 5)
        #expect(unfoldedLine5)
        #expect(state.foldedStartLines.isEmpty)
        #expect(!state.isLineHidden(5))

        // Re-fold and test unfoldIntersecting(utf16Range:in:)
        state.fold(atLine: 1)
        let line6Range = lineIndex.utf16Range(forLine: 6)
        let unfoldedRange = state.unfoldIntersecting(utf16Range: NSRange(location: line6Range.location + 2, length: 3), in: lineIndex)
        #expect(unfoldedRange)
        #expect(!state.isLineHidden(6))

        // Intersecting header line 1 alone (single-line range) should not unfold hidden lines 2...10
        state.fold(atLine: 1)
        let unfoldedHeaderOnly = state.unfoldIntersecting(utf16Range: NSRange(location: 0, length: 4), in: lineIndex)
        #expect(!unfoldedHeaderOnly)
        #expect(state.isFolded(line: 1))
    }

    @Test("EditorFoldState foldRegion(containingLine:), shiftFoldedLines, and reconcile")
    func foldRegionQueriesAndReconcile() {
        let regions = [
            EditorFoldRegion(startLine: 1, endLine: 10),
            EditorFoldRegion(startLine: 4, endLine: 8),
        ]
        var state = EditorFoldState(regions: regions, foldedStartLines: [4])

        #expect(state.foldRegion(containingLine: 1) == regions[0])
        #expect(state.foldRegion(containingLine: 4) == regions[1])
        #expect(state.foldRegion(containingLine: 6) == regions[1])
        #expect(state.foldRegion(containingLine: 9) == regions[0])
        #expect(state.foldRegion(containingLine: 11) == nil)

        // Innermost unfolded region containing line 6 skips already-folded line 4 and returns line 1
        #expect(state.innermostUnfoldedRegion(containingLine: 6) == regions[0])

        // Shift folded lines when 2 lines inserted above line 4
        state.shiftFoldedLines(afterLine: 2, delta: 2)
        #expect(state.regions == [
            EditorFoldRegion(startLine: 1, endLine: 12),
            EditorFoldRegion(startLine: 6, endLine: 10),
        ])
        #expect(state.foldedStartLines == [6])
        #expect(state.hiddenLineRanges == [7...10])
        #expect(state.isLineHidden(7))
        #expect(!state.isLineHidden(5))

        let shiftedRegions = [
            EditorFoldRegion(startLine: 1, endLine: 12),
            EditorFoldRegion(startLine: 6, endLine: 10),
        ]
        let changed = state.reconcile(with: shiftedRegions)
        #expect(!changed)
        #expect(state.foldedStartLines == [6])
        #expect(state.hiddenLineRanges == [7...10])

        // Reconcile dropping invalid folded line
        let changedAgain = state.reconcile(with: [EditorFoldRegion(startLine: 1, endLine: 5)])
        #expect(changedAgain)
        #expect(state.foldedStartLines.isEmpty)
        #expect(state.hiddenLineRanges.isEmpty)
    }
}

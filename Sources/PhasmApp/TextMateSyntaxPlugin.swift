import AppKit
import Foundation
import PhasmCore
import ShikiCore
import STTextView

struct TextMateTokenSpan: Equatable, Sendable {
    let range: NSRange
    let kind: EditorSyntaxTokenKind
}

struct DiffHunkTokenStreams: Sendable {
    let oldLineTokens: [[TextMateTokenSpan]]
    let newLineTokens: [[TextMateTokenSpan]]
}

@MainActor
final class TextMateGrammarStore {
    static let shared = TextMateGrammarStore()
    static let maxTokenizeLineLength = 20_000
    static let tokenizeTimeLimitMs = 50

    private let registry: TextMateRegistry
    private var loadedResources: Set<String> = []

    private static let resourceBundle: Bundle = {
        if let bundledURL = Bundle.main.resourceURL?.appendingPathComponent("Phasm_PhasmApp.bundle"),
           let bundle = Bundle(url: bundledURL)
        {
            return bundle
        }
        return Bundle.module
    }()

    private init() {
        let emptyTheme = try! Theme.createFromRawTheme(nil)
        self.registry = TextMateRegistry(theme: emptyTheme)
    }

    func grammar(for language: EditorSyntaxLanguage) -> Grammar? {
        loadGrammarIfNeeded(resourceName: language.grammarResourceName)
        return registry.grammarForScopeName(language.scopeName)
    }

    func tokenizeLines(_ lines: [String], language: EditorSyntaxLanguage) -> [[TextMateTokenSpan]]? {
        guard let grammar = grammar(for: language) else { return nil }
        return tokenizeLines(lines, grammar: grammar)
    }

    func tokenizeHunk(_ hunk: GitDiffHunk, language: EditorSyntaxLanguage) -> DiffHunkTokenStreams? {
        guard let grammar = grammar(for: language) else { return nil }
        let streams = hunk.syntaxStreams()
        return DiffHunkTokenStreams(
            oldLineTokens: tokenizeLines(streams.oldLines, grammar: grammar),
            newLineTokens: tokenizeLines(streams.newLines, grammar: grammar)
        )
    }

    private func tokenizeLines(_ lines: [String], grammar: Grammar) -> [[TextMateTokenSpan]] {
        var state: StateStackImpl = INITIAL
        var result: [[TextMateTokenSpan]] = []
        result.reserveCapacity(lines.count)

        for line in lines {
            let utf16Length = line.utf16.count
            guard utf16Length > 0, utf16Length <= Self.maxTokenizeLineLength else {
                result.append([])
                continue
            }

            do {
                let tokenized = try grammar.tokenizeLine(
                    line,
                    previousState: state,
                    timeLimit: Self.tokenizeTimeLimitMs
                )
                state = tokenized.ruleStack

                var spans: [TextMateTokenSpan] = []
                spans.reserveCapacity(tokenized.tokens.count)
                for token in tokenized.tokens {
                    let tokenStart = min(max(0, token.startIndex), utf16Length)
                    let tokenEnd = min(max(tokenStart, token.endIndex), utf16Length)
                    let length = tokenEnd - tokenStart
                    guard length > 0 else { continue }

                    let kind = EditorSyntaxScopeMatcher.tokenKind(for: token.scopes)
                    guard kind != .plain else { continue }
                    spans.append(TextMateTokenSpan(range: NSRange(location: tokenStart, length: length), kind: kind))
                }
                result.append(spans)
            } catch {
                result.append([])
            }
        }

        return result
    }

    private func loadGrammarIfNeeded(resourceName: String) {
        guard !loadedResources.contains(resourceName) else { return }
        loadedResources.insert(resourceName)

        guard let url = Self.resourceBundle.url(
            forResource: resourceName,
            withExtension: "tmLanguage.json",
            subdirectory: "Resources/Grammars"
        ),
        let data = try? Data(contentsOf: url)
        else {
            return
        }

        if let registration = try? LanguageRegistration.decodePreservingKeyOrder(from: data) {
            registry.addGrammar(registration.rawGrammar)
            for embedded in registration.embeddedLangs ?? [] {
                loadGrammarIfNeeded(resourceName: embedded)
            }
            for embedded in registration.embeddedLangsLazy ?? [] {
                loadGrammarIfNeeded(resourceName: embedded)
            }
        } else if let rawGrammar = try? RawGrammar.decodePreservingKeyOrder(from: data) {
            registry.addGrammar(rawGrammar)
        }
    }
}

@MainActor
struct TextMateSyntaxPlugin: STPlugin {
    private let language: EditorSyntaxLanguage
    private let theme: EditorSyntaxTheme

    init(language: EditorSyntaxLanguage, theme: EditorSyntaxTheme) {
        self.language = language
        self.theme = theme
    }

    func makeCoordinator(context: CoordinatorContext) -> Coordinator {
        Coordinator(
            textView: context.textView,
            grammar: TextMateGrammarStore.shared.grammar(for: language),
            theme: theme
        )
    }

    func setUp(context: any Context) {
        let coordinator = context.coordinator
        coordinator.attach(to: context.textView)

        context.events.onDidChangeText { affectedRange, _ in
            coordinator.handleDidChangeText(affectedRange: affectedRange)
        }

        context.events.onDidLayoutViewport { visibleRange in
            coordinator.handleDidLayoutViewport(visibleRange: visibleRange)
        }

        coordinator.highlightInitialViewport()
    }

    func tearDown() {}

    @MainActor
    final class Coordinator {
        private struct LineSpec {
            let utf16Start: Int
            let utf16Length: Int
        }

        private struct CachedLine {
            var text: String?
            var utf16Start: Int
            var utf16Length: Int
            var tokens: [TextMateToken]?
            var endState: StateStackImpl?
        }

        private static var maxTokenizeLineLength: Int { TextMateGrammarStore.maxTokenizeLineLength }
        private static var tokenizeTimeLimitMs: Int { TextMateGrammarStore.tokenizeTimeLimitMs }

        private weak var textView: STTextView?
        private let grammar: Grammar?
        private let theme: EditorSyntaxTheme
        private var lines: [CachedLine] = []
        private var lastVisibleRange: NSTextRange?
        private var isApplyingAttributes = false

        init(textView: STTextView, grammar: Grammar?, theme: EditorSyntaxTheme) {
            self.textView = textView
            self.grammar = grammar
            self.theme = theme
        }

        func attach(to textView: STTextView) {
            self.textView = textView
        }

        func highlightInitialViewport() {
            guard let textView, grammar != nil else { return }
            let text = textView.text ?? ""
            let specs = Self.splitLines(of: text)
            lines = specs.map {
                CachedLine(text: nil, utf16Start: $0.utf16Start, utf16Length: $0.utf16Length, tokens: nil, endState: nil)
            }
            let visibleRange = textView.textLayoutManager.textViewportLayoutController.viewportRange
            lastVisibleRange = visibleRange
            applyHighlighting(in: visibleRange, text: text)
        }

        func handleDidChangeText(affectedRange: NSTextRange) {
            guard let textView, let grammar else { return }
            let text = textView.text ?? ""
            let nsString = text as NSString
            let newSpecs = Self.splitLines(of: text)

            let contentManager = textView.textContentManager
            let docStart = contentManager.documentRange.location
            let editStartOffset = max(0, contentManager.offset(from: docStart, to: affectedRange.location))
            let editEndOffset = max(editStartOffset, contentManager.offset(from: docStart, to: affectedRange.endLocation))

            let oldLines = lines
            let firstDirtyLine = Self.lineIndex(forUTF16Offset: editStartOffset, in: newSpecs)
            let minConvergeLine = Self.lineIndex(forUTF16Offset: editEndOffset, in: newSpecs)
            let lineDelta = newSpecs.count - oldLines.count

            var updatedLines: [CachedLine] = []
            updatedLines.reserveCapacity(newSpecs.count)

            let preservedCount = min(firstDirtyLine, oldLines.count)
            for idx in 0..<preservedCount {
                updatedLines.append(oldLines[idx])
            }
            for idx in preservedCount..<newSpecs.count {
                let spec = newSpecs[idx]
                updatedLines.append(
                    CachedLine(
                        text: nil,
                        utf16Start: spec.utf16Start,
                        utf16Length: spec.utf16Length,
                        tokens: nil,
                        endState: nil
                    )
                )
            }

            lines = updatedLines

            let visibleRange = textView.textLayoutManager.textViewportLayoutController.viewportRange ?? lastVisibleRange
            let visibleEndLine: Int
            if let visibleRange {
                let visibleEndOffset = max(0, contentManager.offset(from: docStart, to: visibleRange.endLocation))
                visibleEndLine = Self.lineIndex(forUTF16Offset: visibleEndOffset, in: newSpecs)
            } else {
                visibleEndLine = min(newSpecs.count - 1, firstDirtyLine + 120)
            }

            let targetEndLine = min(newSpecs.count - 1, max(visibleEndLine, minConvergeLine))
            if firstDirtyLine <= targetEndLine {
                var prevState: StateStackImpl = firstDirtyLine > 0 ? (lines[firstDirtyLine - 1].endState ?? INITIAL) : INITIAL
                if firstDirtyLine > 0 && lines[firstDirtyLine - 1].endState == nil {
                    ensureTokenized(through: firstDirtyLine - 1, nsString: nsString, grammar: grammar)
                    prevState = lines[firstDirtyLine - 1].endState ?? INITIAL
                }

                for idx in firstDirtyLine...targetEndLine {
                    let lineText = nsString.substring(
                        with: NSRange(location: lines[idx].utf16Start, length: lines[idx].utf16Length)
                    )
                    let (tokens, endState) = tokenizeLine(lineText, previousState: prevState, grammar: grammar)
                    lines[idx].text = lineText
                    lines[idx].tokens = tokens
                    lines[idx].endState = endState
                    prevState = endState

                    if idx >= minConvergeLine {
                        let oldIdx = idx - lineDelta
                        if oldIdx >= 0,
                           oldIdx < oldLines.count,
                           let oldEndState = oldLines[oldIdx].endState,
                           oldLines[oldIdx].text == lineText,
                           endState.equals(oldEndState)
                        {
                            for copyIdx in (idx + 1)..<lines.count {
                                let srcIdx = copyIdx - lineDelta
                                if srcIdx >= 0, srcIdx < oldLines.count {
                                    lines[copyIdx].text = oldLines[srcIdx].text
                                    lines[copyIdx].tokens = oldLines[srcIdx].tokens
                                    lines[copyIdx].endState = oldLines[srcIdx].endState
                                }
                            }
                            break
                        }
                    }
                }
            }

            applyHighlighting(in: visibleRange, text: text)
        }

        func handleDidLayoutViewport(visibleRange: NSTextRange?) {
            guard let textView, grammar != nil else { return }
            lastVisibleRange = visibleRange
            let text = textView.text ?? ""
            if lines.isEmpty && !text.isEmpty {
                let specs = Self.splitLines(of: text)
                lines = specs.map {
                    CachedLine(text: nil, utf16Start: $0.utf16Start, utf16Length: $0.utf16Length, tokens: nil, endState: nil)
                }
            }
            applyHighlighting(in: visibleRange, text: text)
        }

        private func ensureTokenized(through endLine: Int, nsString: NSString, grammar: Grammar) {
            guard !lines.isEmpty else { return }
            let clampedEnd = min(endLine, lines.count - 1)
            guard clampedEnd >= 0 else { return }

            var firstMissing: Int?
            for idx in 0...clampedEnd {
                if lines[idx].endState == nil {
                    firstMissing = idx
                    break
                }
            }
            guard let startIdx = firstMissing else { return }

            var prevState: StateStackImpl = startIdx > 0 ? (lines[startIdx - 1].endState ?? INITIAL) : INITIAL
            for idx in startIdx...clampedEnd {
                if lines[idx].endState != nil {
                    prevState = lines[idx].endState!
                    continue
                }
                let lineText = nsString.substring(
                    with: NSRange(location: lines[idx].utf16Start, length: lines[idx].utf16Length)
                )
                let (tokens, endState) = tokenizeLine(lineText, previousState: prevState, grammar: grammar)
                lines[idx].text = lineText
                lines[idx].tokens = tokens
                lines[idx].endState = endState
                prevState = endState
            }
        }

        private func tokenizeLine(
            _ lineText: String,
            previousState: StateStackImpl,
            grammar: Grammar
        ) -> ([TextMateToken], StateStackImpl) {
            if lineText.utf16.count > Self.maxTokenizeLineLength {
                return ([], previousState)
            }
            do {
                let result = try grammar.tokenizeLine(
                    lineText,
                    previousState: previousState,
                    timeLimit: Self.tokenizeTimeLimitMs
                )
                return (result.tokens, result.ruleStack)
            } catch {
                return ([], previousState)
            }
        }

        private func applyHighlighting(in visibleRange: NSTextRange?, text: String) {
            guard !isApplyingAttributes,
                  let textView,
                  let grammar,
                  !lines.isEmpty
            else {
                return
            }

            let contentManager = textView.textContentManager
            let layoutManager = textView.textLayoutManager
            let docRange = contentManager.documentRange
            guard !docRange.isEmpty else { return }

            let targetRange: NSTextRange
            if let visibleRange, let clamped = visibleRange.intersection(docRange), !clamped.isEmpty {
                targetRange = clamped
            } else if let viewport = layoutManager.textViewportLayoutController.viewportRange,
                      let clamped = viewport.intersection(docRange),
                      !clamped.isEmpty
            {
                targetRange = clamped
            } else {
                targetRange = docRange
            }

            let docStart = docRange.location
            let startOffset = max(0, contentManager.offset(from: docStart, to: targetRange.location))
            let endOffset = max(startOffset, contentManager.offset(from: docStart, to: targetRange.endLocation))

            let firstLine = Self.lineIndex(forUTF16Offset: startOffset, in: lines)
            let lastLine = Self.lineIndex(forUTF16Offset: endOffset, in: lines)
            guard firstLine <= lastLine else { return }

            let nsString = text as NSString
            ensureTokenized(through: lastLine, nsString: nsString, grammar: grammar)

            isApplyingAttributes = true
            defer { isApplyingAttributes = false }

            let clearStartOffset = lines[firstLine].utf16Start
            let clearEndOffset = lines[lastLine].utf16Start + lines[lastLine].utf16Length
            if let clearStart = contentManager.location(docStart, offsetBy: clearStartOffset),
               let clearEnd = contentManager.location(clearStart, offsetBy: max(0, clearEndOffset - clearStartOffset)),
               let clearRange = NSTextRange(location: clearStart, end: clearEnd),
               !clearRange.isEmpty
            {
                layoutManager.removeRenderingAttribute(.foregroundColor, for: clearRange)
                layoutManager.removeRenderingAttribute(.font, for: clearRange)
            }

            for lineIdx in firstLine...lastLine {
                let line = lines[lineIdx]
                guard let tokens = line.tokens, !tokens.isEmpty, line.utf16Length > 0 else { continue }

                for token in tokens {
                    let tokenStart = min(max(0, token.startIndex), line.utf16Length)
                    let tokenEnd = min(max(tokenStart, token.endIndex), line.utf16Length)
                    let length = tokenEnd - tokenStart
                    guard length > 0 else { continue }

                    let kind = EditorSyntaxScopeMatcher.tokenKind(for: token.scopes)
                    guard kind != .plain else { continue }

                    let style = theme.style(for: kind)
                    let docTokenStart = line.utf16Start + tokenStart
                    guard let startLoc = contentManager.location(docStart, offsetBy: docTokenStart),
                          let endLoc = contentManager.location(startLoc, offsetBy: length),
                          let tokenRange = NSTextRange(location: startLoc, end: endLoc)
                    else {
                        continue
                    }

                    layoutManager.addRenderingAttribute(.foregroundColor, value: style.color, for: tokenRange)
                    if style.isBold {
                        layoutManager.addRenderingAttribute(.font, value: theme.boldFont, for: tokenRange)
                    }
                }
            }

            textView.needsDisplay = true
        }

        private static func splitLines(of text: String) -> [LineSpec] {
            var specs: [LineSpec] = []
            specs.reserveCapacity(max(1, text.utf16.count / 40))

            var lineStart = 0
            var index = 0
            var prevUnit: UInt16 = 0
            for unit in text.utf16 {
                if unit == 0x000A {
                    let length = (index > lineStart && prevUnit == 0x000D)
                        ? (index - lineStart - 1)
                        : (index - lineStart)
                    specs.append(LineSpec(utf16Start: lineStart, utf16Length: length))
                    lineStart = index + 1
                }
                prevUnit = unit
                index += 1
            }

            let trailingLength = (index > lineStart && prevUnit == 0x000D)
                ? (index - lineStart - 1)
                : (index - lineStart)
            specs.append(LineSpec(utf16Start: lineStart, utf16Length: trailingLength))
            return specs
        }

        private static func lineIndex(forUTF16Offset offset: Int, in specs: [LineSpec]) -> Int {
            guard !specs.isEmpty else { return 0 }
            var low = 0
            var high = specs.count - 1
            while low < high {
                let mid = (low + high + 1) / 2
                if specs[mid].utf16Start <= offset {
                    low = mid
                } else {
                    high = mid - 1
                }
            }
            return low
        }

        private static func lineIndex(forUTF16Offset offset: Int, in cachedLines: [CachedLine]) -> Int {
            guard !cachedLines.isEmpty else { return 0 }
            var low = 0
            var high = cachedLines.count - 1
            while low < high {
                let mid = (low + high + 1) / 2
                if cachedLines[mid].utf16Start <= offset {
                    low = mid
                } else {
                    high = mid - 1
                }
            }
            return low
        }
    }
}

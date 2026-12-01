import AppKit
import Foundation
import os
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

struct TextMateLineSpec: Sendable {
    let utf16Start: Int
    let utf16Length: Int
}

struct TextMateCachedLine: Sendable {
    var text: String?
    var utf16Start: Int
    var utf16Length: Int
    var spans: [TextMateTokenSpan]?
    var endState: StateStackImpl?
}

final class TextMateGrammarStore: @unchecked Sendable {
    static let shared = TextMateGrammarStore()
    static let maxTokenizeLineLength = 20_000
    static let tokenizeTimeLimitMs = 50

    private let queue = DispatchQueue(label: "com.phasm.textmate.grammar-store", qos: .userInitiated)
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

    func tokenizeLines(_ lines: [String], language: EditorSyntaxLanguage) -> [[TextMateTokenSpan]]? {
        queue.sync {
            guard let grammar = grammarLocked(for: language) else { return nil }
            return tokenizeLinesLocked(lines, grammar: grammar, isCancelled: { false })
        }
    }

    func tokenizeHunk(_ hunk: GitDiffHunk, language: EditorSyntaxLanguage) -> DiffHunkTokenStreams? {
        queue.sync {
            guard let grammar = grammarLocked(for: language) else { return nil }
            return tokenizeHunkLocked(hunk, grammar: grammar, isCancelled: { false })
        }
    }

    func tokenizeHunksAsync(
        _ hunks: [GitDiffHunk],
        language: EditorSyntaxLanguage
    ) async -> [DiffHunkTokenStreams?] {
        await runOnQueue { [self] isCancelled in
            guard !isCancelled(), let grammar = grammarLocked(for: language) else {
                return Array(repeating: nil, count: hunks.count)
            }
            var results: [DiffHunkTokenStreams?] = []
            results.reserveCapacity(hunks.count)
            for hunk in hunks {
                if isCancelled() {
                    return Array(repeating: nil, count: hunks.count)
                }
                results.append(tokenizeHunkLocked(hunk, grammar: grammar, isCancelled: isCancelled))
            }
            return results
        }
    }

    func tokenizeInitialAsync(
        text: String,
        visibleEndOffset: Int?,
        language: EditorSyntaxLanguage
    ) async -> [TextMateCachedLine]? {
        await runOnQueue { [self] isCancelled in
            guard !isCancelled(), let grammar = grammarLocked(for: language) else { return nil }
            guard !isCancelled() else { return nil }

            let specs = Self.splitLines(of: text)
            var cachedLines = specs.map {
                TextMateCachedLine(
                    text: nil,
                    utf16Start: $0.utf16Start,
                    utf16Length: $0.utf16Length,
                    spans: nil,
                    endState: nil
                )
            }
            guard !cachedLines.isEmpty else { return cachedLines }

            let targetEndLine: Int
            if let visibleEndOffset {
                targetEndLine = Self.lineIndex(forUTF16Offset: visibleEndOffset, in: cachedLines)
            } else {
                targetEndLine = cachedLines.count - 1
            }

            ensureTokenizedLocked(
                &cachedLines,
                through: targetEndLine,
                nsString: text as NSString,
                grammar: grammar,
                isCancelled: isCancelled
            )
            return isCancelled() ? nil : cachedLines
        }
    }

    func tokenizeEditAsync(
        text: String,
        oldLines: [TextMateCachedLine],
        editStartOffset: Int,
        editEndOffset: Int,
        visibleEndOffset: Int?,
        language: EditorSyntaxLanguage
    ) async -> [TextMateCachedLine]? {
        await runOnQueue { [self] isCancelled in
            guard !isCancelled(), let grammar = grammarLocked(for: language) else { return nil }
            guard !isCancelled() else { return nil }

            let nsString = text as NSString
            let newSpecs = Self.splitLines(of: text)
            guard !newSpecs.isEmpty else { return [] }

            let firstDirtyLine = Self.lineIndex(forUTF16Offset: editStartOffset, in: newSpecs)
            let minConvergeLine = Self.lineIndex(forUTF16Offset: editEndOffset, in: newSpecs)
            let lineDelta = newSpecs.count - oldLines.count

            var updatedLines: [TextMateCachedLine] = []
            updatedLines.reserveCapacity(newSpecs.count)

            let preservedCount = min(firstDirtyLine, oldLines.count)
            for idx in 0..<preservedCount {
                updatedLines.append(oldLines[idx])
            }
            for idx in preservedCount..<newSpecs.count {
                let spec = newSpecs[idx]
                updatedLines.append(
                    TextMateCachedLine(
                        text: nil,
                        utf16Start: spec.utf16Start,
                        utf16Length: spec.utf16Length,
                        spans: nil,
                        endState: nil
                    )
                )
            }

            let visibleEndLine: Int
            if let visibleEndOffset {
                visibleEndLine = Self.lineIndex(forUTF16Offset: visibleEndOffset, in: newSpecs)
            } else {
                visibleEndLine = min(newSpecs.count - 1, firstDirtyLine + 120)
            }

            let targetEndLine = min(newSpecs.count - 1, max(visibleEndLine, minConvergeLine))
            if firstDirtyLine <= targetEndLine {
                if firstDirtyLine > 0 && updatedLines[firstDirtyLine - 1].endState == nil {
                    ensureTokenizedLocked(
                        &updatedLines,
                        through: firstDirtyLine - 1,
                        nsString: nsString,
                        grammar: grammar,
                        isCancelled: isCancelled
                    )
                    guard !isCancelled() else { return nil }
                }

                var prevState: StateStackImpl = firstDirtyLine > 0
                    ? (updatedLines[firstDirtyLine - 1].endState ?? INITIAL)
                    : INITIAL

                for idx in firstDirtyLine...targetEndLine {
                    if isCancelled() { return nil }
                    let lineText = nsString.substring(
                        with: NSRange(location: updatedLines[idx].utf16Start, length: updatedLines[idx].utf16Length)
                    )
                    let (spans, endState) = tokenizeLineLocked(lineText, previousState: prevState, grammar: grammar)
                    updatedLines[idx].text = lineText
                    updatedLines[idx].spans = spans
                    updatedLines[idx].endState = endState
                    prevState = endState

                    if idx >= minConvergeLine {
                        let oldIdx = idx - lineDelta
                        if oldIdx >= 0,
                           oldIdx < oldLines.count,
                           let oldEndState = oldLines[oldIdx].endState,
                           oldLines[oldIdx].text == lineText,
                           endState.equals(oldEndState)
                        {
                            for copyIdx in (idx + 1)..<updatedLines.count {
                                let srcIdx = copyIdx - lineDelta
                                if srcIdx >= 0, srcIdx < oldLines.count {
                                    updatedLines[copyIdx].text = oldLines[srcIdx].text
                                    updatedLines[copyIdx].spans = oldLines[srcIdx].spans
                                    updatedLines[copyIdx].endState = oldLines[srcIdx].endState
                                }
                            }
                            break
                        }
                    }
                }
            }

            return isCancelled() ? nil : updatedLines
        }
    }

    func ensureTokenizedAsync(
        lines: [TextMateCachedLine],
        through endLine: Int,
        text: String,
        language: EditorSyntaxLanguage
    ) async -> [TextMateCachedLine]? {
        await runOnQueue { [self] isCancelled in
            guard !isCancelled(), let grammar = grammarLocked(for: language) else { return nil }
            var updatedLines = lines
            ensureTokenizedLocked(
                &updatedLines,
                through: endLine,
                nsString: text as NSString,
                grammar: grammar,
                isCancelled: isCancelled
            )
            return isCancelled() ? nil : updatedLines
        }
    }

    private func runOnQueue<T: Sendable>(
        _ work: @escaping @Sendable (_ isCancelled: @Sendable () -> Bool) -> T
    ) async -> T {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async {
                    let result = work {
                        cancelled.withLock { $0 }
                    }
                    continuation.resume(returning: result)
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    private func grammarLocked(for language: EditorSyntaxLanguage) -> Grammar? {
        loadGrammarIfNeededLocked(resourceName: language.grammarResourceName)
        return registry.grammarForScopeName(language.scopeName)
    }

    private func tokenizeHunkLocked(
        _ hunk: GitDiffHunk,
        grammar: Grammar,
        isCancelled: () -> Bool
    ) -> DiffHunkTokenStreams? {
        let streams = hunk.syntaxStreams()
        guard let oldTokens = tokenizeLinesLocked(streams.oldLines, grammar: grammar, isCancelled: isCancelled),
              let newTokens = tokenizeLinesLocked(streams.newLines, grammar: grammar, isCancelled: isCancelled)
        else {
            return nil
        }
        return DiffHunkTokenStreams(oldLineTokens: oldTokens, newLineTokens: newTokens)
    }

    private func tokenizeLinesLocked(
        _ lines: [String],
        grammar: Grammar,
        isCancelled: () -> Bool
    ) -> [[TextMateTokenSpan]]? {
        var state: StateStackImpl = INITIAL
        var result: [[TextMateTokenSpan]] = []
        result.reserveCapacity(lines.count)

        for line in lines {
            if isCancelled() { return nil }
            let utf16Length = line.utf16.count
            guard utf16Length > 0, utf16Length <= Self.maxTokenizeLineLength else {
                result.append([])
                continue
            }

            let (spans, nextState) = tokenizeLineLocked(line, previousState: state, grammar: grammar)
            state = nextState
            result.append(spans)
        }

        return result
    }

    private func ensureTokenizedLocked(
        _ lines: inout [TextMateCachedLine],
        through endLine: Int,
        nsString: NSString,
        grammar: Grammar,
        isCancelled: () -> Bool
    ) {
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
            if isCancelled() { return }
            if let existingState = lines[idx].endState {
                prevState = existingState
                continue
            }
            let lineText = nsString.substring(
                with: NSRange(location: lines[idx].utf16Start, length: lines[idx].utf16Length)
            )
            let (spans, endState) = tokenizeLineLocked(lineText, previousState: prevState, grammar: grammar)
            lines[idx].text = lineText
            lines[idx].spans = spans
            lines[idx].endState = endState
            prevState = endState
        }
    }

    private func tokenizeLineLocked(
        _ lineText: String,
        previousState: StateStackImpl,
        grammar: Grammar
    ) -> ([TextMateTokenSpan], StateStackImpl) {
        let utf16Length = lineText.utf16.count
        guard utf16Length > 0, utf16Length <= Self.maxTokenizeLineLength else {
            return ([], previousState)
        }
        do {
            let tokenized = try grammar.tokenizeLine(
                lineText,
                previousState: previousState,
                timeLimit: Self.tokenizeTimeLimitMs
            )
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
            return (spans, tokenized.ruleStack)
        } catch {
            return ([], previousState)
        }
    }

    private func loadGrammarIfNeededLocked(resourceName: String) {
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
                loadGrammarIfNeededLocked(resourceName: embedded)
            }
            for embedded in registration.embeddedLangsLazy ?? [] {
                loadGrammarIfNeededLocked(resourceName: embedded)
            }
        } else if let rawGrammar = try? RawGrammar.decodePreservingKeyOrder(from: data) {
            registry.addGrammar(rawGrammar)
        }
    }

    static func splitLines(of text: String) -> [TextMateLineSpec] {
        var specs: [TextMateLineSpec] = []
        specs.reserveCapacity(max(1, text.utf16.count / 40))

        var lineStart = 0
        var index = 0
        var prevUnit: UInt16 = 0
        for unit in text.utf16 {
            if unit == 0x000A {
                let length = (index > lineStart && prevUnit == 0x000D)
                    ? (index - lineStart - 1)
                    : (index - lineStart)
                specs.append(TextMateLineSpec(utf16Start: lineStart, utf16Length: length))
                lineStart = index + 1
            }
            prevUnit = unit
            index += 1
        }

        let trailingLength = (index > lineStart && prevUnit == 0x000D)
            ? (index - lineStart - 1)
            : (index - lineStart)
        specs.append(TextMateLineSpec(utf16Start: lineStart, utf16Length: trailingLength))
        return specs
    }

    static func lineIndex(forUTF16Offset offset: Int, in specs: [TextMateLineSpec]) -> Int {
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

    static func lineIndex(forUTF16Offset offset: Int, in cachedLines: [TextMateCachedLine]) -> Int {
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
            language: language,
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
        private struct AppliedHighlight: Equatable {
            let textVersion: UInt64
            let generation: UInt64
            let firstLine: Int
            let lastLine: Int
        }

        private weak var textView: STTextView?
        private let language: EditorSyntaxLanguage
        private let theme: EditorSyntaxTheme
        private var lines: [TextMateCachedLine] = []
        private var linesTextVersion: UInt64 = 0
        private var textVersion: UInt64 = 0
        private var tokenizationGeneration: UInt64 = 0
        private var tokenizationTask: Task<Void, Never>?
        private var lastVisibleRange: NSTextRange?
        private var appliedHighlight: AppliedHighlight?
        private var isApplyingAttributes = false

        init(textView: STTextView, language: EditorSyntaxLanguage, theme: EditorSyntaxTheme) {
            self.textView = textView
            self.language = language
            self.theme = theme
        }

        func attach(to textView: STTextView) {
            self.textView = textView
        }

        func highlightInitialViewport() {
            guard let textView else { return }
            let text = textView.text ?? ""
            let visibleRange = textView.textLayoutManager.textViewportLayoutController.viewportRange
            lastVisibleRange = visibleRange

            textVersion &+= 1
            lines = []
            appliedHighlight = nil
            guard !text.isEmpty else {
                tokenizationTask?.cancel()
                tokenizationTask = nil
                linesTextVersion = textVersion
                return
            }

            scheduleInitialTokenization(for: textView, text: text, visibleRange: visibleRange)
        }

        func handleDidChangeText(affectedRange: NSTextRange) {
            guard let textView else { return }
            let text = textView.text ?? ""
            textVersion &+= 1
            appliedHighlight = nil
            let version = textVersion

            guard !text.isEmpty else {
                tokenizationTask?.cancel()
                tokenizationTask = nil
                lines = []
                linesTextVersion = version
                return
            }

            let contentManager = textView.textContentManager
            let docStart = contentManager.documentRange.location
            let editStartOffset = max(0, contentManager.offset(from: docStart, to: affectedRange.location))
            let editEndOffset = max(editStartOffset, contentManager.offset(from: docStart, to: affectedRange.endLocation))

            let visibleRange = textView.textLayoutManager.textViewportLayoutController.viewportRange ?? lastVisibleRange
            let visibleEndOffset = visibleRange.map {
                max(0, contentManager.offset(from: docStart, to: $0.endLocation))
            }

            let oldLines = linesTextVersion == version &- 1 ? lines : []
            let language = self.language
            tokenizationGeneration &+= 1
            let generation = tokenizationGeneration
            tokenizationTask?.cancel()

            tokenizationTask = Task { [weak self] in
                let updatedLines = await TextMateGrammarStore.shared.tokenizeEditAsync(
                    text: text,
                    oldLines: oldLines,
                    editStartOffset: editStartOffset,
                    editEndOffset: editEndOffset,
                    visibleEndOffset: visibleEndOffset,
                    language: language
                )
                guard let self else { return }
                self.finishTokenization(updatedLines, version: version, generation: generation)
            }
        }

        func handleDidLayoutViewport(visibleRange: NSTextRange?) {
            guard let textView else { return }
            lastVisibleRange = visibleRange
            let text = textView.text ?? ""
            guard !text.isEmpty else { return }

            if linesTextVersion != textVersion {
                if tokenizationTask == nil {
                    scheduleInitialTokenization(for: textView, text: text, visibleRange: visibleRange)
                }
                return
            }

            if lines.isEmpty {
                scheduleInitialTokenization(for: textView, text: text, visibleRange: visibleRange)
                return
            }

            guard let bounds = resolveVisibleLineBounds(in: visibleRange, textView: textView) else {
                return
            }

            if hasUntokenizedLine(through: bounds.lastLine) {
                scheduleEnsureTokenized(through: bounds.lastLine, text: text)
            } else {
                applyHighlighting(in: visibleRange, requestLayout: false)
            }
        }

        private func scheduleInitialTokenization(
            for textView: STTextView,
            text: String,
            visibleRange: NSTextRange?
        ) {
            let contentManager = textView.textContentManager
            let docRange = contentManager.documentRange
            let targetRange = resolveTargetRange(visibleRange: visibleRange, textView: textView, docRange: docRange)
            let visibleEndOffset = targetRange.map {
                max(0, contentManager.offset(from: docRange.location, to: $0.endLocation))
            }

            let version = textVersion
            let language = self.language
            tokenizationGeneration &+= 1
            let generation = tokenizationGeneration
            tokenizationTask?.cancel()

            tokenizationTask = Task { [weak self] in
                let updatedLines = await TextMateGrammarStore.shared.tokenizeInitialAsync(
                    text: text,
                    visibleEndOffset: visibleEndOffset,
                    language: language
                )
                guard let self else { return }
                self.finishTokenization(updatedLines, version: version, generation: generation)
            }
        }

        private func scheduleEnsureTokenized(through endLine: Int, text: String) {
            let version = textVersion
            let language = self.language
            let snapshot = lines
            tokenizationGeneration &+= 1
            let generation = tokenizationGeneration
            tokenizationTask?.cancel()

            tokenizationTask = Task { [weak self] in
                let updatedLines = await TextMateGrammarStore.shared.ensureTokenizedAsync(
                    lines: snapshot,
                    through: endLine,
                    text: text,
                    language: language
                )
                guard let self else { return }
                self.finishTokenization(updatedLines, version: version, generation: generation)
            }
        }

        private func finishTokenization(
            _ updatedLines: [TextMateCachedLine]?,
            version: UInt64,
            generation: UInt64
        ) {
            guard !Task.isCancelled,
                  textVersion == version,
                  tokenizationGeneration == generation
            else {
                return
            }
            tokenizationTask = nil
            guard let updatedLines else { return }

            lines = updatedLines
            linesTextVersion = version
            appliedHighlight = nil
            applyHighlighting(in: lastVisibleRange, requestLayout: true)

            if let textView,
               let bounds = resolveVisibleLineBounds(in: lastVisibleRange, textView: textView),
               hasUntokenizedLine(through: bounds.lastLine)
            {
                scheduleEnsureTokenized(through: bounds.lastLine, text: textView.text ?? "")
            }
        }

        private func hasUntokenizedLine(through endLine: Int) -> Bool {
            guard !lines.isEmpty else { return false }
            let clampedEnd = min(endLine, lines.count - 1)
            guard clampedEnd >= 0 else { return false }
            for idx in 0...clampedEnd where lines[idx].endState == nil {
                return true
            }
            return false
        }

        private func resolveTargetRange(
            visibleRange: NSTextRange?,
            textView: STTextView,
            docRange: NSTextRange
        ) -> NSTextRange? {
            guard !docRange.isEmpty else { return nil }
            if let visibleRange, let clamped = visibleRange.intersection(docRange), !clamped.isEmpty {
                return clamped
            }
            if let viewport = textView.textLayoutManager.textViewportLayoutController.viewportRange,
               let clamped = viewport.intersection(docRange),
               !clamped.isEmpty
            {
                return clamped
            }
            return docRange
        }

        private func resolveVisibleLineBounds(
            in visibleRange: NSTextRange?,
            textView: STTextView
        ) -> (firstLine: Int, lastLine: Int)? {
            guard !lines.isEmpty else { return nil }
            let contentManager = textView.textContentManager
            let docRange = contentManager.documentRange
            guard let targetRange = resolveTargetRange(visibleRange: visibleRange, textView: textView, docRange: docRange) else {
                return nil
            }
            let docStart = docRange.location
            let startOffset = max(0, contentManager.offset(from: docStart, to: targetRange.location))
            let endOffset = max(startOffset, contentManager.offset(from: docStart, to: targetRange.endLocation))
            let firstLine = TextMateGrammarStore.lineIndex(forUTF16Offset: startOffset, in: lines)
            let lastLine = TextMateGrammarStore.lineIndex(forUTF16Offset: endOffset, in: lines)
            guard firstLine <= lastLine else { return nil }
            return (firstLine, lastLine)
        }

        private func applyHighlighting(in visibleRange: NSTextRange?, requestLayout: Bool) {
            guard !isApplyingAttributes,
                  let textView,
                  !lines.isEmpty,
                  linesTextVersion == textVersion,
                  let bounds = resolveVisibleLineBounds(in: visibleRange, textView: textView)
            else {
                return
            }

            let firstLine = bounds.firstLine
            let lastLine = bounds.lastLine
            if let applied = appliedHighlight,
               applied.textVersion == textVersion,
               applied.generation == tokenizationGeneration,
               applied.firstLine <= firstLine,
               applied.lastLine >= lastLine
            {
                return
            }

            let contentManager = textView.textContentManager
            let layoutManager = textView.textLayoutManager
            let docStart = contentManager.documentRange.location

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
                guard let spans = line.spans, !spans.isEmpty, line.utf16Length > 0 else { continue }

                for span in spans {
                    let style = theme.style(for: span.kind)
                    let docTokenStart = line.utf16Start + span.range.location
                    guard let startLoc = contentManager.location(docStart, offsetBy: docTokenStart),
                          let endLoc = contentManager.location(startLoc, offsetBy: span.range.length),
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

            appliedHighlight = AppliedHighlight(
                textVersion: textVersion,
                generation: tokenizationGeneration,
                firstLine: firstLine,
                lastLine: lastLine
            )
            if requestLayout {
                textView.needsLayout = true
            }
        }
    }
}

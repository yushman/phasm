import Foundation

public enum EditorRawDiskContent: Equatable, Sendable {
    case imageData(Data, byteCount: Int)
    case binary(byteCount: Int)
    case text(String, byteCount: Int)

    public var byteCount: Int {
        switch self {
        case .imageData(_, let count), .binary(let count), .text(_, let count):
            count
        }
    }
}

public enum EditorBannerState: Equatable, Sendable {
    case hidden
    case externalChange
    case largeFile(byteCount: Int)
}

public struct EditorBlameContext: Equatable, Sendable {
    public let fileURL: URL
    public let line: Int
    public let content: String
    public let caretOffset: Int

    public init(fileURL: URL, line: Int, content: String, caretOffset: Int) {
        self.fileURL = fileURL
        self.line = line
        self.content = content
        self.caretOffset = caretOffset
    }
}

public struct EditorReplaceAllOutcome: Equatable, Sendable {
    public let edit: EditorEdit
    public let count: Int

    public init(edit: EditorEdit, count: Int) {
        self.edit = edit
        self.count = count
    }
}

public struct EditorFindSearchOutcome: Equatable, Sendable {
    public let matches: [NSRange]
    public let activeIndex: Int?
    public let regexError: String?
    public let activeRange: NSRange?
    public let didUnfold: Bool

    public init(
        matches: [NSRange],
        activeIndex: Int?,
        regexError: String?,
        activeRange: NSRange?,
        didUnfold: Bool
    ) {
        self.matches = matches
        self.activeIndex = activeIndex
        self.regexError = regexError
        self.activeRange = activeRange
        self.didUnfold = didUnfold
    }
}

public struct EditorFoldingRecomputeOutcome: Sendable {
    public let lineIndex: EditorLineIndex
    public let foldState: EditorFoldState
    public let hiddenLinesChanged: Bool

    public init(lineIndex: EditorLineIndex, foldState: EditorFoldState, hiddenLinesChanged: Bool) {
        self.lineIndex = lineIndex
        self.foldState = foldState
        self.hiddenLinesChanged = hiddenLinesChanged
    }
}

public enum EditorCursorEscapeAction: Equatable, Sendable {
    case keep(index: Int)
    case moveTo(utf16Offset: Int)
}

public enum EditorNextOccurrenceTransition: Equatable, Sendable {
    case selectWord(NSRange)
    case addOccurrence(range: NSRange, didUnfold: Bool)
}

public struct EditorVerticalCursorTransition: Equatable, Sendable {
    public let targetOffset: Int
    public let didUnfold: Bool

    public init(targetOffset: Int, didUnfold: Bool) {
        self.targetOffset = targetOffset
        self.didUnfold = didUnfold
    }
}

@MainActor
public final class EditorDocumentSession {
    public static let eagerLineIndexByteLimit = 512_000

    public var fileURL: URL?
    public var displayKind: FileDisplayKind = .text
    public var isMarkdownPreviewActive = false
    public var manualLanguageOverride: EditorLanguageInfo?
    public var hasLoadedInitialContent = false
    public var isLoadingContent = false
    public var pendingNavigation: (line: Int, column: Int?)?
    public var lastAppliedNavigation: (line: Int?, column: Int?) = (nil, nil)

    public var tabWidth = 4
    public var largeFileThresholdBytes = 1_048_576
    public var byteCount = 0
    public var hasExternalUpdate = false
    public var cursorPosition: (line: Int, column: Int) = (1, 1)

    public var lineIndex = EditorLineIndex(text: "")
    public var foldState = EditorFoldState()
    public var pendingFoldLayoutRefreshAfterEdit = false
    public private(set) var documentEditGeneration: UInt64 = 0

    public private(set) var findMatches: [NSRange] = []
    public var activeFindMatchIndex: Int?
    public private(set) var findRegexError: String?

    public var preferredVerticalCursorColumn: Int?
    public var isAdjustingVerticalCursors = false

    private var pendingLineIndexEdits: [(range: NSRange, replacement: String)] = []
    nonisolated(unsafe) private var foldingTask: Task<Void, Never>?
    private var foldingGeneration: UInt64 = 0
    nonisolated(unsafe) private var findSearchTask: Task<Void, Never>?
    private var findSearchGeneration: UInt64 = 0
    nonisolated(unsafe) private var replaceAllTask: Task<Void, Never>?
    private var replaceAllGeneration: UInt64 = 0

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL?.standardizedFileURL
    }

    deinit {
        findSearchTask?.cancel()
        replaceAllTask?.cancel()
        foldingTask?.cancel()
    }

    public var isEditableTextDocument: Bool {
        displayKind == .text
    }

    public var isMarkdownDocument: Bool {
        isEditableTextDocument && (fileURL.map(MarkdownRenderer.isMarkdownFile) ?? false)
    }

    public var isMermaidDocument: Bool {
        isEditableTextDocument && (fileURL.map(MarkdownRenderer.isMermaidFile) ?? false)
    }

    public var supportsDocumentPreview: Bool {
        isMarkdownDocument || isMermaidDocument
    }

    public var isHTMLDocument: Bool {
        isEditableTextDocument && (fileURL.map(MarkdownRenderer.isHTMLFile) ?? false)
    }

    public var isScratchDocument: Bool {
        fileURL.map { ScratchFileStore.isScratchFile($0) } ?? false
    }

    public var isShowingMarkdownPreview: Bool {
        isMarkdownPreviewActive && supportsDocumentPreview
    }

    public var isLargeFile: Bool {
        byteCount > largeFileThresholdBytes
    }

    public var activeFindMatchRange: NSRange? {
        guard let index = activeFindMatchIndex, findMatches.indices.contains(index) else {
            return nil
        }
        return findMatches[index]
    }

    public func isLargeFile(byteCount: Int) -> Bool {
        byteCount > largeFileThresholdBytes
    }

    public func shouldBuildLineIndexEagerly(byteCount: Int? = nil) -> Bool {
        (byteCount ?? self.byteCount) <= Self.eagerLineIndexByteLimit
    }

    public func bannerState(byteCount: Int? = nil, hasExternalUpdate: Bool? = nil) -> EditorBannerState {
        let external = hasExternalUpdate ?? self.hasExternalUpdate
        let size = byteCount ?? self.byteCount
        if external {
            return .externalChange
        }
        if size > largeFileThresholdBytes {
            return .largeFile(byteCount: size)
        }
        return .hidden
    }

    public func effectiveLanguageInfo(text: String) -> EditorLanguageInfo {
        if let manualLanguageOverride {
            return manualLanguageOverride
        }
        if let fileURL {
            let firstLine = EditorLanguageInfo.firstLine(of: text)
            return EditorLanguageInfo.detect(for: fileURL, firstLine: firstLine)
        }
        return .plainText
    }

    public nonisolated static func loadRawContentFromDisk(at url: URL) -> EditorRawDiskContent {
        let fileSize = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        switch FileContentClassifier.classifyFile(at: url) {
        case .image:
            if let data = try? Data(contentsOf: url) {
                return .imageData(data, byteCount: fileSize ?? data.count)
            }
            return .binary(byteCount: fileSize ?? 0)
        case .binary:
            return .binary(byteCount: fileSize ?? 0)
        case .text:
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            return .text(text, byteCount: fileSize ?? text.utf8.count)
        }
    }

    public nonisolated static func utf16Location(forLine line: Int, column: Int, in text: String) -> Int {
        EditorSearch.utf16Location(forLine: line, column: column, in: text)
    }

    public func bumpDocumentEditGeneration() {
        documentEditGeneration &+= 1
    }

    public func prepareForProgrammaticTextChange() {
        pendingLineIndexEdits.removeAll(keepingCapacity: true)
        documentEditGeneration &+= 1
    }

    public func prepareForContentReload() {
        cancelFindOperations(clearState: false)
        documentEditGeneration &+= 1
        resetFoldingState()
    }

    public func buildEagerLineIndexIfEligible(text: String) -> EditorLineIndex? {
        guard shouldBuildLineIndexEagerly(byteCount: byteCount) else { return nil }
        let idx = EditorLineIndex(text: text)
        lineIndex = idx
        return idx
    }

    public func lineAndColumn(
        forUTF16Location rawLocation: Int,
        documentUTF16Length: Int,
        textProvider: () -> String
    ) -> (line: Int, column: Int) {
        let location = rawLocation == NSNotFound ? 0 : max(0, min(rawLocation, documentUTF16Length))
        if lineIndex.totalUTF16Length == documentUTF16Length {
            return lineIndex.lineAndColumn(forUTF16Offset: location)
        }
        let text = textProvider()
        let utf16 = text.utf16
        let clamped = min(location, utf16.count)
        var line = 1
        var lastNewlineOffset = -1
        var offset = 0
        for unit in utf16 {
            if offset >= clamped {
                break
            }
            if unit == 0x0A {
                line += 1
                lastNewlineOffset = offset
            }
            offset += 1
        }
        return (line, clamped - lastNewlineOffset)
    }

    public func currentSelectionReference(
        text: String,
        selectedRange: NSRange,
        workspaceRoot: URL?
    ) -> String? {
        guard isEditableTextDocument, let fileURL else { return nil }
        let safeRange = selectedRange.location == NSNotFound ? NSRange(location: 0, length: 0) : selectedRange
        return InlineReviewFormatter.formatEditorReference(
            fileURL: fileURL,
            workspaceRoot: workspaceRoot,
            utf16Range: safeRange,
            in: text
        )
    }

    public func currentActionContext(
        text: String,
        selectedRange: NSRange,
        workspaceRoot: URL?,
        socketPath: String?
    ) -> PluginActionContextData {
        guard isEditableTextDocument else {
            return PluginActionContextData(
                workspaceRoot: workspaceRoot,
                fileURL: fileURL,
                line: nil,
                selection: nil,
                socketPath: socketPath
            )
        }
        let nsText = text as NSString
        let safeRange = selectedRange.location == NSNotFound ? NSRange(location: 0, length: 0) : selectedRange
        let clampedStart = max(0, min(safeRange.location, nsText.length))
        let clampedLength = max(0, min(safeRange.length, nsText.length - clampedStart))
        let clampedRange = NSRange(location: clampedStart, length: clampedLength)

        let lineRange = InlineReviewFormatter.lineRange(for: clampedRange, in: text)
        let selectionText = clampedRange.length > 0 ? nsText.substring(with: clampedRange) : nil

        return PluginActionContextData(
            workspaceRoot: workspaceRoot,
            fileURL: fileURL,
            line: lineRange.lowerBound,
            selection: selectionText,
            socketPath: socketPath
        )
    }

    public func blameContext(text: String, selectedRange: NSRange) -> EditorBlameContext? {
        guard isEditableTextDocument, let fileURL else { return nil }
        let location = selectedRange.location == NSNotFound ? 0 : selectedRange.location
        let length = selectedRange.location == NSNotFound ? 0 : selectedRange.length
        let line = InlineReviewFormatter.lineRange(
            for: NSRange(location: location, length: length),
            in: text
        ).lowerBound
        return EditorBlameContext(
            fileURL: fileURL,
            line: line,
            content: text,
            caretOffset: min(max(0, location), text.utf16.count)
        )
    }

    public func matchingBracketLocations(
        in text: String,
        selectedRange: NSRange,
        selectionCount: Int,
        isFindBarOpen: Bool
    ) -> [Int] {
        guard !isFindBarOpen,
              byteCount <= largeFileThresholdBytes,
              selectionCount <= 1,
              selectedRange.location != NSNotFound,
              selectedRange.length == 0,
              let match = EditorEditing.findMatchingBracket(in: text, caretLocation: selectedRange.location)
        else {
            return []
        }
        return [match.openLocation, match.closeLocation]
    }

    // MARK: - Folding

    public func resetFoldingState() {
        foldingTask?.cancel()
        foldingTask = nil
        foldingGeneration &+= 1
        pendingLineIndexEdits.removeAll(keepingCapacity: true)
        lineIndex = EditorLineIndex(text: "")
        foldState = EditorFoldState()
    }

    public func recordPendingEdit(range: NSRange, replacement: String) -> Bool {
        pendingLineIndexEdits.append((range: range, replacement: replacement))
        guard !foldState.foldedStartLines.isEmpty else { return false }

        let startLine = lineIndex.lineNumber(forUTF16Offset: range.location)
        let endOffset = range.length > 0 ? max(range.location, NSMaxRange(range) - 1) : range.location
        let endLine = lineIndex.lineNumber(forUTF16Offset: endOffset)

        let unfolded = foldState.unfoldIntersecting(utf16Range: range, in: lineIndex)

        let removedNewlines = max(0, endLine - startLine)
        let utf8 = Array(replacement.utf8)
        var addedNewlines = 0
        var idx = 0
        while idx < utf8.count {
            let byte = utf8[idx]
            if byte == 0x0A {
                addedNewlines += 1
            } else if byte == 0x0D {
                if idx + 1 == utf8.count || utf8[idx + 1] != 0x0A {
                    addedNewlines += 1
                }
            }
            idx += 1
        }
        let lineDelta = addedNewlines - removedNewlines
        if lineDelta != 0 {
            foldState.shiftFoldedLines(afterLine: endLine, delta: lineDelta)
        }

        if unfolded || lineDelta != 0 {
            pendingFoldLayoutRefreshAfterEdit = true
            return true
        }
        return false
    }

    public func applyPendingEditsAfterTextChange(
        currentUTF16Length: Int,
        fullTextProvider: () -> String,
        isProgrammaticEdit: Bool
    ) -> EditorLineIndex? {
        documentEditGeneration &+= 1
        guard !isProgrammaticEdit else {
            pendingLineIndexEdits.removeAll(keepingCapacity: true)
            return nil
        }

        let edits = pendingLineIndexEdits
        pendingLineIndexEdits.removeAll(keepingCapacity: true)
        var updatedIndex = lineIndex
        let appliedAll =
            !edits.isEmpty
            && edits.allSatisfy {
                updatedIndex.applyEdit(utf16Range: $0.range, replacement: $0.replacement)
            }
        if appliedAll, updatedIndex.totalUTF16Length == currentUTF16Length {
            lineIndex = updatedIndex
            return updatedIndex
        }
        if currentUTF16Length <= Self.eagerLineIndexByteLimit {
            let rebuilt = EditorLineIndex(text: fullTextProvider())
            lineIndex = rebuilt
            return rebuilt
        }
        return nil
    }

    public func scheduleFoldingRecompute(
        debounceNanoseconds: UInt64,
        existingLineIndex: EditorLineIndex? = nil,
        textProvider: @escaping @MainActor () -> String,
        onComplete: @escaping @MainActor (EditorFoldingRecomputeOutcome) -> Void
    ) {
        guard isEditableTextDocument else { return }
        foldingTask?.cancel()
        foldingTask = nil
        foldingGeneration &+= 1
        let generation = foldingGeneration

        foldingTask = Task { [weak self] in
            if debounceNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: debounceNanoseconds)
            }
            guard !Task.isCancelled,
                  let self,
                  self.foldingGeneration == generation,
                  self.isEditableTextDocument
            else { return }
            let text = textProvider()
            let currentTabWidth = self.tabWidth
            let largeThreshold = self.largeFileThresholdBytes
            let reusableIndex = (existingLineIndex?.totalUTF16Length == text.utf16.count) ? existingLineIndex : nil
            let computed = await Task.detached(priority: .userInitiated) { () -> (EditorLineIndex, [EditorFoldRegion]) in
                let idx = reusableIndex ?? EditorLineIndex(text: text)
                if text.utf8.count > largeThreshold {
                    return (idx, [])
                }
                let regions = EditorFolding.computeFoldRegions(in: text, tabWidth: currentTabWidth)
                return (idx, regions)
            }.value
            guard !Task.isCancelled,
                  self.foldingGeneration == generation,
                  self.isEditableTextDocument
            else { return }
            self.foldingTask = nil

            let (newIndex, newRegions) = computed
            self.lineIndex = newIndex
            let hiddenChanged = self.foldState.reconcile(with: newRegions)
            onComplete(
                EditorFoldingRecomputeOutcome(
                    lineIndex: newIndex,
                    foldState: self.foldState,
                    hiddenLinesChanged: hiddenChanged
                )
            )
        }
    }

    public func waitForFoldingRecompute() async {
        await foldingTask?.value
    }

    public func escapedCursorActions(
        for selectionRanges: [NSRange?],
        in text: String
    ) -> (didMove: Bool, actions: [EditorCursorEscapeAction]) {
        guard !foldState.hiddenLineRanges.isEmpty else {
            return (false, [])
        }
        var didMove = false
        var seenOffsets: Set<Int> = []
        var actions: [EditorCursorEscapeAction] = []
        actions.reserveCapacity(selectionRanges.count)

        for (index, maybeRange) in selectionRanges.enumerated() {
            guard let nsRange = maybeRange, nsRange.location != NSNotFound else {
                actions.append(.keep(index: index))
                continue
            }
            let startLine = lineIndex.lineNumber(forUTF16Offset: nsRange.location)
            let endOffset = nsRange.length > 0 ? max(nsRange.location, NSMaxRange(nsRange) - 1) : nsRange.location
            let endLine = lineIndex.lineNumber(forUTF16Offset: endOffset)

            if foldState.isLineHidden(startLine) || foldState.isLineHidden(endLine) {
                let anchorLine = foldState.isLineHidden(startLine) ? startLine : endLine
                let targetLine = foldState.outermostFoldedRegion(hidingLine: anchorLine)?.startLine ?? anchorLine
                let targetOffset = lineIndex.contentEndUTF16Offset(forLine: targetLine, in: text)
                didMove = true
                if seenOffsets.insert(targetOffset).inserted {
                    actions.append(.moveTo(utf16Offset: targetOffset))
                }
            } else {
                if nsRange.length == 0 {
                    seenOffsets.insert(nsRange.location)
                }
                actions.append(.keep(index: index))
            }
        }

        return (didMove, actions)
    }

    // MARK: - Find & Replace

    public func cancelFindOperations(clearState: Bool) {
        findSearchTask?.cancel()
        findSearchTask = nil
        findSearchGeneration &+= 1
        replaceAllTask?.cancel()
        replaceAllTask = nil
        replaceAllGeneration &+= 1
        if clearState {
            findMatches = []
            activeFindMatchIndex = nil
            findRegexError = nil
        }
    }

    public func stepFindNext(fallbackOffset: Int) -> NSRange? {
        guard !findMatches.isEmpty else { return nil }
        if let current = activeFindMatchIndex {
            activeFindMatchIndex = (current + 1) % findMatches.count
        } else {
            let safeOffset = fallbackOffset == NSNotFound ? 0 : fallbackOffset
            activeFindMatchIndex = EditorSearch.nextMatchIndex(in: findMatches, fromOffset: safeOffset)
        }
        return activeFindMatchRange
    }

    public func stepFindPrevious(fallbackOffset: Int) -> NSRange? {
        guard !findMatches.isEmpty else { return nil }
        if let current = activeFindMatchIndex {
            activeFindMatchIndex = (current - 1 + findMatches.count) % findMatches.count
        } else {
            let safeOffset = fallbackOffset == NSNotFound ? 0 : fallbackOffset
            activeFindMatchIndex = EditorSearch.previousMatchIndex(in: findMatches, beforeOffset: safeOffset)
        }
        return activeFindMatchRange
    }

    public func highlightMatchSlice(for visibleRange: NSRange, maxHighlighted: Int = 500) -> Range<Int> {
        let rawSlice = EditorSearch.matchIndexRange(in: findMatches, intersecting: visibleRange)
        if rawSlice.count <= maxHighlighted {
            return rawSlice
        }
        if let active = activeFindMatchIndex, rawSlice.contains(active) {
            let half = maxHighlighted / 2
            let start = max(rawSlice.lowerBound, min(active - half, rawSlice.upperBound - maxHighlighted))
            return start..<(start + maxHighlighted)
        }
        return rawSlice.lowerBound..<(rawSlice.lowerBound + maxHighlighted)
    }

    public func scheduleFindSearch(
        initialQueryIsEmpty: Bool,
        anchorOffset: Int,
        preferPreviousMatch: Bool = false,
        debounceNanoseconds: UInt64,
        shouldContinue: @escaping @MainActor () -> Bool = { true },
        inputProvider: @escaping @MainActor () -> (query: String, options: EditorSearchOptions, text: String),
        onEmptyQuery: @escaping @MainActor () -> Void,
        onComplete: @escaping @MainActor (EditorFindSearchOutcome) -> Void
    ) {
        findSearchTask?.cancel()
        findSearchTask = nil
        findSearchGeneration &+= 1
        let generation = findSearchGeneration

        if initialQueryIsEmpty {
            findMatches = []
            activeFindMatchIndex = nil
            findRegexError = nil
            onEmptyQuery()
            return
        }

        let safeAnchor = anchorOffset == NSNotFound ? 0 : max(0, anchorOffset)

        findSearchTask = Task { [weak self] in
            if debounceNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: debounceNanoseconds)
            }
            guard !Task.isCancelled,
                  let self,
                  self.findSearchGeneration == generation,
                  shouldContinue()
            else { return }
            let input = inputProvider()
            guard !input.query.isEmpty else { return }
            let query = input.query
            let options = input.options
            let text = input.text
            let result = await Task.detached(priority: .userInitiated) {
                EditorSearch.findMatches(query: query, in: text, options: options)
            }.value
            guard !Task.isCancelled,
                  self.findSearchGeneration == generation,
                  shouldContinue()
            else { return }
            self.findSearchTask = nil

            self.findMatches = result.matches
            self.findRegexError = result.regexError
            if preferPreviousMatch {
                self.activeFindMatchIndex = EditorSearch.previousMatchIndex(in: self.findMatches, beforeOffset: safeAnchor)
            } else {
                self.activeFindMatchIndex = EditorSearch.nextMatchIndex(in: self.findMatches, fromOffset: safeAnchor)
            }

            var activeRange: NSRange?
            var didUnfold = false
            if let index = self.activeFindMatchIndex, self.findMatches.indices.contains(index) {
                let matchRange = self.findMatches[index]
                activeRange = matchRange
                didUnfold = self.foldState.unfoldIntersecting(utf16Range: matchRange, in: self.lineIndex)
            }

            onComplete(
                EditorFindSearchOutcome(
                    matches: self.findMatches,
                    activeIndex: self.activeFindMatchIndex,
                    regexError: self.findRegexError,
                    activeRange: activeRange,
                    didUnfold: didUnfold
                )
            )
        }
    }

    public func waitForFindSearch() async {
        await findSearchTask?.value
    }

    public func replaceCurrentMatchEdit(
        in text: String,
        query: String,
        replacement: String,
        options: EditorSearchOptions
    ) -> EditorEdit? {
        guard isEditableTextDocument,
              let index = activeFindMatchIndex,
              findMatches.indices.contains(index)
        else { return nil }

        let matchRange = findMatches[index]
        guard let edit = EditorSearch.replaceMatch(
            at: matchRange,
            with: replacement,
            in: text,
            query: query,
            options: options
        ) else { return nil }

        activeFindMatchIndex = nil
        return edit
    }

    public func scheduleReplaceAll(
        query: String,
        replacement: String,
        options: EditorSearchOptions,
        snapshotText: String,
        canApply: @escaping @MainActor (String) -> Bool,
        onComplete: @escaping @MainActor (EditorReplaceAllOutcome) -> Void
    ) {
        guard isEditableTextDocument, !query.isEmpty else { return }
        let expectedEditGeneration = documentEditGeneration

        replaceAllTask?.cancel()
        replaceAllTask = nil
        replaceAllGeneration &+= 1
        let generation = replaceAllGeneration

        replaceAllTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                EditorSearch.replaceAll(
                    query: query,
                    with: replacement,
                    in: snapshotText,
                    options: options
                )
            }.value
            guard let self,
                  !Task.isCancelled,
                  self.replaceAllGeneration == generation,
                  self.documentEditGeneration == expectedEditGeneration,
                  self.isEditableTextDocument,
                  canApply(snapshotText)
            else { return }
            self.replaceAllTask = nil
            guard let result else { return }
            self.activeFindMatchIndex = nil
            onComplete(EditorReplaceAllOutcome(edit: result.edit, count: result.count))
        }
    }

    public func waitForReplaceAll() async {
        await replaceAllTask?.value
    }

    // MARK: - Multi-Cursor Helpers

    public func clearPreferredVerticalCursorColumnIfNeeded() {
        if !isAdjustingVerticalCursors {
            preferredVerticalCursorColumn = nil
        }
    }

    public func nextOccurrenceTransition(
        in text: String,
        existingRanges: [NSRange],
        fallbackRange: NSRange
    ) -> EditorNextOccurrenceTransition? {
        let nsText = text as NSString
        guard nsText.length > 0 else { return nil }

        let validRanges = existingRanges.filter { $0.location != NSNotFound }
        let primaryRange = validRanges.first ?? fallbackRange
        guard primaryRange.location != NSNotFound else { return nil }

        if primaryRange.length == 0 {
            guard let wordRange = EditorMultiCursor.wordRange(at: primaryRange.location, in: text) else {
                return nil
            }
            return .selectWord(wordRange)
        }

        guard NSMaxRange(primaryRange) <= nsText.length else { return nil }
        let query = nsText.substring(with: primaryRange)
        let anchorEnd = validRanges.last.map { NSMaxRange($0) } ?? NSMaxRange(primaryRange)
        guard let nextRange = EditorMultiCursor.nextOccurrenceRange(
            of: query,
            in: text,
            existingRanges: validRanges,
            after: anchorEnd
        ) else {
            return nil
        }

        let didUnfold = foldState.unfoldIntersecting(utf16Range: nextRange, in: lineIndex)
        return .addOccurrence(range: nextRange, didUnfold: didUnfold)
    }

    public func verticalCursorTransition(
        direction: LineMoveDirection,
        existingOffsets: [Int],
        in text: String
    ) -> EditorVerticalCursorTransition? {
        guard !existingOffsets.isEmpty else { return nil }
        let nsText = text as NSString
        let anchorOffset = (direction == .up) ? existingOffsets.min()! : existingOffsets.max()!
        let preferredCol: Int
        if let existingPreferred = preferredVerticalCursorColumn {
            preferredCol = existingPreferred
        } else {
            let clamped = min(max(0, anchorOffset), nsText.length)
            let lineStart: Int
            if nsText.length == 0 {
                lineStart = 0
            } else if clamped >= nsText.length, nsText.character(at: nsText.length - 1) == 0x0A {
                lineStart = nsText.length
            } else {
                lineStart = nsText.lineRange(for: NSRange(location: min(clamped, nsText.length - 1), length: 0)).location
            }
            preferredCol = clamped - lineStart
            preferredVerticalCursorColumn = preferredCol
        }

        guard let targetOffset = EditorMultiCursor.verticalCursorOffset(
            from: anchorOffset,
            direction: direction,
            in: text,
            preferredColumn: preferredCol
        ),
              !existingOffsets.contains(targetOffset)
        else {
            return nil
        }

        let targetLine = lineIndex.lineNumber(forUTF16Offset: targetOffset)
        let didUnfold = foldState.isLineHidden(targetLine) && foldState.unfoldContaining(line: targetLine)
        return EditorVerticalCursorTransition(targetOffset: targetOffset, didUnfold: didUnfold)
    }
}

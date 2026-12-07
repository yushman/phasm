import AppKit
import PhasmCore
import STTextView

@MainActor
final class EditorGutterView: NSView {
    weak var textView: STTextView?

    var lineIndex: EditorLineIndex = EditorLineIndex(text: "")
    var foldState: EditorFoldState = EditorFoldState()
    var gitGutterMarkers: [Int: GitGutterLineKind] = [:]
    var selectedLines: Set<Int> = []
    var highlightSelectedLine: Bool = true
    var editorFont: NSFont = .monospacedSystemFont(ofSize: 13, weight: .regular)

    var onToggleFold: ((Int) -> Void)?
    var onActivate: (() -> Void)?

    private struct RenderedRow {
        let line: Int
        let rowRect: NSRect
        let chevronRect: NSRect
        let isFoldable: Bool
    }

    private var renderedRows: [RenderedRow] = []
    private var isMouseInside = false
    private var hoveredChevronLine: Int?
    private var trackingArea: NSTrackingArea?

    private let leadingPadding: CGFloat = 8
    private let chevronColumnWidth: CGFloat = 16
    private let gitStripWidth: CGFloat = 4
    private let separatorWidth: CGFloat = 1

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func requiredWidth() -> CGFloat {
        let digits = max(2, String(max(1, lineIndex.lineCount)).count)
        let sample = String(repeating: "8", count: digits) as NSString
        let numberFont = lineNumberFont()
        let numberWidth = ceil(sample.size(withAttributes: [.font: numberFont]).width)
        return max(46, leadingPadding + numberWidth + 4 + chevronColumnWidth + gitStripWidth + separatorWidth)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isMouseInside = true
        updateHoveredChevron(with: event)
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        updateHoveredChevron(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        isMouseInside = false
        if hoveredChevronLine != nil {
            hoveredChevronLine = nil
            NSCursor.arrow.set()
        }
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        onActivate?()
        let point = convert(event.locationInWindow, from: nil)
        if let row = renderedRows.first(where: { $0.isFoldable && $0.chevronRect.insetBy(dx: -4, dy: -2).contains(point) }) {
            onToggleFold?(row.line)
            return
        }
    }

    private func updateHoveredChevron(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let nextLine = renderedRows.first(where: {
            $0.isFoldable && $0.chevronRect.insetBy(dx: -4, dy: -2).contains(point)
        })?.line
        if nextLine != hoveredChevronLine {
            hoveredChevronLine = nextLine
            if nextLine != nil {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
            needsDisplay = true
        }
    }

    private func lineNumberFont() -> NSFont {
        let size = max(10, editorFont.pointSize - 1)
        return .monospacedDigitSystemFont(ofSize: size, weight: .regular)
    }

    override func draw(_ dirtyRect: NSRect) {
        let mainBackground = PhasmColors.mainBackground.resolvedColor(in: self)
        let textSecondary = PhasmColors.textSecondary.resolvedColor(in: self)
        let textTertiary = PhasmColors.textTertiary.resolvedColor(in: self)
        let textPrimary = PhasmColors.textPrimary.resolvedColor(in: self)
        let selectedLineHighlight = PhasmColors.selectedLineHighlight.resolvedColor(in: self)
        let hairline = PhasmColors.hairline.resolvedColor(in: self)

        mainBackground.setFill()
        dirtyRect.intersection(bounds).fill()

        renderedRows.removeAll(keepingCapacity: true)

        guard let textView else {
            drawSeparator(color: hairline)
            return
        }

        let numberFont = lineNumberFont()
        let selectedNumberAttrs: [NSAttributedString.Key: Any] = [
            .font: numberFont,
            .foregroundColor: textSecondary,
        ]
        let normalNumberAttrs: [NSAttributedString.Key: Any] = [
            .font: numberFont,
            .foregroundColor: textTertiary,
        ]
        let gitAddedColor = PhasmColors.gitAdded.resolvedColor(in: self)
        let gitModifiedColor = PhasmColors.gitModified.resolvedColor(in: self)
        let gitDeletedColor = PhasmColors.gitDeleted.resolvedColor(in: self)
        let contentManager = textView.textContentManager
        let layoutManager = textView.textLayoutManager
        let docRange = contentManager.documentRange

        let numberRightX = bounds.width - separatorWidth - gitStripWidth - chevronColumnWidth - 2
        let chevronCenterX = bounds.width - separatorWidth - gitStripWidth - (chevronColumnWidth * 0.5)

        if docRange.isEmpty {
            let lineHeight = ceil(editorFont.ascender - editorFont.descender + editorFont.leading)
            let baseFrame: NSRect
            if let segFrame = layoutManager.textSegmentFrame(at: docRange.location, type: .standard) {
                baseFrame = convert(segFrame, from: textView)
            } else {
                baseFrame = NSRect(x: 0, y: 0, width: bounds.width - separatorWidth, height: max(14, lineHeight))
            }
            let rowRect = NSRect(x: 0, y: baseFrame.minY, width: bounds.width - separatorWidth, height: baseFrame.height)
            drawRow(
                lineNumber: 1,
                highlightRect: rowRect,
                textLineRect: rowRect,
                numberRightX: numberRightX,
                chevronCenterX: chevronCenterX,
                selectedNumberAttrs: selectedNumberAttrs,
                normalNumberAttrs: normalNumberAttrs,
                textPrimary: textPrimary,
                textSecondary: textSecondary,
                textTertiary: textTertiary,
                selectedLineHighlight: selectedLineHighlight,
                gitAddedColor: gitAddedColor,
                gitModifiedColor: gitModifiedColor,
                gitDeletedColor: gitDeletedColor
            )
            drawSeparator(color: hairline)
            return
        }

        let startLocation = layoutManager.textViewportLayoutController.viewportRange?.location ?? docRange.location

        layoutManager.enumerateTextLayoutFragments(from: startLocation, options: []) { fragment in
            let fragmentRect = self.convert(fragment.layoutFragmentFrame, from: textView)
            if fragmentRect.maxY < self.bounds.minY - 40 {
                return true
            }
            if fragmentRect.minY > self.bounds.maxY + 40 {
                return false
            }

            let offset = contentManager.offset(from: docRange.location, to: fragment.rangeInElement.location)
            guard offset >= 0 else { return true }
            let lineNumber = self.lineIndex.lineNumber(forUTF16Offset: offset)

            let lineFragments = fragment.textLineFragments
            let extraFragment = lineFragments.last?.isExtraLineFragment == true ? lineFragments.last : nil

            let primaryHeight: CGFloat
            if let extraFragment {
                primaryHeight = max(0, extraFragment.typographicBounds.minY)
            } else {
                primaryHeight = fragmentRect.height
            }

            let primaryHighlightRect = NSRect(
                x: 0,
                y: fragmentRect.minY,
                width: self.bounds.width - self.separatorWidth,
                height: primaryHeight
            )

            let firstLineRect: NSRect
            if let first = lineFragments.first {
                firstLineRect = NSRect(
                    x: 0,
                    y: fragmentRect.minY + first.typographicBounds.minY,
                    width: self.bounds.width - self.separatorWidth,
                    height: first.typographicBounds.height
                )
            } else {
                firstLineRect = primaryHighlightRect
            }

            if primaryHeight > 0 {
                self.drawRow(
                    lineNumber: lineNumber,
                    highlightRect: primaryHighlightRect,
                    textLineRect: firstLineRect,
                    numberRightX: numberRightX,
                    chevronCenterX: chevronCenterX,
                    selectedNumberAttrs: selectedNumberAttrs,
                    normalNumberAttrs: normalNumberAttrs,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                    textTertiary: textTertiary,
                    selectedLineHighlight: selectedLineHighlight,
                    gitAddedColor: gitAddedColor,
                    gitModifiedColor: gitModifiedColor,
                    gitDeletedColor: gitDeletedColor
                )
            }

            if let extraFragment {
                let extraRect = NSRect(
                    x: 0,
                    y: fragmentRect.minY + extraFragment.typographicBounds.minY,
                    width: self.bounds.width - self.separatorWidth,
                    height: extraFragment.typographicBounds.height
                )
                self.drawRow(
                    lineNumber: lineNumber + 1,
                    highlightRect: extraRect,
                    textLineRect: extraRect,
                    numberRightX: numberRightX,
                    chevronCenterX: chevronCenterX,
                    selectedNumberAttrs: selectedNumberAttrs,
                    normalNumberAttrs: normalNumberAttrs,
                    textPrimary: textPrimary,
                    textSecondary: textSecondary,
                    textTertiary: textTertiary,
                    selectedLineHighlight: selectedLineHighlight,
                    gitAddedColor: gitAddedColor,
                    gitModifiedColor: gitModifiedColor,
                    gitDeletedColor: gitDeletedColor
                )
            }

            return true
        }

        drawSeparator(color: hairline)
    }

    private func drawRow(
        lineNumber: Int,
        highlightRect: NSRect,
        textLineRect: NSRect,
        numberRightX: CGFloat,
        chevronCenterX: CGFloat,
        selectedNumberAttrs: [NSAttributedString.Key: Any],
        normalNumberAttrs: [NSAttributedString.Key: Any],
        textPrimary: NSColor,
        textSecondary: NSColor,
        textTertiary: NSColor,
        selectedLineHighlight: NSColor,
        gitAddedColor: NSColor,
        gitModifiedColor: NSColor,
        gitDeletedColor: NSColor
    ) {
        let isSelected = selectedLines.contains(lineNumber)
        if highlightSelectedLine && isSelected {
            selectedLineHighlight.setFill()
            highlightRect.fill()
        }

        let numberString = "\(lineNumber)" as NSString
        let numberAttrs = isSelected ? selectedNumberAttrs : normalNumberAttrs
        let numberSize = numberString.size(withAttributes: numberAttrs)
        let numberOrigin = NSPoint(
            x: max(leadingPadding, floor(numberRightX - numberSize.width)),
            y: floor(textLineRect.midY - numberSize.height * 0.5)
        )
        numberString.draw(at: numberOrigin, withAttributes: numberAttrs)

        let isFoldable = foldState.isFoldable(line: lineNumber)
        let chevronRect = NSRect(
            x: chevronCenterX - 6,
            y: textLineRect.midY - 6,
            width: 12,
            height: 12
        )

        if isFoldable {
            let isFolded = foldState.isFolded(line: lineNumber)
            if isFolded || isMouseInside {
                let isHovered = hoveredChevronLine == lineNumber
                let chevronColor: NSColor
                if isHovered {
                    chevronColor = textPrimary
                } else if isFolded {
                    chevronColor = textSecondary
                } else {
                    chevronColor = textTertiary
                }
                drawChevron(
                    centeredAt: NSPoint(x: chevronCenterX, y: textLineRect.midY),
                    collapsed: isFolded,
                    color: chevronColor
                )
            }
        }

        if let markerKind = gitGutterMarkers[lineNumber] {
            drawGitMarker(
                kind: markerKind,
                in: highlightRect,
                addedColor: gitAddedColor,
                modifiedColor: gitModifiedColor,
                deletedColor: gitDeletedColor
            )
        }

        renderedRows.append(
            RenderedRow(
                line: lineNumber,
                rowRect: highlightRect,
                chevronRect: chevronRect,
                isFoldable: isFoldable
            )
        )
    }

    private func drawChevron(centeredAt center: NSPoint, collapsed: Bool, color: NSColor) {
        let path = NSBezierPath()
        path.lineWidth = 1.25
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        if collapsed {
            // Right-pointing chevron (>)
            path.move(to: NSPoint(x: center.x - 2, y: center.y - 3.5))
            path.line(to: NSPoint(x: center.x + 2, y: center.y))
            path.line(to: NSPoint(x: center.x - 2, y: center.y + 3.5))
        } else {
            // Down-pointing chevron (v)
            path.move(to: NSPoint(x: center.x - 3.5, y: center.y - 2))
            path.line(to: NSPoint(x: center.x, y: center.y + 2))
            path.line(to: NSPoint(x: center.x + 3.5, y: center.y - 2))
        }

        color.setStroke()
        path.stroke()
    }

    private func drawGitMarker(
        kind: GitGutterLineKind,
        in rect: NSRect,
        addedColor: NSColor,
        modifiedColor: NSColor,
        deletedColor: NSColor
    ) {
        let rightEdge = bounds.width - separatorWidth
        switch kind {
        case .added:
            addedColor.setFill()
            NSRect(x: rightEdge - 3, y: rect.minY, width: 3, height: rect.height).fill()
        case .modified:
            modifiedColor.setFill()
            NSRect(x: rightEdge - 3, y: rect.minY, width: 3, height: rect.height).fill()
        case .deleted:
            let path = NSBezierPath()
            let tipX = rightEdge
            let baseX = max(0, rightEdge - 4)
            path.move(to: NSPoint(x: baseX, y: rect.minY))
            path.line(to: NSPoint(x: tipX, y: rect.minY + 3))
            path.line(to: NSPoint(x: baseX, y: rect.minY + 6))
            path.close()
            deletedColor.setFill()
            path.fill()
        }
    }

    private func drawSeparator(color: NSColor) {
        color.setFill()
        NSRect(x: bounds.width - separatorWidth, y: 0, width: separatorWidth, height: bounds.height).fill()
    }
}

@MainActor
final class EditorFoldBadgeButton: NSControl {
    var onClick: (() -> Void)?

    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.xs
        layer?.borderWidth = 1
        toolTip = "Unfold Region"
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        NSCursor.pointingHand.set()
        applyAppearance()
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        NSCursor.arrow.set()
        applyAppearance()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
        needsDisplay = true
    }

    func refreshTheme() {
        applyAppearance()
        needsDisplay = true
    }

    private func applyAppearance() {
        let bg: NSColor = isHovered ? PhasmColors.pillHover : PhasmColors.pillFill
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        layer?.borderColor = (isHovered ? PhasmColors.focusBorder : PhasmColors.pillBorder).resolvedCGColor(in: self)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let color = (isHovered ? PhasmColors.textPrimary : PhasmColors.textSecondary).resolvedColor(in: self)
        let dotSize: CGFloat = 2.2
        let spacing: CGFloat = 3.8
        let totalWidth = dotSize * 3 + spacing * 2
        let startX = (bounds.width - totalWidth) * 0.5
        let centerY = bounds.height * 0.5 - dotSize * 0.5

        color.setFill()
        for idx in 0..<3 {
            let x = startX + CGFloat(idx) * (dotSize + spacing)
            NSBezierPath(ovalIn: NSRect(x: x, y: centerY, width: dotSize, height: dotSize)).fill()
        }
    }
}

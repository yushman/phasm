import Foundation
import Testing
@testable import PhasmCore

@Suite("Agent Prompt Models")
struct AgentPromptModelsTests {
    @Test("appends non-empty prompts chronologically and caps PromptHistoryBuffer at 5 entries")
    func promptHistoryBufferAppendsChronologicallyAndCapsAtFive() {
        var buffer = PromptHistoryBuffer()
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        #expect(buffer.append("") == nil)
        #expect(buffer.append("   \n\t  ") == nil)
        #expect(buffer.isEmpty)

        for index in 1...7 {
            let timestamp = baseDate.addingTimeInterval(TimeInterval(index * 10))
            let entry = buffer.append("  Prompt \(index)\n  ", timestamp: timestamp)
            #expect(entry != nil)
            #expect(entry?.text == "Prompt \(index)")
            #expect(entry?.timestamp == timestamp)
        }

        #expect(buffer.count == 5)
        #expect(buffer.entries.map(\.text) == [
            "Prompt 3",
            "Prompt 4",
            "Prompt 5",
            "Prompt 6",
            "Prompt 7",
        ])
        #expect(buffer.entries.map(\.timestamp) == (3...7).map { baseDate.addingTimeInterval(TimeInterval($0 * 10)) })
        #expect(Set(buffer.entries.map(\.id)).count == 5)
    }

    @Test("isolates per-leaf drafts and history, clears leaf draft on valid submission, prunes closed leaves, and gates AgentPromptContext via isAgentSession")
    func terminalPromptStateAndAgentPromptContext() {
        var state = TerminalPromptState()
        let leafA = UUID()
        let leafB = UUID()
        let t1 = Date(timeIntervalSince1970: 1_700_001_000)
        let t2 = Date(timeIntervalSince1970: 1_700_002_000)

        state.setDraft("draft A", for: leafA)
        state.setDraft("draft B", for: leafB)
        #expect(state.draft(for: leafA) == "draft A")
        #expect(state.draft(for: leafB) == "draft B")

        // Whitespace-only submission is rejected and does not clear draft
        #expect(state.recordSubmission("   \n\t ", for: leafA, timestamp: t1) == nil)
        #expect(state.draft(for: leafA) == "draft A")
        #expect(state.history(for: leafA).isEmpty)

        // Valid submission records trimmed text into that leaf's history and clears its draft only
        let submittedA = state.recordSubmission("  Explain the diff\n", for: leafA, timestamp: t1)
        #expect(submittedA?.text == "Explain the diff")
        #expect(submittedA?.timestamp == t1)
        #expect(state.draft(for: leafA) == "")
        #expect(state.draft(for: leafB) == "draft B")
        #expect(state.history(for: leafA).map(\.text) == ["Explain the diff"])
        #expect(state.history(for: leafB).isEmpty)

        // Submitting on leafB does not affect leafA
        let submittedB = state.recordSubmission("Fix tests", for: leafB, timestamp: t2)
        #expect(submittedB?.text == "Fix tests")
        #expect(state.draft(for: leafB) == "")
        #expect(state.history(for: leafA).map(\.text) == ["Explain the diff"])
        #expect(state.history(for: leafB).map(\.text) == ["Fix tests"])

        // Prune removes closed leaves' drafts and history while keeping active leaves
        state.setDraft("next draft A", for: leafA)
        state.setDraft("next draft B", for: leafB)
        state.prune(keeping: [leafB])
        #expect(state.draft(for: leafA) == "")
        #expect(state.history(for: leafA).isEmpty)
        #expect(state.draft(for: leafB) == "next draft B")
        #expect(state.history(for: leafB).map(\.text) == ["Fix tests"])

        // AgentPromptContext gates on TerminalSession.isAgentSession(showAgentStatus:)
        let rootURL = URL(fileURLWithPath: "/tmp/phasm-prompt-test")
        let plainShell = TerminalSession(title: "zsh", workingDirectory: rootURL)
        #expect(AgentPromptContext(session: plainShell, showAgentStatus: false) == nil)
        #expect(AgentPromptContext(session: plainShell, showAgentStatus: true) == nil)

        let hookOnlySession = TerminalSession(
            title: "Hook Agent",
            workingDirectory: rootURL,
            agentState: AgentSessionState(
                status: .working,
                currentTask: "Running tests",
                statusSource: .hook
            )
        )
        #expect(AgentPromptContext(session: hookOnlySession, showAgentStatus: false) == nil)
        let hookContext = AgentPromptContext(session: hookOnlySession, showAgentStatus: true)
        #expect(hookContext?.title == "Hook Agent")
        #expect(hookContext?.agentKind == nil)
        #expect(hookContext?.status == .working)
        #expect(hookContext?.statusBadgeText == "Working")
        #expect(hookContext?.subtitle == "Running tests")

        let oscSession = TerminalSession(
            title: "Claude",
            workingDirectory: rootURL,
            initialCommand: "claude",
            agentState: AgentSessionState(
                status: .needsInput,
                attentionReason: "Approve bash command",
                blockKind: .permission,
                statusSource: .osc7501
            )
        )
        let oscContext = AgentPromptContext(session: oscSession, showAgentStatus: false)
        #expect(oscContext?.title == "Claude")
        #expect(oscContext?.agentKind == .claude)
        #expect(oscContext?.status == .needsInput)
        #expect(oscContext?.statusBadgeText == "Permission")
        #expect(oscContext?.subtitle == "Approve bash command")

        // When launched with initialCommand but hook status is disabled, context is still eligible without hook chrome
        let cmdWithHookSession = TerminalSession(
            title: "Codex",
            workingDirectory: rootURL,
            initialCommand: "codex",
            agentState: AgentSessionState(
                status: .working,
                currentTask: "Editing",
                statusSource: .hook
            )
        )
        let cmdContextNoHook = AgentPromptContext(session: cmdWithHookSession, showAgentStatus: false)
        #expect(cmdContextNoHook?.title == "Codex")
        #expect(cmdContextNoHook?.agentKind == .codex)
        #expect(cmdContextNoHook?.status == .idle)
        #expect(cmdContextNoHook?.statusBadgeText == nil)
        #expect(cmdContextNoHook?.subtitle == nil)
    }

    @Test("clamps PromptOverlaySizing card dimensions to 50% width and 65% height with 16pt margins on standard, narrow, and tiny panes")
    func promptOverlaySizingClampsToBoundsWithMargins() {
        // Standard pane (1200x800): width <= 50% (600), preferred 560; height <= 65% (520), min 160
        let standard = PromptOverlaySizing(containerWidth: 1200, containerHeight: 800)
        #expect(standard.horizontalMargin == 16)
        #expect(standard.verticalMargin == 16)
        #expect(standard.maxWidth == 600)
        #expect(standard.cardWidth == 560)
        #expect(standard.cardWidth <= 1200 * 0.5)
        #expect(standard.cardWidth + standard.horizontalMargin * 2 <= 1200)
        #expect(standard.maxHeight == 520)
        #expect(standard.maxHeight <= 800 * 0.65)
        #expect(standard.maxHeight + standard.verticalMargin * 2 <= 800)
        #expect(standard.minHeight == 160)
        #expect(standard.minHeight <= standard.maxHeight)
        #expect(standard.isCompact == false)

        // Boundary at 640pt wide -> floor(640 * 0.5) = 320pt -> not compact
        let boundary = PromptOverlaySizing(containerWidth: 640, containerHeight: 500)
        #expect(boundary.cardWidth == 320)
        #expect(boundary.isCompact == false)

        // Just below compact threshold (639pt wide -> floor(639 * 0.5) = 319pt -> compact)
        let justCompact = PromptOverlaySizing(containerWidth: 639, containerHeight: 500)
        #expect(justCompact.cardWidth == 319)
        #expect(justCompact.isCompact == true)

        // Narrow split pane (< 400pt): strictly <= 50% width / 65% height, compact, non-conflicting min/max
        let narrow = PromptOverlaySizing(containerWidth: 360, containerHeight: 280)
        #expect(narrow.horizontalMargin == 16)
        #expect(narrow.verticalMargin == 16)
        #expect(narrow.maxWidth == 180)
        #expect(narrow.cardWidth == 180)
        #expect(narrow.cardWidth <= 360 * 0.5)
        #expect(narrow.maxHeight == 182)
        #expect(narrow.maxHeight <= 280 * 0.65)
        #expect(narrow.minHeight == 160)
        #expect(narrow.minHeight <= narrow.maxHeight)
        #expect(narrow.isCompact == true)

        // Tiny pane (40x40): fits inside 16pt margins without exceeding bounds
        let tiny = PromptOverlaySizing(containerWidth: 40, containerHeight: 40)
        #expect(tiny.horizontalMargin == 16)
        #expect(tiny.verticalMargin == 16)
        #expect(tiny.cardWidth == 8)
        #expect(tiny.maxWidth == 8)
        #expect(tiny.maxHeight == 8)
        #expect(tiny.minHeight == 8)
        #expect(tiny.cardWidth + tiny.horizontalMargin * 2 <= 40)
        #expect(tiny.maxHeight + tiny.verticalMargin * 2 <= 40)
        #expect(tiny.isCompact == true)

        // Degenerate pane (20x0): non-negative, non-conflicting margins and sizes
        let degenerate = PromptOverlaySizing(containerWidth: 20, containerHeight: 0)
        #expect(degenerate.horizontalMargin == 10)
        #expect(degenerate.verticalMargin == 0)
        #expect(degenerate.cardWidth == 0)
        #expect(degenerate.maxWidth == 0)
        #expect(degenerate.maxHeight == 0)
        #expect(degenerate.minHeight == 0)
        #expect(degenerate.cardWidth + degenerate.horizontalMargin * 2 <= 20)
        #expect(degenerate.isCompact == true)
    }

    @Test("composes prompt text and image paths cleanly and preserves per-leaf attachments in TerminalPromptState")
    func promptComposerAndAttachmentsState() {
        #expect(PromptComposer.compose(text: "", imagePaths: []) == nil)
        #expect(PromptComposer.compose(text: "   \n\t ", imagePaths: ["", "  \n "]) == nil)

        #expect(PromptComposer.compose(text: "  Review this  \n", imagePaths: []) == "Review this")
        #expect(
            PromptComposer.compose(text: "  ", imagePaths: ["/tmp/a.png", "  /tmp/b.png  ", ""])
                == "/tmp/a.png\n/tmp/b.png"
        )
        #expect(
            PromptComposer.compose(text: "  Fix layout\n", imagePaths: ["/tmp/a.png", "/tmp/b.png"])
                == "Fix layout\n/tmp/a.png\n/tmp/b.png"
        )

        let imgA = PromptImageAttachment(fileURL: URL(fileURLWithPath: "/tmp/shot-1.png"))
        let imgB = PromptImageAttachment(fileURL: URL(fileURLWithPath: "/tmp/shot-2.png"), displayName: "Diagram")
        #expect(imgA.displayName == "shot-1.png")
        #expect(imgB.displayName == "Diagram")
        #expect(
            PromptComposer.compose(text: "Inspect", attachments: [imgA, imgB])
                == "Inspect\n/tmp/shot-1.png\n/tmp/shot-2.png"
        )

        var state = TerminalPromptState()
        let leafA = UUID()
        let leafB = UUID()

        state.setAttachments([imgA], for: leafA)
        state.setAttachments([imgB], for: leafB)
        #expect(state.attachments(for: leafA) == [imgA])
        #expect(state.attachments(for: leafB) == [imgB])

        // Submission clears both draft and attachments for that leaf only
        state.setDraft("draft A", for: leafA)
        _ = state.recordSubmission("/tmp/shot-1.png", for: leafA)
        #expect(state.draft(for: leafA) == "")
        #expect(state.attachments(for: leafA).isEmpty)
        #expect(state.attachments(for: leafB) == [imgB])

        // Prune removes closed leaves' attachments
        state.setAttachments([imgA], for: leafA)
        state.prune(keeping: [leafB])
        #expect(state.attachments(for: leafA).isEmpty)
        #expect(state.attachments(for: leafB) == [imgB])
    }

    @Test("captures and restores PromptPanelCustomPlacement relative offsets, clamps to visible screen bounds, clamps custom size, and falls back to defaults")
    func promptPanelCustomPlacementGeometry() {
        let visibleFrame = PromptPanelRect(x: 0, y: 25, width: 1440, height: 875)
        let anchorA = PromptPanelRect(x: 100, y: 120, width: 1000, height: 700)
        let anchorMoved = PromptPanelRect(x: 260, y: 180, width: 1000, height: 700)

        // Default fallback when empty
        let empty = PromptPanelCustomPlacement()
        #expect(empty.isEmpty)
        #expect(!empty.hasCustomPosition)
        #expect(!empty.hasCustomSize)
        #expect(empty.resolvedCustomSize(visibleFrame: visibleFrame) == nil)

        let defaultSize = PromptPanelSize(width: 520, height: 240)
        let defaultFrame = empty.resolvedFrame(
            defaultOriginX: 564,
            defaultOriginY: 180,
            panelSize: defaultSize,
            anchorRect: anchorA,
            visibleFrame: visibleFrame
        )
        #expect(defaultFrame == PromptPanelRect(x: 564, y: 180, width: 520, height: 240))

        // Capture relative offset and restore after parent anchor moves
        var placement = PromptPanelCustomPlacement()
        placement.capturePosition(
            panelFrame: PromptPanelRect(x: 220, y: 300, width: 420, height: 260),
            anchorRect: anchorA
        )
        #expect(placement.hasCustomPosition)
        #expect(placement.relativeX == 120)
        #expect(placement.relativeY == 180)

        let restored = placement.resolvedFrame(
            defaultOriginX: 724,
            defaultOriginY: 240,
            panelSize: PromptPanelSize(width: 420, height: 260),
            anchorRect: anchorMoved,
            visibleFrame: visibleFrame
        )
        #expect(restored == PromptPanelRect(x: 380, y: 360, width: 420, height: 260))

        // Clamping out-of-bounds custom position to visibleFrame (off top-right and off bottom-left)
        let farTopRight = PromptPanelCustomPlacement(relativeX: 5000, relativeY: 5000)
        let clampedTopRight = farTopRight.resolvedFrame(
            defaultOriginX: 564,
            defaultOriginY: 180,
            panelSize: PromptPanelSize(width: 400, height: 300),
            anchorRect: anchorA,
            visibleFrame: visibleFrame
        )
        #expect(clampedTopRight == PromptPanelRect(x: 1040, y: 600, width: 400, height: 300))

        let farBottomLeft = PromptPanelCustomPlacement(relativeX: -5000, relativeY: -5000)
        let clampedBottomLeft = farBottomLeft.resolvedFrame(
            defaultOriginX: 564,
            defaultOriginY: 180,
            panelSize: PromptPanelSize(width: 400, height: 300),
            anchorRect: anchorA,
            visibleFrame: visibleFrame
        )
        #expect(clampedBottomLeft == PromptPanelRect(x: 0, y: 25, width: 400, height: 300))

        // Custom size clamping against minSize, maxSize, and visibleFrame
        var sizePlacement = PromptPanelCustomPlacement()
        sizePlacement.captureSize(panelSize: PromptPanelSize(width: 100, height: 50))
        #expect(sizePlacement.hasCustomSize)
        #expect(sizePlacement.customWidth == PromptPanelCustomPlacement.minSize.width)
        #expect(sizePlacement.customHeight == PromptPanelCustomPlacement.minSize.height)

        sizePlacement.captureSize(panelSize: PromptPanelSize(width: 2400, height: 1800))
        #expect(sizePlacement.customWidth == PromptPanelCustomPlacement.maxSize.width)
        #expect(sizePlacement.customHeight == PromptPanelCustomPlacement.maxSize.height)

        let clampedToSmallScreen = sizePlacement.resolvedCustomSize(
            visibleFrame: PromptPanelRect(x: 0, y: 0, width: 640, height: 480)
        )
        #expect(clampedToSmallScreen == PromptPanelSize(width: 640, height: 480))

        let clampedToTinyScreen = sizePlacement.resolvedCustomSize(
            visibleFrame: PromptPanelRect(x: 0, y: 0, width: 200, height: 120)
        )
        #expect(clampedToTinyScreen == PromptPanelSize(width: 200, height: 120))

        // Non-finite or non-positive custom values fall back cleanly to defaults
        let invalid = PromptPanelCustomPlacement(
            relativeX: .nan,
            relativeY: .infinity,
            customWidth: -10,
            customHeight: 0
        )
        #expect(invalid.isEmpty)
        #expect(invalid.resolvedCustomSize(visibleFrame: visibleFrame) == nil)
    }

    @Test("exposes two AgentPanelTab cases: compose and sessions")
    func agentPanelTabCases() {
        #expect(AgentPanelTab.allCases == [.compose, .sessions])
        #expect(AgentPanelTab.compose.rawValue == 0)
        #expect(AgentPanelTab.sessions.rawValue == 1)
        #expect(AgentPanelTab.compose.title == "Compose")
        #expect(AgentPanelTab.sessions.title == "Sessions")
    }
}

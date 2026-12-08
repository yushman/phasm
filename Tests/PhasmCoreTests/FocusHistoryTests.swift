import Foundation
import Testing
@testable import PhasmCore

@Suite("Focus History")
struct FocusHistoryTests {
    private func entry(
        workspace: UUID = UUID(),
        tab: UUID = UUID(),
        leaf: UUID? = nil
    ) -> FocusHistoryEntry {
        FocusHistoryEntry(workspaceID: workspace, tabID: tab, terminalLeafID: leaf)
    }

    @Test("push, consecutive dedup, and back/forward navigation without duplicating")
    func pushDedupAndNavigate() {
        var history = FocusHistory()
        let ws = UUID()
        let tabA = entry(workspace: ws, tab: UUID())
        let tabB = entry(workspace: ws, tab: UUID())
        let tabC = entry(workspace: ws, tab: UUID())

        #expect(history.current == nil)
        #expect(!history.canGoBack(isAlive: { _ in true }))
        #expect(!history.canGoForward(isAlive: { _ in true }))

        history.record(tabA)
        history.record(tabA)
        #expect(history.entries == [tabA])
        #expect(history.current == tabA)

        history.record(tabB)
        history.record(tabB)
        history.record(tabC)
        #expect(history.entries == [tabA, tabB, tabC])
        #expect(history.canGoBack(isAlive: { _ in true }))
        #expect(!history.canGoForward(isAlive: { _ in true }))

        let back1 = history.goBack(isAlive: { _ in true })
        #expect(back1 == tabB)
        #expect(history.current == tabB)
        #expect(history.entries == [tabA, tabB, tabC])
        #expect(history.canGoBack(isAlive: { _ in true }))
        #expect(history.canGoForward(isAlive: { _ in true }))

        let back2 = history.goBack(isAlive: { _ in true })
        #expect(back2 == tabA)
        #expect(history.current == tabA)
        #expect(!history.canGoBack(isAlive: { _ in true }))
        #expect(history.canGoForward(isAlive: { _ in true }))

        #expect(history.goBack(isAlive: { _ in true }) == nil)

        let fwd1 = history.goForward(isAlive: { _ in true })
        #expect(fwd1 == tabB)
        let fwd2 = history.goForward(isAlive: { _ in true })
        #expect(fwd2 == tabC)
        #expect(history.goForward(isAlive: { _ in true }) == nil)
        #expect(history.entries == [tabA, tabB, tabC])
    }

    @Test("manual navigation after Back truncates forward tail")
    func manualNavigationTruncatesForwardTail() {
        var history = FocusHistory()
        let ws = UUID()
        let tabA = entry(workspace: ws, tab: UUID())
        let tabB = entry(workspace: ws, tab: UUID())
        let tabC = entry(workspace: ws, tab: UUID())
        let tabD = entry(workspace: ws, tab: UUID())

        history.record(tabA)
        history.record(tabB)
        history.record(tabC)
        #expect(history.goBack(isAlive: { _ in true }) == tabB)

        history.record(tabD)
        #expect(history.entries == [tabA, tabB, tabD])
        #expect(history.current == tabD)
        #expect(!history.canGoForward(isAlive: { _ in true }))
        #expect(history.goBack(isAlive: { _ in true }) == tabB)
    }

    @Test("enforces max capacity by dropping oldest entries")
    func capacityCap() {
        var history = FocusHistory(capacity: 3)
        let ws = UUID()
        let e1 = entry(workspace: ws, tab: UUID())
        let e2 = entry(workspace: ws, tab: UUID())
        let e3 = entry(workspace: ws, tab: UUID())
        let e4 = entry(workspace: ws, tab: UUID())

        history.record(e1)
        history.record(e2)
        history.record(e3)
        history.record(e4)

        #expect(history.entries == [e2, e3, e4])
        #expect(history.current == e4)
        #expect(history.goBack(isAlive: { _ in true }) == e3)
        #expect(history.goBack(isAlive: { _ in true }) == e2)
        #expect(history.goBack(isAlive: { _ in true }) == nil)
    }

    @Test("default capacity is 50 entries")
    func defaultCapacityIsFifty() {
        var history = FocusHistory()
        let ws = UUID()
        let all = (0..<60).map { _ in entry(workspace: ws, tab: UUID()) }
        for item in all {
            history.record(item)
        }
        #expect(history.capacity == 50)
        #expect(history.entries.count == 50)
        #expect(history.entries.first == all[10])
        #expect(history.entries.last == all[59])
    }

    @Test("goBack and goForward skip closed workspaces and tabs")
    func skipDeadEntries() {
        var history = FocusHistory()
        let ws1 = UUID()
        let ws2 = UUID()
        let tab1 = entry(workspace: ws1, tab: UUID())
        let deadTab = entry(workspace: ws1, tab: UUID())
        let deadWorkspace = entry(workspace: ws2, tab: UUID())
        let tab2 = entry(workspace: ws1, tab: UUID())

        history.record(tab1)
        history.record(deadTab)
        history.record(deadWorkspace)
        history.record(tab2)

        let live: Set<FocusHistoryEntry> = [tab1, tab2]
        let isAlive: (FocusHistoryEntry) -> Bool = { live.contains($0) }

        #expect(history.canGoBack(isAlive: isAlive))
        #expect(history.goBack(isAlive: isAlive) == tab1)
        #expect(!history.canGoBack(isAlive: isAlive))
        #expect(history.canGoForward(isAlive: isAlive))
        #expect(history.goForward(isAlive: isAlive) == tab2)
        #expect(!history.canGoForward(isAlive: isAlive))
    }

    @Test("goBack skips dead entry that would bounce back to identical current entry")
    func skipRedundantSameCurrentAfterDeadTab() {
        var history = FocusHistory()
        let ws = UUID()
        let tabX = entry(workspace: ws, tab: UUID())
        let tabA = entry(workspace: ws, tab: UUID())
        let tabB = entry(workspace: ws, tab: UUID())

        history.record(tabX)
        history.record(tabA)
        history.record(tabB)
        // Simulate closing tabB and landing back on tabA
        history.record(tabA)

        let isAlive: (FocusHistoryEntry) -> Bool = { $0 != tabB }

        #expect(history.goBack(isAlive: isAlive) == tabX)
    }

    @Test("falls back to tab when only a terminal split leaf closed, and skips if already on that tab")
    func splitLeafFallback() {
        var history = FocusHistory()
        let ws = UUID()
        let editorTab = UUID()
        let termTab = UUID()
        let leafA = UUID()
        let leafB = UUID()

        let editorEntry = FocusHistoryEntry(workspaceID: ws, tabID: editorTab, terminalLeafID: nil)
        let leafAEntry = FocusHistoryEntry(workspaceID: ws, tabID: termTab, terminalLeafID: leafA)
        let leafBEntry = FocusHistoryEntry(workspaceID: ws, tabID: termTab, terminalLeafID: leafB)

        history.record(editorEntry)
        history.record(leafBEntry)
        history.record(editorEntry)

        // leafB closed, but termTab still has leafA
        let isAlive: (FocusHistoryEntry) -> Bool = { target in
            guard target.workspaceID == ws else { return false }
            if target.tabID == editorTab {
                return target.terminalLeafID == nil
            }
            if target.tabID == termTab {
                if let leaf = target.terminalLeafID {
                    return leaf == leafA
                }
                return true
            }
            return false
        }

        let target = history.goBack(isAlive: isAlive)
        #expect(target == FocusHistoryEntry(workspaceID: ws, tabID: termTab, terminalLeafID: nil))

        // If already on termTab (leafA) and previous entry was dead leafB on the same tab, skip to editorEntry
        var history2 = FocusHistory()
        history2.record(editorEntry)
        history2.record(leafBEntry)
        history2.record(leafAEntry)
        #expect(history2.goBack(isAlive: isAlive) == editorEntry)
    }

    @Test("replaceCurrent updates current entry in place without truncating forward tail")
    func replaceCurrentPreservesForwardTail() {
        var history = FocusHistory()
        let ws = UUID()
        let termTab = UUID()
        let leafA = UUID()
        let editorTab = UUID()

        let termNil = FocusHistoryEntry(workspaceID: ws, tabID: termTab, terminalLeafID: nil)
        let termLeafA = FocusHistoryEntry(workspaceID: ws, tabID: termTab, terminalLeafID: leafA)
        let editor = FocusHistoryEntry(workspaceID: ws, tabID: editorTab, terminalLeafID: nil)

        history.record(termNil)
        history.record(editor)
        #expect(history.goBack(isAlive: { _ in true }) == termNil)

        history.replaceCurrent(termLeafA)
        #expect(history.current == termLeafA)
        #expect(history.canGoForward(isAlive: { _ in true }))
        #expect(history.goForward(isAlive: { _ in true }) == editor)
    }
}

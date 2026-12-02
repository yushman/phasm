import Foundation
import Testing
@testable import PhasmCore

@Suite("TabContextMenu")
struct TabContextMenuTests {
    private let rootURL = URL(fileURLWithPath: "/tmp/phasm-tab-context-menu-tests", isDirectory: true)

    @Test("splitAndMoveTab moves tab to new split group and updates source active tab and activeGroupID")
    func splitAndMoveTabNormal() throws {
        var workspace = WorkspaceContext(rootURL: rootURL)
        let sourceGroupID = workspace.activeGroupID

        let tabA = workspace.openFile(rootURL.appendingPathComponent("A.swift"), inGroup: sourceGroupID)
        let tabB = workspace.openFile(rootURL.appendingPathComponent("B.swift"), inGroup: sourceGroupID)
        let tabC = workspace.openFile(rootURL.appendingPathComponent("C.swift"), inGroup: sourceGroupID)
        #expect(workspace.activeGroup?.activeTabID == tabC.id)

        let createdGroupID = workspace.splitAndMoveTab(id: tabC.id, fromGroup: sourceGroupID, axis: .vertical)
        let newGroupID = try #require(createdGroupID)

        #expect(newGroupID != sourceGroupID)
        #expect(workspace.activeGroupID == newGroupID)

        let sourceGroup = try #require(workspace.mainPaneRoot.group(for: sourceGroupID))
        #expect(sourceGroup.tabs.map(\.id) == [tabA.id, tabB.id])
        #expect(sourceGroup.activeTabID == tabB.id)

        let newGroup = try #require(workspace.mainPaneRoot.group(for: newGroupID))
        #expect(newGroup.tabs.map(\.id) == [tabC.id])
        #expect(newGroup.activeTabID == tabC.id)

        if case .split(let axis, _, _, _) = workspace.mainPaneRoot {
            #expect(axis == .vertical)
        } else {
            Issue.record("Expected split pane root after splitAndMoveTab")
        }
    }

    @Test("splitAndMoveTab preserves source active tab when moving an inactive tab")
    func splitAndMoveInactiveTab() throws {
        var workspace = WorkspaceContext(rootURL: rootURL)
        let sourceGroupID = workspace.activeGroupID

        let tabA = workspace.openFile(rootURL.appendingPathComponent("A.swift"), inGroup: sourceGroupID)
        let tabB = workspace.openFile(rootURL.appendingPathComponent("B.swift"), inGroup: sourceGroupID)
        #expect(workspace.activeGroup?.activeTabID == tabB.id)

        let createdGroupID = workspace.splitAndMoveTab(id: tabA.id, fromGroup: sourceGroupID, axis: .horizontal)
        let newGroupID = try #require(createdGroupID)

        let sourceGroup = try #require(workspace.mainPaneRoot.group(for: sourceGroupID))
        #expect(sourceGroup.tabs.map(\.id) == [tabB.id])
        #expect(sourceGroup.activeTabID == tabB.id)

        let newGroup = try #require(workspace.mainPaneRoot.group(for: newGroupID))
        #expect(newGroup.tabs.map(\.id) == [tabA.id])
        #expect(workspace.activeGroupID == newGroupID)

        if case .split(let axis, _, _, _) = workspace.mainPaneRoot {
            #expect(axis == .horizontal)
        } else {
            Issue.record("Expected horizontal split pane root")
        }
    }

    @Test("splitAndMoveTab is a no-op when group has a single tab or unknown tab")
    func splitAndMoveSingleTabNoOp() {
        var workspace = WorkspaceContext(rootURL: rootURL)
        let groupID = workspace.activeGroupID
        let onlyTab = workspace.openFile(rootURL.appendingPathComponent("Only.swift"), inGroup: groupID)

        let result = workspace.splitAndMoveTab(id: onlyTab.id, fromGroup: groupID, axis: .vertical)
        #expect(result == nil)
        #expect(workspace.mainPaneRoot.allTabGroups.count == 1)
        #expect(workspace.activeGroupID == groupID)
        #expect(workspace.activeGroup?.tabs.map(\.id) == [onlyTab.id])

        _ = workspace.openFile(rootURL.appendingPathComponent("Second.swift"), inGroup: groupID)
        let missingResult = workspace.splitAndMoveTab(id: UUID(), fromGroup: groupID, axis: .vertical)
        #expect(missingResult == nil)
        #expect(workspace.mainPaneRoot.allTabGroups.count == 1)
    }

    @Test("closeOtherTabs closes every tab except the kept tab")
    func closeOtherTabs() throws {
        var workspace = WorkspaceContext(rootURL: rootURL)
        let groupID = workspace.activeGroupID

        let tabA = workspace.openFile(rootURL.appendingPathComponent("A.swift"), inGroup: groupID)
        let tabB = workspace.openFile(rootURL.appendingPathComponent("B.swift"), inGroup: groupID)
        let tabC = workspace.openFile(rootURL.appendingPathComponent("C.swift"), inGroup: groupID)

        let closed = workspace.closeOtherTabs(keeping: tabB.id, inGroup: groupID)
        #expect(closed == [tabA.id, tabC.id])

        let group = try #require(workspace.mainPaneRoot.group(for: groupID))
        #expect(group.tabs.map(\.id) == [tabB.id])
        #expect(group.activeTabID == tabB.id)

        #expect(workspace.closeOtherTabs(keeping: tabB.id, inGroup: groupID).isEmpty)
        #expect(workspace.closeOtherTabs(keeping: UUID(), inGroup: groupID).isEmpty)
    }

    @Test("closeAllTabs collapses split group and focuses remaining group")
    func closeAllTabsInSplit() throws {
        var workspace = WorkspaceContext(rootURL: rootURL)
        let leftGroupID = workspace.activeGroupID

        let tabA = workspace.openFile(rootURL.appendingPathComponent("A.swift"), inGroup: leftGroupID)
        let tabB = workspace.openFile(rootURL.appendingPathComponent("B.swift"), inGroup: leftGroupID)
        let createdRightGroupID = workspace.splitAndMoveTab(id: tabB.id, fromGroup: leftGroupID, axis: .vertical)
        let rightGroupID = try #require(createdRightGroupID)
        let tabC = workspace.openFile(rootURL.appendingPathComponent("C.swift"), inGroup: rightGroupID)

        let closed = workspace.closeAllTabs(inGroup: rightGroupID)
        #expect(closed == [tabB.id, tabC.id])
        #expect(workspace.mainPaneRoot.allTabGroups.count == 1)
        #expect(workspace.activeGroupID == leftGroupID)
        #expect(workspace.activeGroup?.tabs.map(\.id) == [tabA.id])
    }

    @Test("closeUnmodifiedTabs closes clean files and diffs while preserving dirty files, terminals, and project tree")
    func closeUnmodifiedTabs() throws {
        var workspace = WorkspaceContext(rootURL: rootURL)
        let groupID = workspace.activeGroupID

        let cleanFile = workspace.openFile(rootURL.appendingPathComponent("Clean.swift"), inGroup: groupID)
        let dirtyFile = workspace.openFile(rootURL.appendingPathComponent("Dirty.swift"), inGroup: groupID)
        workspace.markTabDirty(id: dirtyFile.id, isDirty: true)
        let diffTab = workspace.openDiff(rootURL.appendingPathComponent("Diff.swift"), staged: false, inGroup: groupID)
        let treeTab = workspace.openProjectTree(inGroup: groupID)
        let session = TerminalSession(title: "zsh", workingDirectory: rootURL)
        let terminalTab = workspace.openTerminal(session, inGroup: groupID)

        #expect(cleanFile.isUnmodifiedClosable)
        #expect(diffTab.isUnmodifiedClosable)
        #expect(!treeTab.isUnmodifiedClosable)
        #expect(!terminalTab.isUnmodifiedClosable)
        let updatedDirty = try #require(workspace.mainPaneRoot.tab(withID: dirtyFile.id))
        #expect(!updatedDirty.isUnmodifiedClosable)

        let closed = workspace.closeUnmodifiedTabs(inGroup: groupID)
        #expect(closed == [cleanFile.id, diffTab.id])

        let group = try #require(workspace.mainPaneRoot.group(for: groupID))
        #expect(group.tabs.map(\.id) == [dirtyFile.id, treeTab.id, terminalTab.id])

        #expect(workspace.closeUnmodifiedTabs(inGroup: groupID).isEmpty)
    }
}

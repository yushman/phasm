import Foundation
import Testing
@testable import PhasmCore

@Suite("WorkspaceSyncTests")
struct WorkspaceSyncTests {
    @Test("WorkspaceContext and WorkspaceState match symlink-resolved paths in openFile, openDiff, and applyExternalFileChange")
    func symlinkResolvedPathMatching() throws {
        let baseDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-ws-sync-\(UUID().uuidString)", isDirectory: true)
        let realDir = baseDir.appendingPathComponent("real", isDirectory: true)
        let linkDir = baseDir.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createDirectory(at: realDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        try FileManager.default.createSymbolicLink(at: linkDir, withDestinationURL: realDir)

        let realFile = realDir.appendingPathComponent("sample.swift")
        let linkFile = linkDir.appendingPathComponent("sample.swift")
        try Data("let x = 1\n".utf8).write(to: realFile)

        // WorkspaceContext
        var context = WorkspaceContext(rootURL: linkDir)
        let ctxFileTab1 = context.openFile(linkFile)
        let ctxFileTab2 = context.openFile(realFile)
        #expect(ctxFileTab1.id == ctxFileTab2.id)
        #expect(context.activeGroup?.tabs.count == 1)

        let ctxDiffTab1 = context.openDiff(linkFile, staged: false)
        let ctxDiffTab2 = context.openDiff(realFile, staged: false)
        #expect(ctxDiffTab1.id == ctxDiffTab2.id)
        #expect(context.activeGroup?.tabs.count == 2)

        let ctxReload = context.applyExternalFileChange(at: realFile)
        #expect(ctxReload == .autoReload(tabID: ctxFileTab1.id))

        // WorkspaceState
        var state = WorkspaceState(rootURL: linkDir)
        let stateFileTab1 = state.openFile(linkFile)
        let stateFileTab2 = state.openFile(realFile)
        #expect(stateFileTab1.id == stateFileTab2.id)
        #expect(state.editorTabs.count == 1)

        let stateDiffTab1 = state.openDiff(linkFile, staged: true)
        let stateDiffTab2 = state.openDiff(realFile, staged: true)
        #expect(stateDiffTab1.id == stateDiffTab2.id)
        #expect(state.editorTabs.count == 2)

        let stateReload = state.applyExternalFileChange(at: realFile)
        #expect(stateReload == .autoReload(tabID: stateFileTab1.id))
    }

    @Test("openFile in target workspace opens file or scratch file, keeps source tab, and switches active workspace")
    func openFileInTargetWorkspace() throws {
        let baseDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-open-in-ws-\(UUID().uuidString)", isDirectory: true)
        let wsADir = baseDir.appendingPathComponent("ws-a", isDirectory: true)
        let wsBDir = baseDir.appendingPathComponent("ws-b", isDirectory: true)
        let scratchDir = baseDir.appendingPathComponent("scratches", isDirectory: true)
        try FileManager.default.createDirectory(at: wsADir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wsBDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: scratchDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        let fileA = wsADir.appendingPathComponent("notes.swift")
        let scratchFile = scratchDir.appendingPathComponent("scratch-1.txt")
        try Data("let a = 1\n".utf8).write(to: fileA)
        try Data("scratch\n".utf8).write(to: scratchFile)

        var wsA = WorkspaceContext(rootURL: wsADir)
        let sourceTab = wsA.openFile(fileA)
        let wsB = WorkspaceContext(rootURL: wsBDir)

        var appState = AppWorkspaceState(workspaces: [wsA, wsB], activeWorkspaceID: wsA.id)

        // Open fileA in wsB (default selectWorkspace: true)
        let openedInB = appState.openFile(fileA, inWorkspace: wsB.id)
        #expect(openedInB != nil)
        #expect(openedInB?.fileURL == fileA.standardizedFileURL)
        #expect(appState.activeWorkspaceID == wsB.id)
        // Source tab in wsA remains intact
        let wsAAfter = try #require(appState.workspaces.first(where: { $0.id == wsA.id }))
        #expect(wsAAfter.activeGroup?.tabs.contains(where: { $0.id == sourceTab.id }) == true)
        // Target workspace has the opened tab active
        let wsBAfter = try #require(appState.workspaces.first(where: { $0.id == wsB.id }))
        #expect(wsBAfter.activeTab?.id == openedInB?.id)

        // Re-opening same file in wsB reuses existing tab
        let reopenedInB = appState.openFile(fileA, inWorkspace: wsB.id)
        #expect(reopenedInB?.id == openedInB?.id)
        #expect(appState.workspaces.first(where: { $0.id == wsB.id })?.activeGroup?.tabs.count == 1)

        // Open scratch file in wsA with selectWorkspace: false
        let openedScratch = appState.openFile(scratchFile, inWorkspace: wsA.id, selectWorkspace: false)
        #expect(openedScratch != nil)
        #expect(openedScratch?.fileURL == scratchFile.standardizedFileURL)
        #expect(appState.activeWorkspaceID == wsB.id)

        // Unknown workspace ID returns nil and preserves activeWorkspaceID
        let unknownResult = appState.openFile(fileA, inWorkspace: UUID())
        #expect(unknownResult == nil)
        #expect(appState.activeWorkspaceID == wsB.id)
    }

    @Test("WorkspaceContext.openDiff reuses existing diff tab when switching between unstaged and staged")
    func openDiffReusesTabAcrossStagedState() {
        let root = URL(fileURLWithPath: "/tmp/phasm-diff-reuse")
        let fileURL = root.appendingPathComponent("App.swift")
        var context = WorkspaceContext(rootURL: root)

        let unstaged = context.openDiff(fileURL, staged: false)
        #expect(unstaged.kind == .diff(staged: false))
        #expect(context.activeGroup?.tabs.count == 1)

        let staged = context.openDiff(fileURL, staged: true)
        #expect(staged.id == unstaged.id)
        #expect(staged.kind == .diff(staged: true))
        #expect(context.activeGroup?.tabs.count == 1)
    }
}

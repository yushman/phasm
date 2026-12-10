import Foundation
import Testing
@testable import PhasmCore

@Suite("MultiWindowState")
struct MultiWindowStateTests {
    private func makeTempStore() -> (store: PhasmProjectStore, cleanup: () -> Void) {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhasmMultiWindowTests-\(UUID().uuidString)", isDirectory: true)
        let store = PhasmProjectStore(baseDirectory: tempRoot)
        return (store, { try? FileManager.default.removeItem(at: tempRoot) })
    }

    @Test("Round-trip save and load multiple windows with frames and activeWindowID")
    func roundTripMultipleWindows() throws {
        let (store, cleanup) = makeTempStore()
        defer { cleanup() }

        let projectA = PhasmProject(id: UUID(), name: "Alpha")
        let projectB = PhasmProject(id: UUID(), name: "Beta")
        let projectC = PhasmProject(id: UUID(), name: "Gamma")
        store.saveProjectAsync(projectA)
        store.saveProjectAsync(projectB)
        store.saveProjectAsync(projectC)

        let win1 = WindowSnapshot(
            id: UUID(),
            projectID: projectA.id,
            frame: WindowFrame(x: 100, y: 120, width: 1440, height: 900)
        )
        let win2 = WindowSnapshot(
            id: UUID(),
            projectID: projectB.id,
            frame: WindowFrame(x: 1600, y: 80, width: 1280, height: 800)
        )
        let win3 = WindowSnapshot(
            id: UUID(),
            projectID: projectC.id,
            frame: nil
        )

        let state = MultiWindowState(
            windows: [win1, win2, win3],
            activeWindowID: win2.id
        )

        store.saveMultiWindowAsync(state)
        store.flushPendingWrites()
        let loaded = try #require(store.loadMultiWindow())

        #expect(loaded == state)
        #expect(loaded.version == MultiWindowState.currentVersion)
        #expect(loaded.windows.count == 3)
        #expect(loaded.windows[0].frame == WindowFrame(x: 100, y: 120, width: 1440, height: 900))
        #expect(loaded.windows[1].frame == WindowFrame(x: 1600, y: 80, width: 1280, height: 800))
        #expect(loaded.windows[2].frame == nil)
        #expect(loaded.activeWindowID == win2.id)
    }

    @Test("Legacy session.json with lastProjectID migrates into single-window MultiWindowState")
    func legacySessionMigratesToMultiWindow() throws {
        let (store, cleanup) = makeTempStore()
        defer { cleanup() }

        let repoURL = store.baseDirectory.appendingPathComponent("repo", isDirectory: true)
        var workspace = WorkspaceContext(rootURL: repoURL, name: "Repo")
        let fileTab = workspace.openFile(repoURL.appendingPathComponent("main.swift"))
        let appState = AppWorkspaceState(workspaces: [workspace], activeWorkspaceID: workspace.id)
        let project = PhasmProject.snapshot(
            id: UUID(),
            name: "Legacy Project",
            appState: appState,
            sectionHeightRatios: [:]
        )

        store.saveProjectAsync(project)
        store.flushPendingWrites()
        try FileManager.default.createDirectory(at: store.baseDirectory, withIntermediateDirectories: true)
        try Data(#"{"lastProjectID":"\#(project.id.uuidString)"}"#.utf8).write(to: store.sessionFileURL, options: .atomic)

        let migrated = try #require(store.loadMultiWindow())
        #expect(migrated.version == MultiWindowState.currentVersion)
        #expect(migrated.windows.count == 1)
        #expect(migrated.windows[0].projectID == project.id)
        #expect(migrated.windows[0].frame == nil)
        #expect(migrated.activeWindowID == migrated.windows[0].id)

        let loadedProject = try #require(store.loadProject(id: migrated.windows[0].projectID))
        let restored = loadedProject.restoreAppState().appState
        #expect(restored.workspaces.count == 1)
        #expect(restored.workspaces[0].activeTab?.id == fileTab.id)
    }

    @Test("deleteProject prunes deleted project windows from MultiWindowState")
    func deleteProjectUpdatesMultiWindowState() throws {
        let (store, cleanup) = makeTempStore()
        defer { cleanup() }

        let projectA = PhasmProject(id: UUID(), name: "A")
        let projectB = PhasmProject(id: UUID(), name: "B")
        store.saveProjectAsync(projectA)
        store.saveProjectAsync(projectB)

        let winA = WindowSnapshot(projectID: projectA.id)
        let winB = WindowSnapshot(projectID: projectB.id)
        store.saveMultiWindowAsync(MultiWindowState(windows: [winA, winB], activeWindowID: winB.id))
        store.flushPendingWrites()

        try store.deleteProject(id: projectB.id)

        let updated = try #require(store.loadMultiWindow())
        #expect(updated.windows.map(\.projectID) == [projectA.id])
        #expect(updated.activeWindowID == winA.id)
    }

    @Test("Missing, corrupt, empty, or null-pointer session file returns nil")
    func missingOrCorruptSessionReturnsNil() throws {
        let (store, cleanup) = makeTempStore()
        defer { cleanup() }

        // Missing file
        #expect(store.loadMultiWindow() == nil)

        try FileManager.default.createDirectory(at: store.baseDirectory, withIntermediateDirectories: true)

        // Corrupt JSON
        try Data("{ not valid json".utf8).write(to: store.sessionFileURL, options: .atomic)
        #expect(store.loadMultiWindow() == nil)

        // Unrelated JSON object (must not falsely decode as legacy SessionPointer)
        try Data(#"{"unexpected": 42}"#.utf8).write(to: store.sessionFileURL, options: .atomic)
        #expect(store.loadMultiWindow() == nil)

        // Explicit null legacy pointer
        try Data(#"{"lastProjectID":null}"#.utf8).write(to: store.sessionFileURL, options: .atomic)
        #expect(store.loadMultiWindow() == nil)
    }

    @Test("MultiWindowState normalizes activeWindowID when missing or empty")
    func multiWindowStateNormalizesActiveWindowID() {
        let win1 = WindowSnapshot(projectID: UUID())
        let win2 = WindowSnapshot(projectID: UUID())

        let withUnknownActive = MultiWindowState(windows: [win1, win2], activeWindowID: UUID())
        #expect(withUnknownActive.activeWindowID == win1.id)

        let empty = MultiWindowState(windows: [], activeWindowID: UUID())
        #expect(empty.activeWindowID == nil)
    }
}

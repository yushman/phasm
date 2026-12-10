import Foundation
import Testing
@testable import PhasmCore

@Suite("ProjectStore")
struct ProjectStoreTests {
    @Test("Save and load multi-workspace project strips terminals and preserves non-terminal tabs, splits, active IDs, and ratios")
    func saveAndLoadMultiWorkspaceStripsTerminals() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhasmProjectStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = PhasmProjectStore(baseDirectory: tempRoot)

        let repoA = tempRoot.appendingPathComponent("repo-a", isDirectory: true)
        let repoB = tempRoot.appendingPathComponent("repo-b", isDirectory: true)
        let missingFile = repoA.appendingPathComponent("MissingButGraceful.swift")

        var wsA = WorkspaceContext(rootURL: repoA, name: "Repo A")
        let treeTabA = wsA.openProjectTree()
        let fileTabA = wsA.openFile(missingFile)
        let termSessionA = TerminalSession(title: "zsh 1", workingDirectory: repoA)
        let termTabA = wsA.openTerminal(termSessionA)
        // Active tab in primary group of wsA is currently the terminal tab!
        #expect(wsA.activeGroup?.activeTabID == termTabA.id)

        // Split wsA right with a diff tab and a terminal tab
        let diffTabA = MainTabItem(fileURL: repoA.appendingPathComponent("Change.swift"), kind: .diff(staged: true))
        let splitGroupA = wsA.splitGroup(axis: .vertical, newTab: diffTabA, ratio: 0.4)
        let termSessionA2 = TerminalSession(title: "claude", workingDirectory: repoA, initialCommand: "claude")
        wsA.openTerminal(termSessionA2, inGroup: splitGroupA)
        wsA.selectTab(id: diffTabA.id, inGroup: splitGroupA)

        // Workspace B has only a terminal tab in one split side and a file tab in the other
        var wsB = WorkspaceContext(rootURL: repoB, name: "Repo B")
        let termOnlyGroupB = wsB.activeGroupID
        let termSessionB = TerminalSession(title: "zsh", workingDirectory: repoB)
        wsB.openTerminal(termSessionB, inGroup: termOnlyGroupB)
        let fileTabB = MainTabItem(fileURL: repoB.appendingPathComponent("README.md"), kind: .file())
        let splitGroupB = wsB.splitGroup(axis: .horizontal, newTab: fileTabB, ratio: 0.65)

        let state = AppWorkspaceState(
            workspaces: [wsA, wsB],
            activeWorkspaceID: wsB.id,
            isSidebarVisible: false,
            visibleSections: [.workspaces, .git],
            focusedSection: .git,
            sidebarWidth: 312
        )
        let ratios: [SidebarSection: Double] = [
            .workspaces: 0.35,
            .git: 0.65,
        ]

        let projectID = UUID()
        let savedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let project = PhasmProject.snapshot(
            id: projectID,
            name: "Work Project",
            appState: state,
            sectionHeightRatios: ratios,
            updatedAt: savedDate
        )

        store.saveProjectAsync(project)
        store.flushPendingWrites()
        let loaded = try #require(store.loadProject(id: projectID))
        #expect(loaded == project)

        let restored = loaded.restoreAppState()
        let restoredState = restored.appState
        #expect(restoredState.workspaces.count == 2)
        #expect(restoredState.activeWorkspaceID == wsB.id)
        #expect(restoredState.isSidebarVisible == false)
        #expect(restoredState.visibleSections == [.workspaces, .git])
        #expect(restoredState.sidebarWidth == 312)
        #expect(restored.sectionHeightRatios[.workspaces] == 0.35)
        #expect(restored.sectionHeightRatios[.git] == 0.65)

        // Verify zero terminal tabs exist anywhere
        #expect(restoredState.allTerminalWorks().isEmpty)

        // Verify wsA split structure & fallback activeTabID
        let restoredWsA = restoredState.workspaces[0]
        #expect(restoredWsA.id == wsA.id)
        #expect(restoredWsA.activeGroupID == splitGroupA)
        guard case .split(let axisA, let ratioA, let firstA, let secondA) = restoredWsA.mainPaneRoot else {
            Issue.record("Expected split root in restored wsA")
            return
        }
        #expect(axisA == .vertical)
        #expect(ratioA == 0.4)
        guard case .tabs(let g1) = firstA, case .tabs(let g2) = secondA else {
            Issue.record("Expected leaf groups in restored wsA")
            return
        }
        #expect(g1.tabs.map(\.id) == [treeTabA.id, fileTabA.id])
        // Active tab in g1 was terminal, so it must fall back to the first remaining tab
        #expect(g1.activeTabID == treeTabA.id)
        #expect(g1.tabs[1].fileURL == missingFile.standardizedFileURL)

        #expect(g2.id == splitGroupA)
        #expect(g2.tabs.map(\.id) == [diffTabA.id])
        #expect(g2.tabs[0].kind == .diff(staged: true))
        #expect(g2.activeTabID == diffTabA.id)

        // Verify wsB split structure: terminal-only branch is collapsed so only the file-tab group remains
        let restoredWsB = restoredState.workspaces[1]
        #expect(restoredWsB.activeGroupID == splitGroupB)
        guard case .tabs(let bg) = restoredWsB.mainPaneRoot else {
            Issue.record("Expected collapsed single tab group in restored wsB, got \(restoredWsB.mainPaneRoot)")
            return
        }
        #expect(bg.id == splitGroupB)
        #expect(bg.tabs.map(\.id) == [fileTabB.id])
        #expect(bg.activeTabID == fileTabB.id)
    }

    @Test("PhasmProject collapses terminal-only split branch when restoreTerminals is false")
    func collapsesTerminalOnlySplitBranch() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhasmProjectStoreCollapse-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let repoA = tempRoot.appendingPathComponent("repo-a", isDirectory: true)
        let repoB = tempRoot.appendingPathComponent("repo-b", isDirectory: true)

        // Workspace A: file tab on left, terminal-only split on right; activeGroupID is the terminal-only group
        var wsA = WorkspaceContext(rootURL: repoA, name: "Repo A")
        let leftGroupA = wsA.activeGroupID
        let fileTabA = wsA.openFile(repoA.appendingPathComponent("App.swift"))
        let termTabA = MainTabItem(
            title: "zsh",
            kind: .terminal(TerminalSession(title: "zsh", workingDirectory: repoA))
        )
        let rightTermGroupA = wsA.splitGroup(axis: .vertical, newTab: termTabA, ratio: 0.5)
        #expect(wsA.activeGroupID == rightTermGroupA)

        // Workspace B: terminal-only tabs in BOTH sides of a split -> should collapse to a single empty root group
        var wsB = WorkspaceContext(rootURL: repoB, name: "Repo B")
        wsB.openTerminal(TerminalSession(title: "zsh 1", workingDirectory: repoB))
        let termTabB2 = MainTabItem(
            title: "zsh 2",
            kind: .terminal(TerminalSession(title: "zsh 2", workingDirectory: repoB))
        )
        wsB.splitGroup(axis: .horizontal, newTab: termTabB2, ratio: 0.5)

        let state = AppWorkspaceState(workspaces: [wsA, wsB], activeWorkspaceID: wsA.id)
        let project = PhasmProject.snapshot(
            name: "Collapse Test",
            appState: state,
            sectionHeightRatios: [:]
        )

        // Restoring with restoreTerminals: false strips terminals and collapses terminal-only branches
        let restored = project.restoreAppState(restoreTerminals: false).appState
        guard case .tabs(let restoredGroupA) = restored.workspaces[0].mainPaneRoot else {
            Issue.record("Expected collapsed restored root for wsA")
            return
        }
        #expect(restoredGroupA.id == leftGroupA)
        #expect(restoredGroupA.tabs.map(\.id) == [fileTabA.id])
        #expect(restored.workspaces[0].activeGroupID == leftGroupA)

        guard case .tabs(let restoredGroupB) = restored.workspaces[1].mainPaneRoot else {
            Issue.record("Expected single empty restored root group for wsB")
            return
        }
        #expect(restoredGroupB.tabs.isEmpty)

        // Legacy saved layout containing a split with an empty branch collapses on restore
        let legacyEmptyGroup = SavedTabGroup(id: UUID(), tabs: [], activeTabID: nil)
        let legacyFileGroup = SavedTabGroup(
            id: UUID(),
            tabs: [SavedTabItem(title: "Main.swift", kind: .file(path: repoA.appendingPathComponent("Main.swift").path))],
            activeTabID: nil
        )
        let legacyWorkspace = SavedWorkspaceSnapshot(
            id: UUID(),
            rootPath: repoA.path,
            name: "Legacy",
            mainPaneRoot: .split(axis: .vertical, ratio: 0.5, first: .tabs(legacyEmptyGroup), second: .tabs(legacyFileGroup)),
            activeGroupID: legacyEmptyGroup.id
        )
        let restoredLegacy = legacyWorkspace.toWorkspaceContext()
        guard case .tabs(let restoredLegacyGroup) = restoredLegacy.mainPaneRoot else {
            Issue.record("Expected legacy empty split branch to collapse on restore")
            return
        }
        #expect(restoredLegacyGroup.id == legacyFileGroup.id)
        #expect(restoredLegacy.activeGroupID == legacyFileGroup.id)
    }

    @Test("restoreAppState(restoreTerminals: true) restores shell terminals, command terminals, pinned state, and terminal splits")
    func restoresTerminalsWhenEnabled() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhasmProjectStoreRestoreTerminals-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = PhasmProjectStore(baseDirectory: tempRoot)
        let repo = tempRoot.appendingPathComponent("repo", isDirectory: true)
        let subdir = repo.appendingPathComponent("Sources/Core", isDirectory: true)

        var ws = WorkspaceContext(rootURL: repo, name: "Repo")
        let fileTab = ws.openFile(repo.appendingPathComponent("README.md"))

        let shellSessionID = UUID()
        let splitLeafID = UUID()
        let splitRoot = TerminalSplitNode.split(
            axis: .vertical,
            ratio: 0.45,
            first: .leaf(sessionID: shellSessionID),
            second: .leaf(sessionID: splitLeafID)
        )
        let shellSession = TerminalSession(
            id: shellSessionID,
            title: "Core Shell",
            workingDirectory: subdir,
            splitRoot: splitRoot
        )
        let shellTab = ws.openTerminal(shellSession)

        let agentSession = TerminalSession(
            title: "Claude Code",
            workingDirectory: repo,
            initialCommand: "claude --settings /tmp/phasm-claude-hooks-temp.json",
            persistedInitialCommand: "claude"
        )
        let agentTab = MainTabItem(title: "Claude Code", kind: .terminal(agentSession), isPinned: true)
        let splitGroupID = ws.splitGroup(axis: .vertical, newTab: agentTab, ratio: 0.6)

        let state = AppWorkspaceState(workspaces: [ws], activeWorkspaceID: ws.id)
        let project = PhasmProject.snapshot(
            name: "Terminal Restore",
            appState: state,
            sectionHeightRatios: [:]
        )

        store.saveProjectAsync(project)
        store.flushPendingWrites()
        let loaded = try #require(store.loadProject(id: project.id))

        let restored = loaded.restoreAppState(restoreTerminals: true).appState
        let restoredWs = try #require(restored.workspaces.first)
        #expect(restoredWs.activeGroupID == splitGroupID)

        guard case .split(let axis, let ratio, let first, let second) = restoredWs.mainPaneRoot else {
            Issue.record("Expected split root to be preserved when restoreTerminals is true")
            return
        }
        #expect(axis == .vertical)
        #expect(ratio == 0.6)

        guard case .tabs(let leftGroup) = first, case .tabs(let rightGroup) = second else {
            Issue.record("Expected leaf groups")
            return
        }

        let restoredShellTab = try #require(leftGroup.tabs.first(where: { $0.id == shellTab.id }))
        #expect(restoredShellTab.title == "Core Shell")
        #expect(restoredShellTab.isPinned == false)
        guard case .terminal(let restoredShellSession) = restoredShellTab.kind else {
            Issue.record("Expected terminal tab")
            return
        }
        #expect(restoredShellSession.id == shellSessionID)
        #expect(restoredShellSession.workingDirectory == subdir.standardizedFileURL)
        #expect(restoredShellSession.initialCommand == nil)
        #expect(restoredShellSession.splitRoot == splitRoot)
        #expect(leftGroup.tabs.contains(where: { $0.id == fileTab.id }))

        let restoredAgentTab = try #require(rightGroup.tabs.first(where: { $0.id == agentTab.id }))
        #expect(restoredAgentTab.title == "Claude Code")
        #expect(restoredAgentTab.isPinned == true)
        guard case .terminal(let restoredAgentSession) = restoredAgentTab.kind else {
            Issue.record("Expected agent terminal tab")
            return
        }
        #expect(restoredAgentSession.workingDirectory == repo.standardizedFileURL)
        #expect(restoredAgentSession.initialCommand == "claude")
        #expect(restoredAgentSession.persistedInitialCommand == "claude")
    }

    @Test("Decodes legacy project JSON without terminal tabs cleanly")
    func decodesLegacyProjectJSONWithoutTerminals() throws {
        let projectID = UUID()
        let workspaceID = UUID()
        let groupID = UUID()
        let fileTabID = UUID()
        let treeTabID = UUID()

        let legacyJSON = """
        {
          "activeWorkspaceID" : "\(workspaceID.uuidString)",
          "id" : "\(projectID.uuidString)",
          "isSidebarVisible" : true,
          "name" : "Legacy Project",
          "sectionHeightRatios" : {
            "git" : 0.46,
            "terminals" : 0.27,
            "workspaces" : 0.27
          },
          "sidebarWidth" : 260,
          "updatedAt" : "2025-01-01T00:00:00Z",
          "visibleSections" : [
            "workspaces",
            "terminals",
            "git"
          ],
          "workspaces" : [
            {
              "activeGroupID" : "\(groupID.uuidString)",
              "id" : "\(workspaceID.uuidString)",
              "mainPaneRoot" : {
                "tabs" : {
                  "_0" : {
                    "activeTabID" : "\(fileTabID.uuidString)",
                    "id" : "\(groupID.uuidString)",
                    "tabs" : [
                      {
                        "id" : "\(treeTabID.uuidString)",
                        "isPinned" : false,
                        "kind" : {
                          "projectTree" : {}
                        },
                        "title" : "Files"
                      },
                      {
                        "id" : "\(fileTabID.uuidString)",
                        "isPinned" : true,
                        "kind" : {
                          "file" : {
                            "path" : "/tmp/legacy/main.swift"
                          }
                        },
                        "title" : "main.swift"
                      }
                    ]
                  }
                }
              },
              "name" : "Legacy Repo",
              "recentFilePaths" : [],
              "rootPath" : "/tmp/legacy"
            }
          ]
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let project = try decoder.decode(PhasmProject.self, from: Data(legacyJSON.utf8))
        #expect(project.id == projectID)

        let restored = project.restoreAppState(restoreTerminals: true).appState
        let ws = try #require(restored.workspaces.first)
        #expect(ws.activeGroup?.tabs.map(\.id) == [treeTabID, fileTabID])
        #expect(ws.activeTab?.id == fileTabID)
        #expect(ws.activeTab?.isPinned == true)
    }

    @Test("listProjects sorts by updatedAt descending, and deleteProject removes project and clears legacy session pointer")
    func listLoadLastAndDeleteProject() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhasmProjectStoreLifecycle-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = PhasmProjectStore(baseDirectory: tempRoot)
        #expect(store.listProjects().isEmpty)
        #expect(store.loadMultiWindow() == nil)

        let older = PhasmProject(
            id: UUID(),
            name: "Older",
            updatedAt: Date(timeIntervalSince1970: 1000)
        )
        let newer = PhasmProject(
            id: UUID(),
            name: "Newer",
            updatedAt: Date(timeIntervalSince1970: 2000)
        )
        let middle = PhasmProject(
            id: UUID(),
            name: "Middle",
            updatedAt: Date(timeIntervalSince1970: 1500)
        )

        store.saveProjectAsync(older)
        store.saveProjectAsync(newer)
        store.saveProjectAsync(middle)
        store.flushPendingWrites()

        let listed = store.listProjects()
        #expect(listed.map(\.id) == [newer.id, middle.id, older.id])

        try Data(#"{"lastProjectID":"\#(middle.id.uuidString)"}"#.utf8).write(to: store.sessionFileURL, options: .atomic)
        #expect(store.loadMultiWindow()?.windows.first?.projectID == middle.id)

        try store.deleteProject(id: middle.id)
        #expect(store.loadProject(id: middle.id) == nil)
        #expect(store.loadMultiWindow() == nil)
        #expect(store.listProjects().map(\.id) == [newer.id, older.id])
    }

    @Test("ProjectStore persists/restores externalSessionID and externalAgentKind and decodes legacy terminal JSON")
    func persistsExternalSessionAndDecodesLegacyTerminalJSON() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhasmProjectStoreExternalSession-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = PhasmProjectStore(baseDirectory: tempRoot)
        let repo = tempRoot.appendingPathComponent("repo", isDirectory: true)

        var ws = WorkspaceContext(rootURL: repo, name: "Repo")
        let agentSession = TerminalSession(
            title: "Claude Code",
            workingDirectory: repo,
            initialCommand: "claude-mm --skip-permissions --settings /tmp/h.json",
            persistedInitialCommand: "claude-mm --skip-permissions",
            externalSessionID: "sess-xyz-789",
            externalAgentKind: .claude
        )
        let agentTab = ws.openTerminal(agentSession)

        let state = AppWorkspaceState(workspaces: [ws], activeWorkspaceID: ws.id)
        let project = PhasmProject.snapshot(
            name: "Resume Project",
            appState: state,
            sectionHeightRatios: [:]
        )

        store.saveProjectAsync(project)
        store.flushPendingWrites()
        let loaded = try #require(store.loadProject(id: project.id))
        let restored = loaded.restoreAppState(restoreTerminals: true).appState
        let restoredWs = try #require(restored.workspaces.first)
        let restoredTab = try #require(restoredWs.activeGroup?.tabs.first(where: { $0.id == agentTab.id }))
        guard case .terminal(let restoredSession) = restoredTab.kind else {
            Issue.record("Expected terminal tab")
            return
        }
        #expect(restoredSession.persistedInitialCommand == "claude-mm --skip-permissions")
        #expect(restoredSession.externalSessionID == "sess-xyz-789")
        #expect(restoredSession.externalAgentKind == .claude)

        // Legacy saved terminal JSON without externalSessionID / externalAgentKind decodes cleanly
        let legacyProjectID = UUID()
        let legacyWsID = UUID()
        let legacyGroupID = UUID()
        let legacyTabID = UUID()
        let legacySessionID = UUID()
        let legacyJSON = """
        {
          "activeWorkspaceID" : "\(legacyWsID.uuidString)",
          "id" : "\(legacyProjectID.uuidString)",
          "isSidebarVisible" : true,
          "name" : "Legacy Terminal Project",
          "sectionHeightRatios" : {
            "git" : 0.46,
            "terminals" : 0.27,
            "workspaces" : 0.27
          },
          "sidebarWidth" : 260,
          "updatedAt" : "2025-01-01T00:00:00Z",
          "visibleSections" : ["workspaces", "terminals", "git"],
          "workspaces" : [
            {
              "activeGroupID" : "\(legacyGroupID.uuidString)",
              "id" : "\(legacyWsID.uuidString)",
              "mainPaneRoot" : {
                "tabs" : {
                  "_0" : {
                    "activeTabID" : "\(legacyTabID.uuidString)",
                    "id" : "\(legacyGroupID.uuidString)",
                    "tabs" : [
                      {
                        "id" : "\(legacyTabID.uuidString)",
                        "isPinned" : false,
                        "kind" : {
                          "terminal" : {
                            "initialCommand" : "claude",
                            "sessionID" : "\(legacySessionID.uuidString)",
                            "workingDirectoryPath" : "/tmp/legacy"
                          }
                        },
                        "title" : "Claude Code"
                      }
                    ]
                  }
                }
              },
              "name" : "Legacy Repo",
              "recentFilePaths" : [],
              "rootPath" : "/tmp/legacy"
            }
          ]
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decodedLegacy = try decoder.decode(PhasmProject.self, from: Data(legacyJSON.utf8))
        let restoredLegacy = decodedLegacy.restoreAppState(restoreTerminals: true).appState
        let legacyTab = try #require(restoredLegacy.workspaces.first?.activeGroup?.tabs.first)
        guard case .terminal(let legacySession) = legacyTab.kind else {
            Issue.record("Expected legacy terminal tab")
            return
        }
        #expect(legacySession.id == legacySessionID)
        #expect(legacySession.persistedInitialCommand == "claude")
        #expect(legacySession.externalSessionID == nil)
        #expect(legacySession.externalAgentKind == nil)
    }

    @Test("PhasmProject decodes unknown raw section names in visibleSections without throwing")
    func decodesUnknownRawSectionNamesInVisibleSections() throws {
        let projectID = UUID()
        let workspaceID = UUID()
        let groupID = UUID()

        let json = """
        {
          "activeWorkspaceID" : "\(workspaceID.uuidString)",
          "id" : "\(projectID.uuidString)",
          "isSidebarVisible" : true,
          "name" : "Unknown Sections Project",
          "sectionHeightRatios" : {
            "git" : 0.46,
            "unknownLegacySection" : 0.30,
            "workspaces" : 0.27
          },
          "sidebarWidth" : 280,
          "updatedAt" : "2025-01-01T00:00:00Z",
          "visibleSections" : [
            "workspaces",
            "unknownLegacySection",
            "git",
            "anotherRemovedSection"
          ],
          "workspaces" : [
            {
              "activeGroupID" : "\(groupID.uuidString)",
              "id" : "\(workspaceID.uuidString)",
              "mainPaneRoot" : {
                "tabs" : {
                  "_0" : {
                    "id" : "\(groupID.uuidString)",
                    "tabs" : []
                  }
                }
              },
              "name" : "Repo",
              "recentFilePaths" : [],
              "rootPath" : "/tmp/repo"
            }
          ]
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let project = try decoder.decode(PhasmProject.self, from: Data(json.utf8))
        #expect(project.id == projectID)
        #expect(project.visibleSections == [.workspaces, .git])

        let restored = project.restoreAppState()
        #expect(restored.appState.visibleSections == [.workspaces, .git])

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let reencoded = try encoder.encode(project)
        let roundTripped = try decoder.decode(PhasmProject.self, from: reencoded)
        #expect(roundTripped == project)
    }

    @Test("Legacy PhasmProject JSON with gitHistory decodes cleanly dropping gitHistory")
    func decodesLegacyProjectJSONWithGitHistory() throws {
        #expect(PhasmProject.defaultSectionHeightRatios["gitHistory"] == nil)
        #expect(Set(PhasmProject.defaultSectionHeightRatios.keys) == Set(["workspaces", "git"]))

        let projectID = UUID()
        let workspaceID = UUID()
        let groupID = UUID()

        let legacyJSON = """
        {
          "activeWorkspaceID" : "\(workspaceID.uuidString)",
          "id" : "\(projectID.uuidString)",
          "isSidebarVisible" : true,
          "name" : "Legacy GitHistory Project",
          "sectionHeightRatios" : {
            "git" : 0.46,
            "gitHistory" : 0.30,
            "terminals" : 0.27,
            "workspaces" : 0.27
          },
          "sidebarWidth" : 280,
          "updatedAt" : "2025-01-01T00:00:00Z",
          "visibleSections" : [
            "workspaces",
            "terminals",
            "git",
            "gitHistory"
          ],
          "workspaces" : [
            {
              "activeGroupID" : "\(groupID.uuidString)",
              "id" : "\(workspaceID.uuidString)",
              "mainPaneRoot" : {
                "tabs" : {
                  "_0" : {
                    "id" : "\(groupID.uuidString)",
                    "tabs" : []
                  }
                }
              },
              "name" : "Repo",
              "recentFilePaths" : [],
              "rootPath" : "/tmp/repo"
            }
          ]
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let project = try decoder.decode(PhasmProject.self, from: Data(legacyJSON.utf8))
        #expect(project.id == projectID)
        #expect(project.visibleSections == [.workspaces, .git])

        let restored = project.restoreAppState()
        #expect(restored.appState.visibleSections == [.workspaces, .git])
        #expect(Set(restored.sectionHeightRatios.keys) == Set(SidebarSection.allCases))
        #expect(restored.sectionHeightRatios[.git] == 0.46)
    }

    @Test("Legacy PhasmProject JSON containing terminals in visibleSections and sectionHeightRatios decodes cleanly dropping terminals")
    func decodesLegacyProjectJSONWithTerminals() throws {
        #expect(PhasmProject.defaultSectionHeightRatios == [
            SidebarSection.workspaces.rawValue: 0.45,
            SidebarSection.git.rawValue: 0.55,
        ])

        let projectID = UUID()
        let workspaceID = UUID()
        let groupID = UUID()

        let legacyJSON = """
        {
          "activeWorkspaceID" : "\(workspaceID.uuidString)",
          "id" : "\(projectID.uuidString)",
          "isSidebarVisible" : true,
          "name" : "Legacy Terminals Project",
          "sectionHeightRatios" : {
            "git" : 0.46,
            "terminals" : 0.27,
            "workspaces" : 0.27
          },
          "sidebarWidth" : 280,
          "updatedAt" : "2025-01-01T00:00:00Z",
          "visibleSections" : [
            "workspaces",
            "terminals",
            "git"
          ],
          "workspaces" : [
            {
              "activeGroupID" : "\(groupID.uuidString)",
              "id" : "\(workspaceID.uuidString)",
              "mainPaneRoot" : {
                "tabs" : {
                  "_0" : {
                    "id" : "\(groupID.uuidString)",
                    "tabs" : []
                  }
                }
              },
              "name" : "Repo",
              "recentFilePaths" : [],
              "rootPath" : "/tmp/repo"
            }
          ]
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let project = try decoder.decode(PhasmProject.self, from: Data(legacyJSON.utf8))
        #expect(project.id == projectID)
        #expect(project.visibleSections == [.workspaces, .git])

        let restored = project.restoreAppState()
        #expect(restored.appState.visibleSections == [.workspaces, .git])
        #expect(Set(restored.sectionHeightRatios.keys) == Set([.workspaces, .git]))
        #expect(restored.sectionHeightRatios[.workspaces] == 0.27)
        #expect(restored.sectionHeightRatios[.git] == 0.46)

        // Legacy project with only "terminals" visible decodes to empty visibleSections and restores defaultVisibleSections
        let terminalsOnlyJSON = legacyJSON.replacingOccurrences(
            of: """
              "visibleSections" : [
                "workspaces",
                "terminals",
                "git"
              ],
            """,
            with: """
              "visibleSections" : [
                "terminals"
              ],
            """
        )
        let terminalsOnlyProject = try decoder.decode(PhasmProject.self, from: Data(terminalsOnlyJSON.utf8))
        #expect(terminalsOnlyProject.visibleSections.isEmpty)
        let restoredTerminalsOnly = terminalsOnlyProject.restoreAppState()
        #expect(restoredTerminalsOnly.appState.visibleSections == SidebarSection.defaultVisibleSections)
        #expect(restoredTerminalsOnly.appState.focusedSection == .workspaces)
    }

    @Test("links child worktree WorkspaceContext and clears parentWorkspaceID when parent is removed")
    func linksChildWorktreeAndClearsParentOnRemoval() {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhasmWorktreeLink-\(UUID().uuidString)", isDirectory: true)
        let parentURL = tempRoot.appendingPathComponent("repo", isDirectory: true)
        let otherParentURL = tempRoot.appendingPathComponent("other-repo", isDirectory: true)
        let wt1URL = tempRoot.appendingPathComponent("repo-worktrees/feat-a", isDirectory: true)
        let wt2URL = tempRoot.appendingPathComponent("repo-worktrees/feat-b", isDirectory: true)
        let otherWtURL = tempRoot.appendingPathComponent("other-worktrees/fix-c", isDirectory: true)

        var state = AppWorkspaceState()
        let parent = state.addOrSelectWorkspace(rootURL: parentURL)
        #expect(parent.parentWorkspaceID == nil)

        let otherParent = state.addOrSelectWorkspace(rootURL: otherParentURL)

        let child1 = state.addOrSelectWorkspace(
            rootURL: wt1URL,
            name: "feat-a",
            parentWorkspaceID: parent.id
        )
        #expect(child1.name == "feat-a")
        #expect(child1.parentWorkspaceID == parent.id)
        #expect(state.activeWorkspaceID == child1.id)

        // Re-selecting without parentWorkspaceID preserves existing link
        let reselected = state.addOrSelectWorkspace(rootURL: wt1URL)
        #expect(reselected.id == child1.id)
        #expect(reselected.parentWorkspaceID == parent.id)

        // Linking an already-open standalone workspace attaches parentWorkspaceID
        let standalone = state.addOrSelectWorkspace(rootURL: wt2URL)
        #expect(standalone.parentWorkspaceID == nil)
        let linked = state.addOrSelectWorkspace(
            rootURL: wt2URL,
            name: "feat-b",
            parentWorkspaceID: parent.id
        )
        #expect(linked.id == standalone.id)
        #expect(linked.parentWorkspaceID == parent.id)

        // Unrelated child under otherParent
        let otherChild = state.addOrSelectWorkspace(
            rootURL: otherWtURL,
            parentWorkspaceID: otherParent.id
        )
        #expect(otherChild.parentWorkspaceID == otherParent.id)

        // Removing parent clears parentWorkspaceID on its children only
        state.removeWorkspace(id: parent.id)
        let remainingChild1 = state.workspaces.first { $0.id == child1.id }
        let remainingChild2 = state.workspaces.first { $0.id == standalone.id }
        let remainingOtherChild = state.workspaces.first { $0.id == otherChild.id }
        #expect(remainingChild1?.parentWorkspaceID == nil)
        #expect(remainingChild2?.parentWorkspaceID == nil)
        #expect(remainingOtherChild?.parentWorkspaceID == otherParent.id)
    }

    @Test("round-trips parentWorkspaceID in SavedWorkspaceSnapshot and decodes legacy snapshots without it")
    func roundTripsParentWorkspaceIDAndDecodesLegacySnapshots() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhasmProjectStoreWorktree-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = PhasmProjectStore(baseDirectory: tempRoot)
        let parentURL = tempRoot.appendingPathComponent("repo", isDirectory: true)
        let wtURL = tempRoot.appendingPathComponent("repo-worktrees/feat-x", isDirectory: true)
        let orphanURL = tempRoot.appendingPathComponent("repo-worktrees/orphan", isDirectory: true)

        let parentWs = WorkspaceContext(rootURL: parentURL, name: "repo")
        let childWs = WorkspaceContext(rootURL: wtURL, name: "feat-x", parentWorkspaceID: parentWs.id)
        let missingParentID = UUID()
        let orphanWs = WorkspaceContext(rootURL: orphanURL, name: "orphan", parentWorkspaceID: missingParentID)

        let state = AppWorkspaceState(
            workspaces: [parentWs, childWs, orphanWs],
            activeWorkspaceID: childWs.id
        )
        let project = PhasmProject.snapshot(
            name: "Worktree Project",
            appState: state,
            sectionHeightRatios: [:],
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        #expect(project.workspaces[0].parentWorkspaceID == nil)
        #expect(project.workspaces[1].parentWorkspaceID == parentWs.id)
        #expect(project.workspaces[2].parentWorkspaceID == missingParentID)

        store.saveProjectAsync(project)
        store.flushPendingWrites()
        let loaded = try #require(store.loadProject(id: project.id))
        #expect(loaded == project)
        #expect(loaded.workspaces[1].parentWorkspaceID == parentWs.id)

        let restored = loaded.restoreAppState().appState
        #expect(restored.workspaces.count == 3)
        #expect(restored.workspaces[0].parentWorkspaceID == nil)
        #expect(restored.workspaces[1].parentWorkspaceID == parentWs.id)
        // Dangling parentWorkspaceID whose parent is absent is cleared on restore
        #expect(restored.workspaces[2].parentWorkspaceID == nil)

        // Legacy SavedWorkspaceSnapshot JSON without parentWorkspaceID decodes cleanly with nil
        let legacyWsID = UUID()
        let legacyGroupID = UUID()
        let legacySnapshotJSON = """
        {
          "activeGroupID" : "\(legacyGroupID.uuidString)",
          "id" : "\(legacyWsID.uuidString)",
          "mainPaneRoot" : {
            "tabs" : {
              "_0" : {
                "id" : "\(legacyGroupID.uuidString)",
                "tabs" : []
              }
            }
          },
          "name" : "Legacy Repo",
          "recentFilePaths" : [],
          "rootPath" : "/tmp/legacy"
        }
        """
        let decodedLegacy = try JSONDecoder().decode(
            SavedWorkspaceSnapshot.self,
            from: Data(legacySnapshotJSON.utf8)
        )
        #expect(decodedLegacy.id == legacyWsID)
        #expect(decodedLegacy.parentWorkspaceID == nil)
        #expect(decodedLegacy.toWorkspaceContext().parentWorkspaceID == nil)
    }
}

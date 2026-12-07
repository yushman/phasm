# Technical Debt & Known Limitations

## 1. Terminal `Cmd+Click` Plain-Text Link Navigation

- **Status**: Resolved
- **Location**: `PhasmTerminalSurfaceView.detectAndOpenPlainTextLink(with:)` in `Sources/PhasmApp/TerminalTabContentView.swift`
- **Resolution**: Vendored the `libghostty-spm` Swift wrapper into `Vendor/libghostty-spm` and exposed `TerminalSurface.gridMetrics()`, `TerminalSurface.viewportCellAtCursor()`, and `TerminalSurface.readViewportRow(_:)` backed directly by `ghostty_surface_read_text`. Replaced the synthetic triple-click workaround with direct viewport row reads at the clicked cell.



## 2. Keymaps and README
- No keymaps in readme
- Add ktymaps screen
- Add onbording to readme

## 3. God-File Decomposition Backlog
Large AppKit controllers and view files accumulate multiple responsibilities and should be split into focused coordinators/views once UI test coverage is available:
- `Sources/PhasmApp/AppMain.swift` (~4.3k LOC): application delegate, menu builder, window orchestration, document save/format, git refresh, plugin execution, onboarding, and theme switching.
- `Sources/PhasmApp/LeftSidebarViewController.swift`: workspace list, terminal works list, git changes/stashes table, branch/remote toolbar, and context menus.
- `Sources/PhasmApp/SettingsWindowController.swift`: General/Agents/File Types tabs, hooks management, CLI agent editor, and `AgentPromptController`.
- `Sources/PhasmApp/OnboardingWindowController.swift`: multi-step onboarding flow and inline setup controls.

## 4. Low-Severity Review Findings (L1–L15)
Recorded from the global code review for future cleanup:
- **L1** `Sources/PhasmCore/Control/AgyHookSupport.swift`: document `TERMINAL_STEP_TYPE` skip behavior in `Sources/PhasmCore/AGENTS.md`.
- **L2** `Sources/PhasmCore/Control/PhasmCLIParser.swift`: `event --session <invalid>` silently clears `sessionID` instead of throwing a parse error.
- **L3** `Sources/PhasmCore/Search/RipgrepSearchService.swift` & `Sources/PhasmCore/Config/PluginActionService.swift`: remove dead `candidateExecutablePaths` and unused `ProcessState.process`.
- **L4** `Sources/PhasmCore/Search/RipgrepSearchService.swift`: parses entire `rg --json` output before enforcing `maxResults` cap.
- **L5** Cross-module duplication: shell-quoting, JSON hook I/O, and TOML lexing across `Agy/Claude/CodexHookSupport`, `PhasmConfig`, `PhasmConfigWriter`; duplicated `RatioSplitView` and HUD panel boilerplate across `PhasmApp`.
- **L6** `Sources/PhasmCore/Terminal/TerminalLinkDetector.swift`: per-call `Set<Character>` allocations and O(N·M) `line.distance` calculations.
- **L7** `Sources/PhasmCore/Workspace/WorkspaceState.swift`: ~340 LOC of legacy types unused outside old tests.
- **L8** `Sources/PhasmCore/Workspace/FileTreeOperations.swift`: `uniqueDestinationURL` misses broken symlinks.
- **L9** `Sources/PhasmCore/Workspace/EditorEditing.swift`: `toggleLineComment` and `moveLines` split the entire file.
- **L10** `Sources/PhasmCore/Workspace/AppWorkspaceState.swift`: O((T+R)*D) `resolvingSymlinksInPath()` calls in `handleDeletedItems`.
- **L11** `Sources/PhasmCore/Workspace/AgentSessionState.swift`: `sanitizeSingleLine` traps when `maxLength <= 0`.
- **L12** `Sources/PhasmApp/TerminalTabContentView.swift`: strong `host` capture in `DispatchQueue.main.async` focus calls.
- **L13** `Sources/PhasmApp/AppMain.swift`: synchronous `classifyFile`/`String(contentsOf:)` on `@MainActor` during watcher/git reloads.
- **L14** `Sources/PhasmApp/SettingsWindowController.swift`: `abbreviateHomePath` prefix edge case (e.g. `/Users/alice2`) and optimistic `agentControlToggled` state drift.
- **L15** `Sources/PhasmApp/DesignTokens.swift` (re-parsing hex on every `PhasmColors` read), `Sources/PhasmApp/DiffContentView.swift` (1px gap when `reviewBar` is hidden), and dead `isReloadingTree` / `focusedSection` properties.

## 5. Antigravity Subagent Permission Prompts
- In Antigravity (`agy`), a subagent can occasionally block and surface a permission prompt in the main session. Phasm's Antigravity hook/status integration (`AgyHookSupport` / agent state handling) should detect and handle this blocked/waiting-for-permission state properly.

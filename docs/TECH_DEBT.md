# Technical Debt & Known Limitations

## 1. README Documentation Gaps
- Add a keyboard shortcuts summary/reference section to `README.md` and `README.ru.md` (the in-app Keymaps window and `docs/cookbook/shortcuts.md` are already implemented).
- Mention the in-app Onboarding / Welcome Guide in `README.md` and `README.ru.md`.

## 2. God-File Decomposition Backlog
Large AppKit controllers accumulate multiple responsibilities and should be split into focused coordinators/views once UI test coverage is available:
- `Sources/PhasmApp/AppMain.swift` (~7.6k LOC): application delegate, menu builder, window orchestration, document save/format, git refresh, plugin execution, onboarding, and theme switching.
- `Sources/PhasmApp/SettingsWindowController.swift` (~2.5k LOC): General/Agents/File Types tabs, hooks management, CLI agent editor, and `AgentPromptController`.
- `Sources/PhasmApp/OnboardingWindowController.swift` (~2.2k LOC): multi-step onboarding flow and inline setup controls.
- `Sources/PhasmApp/LeftSidebarViewController.swift` (~1.9k LOC): workspace list, terminal works list, git changes/stashes table, branch/remote toolbar, and context menus.

## 3. Antigravity Subagent Permission Prompts
- In Antigravity (`agy`), a subagent can occasionally block and surface a permission prompt in the main session. Phasm's Antigravity hook/status integration (`AgyHookSupport` / agent state handling) should detect and handle this blocked/waiting-for-permission state properly.

## 4. Low-Severity Review Findings
Recorded from the global code review for future cleanup:
- **L1** `Sources/PhasmCore/Control/AgyHookSupport.swift`: document `TERMINAL_STEP_TYPE` skip behavior in `Sources/PhasmCore/AGENTS.md`.
- **L2** `Sources/PhasmCore/Control/PhasmCLIParser.swift`: `event --session <invalid>` silently clears `sessionID` instead of throwing a parse error.
- **L3** `Sources/PhasmCore/Search/RipgrepSearchService.swift`: remove dead `candidateExecutablePaths`.
- **L4** `Sources/PhasmCore/Search/RipgrepSearchService.swift`: parses entire `rg --json` output before enforcing `maxResults` cap.
- **L5** Cross-module duplication: `shellQuote*` helpers across `Claude/Agy/CodexHookSupport`, `AgentSessionResume`, `PluginActionService`, `AppUpdateService`; JSON/TOML helpers across config/hook parsers; HUD panel and `NSSplitViewDelegate` boilerplate in `PhasmApp`.
- **L6** `Sources/PhasmCore/Terminal/TerminalLinkDetector.swift`: per-call `Set<Character>` allocations and O(N·M) `line.distance` calculations.
- **L7** `Sources/PhasmCore/Workspace/WorkspaceState.swift`: legacy types (`LayoutState`, `EditorTabKind`, `EditorTabItem`, `WorkspaceState`) unused outside old tests.
- **L8** `Sources/PhasmCore/Workspace/FileTreeOperations.swift`: `uniqueDestinationURL` uses `fileExists(atPath:)`, missing broken symlinks.
- **L9** `Sources/PhasmCore/Workspace/EditorEditing.swift`: `toggleLineComment` and `moveLines` split the entire file.
- **L10** `Sources/PhasmCore/Workspace/AppWorkspaceState.swift`: O((T+R)·D) `resolvedPath(for:)` calls in `handleDeletedItems`.
- **L11** `Sources/PhasmCore/Workspace/AgentSessionState.swift`: `sanitizeSingleLine` traps when `maxLength <= 0`.
- **L12** `Sources/PhasmApp/TerminalTabContentView.swift`: strong `host` capture in `DispatchQueue.main.async` focus calls.
- **L14** `Sources/PhasmApp/SettingsWindowController.swift`: `abbreviateHomePath` prefix edge case (e.g. `/Users/alice2`) and optimistic `agentControlToggled` state drift.
- **L15** `Sources/PhasmApp/DesignTokens.swift` (re-parsing hex on every `PhasmColors` read), `Sources/PhasmApp/DiffContentView.swift` (1px gap when `reviewBar` is hidden), and write-only `isReloadingTree` in `ProjectTreeViewController.swift`.

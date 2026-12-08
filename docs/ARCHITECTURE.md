# Phasm Architecture Specification

## 1. Purpose & Positioning

**Phasm** is a lightweight, open-source, macOS-first **AIDE (Agentic Integrated Development Environment)** licensed under **MIT / Apache-2.0**.

It is designed around **CLI AI agents** (e.g., Claude Code, Codex CLI, Antigravity, OpenCode, custom agent runners) while preserving **JetBrains IDEA-like ergonomics** for fast file navigation, diff review, and Git operations—without the memory overhead or startup latency of heavy LSP indexing.

Core principles:
- **Terminal-first, editor-assisted**: CLI agents live in first-class GPU-accelerated terminal sessions (`libghostty`); the editor and diff views react instantaneously to agent edits.
- **Zero-LSP responsiveness**: Syntax highlighting and structural navigation via `SwiftTreeSitter` + `ripgrep` instead of language servers.
- **Native macOS performance**: Swift 6 and AppKit core with Metal-backed terminal rendering and TextKit 2 editing.

---

## 2. Verified Local Environment

Recorded on target development host:
- **OS / Target**: macOS (`arm64-apple-macosx15.0`)
- **Installed**:
  - `Apple Swift version 6.1.2` (CommandLineTools)
  - `/usr/bin/git`
  - `/Applications/Ghostty.app`
- **Missing (required for later milestones)**:
  - `Xcode.app` (required for `xcodebuild` / `GhosttyKit.xcframework` packaging)
  - `zig` (required to compile `libghostty` from Ghostty source)
  - `rg` (`ripgrep`, required for project-wide `Find in Files`)
  - `xcodegen` (optional for `.xcodeproj` generation if needed alongside SwiftPM)

Because external package fetches and `GhosttyKit.xcframework` builds require network access and missing tools, the initial SwiftPM skeleton compiles offline using only Apple SDKs (`AppKit`, `Foundation`).

---

## 3. V2 Workspace-Centric Layout Model

```
+---+--------------------------+------------------------------------------------+
| T |  project         ⋮  [◧]  |  Unified Splittable Main Area                  |
| o |                          |  +---------------------+---------------------+ |
| o |  Workspaces              |  | Files | Code | Diff  | Terminal (Agent)    | |
| l |   > phasm                |  +---------------------+---------------------+ |
| R |       ● claude           |  |                     |                     | |
| a |     api-server           |  | STTextView /        | libghostty Metal    | |
| i |       ✓ codex            |  | DiffView /          | NSView              | |
| l |                          |  | File Tree           |                     | |
|   |  Git        [main ▾] ⋯   |  |                     |                     | |
|   |   3 changes              |  | (Arbitrary H/V      | (Split via          | |
|   |                          |  |  MainPaneNode       |  MainPaneNode)      | |
|   |                          |  |  tab groups)        |                     | |
+---+--------------------------+------------------------------------------------+
| workspace · branch (+a/-b) · changes | cursor · encoding · lang / cwd · proc  |
+-------------------------------------------------------------------------------+
```

1. **ToolRail**:
   - Far-left icon strip providing instant toggles and focus jumps to `Workspace Sidebar` sections (**Workspaces** `Cmd+2` / `Opt+F12` and—separated by a hairline divider—three Git view buttons: **Branches**, **Changes** with a corner indicator dot when working-tree changes exist, and **History**), followed by a divider and tool actions (`+` Add menu to open a workspace, launch a terminal / configured `AgentPreset`, or create a file/scratch, **Project Files** `Cmd+1`, and **Find in Files** `Cmd+Shift+F`).
2. **Collapsible `Workspace Sidebar`**:
   - **Header & Relocated `panel-left` Toggle**: Displays the active project title on the left and `openProjectButton` (`⋮`) plus the `panel-left` `sidebarToggleButton` at the trailing edge. When the sidebar is collapsed, the `panel-left` toggle moves to the main-area titlebar at `PhasmDesign.collapsedTabsLeadingInset` (immediately right of the macOS traffic lights, before the `MainTabGroupViewController` tabs or in `MainAreaViewController.emptyHeaderBar` when no workspaces are open).
   - **`Workspaces` (`WorkspaceSidebarBuilder`)**: Multi-workspace list showing all open project roots with each workspace's running `.terminal` tabs indented directly underneath (live activity, last command duration, exit status, and optional subdirectory suffix when `cwd` differs from the workspace root; subagents remain collapsible under each terminal). Clicking a terminal row switches to that workspace and focuses the corresponding terminal tab.
   - **`Git` (`GitPanelContainerView`)**: Unified single-row header (`"Git"` title on the left, right-aligned clickable branch pill anchored next to the `⋯` repository actions menu with a `>=` leading constraint from `"Git"`) and three rail-switched views scoped to the active workspace: **Branches** (`GitBranchesView`: `Recent`/`Local`/`Remote` tree, search, checkout, merge, rename/delete), **Changes** (`GitChangesView`: filterable tree/flat file list, multi-file checkbox or classic staging via `git_staging_mode`, folder context menu for batch history/send/stage/unstage/discard, stashes, commit/amend), and **History** (`GitHistoryView`: search, branch/file scope chips, date-grouped commits with inline details and `Checkout`/`Cherry-pick`/`Revert`).
3. **Unified Splittable `Main Area` & In-App Notification Center**:
   - Recursive binary layout (`MainPaneNode`) of `MainTabGroup` panes.
   - Any `MainTabGroup` can host any tab kind side-by-side: **`Files`** (`.projectTree`), **`Code`** (`.file`), **`Diff`** (`.diff`), **`Push Preview`**, and **`Terminal`** (`.terminal`).
   - Closing the last tab in a split branch automatically collapses that branch while keeping at least one root `MainTabGroup`.
   - A `⋮` (`More Actions`) `PhasmHoverButton` is mounted in the top-right `MainTabGroupViewController` header bar (after `splitRightButton` / `splitDownButton`, before `closePaneButton` when split) and at the trailing edge of `MainAreaViewController.emptyHeaderBar` when no workspaces are open, opening an `NSMenu` for toggling/clearing `NotificationCenterOverlayView` (hosted top-right below the header bar in `MainWindowController` for floating/stacked and expanded notification cards backed by a per-window `NotificationEventBus` and `AppNotificationStore`: temporary Git remote success toasts, persistent Git error cards with `.openGitConsole`, and urgent agent cards for `Needs Input` / `Error`, controlled by `enable_notifications`), `Command Palette…`, `Search Everywhere…`, `Next Attention Terminal`, `Navigate Back`, and `Navigate Forward`.
4. **Bottom 2-Segment `Statusbar`**:
   - **Left**: Active workspace name, current Git branch, ahead/behind counts, and working tree change count.
   - **Right**: Contextual active-tab details—cursor position (`Ln, Col`), file encoding, detected language, and `[Agent]` badge for code/diff tabs; or `cwd`, foreground process, command duration, and exit code for terminal tabs.

---

## 4. Tech Stack & Planned Dependencies

| Layer | Technology | Notes |
| --- | --- | --- |
| Language & Concurrency | **Swift 6** | Strict concurrency (`Sendable`, `@MainActor` UI isolation) |
| UI Framework | **AppKit** (+ selective **SwiftUI**) | AppKit for windows, `NSSplitViewController`, tabs, custom views; SwiftUI selectively for Preferences / modals |
| Terminal Engine | **`libghostty` (`Lakr233/libghostty-spm`)** | Embedded via `GhosttyTerminal` (`AppTerminalView`) & `TerminalController` (pinned `1.6.20260929` for Swift 6.1.2 compatibility) |
| Code Editor | **`STTextView` (`krzyzanowskim/STTextView`)** | TextKit 2 code editor with line-number gutter, current-line highlight, and `NSTextFinder` find bar (pinned `from: "2.4.1"` in `PhasmApp`) |
| Syntax Highlighting | **`STPluginNeon` (`krzyzanowskim/STTextView-Plugin-Neon`)** | Tree-sitter + `Neon` incremental syntax highlighting (`SwiftTreeSitter` + 20 bundled language grammars, pinned to `0.8.1` in `PhasmApp`) |
| Version Control | **Async `git` CLI** | `git status --porcelain=v2 --branch`, `diff`, `add`, `commit`, `switch` |
| File Watching | **`FSEvents`** | Low-overhead recursive directory monitoring |
| Project Search | **`ripgrep` (`rg --json`)** | Streaming structured search results for `Find in Files` |

External SwiftPM packages (all scoped strictly to `PhasmApp`, keeping `PhasmCore` pure Swift/Foundation):
- `Lakr233/libghostty-spm` (pinned `1.6.20260929` for Swift 6.1.2 compatibility)
- `krzyzanowskim/STTextView` (`from: "2.4.1"`)
- `krzyzanowskim/STTextView-Plugin-Neon` (pinned `0.8.1` commit `5a30db4` due to its revision-pinned `Neon` dependency)

---

## 5. Module Map

All domain logic lives in `PhasmCore` (UI-agnostic, testable with Swift Testing); `PhasmApp` binds `PhasmCore` to AppKit.

- **`App`**: `NSApplication` lifecycle, menu bar, `MainWindowController`, global/contextual key dispatch, workspace open entrypoints.
- **`Workspace`**: `AppWorkspaceState`, `WorkspaceContext`, multi-workspace management, `FSEvents` integration, `AgentChangeTracker`, recent/agent-touched file lists.
- **`Layout`**: `MainPaneNode`, `MainTabGroup`, `ToolRail` + collapsible `Workspace Sidebar` (toggled via `panel-left` in `LeftSidebarViewController` header when open, or `MainAreaViewController` / `MainTabGroupViewController` titlebar when closed) + unified splittable `Main Area` coordination, pane collapse/restore, maximize/restore (`Cmd+Shift+F12`).
- **`Sidebar`**: `SidebarSection` (`.workspaces`, `.git`), `WorkspaceSidebarBuilder` (`WorkspaceSidebarRow`: `.workspace`, `.terminal`, `.subagent`) rendering workspaces with nested terminals and collapsible subagents, and unified `Git` panel (`GitPanelContainerView` hosting `GitBranchesView`, `GitChangesView`, and `GitHistoryView` switched via `GitPanelTab` in `ToolRailView`).
- **`Editor & Files`**: `MainTabItem` (`.file`, `.diff`, `.projectTree`), lazy directory tree (`Files` tab), `STTextView` wrapper, `STPluginNeon` (`Neon` + `SwiftTreeSitter`) highlighter (`EditorLanguage`), `>1–2 MB` plain-text fallback, `DiffView` (`Unified` / `Side-by-Side`, hunk stage/revert, `F7`/`Shift+F7`).
- **`Terminal`**: `MainTabKind.terminal(TerminalSession)`, `TerminalSplitNode`, `GhosttyKit` Metal `NSView` host, `TerminalLinkDetector` + OSC 8 handling, command duration/exit metadata (`TerminalWorkItem`) displayed in nested `Workspaces` terminal rows.
- **`Config`**: `PhasmConfig`, `PhasmConfigWriter`, `AgentPreset`, `PhasmConfigLoader` (`~/.config/phasm/config.toml` + `.phasm.toml`, including `[[agents]]` and `enable_notifications`).
- **`Notifications`**: `AppNotification`, `AppNotificationKind`, `AppNotificationSeverity`, `AppNotificationSource`, `AppNotificationAction`, `AppNotificationStore`, and `@MainActor NotificationEventBus` (`PhasmCore`), paired with `NotificationCenterOverlayView` and the top-right `More Actions` overflow menu (`PhasmApp`).
- **`Git`**: Async `git` process runner (`GitService`), `GitStatusParser` (`--porcelain=v2`), `GitHistoryParser`, `GitHistoryGrouping`, `GitBranchTreeBuilder`, unified/side-by-side diff parser, patch application for `Stage Hunk` / `Revert Hunk`, `GitBlamePopoverController` (`⌥⌘B`), and `PushPreviewContentView` (pre-push diff preview for both Push and Force Push).

---

## 6. State Model

Core types in `Sources/PhasmCore/Workspace/AppWorkspaceState.swift` (with `TerminalSession`, `TerminalSplitNode`, and `AgentChangeTracker` in `WorkspaceState.swift` and `AgentPreset` in `Sources/PhasmCore/Config/PhasmConfig.swift`):

- **`AppWorkspaceState`**: Top-level multi-workspace state holding `workspaces: [WorkspaceContext]`, `activeWorkspaceID`, `isSidebarVisible`, `focusedSection: SidebarSection?` (`.workspaces` | `.git`), and `sidebarWidth`, paired with `GitPanelTab` (`.branches` | `.changes` | `.history`) for switching the unified Git panel view.
- **`WorkspaceContext`**: Per-project context holding `id`, `rootURL`, `name`, `mainPaneRoot: MainPaneNode`, `activeGroupID`, `recentFileURLs`, and `agentTracker: AgentChangeTracker`.
- **`MainPaneNode`**: Recursive binary tree (`.tabs(MainTabGroup)` | `.split(axis:ratio:first:second:)`) representing the unified splittable `Main Area`, with pure helpers for opening, selecting, closing (auto-collapsing empty branches), and splitting tab groups.
- **`MainTabGroup`**: Tab container (`id`, `tabs: [MainTabItem]`, `activeTabID`).
- **`MainTabItem` / `MainTabKind`**: Unified tab representation (`id`, `title`, `fileURL`, `kind: .file(line:column:) | .diff(staged:) | .projectTree | .terminal(TerminalSession)`, `isDirty`, `hasExternalUpdate`, `isPinned`).
- **`TerminalWorkItem`**: Cross-workspace projection (`workspaceID`, `workspaceName`, `tabID`, `groupID`, `session`, `lastCommandDurationNanos`, `lastExitCode`) grouped under each owning workspace by `WorkspaceSidebarBuilder`.
- **`TerminalSession` / `TerminalSplitNode`**: Terminal session metadata (`id`, `title`, `workingDirectory`, `foregroundProcess`, `activity: .idle | .running | .bell`, `splitRoot`, `lastCommandDurationNanos`, `lastExitCode`) and optional internal split tree.
- **`AgentPreset`**: Configured CLI agent runner (`id`, `name`, `command`) loaded from `PhasmConfig.defaultAgents` and `[[agents]]` TOML overrides/extensions.
- **`AgentChangeTracker`**: Distinguishes local editor writes from external agent edits using a **500ms editor-save suppression window** (with an injectable clock for deterministic tests) and records agent-touched URLs per workspace for badges and `Cmd+E` recents.

---

## 7. Key Data Flows

### 7.1 Agent File Edit -> Watcher -> UI Sync
1. CLI agent modifies a file on disk inside a `WorkspaceContext.rootURL`.
2. `FSEvents` emits file events, debounced over **150ms** to coalesce bursts.
3. `WorkspaceContext.applyExternalFileChange(at:)` delegates to `AgentChangeTracker`:
   - If saved by Phasm within the **500ms suppression window**: ignored (`.suppressed`).
   - If external: recorded as an **agent change**.
4. The workspace refreshes open **`Files`** (`.projectTree`) tabs and triggers async `git status --porcelain=v2 --branch` for the unified `Git` sidebar.
5. For open tabs matching the path across all `MainTabGroup`s in that workspace:
   - Clean `Code` tab (`isDirty == false`): reloads content automatically and shows the agent-edit badge.
   - Dirty `Code` tab (`isDirty == true`): preserves unsaved buffer, sets `hasExternalUpdate = true`, and shows a non-destructive **Reload / Keep** banner.
   - Open `Diff` tab: re-runs `git diff` and live-updates hunks.

### 7.2 Terminal Link Navigation (`Cmd+Click` / OSC 8)
1. User `Cmd+Click`s a line in a terminal tab or clicks an OSC 8 hyperlink.
2. `TerminalLinkDetector` extracts `path:line[:col]` candidates from the line text (filtering out URLs like `https://...` and timestamps like `12:34:56`).
3. Phasm resolves relative paths against the terminal session's `cwd` first, then falls back to `WorkspaceContext.rootURL`.
4. `WorkspaceContext.openFile(_:line:column:inGroup:)` opens or focuses the `.file` tab in the target `MainTabGroup` and scrolls to `line`/`column`.

### 7.3 Multi-Workspace & Nested Terminals in `Workspaces`
1. Opening a folder calls `AppWorkspaceState.addOrSelectWorkspace(rootURL:)`, creating or focusing a `WorkspaceContext`.
2. Launching an agent from `ToolRail` `+` (or the sidebar header `⋮` menu / Command Palette) uses a configured `AgentPreset` (`command`) to open a `.terminal` tab in the active `WorkspaceContext`.
3. `AppWorkspaceState.allTerminalWorks()` aggregates every `.terminal` tab across all open `WorkspaceContext`s, and `WorkspaceSidebarBuilder.buildRows(...)` nests each terminal directly under its owning workspace row (with collapsible subagents when agent status is enabled).
4. Clicking a nested terminal row in `Workspaces` invokes `AppWorkspaceState.focusTerminal(tabID:in:)`, switching `activeWorkspaceID` and focusing the owning `MainTabGroup` and tab.

### 7.4 Unified `Main Area` Splitting
1. Splitting a pane calls `MainPaneNode.splitGroup(id:axis:newTab:ratio:)`, replacing a `.tabs(MainTabGroup)` leaf with `.split(axis:ratio:first:second:)` containing any tab kind (`Files`, `Code`, `Diff`, or `Terminal`).
2. Closing a tab via `MainPaneNode.closeTab(id:in:)` removes empty split branches automatically, collapsing back toward the remaining sibling while preserving at least one root `MainTabGroup`.

---

## 8. Configuration & UX Specification

### 8.1 Configuration Files
- **Terminal config**: Inherits `~/.config/ghostty/config` directly via `libghostty` config loading (fonts, colors, keybinds, shell).
- **Phasm config**: `~/.config/phasm/config.toml` (global defaults & theme sync) + optional per-project `.phasm.toml` at workspace root.
- **Agent presets (`[[agents]]`)**: Built-in defaults (`Claude Code` -> `claude`, `Codex` -> `codex`, `Antigravity` -> `agy`, `OpenCode` -> `opencode`) can be overridden by name or extended with custom entries via `[[agents]]` tables (`name = "..."`, `command = "..."`).

### 8.2 DiffView
- **Modes**: `Unified` (default) with one-click toggle to `Side-by-Side`.
- **Hunk Actions**: `Stage Hunk` (`git apply --cached`) and `Revert Hunk` (`git checkout` / reverse patch on worktree).
- **Navigation**: `F7` (next change/hunk) and `Shift+F7` (previous change/hunk).

### 8.3 Context-Aware IDEA Keybindings

| Shortcut | Scope | Action |
| --- | --- | --- |
| `Cmd+1` | Global | Toggle / focus `Workspace Sidebar` (`Workspaces` / `Files`) |
| `Cmd+9` | Global | Toggle / focus `Workspace Sidebar` (`Git` — `Changes`) |
| `Opt+F12` / `Cmd+2` | Global | Toggle / focus `Workspaces` sidebar (workspaces with nested terminals & agent indicators) |
| `Cmd+Shift+F12` | Global | Maximize active `MainTabGroup` / restore unified split layout |
| `Cmd+Shift+O` | Global | Quick Open file picker (scoped to active `WorkspaceContext`) |
| `Cmd+Shift+F` | Global | Find in Files (`rg --json` in active `WorkspaceContext`) |
| `Cmd+E` | Global | Recent & Agent-touched files switcher |
| `Cmd+K` | Contextual (`firstResponder`) | In Git/Editor: Commit dialog; in Terminal: Clear scrollback |
| `Cmd+W` | Contextual (`firstResponder`) | Close active tab in focused `MainTabGroup` (or active terminal split leaf) |
| `Esc`, `Ctrl+*` | Terminal focused | Always passed directly to the PTY (never intercepted by IDE chrome) |

### 8.4 Entrypoint (MVP)
- **GUI-only for MVP**: `File -> Open...` (`Cmd+O`), `+` in `ToolRail` / `⋮` in `Workspace Sidebar` header, Recent Projects menu, and folder Drag & Drop onto the app window/dock icon.
- **Post-MVP**: CLI launcher `phasm .` via installed helper binary / URL scheme.

---

## 9. Technical Risks & Mitigations

1. **`GHOSTTY_RESOURCES_DIR` discovery**:
   - `libghostty` requires shell integration scripts and terminfo resources (`GHOSTTY_RESOURCES_DIR`).
   - *Mitigation*: Bundle resources inside `Phasm.app/Contents/Resources/ghostty` and set/pass `GHOSTTY_RESOURCES_DIR` explicitly before initializing `ghostty_app_t`, with fallback to `/Applications/Ghostty.app/Contents/Resources/ghostty` during local development.
2. **Synchronous `INITIAL_SIZE` / `CELL_SIZE` on surface creation**:
   - Creating a Ghostty surface before the `NSView` has non-zero bounds or backing scale factor can produce `0x0` grid geometry or broken PTY `TIOCSWINSZ`.
   - *Mitigation*: Defer `ghostty_surface_new` until the host `NSView` has valid `bounds.size > 0` and `window?.backingScaleFactor` (or update size synchronously in `viewDidMoveToWindow` / `layout`).
3. **`ghostty.h` hit-test & text-read C API verification**:
   - `Cmd+Click` link detection requires mapping mouse coordinates to terminal grid coordinates and reading the logical line text (or wrapped line) from `libghostty`.
   - *Mitigation*: Audit exact `ghostty.h` surface inspection APIs (`ghostty_surface_mouse_pos`, selection/text read callbacks, OSC 8 action callbacks) when integrating `GhosttyKit.xcframework`.
   - *Current Tech Debt*: With `Lakr233/libghostty-spm` (`1.6.20260929`), plain-text `Cmd+Click` link extraction uses an unreliable synthetic triple-click workaround because surface text-read APIs are `internal`. Tracked in [TECH_DEBT.md](./TECH_DEBT.md).
4. **Large file performance (`>1–2 MB`)**:
   - Running `SwiftTreeSitter` + TextKit 2 styling on multi-megabyte generated/minified files can stall the main thread.
   - *Mitigation*: Enforce a `1–2 MB` size threshold above which files open in plain-text mode (syntax highlighting and word-wrap disabled) with an explicit banner.

---

## 10. MVP Milestones

1. **M0 — Offline Skeleton (Current)**:
   - Architecture spec, SwiftPM package (`PhasmCore`, `PhasmApp`, `PhasmCoreTests`), core value types (`WorkspaceState`, `GitStatusParser`, `TerminalLinkDetector`, `AgentChangeTracker`), and 3-column AppKit shell.
2. **M1 — `GhosttyKit` Terminal Integration**:
   - Build `Vendor/GhosttyKit.xcframework` (`zig` + `Xcode.app`), embed Metal `NSView`, wire `~/.config/ghostty/config`, terminal tabs rail, and `TerminalSplitNode` splits.
3. **M2 — Editor & Tree-Sitter**:
   - Integrate `STTextView` + `SwiftTreeSitter`, `Project Tree` (`FSEvents`), `Cmd+Shift+O` Quick Open, `Cmd+Shift+F` (`rg --json`), and `>1–2 MB` plain-text fallback.
4. **M3 — Agent Reactivity & Git Diff**:
   - Wire `FSEvents` (150ms debounce) -> `AgentChangeTracker` (500ms suppression) -> auto-reload / Reload-Keep banner, `Git` sidebar, `DiffView` (`Unified` / `Side-by-Side`, `Stage Hunk` / `Revert Hunk`, `F7`/`Shift+F7`).
5. **M4 — Link Navigation & Polish**:
   - `Cmd+Click` / OSC 8 terminal-to-editor navigation, `Cmd+E` Recent/Agent-touched popup, `~/.config/phasm/config.toml` + `.phasm.toml`, packaging & notarization.

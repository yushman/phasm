# Changelog

All notable changes to Phasm will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

## [0.4.41] - 2026-12-21

### Fixed
- **Swift Exclusivity Crash on Workspace & Coordinator Transitions**: eliminated simultaneous-access (`swift_beginAccess` / `SIGABRT`) crashes introduced by `v0.4.40` coordinator extractions when opening/closing workspaces, switching projects, handling watched/file-tree changes, replaying focus history, sending review comments, saving dirty tabs, or navigating/comparing diffs.

## [0.4.40] - 2026-12-18

### Changed
- **Core vs Platform Architecture (`PhasmCore` / `PhasmApp`)**: extracted non-UI business logic, state machines, and coordinators (~5,650 LOC net) out of `PhasmApp` into `PhasmCore` across Git (`GitWorkspaceCoordinator`, `GitHistoryCoordinator`, `PushPreviewCoordinator`, `GitDiffCoordinator`, `GitWorktreeCoordinator`, `TurnDiffCoordinator`, `GitChangesRows`, `DiffInlineReviewTargeting`), Agent & Terminal routing (`ControlRequestRouter`, `AgentHookManager`, `TerminalControlEnvironment`, `AgentSessionLauncher`, `TerminalSessionEventReducer`, `AgentPromptPanelCoordinator`, `AgentPromptComposerState`, `AgentTimelineModels`), Workspace & File Tree (`WorkspaceLifecycleCoordinator`, `DocumentSaveCoordinator`, `FocusAndReferenceCoordinator`, `WorkspaceChangeCoalescer`, `FileTreeOperations`, `MainAreaState`, `SidebarLayoutMath`, `CommandPaletteCatalog`, `KeymapsCatalog`), Editor & Markdown (`EditorDocumentSession`, `MarkdownPreviewPipeline`), Search (`SearchEverywhereEngine`, `FilePreviewReader`), Updater (`UpdateDownloadCoordinator`, `AppUpdateInstaller`), Plugin RPC Bridge (`PluginWebViewBridge`), Settings (`SettingsDraftCoordinator`), Notifications (`NotificationOverlayState`), and `Platform/` service protocols, with 55 new unit tests in `PhasmCoreTests`.

### Fixed
- **CRLF Line Preview Splitting**: normalized `\r\n` before line splitting in `FilePreviewReader` so CRLF files split accurately in Find in Files previews.

## [0.4.39] - 2026-12-17

### Added
- **Favorite CLI Agent**: mark one CLI agent as favorite via the star toggle in **Settings → Agents → CLI Agents** (persisted as `favorite_agent` in `config.toml`), pinning it first with a `★` marker across all **Launch Agent** menus (Tool Rail `+`, tab bar `+`, Workspaces & Worktree context menus) and **Worktree Creation**.

### Fixed
- **Antigravity (`agy`) Compose Journal History**: prevent subagent hook events and subagent transcripts (`SYSTEM_MESSAGE` / `SYSTEM` without `USER_EXPLICIT`) from overwriting the active session's `externalSessionID` or replacing conversation history with subagent tool calls mid-step, and preserve loaded history on transient empty reloads.
- **Antigravity (`agy`) Full Transcript Loading**: prefer `transcript_full.jsonl` over compact `transcript.jsonl` (falling back to `transcript.jsonl` when absent) so long code blocks and markdown responses are not truncated when viewed or copied in the Agent Companion Panel.

## [0.4.38] - 2026-12-15

### Changed
- **New App Icon**: updated the macOS application icon (`AppIcon.svg`, transparent `AppIcon.png`, and `AppIcon.icns`) to the new golden-amber ghost design (`icon10`).
- **GitHub Pages Theme & Icons**: refreshed the landing page and Cookbook accent palette to match the new gold-amber icon (`#FFB800` / `#F27F0C` in dark mode, `#C26600` / `#E07A00` in light mode) with theme-aware header and favicon switching (`icon10` in dark mode, `icon9` in light mode).

## [0.4.37] - 2026-12-14

### Fixed
- **Editor Gutter Line Numbers**: incrementally update `EditorLineIndex` synchronously on text edits so lower line numbers no longer briefly jump by `+1` during typing before the folding debounce fires.
- **Antigravity (`agy`) Session Discovery**: filter out subagent transcripts (`SYSTEM_MESSAGE` / `SYSTEM` without `USER_INPUT` / `USER_EXPLICIT`) so raw subagent UUIDs no longer appear in the Sessions list or consume discovery slots.
- **Headless Hook Isolation**: skip `phasm hook` socket resolution when `PHASM_HEADLESS` is enabled (`1`/`true`) so headless agent subprocesses do not leak hook events into unrelated terminal tabs.

## [0.4.36] - 2026-12-13

### Added
- **Redesigned Agent Companion Panel (`⌘⇧E`)**: replaced the single-view prompt overlay with a 2-tab floating companion panel across **Claude Code**, **Codex**, **Antigravity**, and **OpenCode** (including read-only SQLite3 + legacy JSON fallback for OpenCode):
  - **Compose**: live current-session **Timeline Journal** with vertical rail, date headers, clamped user prompts (2 lines, `+ N more`), clamped assistant responses (3 lines with `</> lang · N lines` code badges when collapsed, 8-line clamped code blocks with `+ N more lines` and full-code Copy when expanded), clamped tool calls (2 lines), lazy 40-item windowing (`Show earlier (+N)`), live search, hover Copy & Insert actions, plus a pinned composer dock with inline upper-container swapping between Journal, `@` project files, and `/ Skills` (with click-to-insert `/skill`, read-only MCP list, and open-file in Phasm editor).
  - **Sessions**: borderless messenger-style session list grouped by date with 2-line last-message previews, branch/message/tool metadata, live search, `All projects` toggle, and in-tab journal drill-down with **Resume in TUI**.
- **Per-Agent `config_path` & `sessions_path` Configuration**: added optional `config_path` and `sessions_path` fields to `[[agents]]` in `config.toml` / `.phasm.toml` and **Settings → Agents → CLI Agents**, resolved in precedence `sessions_path` > `config_path` > environment (`CLAUDE_CONFIG_DIR` / `CODEX_HOME`) > agent defaults.

### Changed
- **Agent Brand Colors & Compact Status Icons**: applied brand-colored agent icons across tabs, the **Workspaces** sidebar, and the Agent Companion Panel (Claude `#D97757`, Codex `#10A37F`, Antigravity `#4E8CFF`, OpenCode `#A1A1AA`), removed the `"Agent"` text badge from tabs (using a compact `4.5pt` orange dot for agent-edited files while preserving manual dirty `●`), and replaced sidebar/tab status dots and text pills with compact `AgentStatusIconView` icons (calm breathing green dot for `Working`, orange pause for `Needs Input`, blue checkmark for `Done`, red circle for `Error`, hidden when `Idle`, while subagents keep their dots).

## [0.4.35] - 2026-12-11

### Added
- **WebView & TypeScript Plugin Views (`[[views]]`)**: plugins can declare `[[views]]` in `plugin.toml` (`id`, `name`, `entry`, `dev_url`, `icon`, `singleton`) to open interactive HTML/CSS/TypeScript UIs in native `WKWebView` tabs via Command Palette (`⇧⌘P`) under the new **Plugins** tab category, served over `phasm-plugin://` with path-traversal protection, Safari Web Inspector support (`isInspectable`), live `PhasmTheme` CSS variable injection, and a `window.phasm` JS bridge (`getContext`, `openFile`, `pasteToTerminal`, `exec`, streaming `spawn`/`kill` with batched output, and theme/context events).
- **Android Logcat Example Plugin**: added a zero-dependency TypeScript `[[views]]` example plugin in `examples/plugins/android-logcat/`.

### Changed
- **Movable & Resizable Agent Prompt Overlay**: the floating Agent Prompt panel (`⌘⇧E`) can now be dragged by its header and resized, persisting its custom terminal-relative position and size across tabs and launches; double-click the header to reset to defaults.

## [0.4.34] - 2026-12-10

### Fixed
- Prevented Phasm from holding `git` processes or locking `.git/index.lock`: read-only git commands and `ProjectFileIndex` now run with `GIT_OPTIONAL_LOCKS=0` and `--no-optional-locks -c gc.auto=0`, non-interactive environment variables, per-command timeouts, `Task` cancellation (`SIGTERM` -> `SIGKILL`), and bounded post-exit pipe draining.
- Coalesced per-workspace git refreshes and `FileWatcher` bursts in `PhasmApp`, avoided worktree re-discovery on plain file saves, cancelled stale turn-diff snapshots, bounded `pushPreview` log queries (`-n 200`), switched worktree status to `-unormal`, and replaced full-repo status fallback in diff loading with path-scoped `isUntracked`.

### Changed
- Removed dead/legacy code (including obsolete 3-pane `WorkspaceState` types and unused `right_terminal_width` config) and consolidated duplicated helpers across `PhasmCore` and `PhasmApp`.
- Added `.swift-format`, `.swiftlint.yml`, `.periphery.yml`, `Scripts/lint.sh`, and a GitHub Actions CI lint workflow.

## [0.4.33] - 2026-12-10

### Fixed
- Prevented vertical upward scroll drift when scrolling horizontally in the **Find in Files** (`⌘⇧F`) preview pane.

## [0.4.32] - 2026-12-10

### Added
- **Agent Prompt Overlay**: bottom-right floating HUD panel (`⌘⇧E` or animated `sparkles` ↔ `×` FAB shown only in agent terminals, staying visible below the panel and remaining open on focus loss) featuring a borderless 3-line input that grows upward, up to 5 recent in-memory prompts per pane (truncated to 3 lines, click to fill editor), inline `@` project file mentions replacing the history section while picking, a `+` attach menu (project files, images, and disk files), clipboard image paste (`⌘V`) with removable thumbnail chips, and separate **Paste** (`⇧⌘↩`) and **Send** (`⌘↩`) buttons.
- **Show Prompt Button Setting**: added **Settings → Agents → Show Prompt Button** (`show_prompt_button`, default `true`) to show or hide the floating prompt FAB in agent terminals while keeping `⌘⇧E` active.

### Changed
- **Tab Grouping Default**: enabled **Group Tabs** by default across workspaces.

## [0.4.31] - 2026-12-09

### Added
- **Tab Sorting & Grouping**: added toggleable **Group Tabs** (persisted) and one-shot **Sort Tabs** to the header `⋮` menu, organizing tabs across five categories (**Files**, **Agents**, **Terminals**, **CodeEditors**, **Diffs**) with vertical dividers between non-empty groups, category-aware insertion and drag-and-drop reordering, and automatic re-sorting when a terminal's agent status changes.
- **Collapsible Workspaces & Sidebar Menus**: workspaces now collapse and expand by clicking their open/closed folder icon with persisted collapse state, paired with a Workspaces `•••` header menu (**Open Workspace Folder…**, **Expand All Workspaces**, **Collapse All Workspaces**, **Show Non-Agent Terminals** toggle) and right-click context menus on workspace rows (**New Terminal**, **New File**, **Launch Agent ▸**, **New Worktree…**, **Prune Stale Worktrees**, **Reveal in Finder**, **Close Workspace**) and terminal rows (**Expand/Collapse Subagents**, **Close Terminal**, **Close Other Terminals**).

### Changed
- **Sidebar Tree Polish**: replaced straight vertical guide lines with classic tree connectors (`├`, `└`, `│`) across workspaces, worktrees, and subagents, moved the project switcher to a clickable title + chevron in the sidebar header, removed inline close/overflow buttons from workspace and terminal rows, and highlighted the active workspace with a blue left accent bar, `14pt` semibold title, and subtle dimming of inactive workspace blocks.
- **Tab Pills & Terminal Panes**: capped tab pill width at `180pt` with tail truncation and full title/path tooltips, and increased terminal pane padding to `4pt` on all sides in the terminal's background color.

### Fixed
- Cleared stale tab pill hover highlights when scrolling the horizontal tab bar.

## [0.4.30] - 2026-12-09

### Added
- **Lightweight Visual "Last Turn Diff"**: captures workspace-level snapshots via a throwaway `GIT_INDEX_FILE` + `git write-tree` on `OSC 7501` and hook turn transitions (never touching `.git/index`, surviving subsequent `stage`/`commit`), surfaced as a collapsible **Last Turn (N)** section at the top of **Git Changes** with `Prev`/`Next` turn-file navigation and batch inline review (`Send Review → Agent`).
- **Browser-Like Focus History**: global window-level focus stack across workspaces, tabs, and terminal splits via `⌘[` / `⌘]`, the **View** menu, Command Palette, and the header `⋮` menu, automatically skipping closed targets.
- **In-App Notification Center & Header Overflow Menu**: global `NotificationEventBus` supporting `Common` (auto-dismiss) and `Important` notifications from agents (`OSC 7501` / hooks) and Git, rendered as floating macOS-style cards with a collapsible stack (`Close all` / per-card dismiss), a `Pin Important Notifications` setting (`pin_important_notifications`, default `true`), and a top-right `⋮` **More Actions** menu.

### Fixed
- Preserved rich `OSC 7501` permission request messages from Claude Code instead of letting the generic `Notification` hook overwrite them.
- Activated macOS `UNUserNotificationCenter` unconditionally at launch in bundled `.app` builds without permanently caching transient authorization failures.
- Made file and directory paths selectable and copyable across editor, diff, project tree, and Find in Files path bars.

## [0.4.29] - 2026-12-08

### Added
- **Git Worktree Auto-Discovery & Lifecycle**: automatically discovers linked git worktrees via `git worktree list --porcelain` (including `.claude/worktrees` and `$CODEX_HOME/worktrees`) and displays them nested under their parent workspace in the **Workspaces** sidebar with branch name, dirty count, ahead/behind, and `stale` indicators.
- Lazy worktree workspace opening on click (preserving full editor, Git diff, inline review, and nested terminal/agent rows under the worktree without duplicating top-level workspaces) with backwards-compatible project persistence.
- Right-click context menus for worktree lifecycle management: **New Worktree…** (`../<repo>-worktrees/<name>` with optional branch name and agent/shell launch), **Open Terminal**, **Launch Agent ▸**, **Merge into `<branch>` & Remove** (aborting and preserving the worktree on merge conflict), **Remove Worktree** (with dirty/locked confirmation), **Prune Stale Worktrees**, and **Reveal in Finder**.

## [0.4.28] - 2026-12-08

### Fixed
- Pinned `Lakr233/libghostty-spm` build tooling commit in `Scripts/build-ghosttykit.sh` so CI builds of patched `GhosttyKit.xcframework` remain reproducible.

## [0.4.27] - 2026-12-08

### Added
- Native zero-config **OSC 7501 (Program Status Protocol)** support wired end-to-end through patched `libghostty` (`OSC 7501 ; ? ST` capability query + `idle`, `working`, `done`, `blocked` with `kind=permission|question|auth`, `error`, `progress`, `clear`, and `id` subagent records).
- Sidebar block-kind badges (`Permission`, `Question`, `Auth`, `Needs Input`), numeric progress (`Working 42%`), colored tab pill status indicators with tooltips, block-kind-tailored desktop notifications, and `Cmd+J` attention routing active by default even when `enable_agent_control = false`.
- Seamless last-write-wins coexistence between `OSC 7501` status updates and existing `phasm` socket hooks while preserving subagents and cold session resume metadata.

## [0.4.26] - 2026-12-07

### Added
- Inline offline **Mermaid** diagram rendering in **Markdown Preview** (`⌘⇧V`) with themed SVG output, an **Expand** pan/zoom overlay, a **Diagram / Source** toggle, **Copy SVG / Source** actions, and syntax error fallback.
- Standalone `.mmd` and `.mermaid` file preview support (`⌘⇧V`).

## [0.4.25] - 2026-12-07

### Fixed
- Fixed Find in Files code preview jumping or scrolling vertically when scrolling horizontally.

## [0.4.24] - 2026-12-07

### Fixed
- Clipped custom editor gutter drawing to view bounds so it no longer overpaints the tab bar and path bar on macOS 14+.

## [0.4.23] - 2026-12-06

### Added
- Custom Phasm-styled **Find & Replace** bar (`⌘F`, `⌘⌥F`, `⌘G`/`⌘⇧G`) with **Case Sensitive**, **Whole Word**, and **Regex** toggles, viewport-scoped match highlights, and background search/replace.
- **Multi-cursor editing** (`⌘D` contextual Add Next Occurrence in editor, `⌥Click` / `⌘Click` / `⌥⇧Click`, `⌥⌘↑`/`⌥⌘↓`, `Esc` to collapse) and **Smart Home** (`Home` / `⌘←`).
- **Go to Line** bar (`⌘L`, supports `line:column`) and clickable cursor status pill.
- Indent-based **Code Folding** (`⌘⌥[`, `⌘⌥]`, `⌘⌥⇧[`, `⌘⌥⇧]`) with a custom gutter featuring true line numbers, hover fold chevrons, inline `···` badges, and Git change markers.
- Multi-line auto-growing commit message input in **Git Changes** (`⌘↩` to commit).

## [0.4.22] - 2026-12-05

### Fixed
- Empty split panes can now be closed via the header close button, `Cmd+W`, or **View → Close Pane**.

## [0.4.21] - 2026-12-05

### Added
- Monochrome agent icons (**Claude Code**, **Codex**, **Antigravity**, **OpenCode**) in the **Workspaces** sidebar and terminal tabs whenever a known agent is detected in a terminal session.

### Changed
- Updated onboarding, landing page, and README screenshots.

## [0.4.20] - 2026-12-04

### Added
- Native **OpenCode** hooks integration and cold session resume (`opencode --session`).
- Right-click context menu on folders in **Git Changes** (**Git History for Folder**, **Send to Terminal**, **Stage**, **Unstage**, **Discard Changes…**) applying actions to all matching files in the folder in both unified and classic staging modes while respecting active filters.
- Non-blocking in-app Git toast notifications in the bottom-right corner: auto-dismissing success toasts for remote operations (`Fetched`, `Pulled`, `Pushed`, `Force Pushed`, `Committed & Pushed`, `Updated Branch`) and persistent error toasts with a **Git Console** button for Git failures.
- **Settings** button (`⌘,`) pinned to the bottom of the left tool rail.

### Changed
- **Force Push…** from menus now opens **Push Preview** before pushing, and **Force Push…** stays enabled in Push Preview even with `0` ahead commits; added ellipsis to **Push…** menu items.
- Updated the Phasm app icon.
- Synced README, landing pages, and Cookbook documentation for features added since `v0.4.15`.

## [0.4.19] - 2026-12-04

### Changed
- Replaced the numeric **Git Changes** rail badge with a rounded corner indicator on the button (with the exact changed-file count shown in the tooltip).

### Fixed
- Download in-app update assets via the GitHub Releases Asset API (`Accept: application/octet-stream`) with automatic fallback to `browser_download_url` to avoid intermittent `HTTP 403` errors from GitHub's web edge.

## [0.4.18] - 2026-12-04

### Added
- Unified **Git** sidebar panel with left rail switcher (**Branches**, **Changes** with changed-file badge, **History**), right-aligned branch pill (`…/tail`, `↑`/`↓` counters), searchable `Recent` / `Local` / `Remote` branch tree with click-to-open action menu (`Checkout`, `Merge`, `New Branch from…`, `Update`, `Rename…`, `Delete…`), hover file-history icons, scope chips, date-grouped commits, and inline `%B` commit details with copy hash and `Checkout` / `Cherry-pick` / `Revert` actions.
- Cold resume for agent terminal sessions.

### Changed
- Merged the separate **Terminals** sidebar section into **Workspaces**: running terminals and collapsible subagents now appear directly under their owning workspace with vertical tree guides and inter-workspace spacing (`⌘2` / `⌥F12` now toggle **Workspaces**).
- Relocated the sidebar toggle button (`panel-left`) out of the left rail into the sidebar header (right of `⋮`) when open, and immediately right of the macOS traffic lights before tabs when collapsed.
- Added active left accent bars across all active tool rail buttons and bundled Lucide `git-compare-arrows` / `history` icons.

## [0.4.17] - 2026-12-03

### Added
- Pre-push diff preview tab (**Push Preview**) opened from all Push entry points (sidebar Push button, **Git → Push**, Command Palette) — shows target branch (`branch → remote/branch`), unpushed commits (`All Commits` aggregate + per-commit view), changed files list with status badges, embedded read-only diff viewer, and **Push** / **Force Push…** (`--force-with-lease`) actions.

### Fixed
- Removed horizontal scrollbar from the tab bar while preserving mouse wheel and trackpad scrolling.

## [0.4.16] - 2026-12-03

### Added
- Bundled offline Phasm Cookbook inside the app with ranked section search in Command Palette (`⌘⇧P`, or `?` prefix for Cookbook-only results), a native themed read-only Cookbook reader with anchor scrolling and internal `.md` link navigation, and **Help → Phasm Cookbook**.
- Git History for File, inline Git Blame popover (`⌥⌘B`), and multi-file staging in the Git panel.

## [0.4.15] - 2026-12-02

### Added
- Right-click **Compare Files** in the project file tree when exactly two files are selected to open a read-only unified/side-by-side diff tab (`left ↔ right`, works outside Git repositories) with a **Swap** button, hunk navigation (`F7` / `Shift+F7`), and **Open** opening both files at the selected hunk.

## [0.4.14] - 2026-12-02

### Added
- Right-click tab context menu **Open in Workspace** submenu for file, scratch, and diff tabs to open the file in another open workspace in the current window (flushing dirty scratch files automatically), switch to that workspace, and focus the editor while keeping the source tab open.

### Fixed
- Automatically clear stuck **Needs Input** agent status back to idle (clearing its attention reason) when focusing or selecting the terminal tab.

## [0.4.13] - 2026-12-02

### Added
- Configurable terminal font family and size (`terminal_font_name`, `terminal_font_size`) in Settings (**Terminals**) and `config.toml`, layering cleanly on top of `~/.config/ghostty/config` and falling back to Ghostty defaults when unset.
- Exclude binary files (`.class`, `.jar`, `.pyc`, `.o`, `.dylib`, archives, media, fonts, databases, etc.) from project search by default with an **Exclude binaries** toggle in Find in Files (`⌘⇧F`), plus `.gitignore`-aware file indexing in Search Everywhere (`⇧⇧`) and Quick Open (`⌘P`).
- Right-click context menu on main area tabs with **Close**, **Close Other Tabs**, **Close All Tabs**, **Close Unmodified Tabs**, **Copy Path**, **Copy Relative Path**, **Reveal in Finder**, and **Split Right** / **Split Down** (moving the tab into the new split).
- Native in-app updater (**Phasm → Check for Updates…**) with silent 24-hour automatic launch checks (`check_for_updates_automatically`), a Settings **Updates** card, a dedicated update window with release notes and download progress, CryptoKit SHA-256 verification, atomic `.app` swap and relaunch, and HTTP/HTTPS/SOCKS proxy support (including login-shell proxy env fallback).

## [0.4.12] - 2026-12-02

### Fixed
- Render safe block and inline HTML (with allowlist sanitization and HTML entities) in Markdown preview.
- Support opening HTTP/HTTPS URLs and arbitrary deeplinks (`slack://`, `vscode://`, `cursor://`, `mailto:`, etc.) on `⌘`-click from the embedded terminal.
- Skip redundant syntax highlighting passes in the visible editor range.

## [0.4.11] - 2026-12-01

### Added
- Optional `restore_terminals` setting (and Settings toggle) to re-launch previously open terminal tabs, split panes, working directories, and initial commands on relaunch or project switch.

### Fixed
- Fixed editor text disappearing after pasting until cursor interaction by re-laying out the TextKit 2 viewport when a post-layout scroll moves `visibleRect` outside `viewportBounds`.

## [0.4.10] - 2026-12-01

### Added
- Previous/Next file navigation buttons (`↑` / `↓`) in the diff view header to switch files in-place within the current Staged or Changes section.
- Git sidebar branch actions, live file filter, and collapsible directory tree view.

### Fixed
- Eliminated main-thread hangs caused by unbounded `AgentChangeTracker` growth and repeated `resolvingSymlinksInPath()` syscalls on every `syncUI()` during file watcher bursts.
- Offloaded TextMate grammar loading/tokenization, diff hunk tokenization/parsing, Git gutter calculation, project tree scanning and file mutations, editor file I/O and image decoding, Quick Open / Search Everywhere fuzzy filtering, Markdown preview rendering, config/project store persistence, and Ghostty theme parsing off the main thread.

## [0.4.9] - 2026-12-01

### Added
- Search Everywhere (`⇧⇧`) floating search with All / Classes / Files tabs (`Tab` or `⌘1`–`⌘3`) and fuzzy class/type symbol indexing across Swift, Kotlin, Java, TypeScript/JavaScript, Python, Go, Rust, C/C++, and more.
- Enhanced Find in Files (`⌘⇧F`) with Match Case toggle (`Aa`, `⌥⌘C`), file mask filters (`*.swift, *.ts`, exclusions like `!*.md`), and a live read-only syntax-highlighted preview pane below results.

### Fixed
- Pause Ghostty `CAMetalLayer` / display-link rendering when the window is occluded in the background, eliminating >1s delays when switching back to Phasm via `⌘Tab` while keeping background terminal wakeups draining.

## [0.4.8] - 2026-12-01

### Added
- Markdown preview (`⌘⇧V`) with JetBrains-style Edit/Preview icon switcher in the editor path bar and themed GFM rendering.
- Open HTML files directly in the default web browser from the editor path bar.
- Global scratch files (`⌘⇧N`, `File → Scratch Files`, ToolRail `+`, and tab bar `+`) stored in `~/Library/Application Support/Phasm/scratches/` with automatic empty-file cleanup on tab close and 30-day TTL pruning on startup.
- Homebrew Cask installation (`brew install --cask yushman/tap/phasm`) and automated Homebrew Tap updates on release.
- App description and clickable GitHub/Website links in the About dialog.

## [0.4.7] - 2026-11-30

### Added
- TextMate syntax highlighting (`ShikiCore`) with 45 built-in languages including Groovy, Gradle, Jenkinsfile, Dockerfile, HCL, Terraform, Kotlin, Scala, Protobuf, GraphQL, Nginx, Nix, and Zig.
- Filename pattern and shebang (`#!/...`) language auto-detection.
- Syntax highlighting in unified and side-by-side git diffs.
- `Custom...` theme editor dialog (HEX color table, live syntax preview, and saving custom themes to `config.toml`).

### Changed
- Reduced release binary size by replacing embedded Tree-sitter grammars with lightweight TextMate grammars.
- Updated default dark syntax palette to One Monokai.
- Updated app icon with clean transparent corners.

### Fixed
- Focus filename input immediately when opening the New File prompt and focus the editor after file creation.

## [0.4.6] - 2026-11-30

### Added
- Git status highlighting in the file tree.
- Git amend, force push, and isolated dev mode.
- `git grep` and pure-Swift search fallbacks when `ripgrep` is not installed.
- Git console window with error diagnostics.
- Recent projects menu for opening new windows and an enhanced folder picker.
- About menu item.

### Fixed
- Column overflow in the file tree.
- Preserve agent hooks across app updates.

## [0.4.5] - 2026-11-30

### Changed
- Updated app icon.

## [0.4.4] - 2026-11-30

### Added
- Terminal `curl` install script that installs without Gatekeeper quarantine.

### Fixed
- Avoid retaining window state in detached Quick Open indexing tasks.

## [0.4.3] - 2026-11-30

### Changed
- Updated app icon.

### Fixed
- Read terminal viewport directly for `Cmd+Click` file links.
- Resolved concurrency, security, and UI issues across the app.

## [0.4.2] - 2026-11-29

### Fixed
- Built release app bundle with `xcodebuild` so bundled resources resolve reliably at runtime.

## [0.4.1] - 2026-11-29

### Added
- Default file associations tab in Settings.

## [0.4.0] - 2026-11-29

### Added
- Image preview and binary file fallback in the editor.
- Native Settings window and multi-window support.
- Russian README and bilingual GitHub Pages site.

### Changed
- Replaced the Gemini CLI preset with Antigravity.

## [0.3.1] - 2026-11-29

### Added
- Onboarding wizard and keymaps reference screen.

### Changed
- Updated app icon.

## [0.3.0] - 2026-11-29

### Added
- Editor tab reordering, LRU tab limit, horizontal scrolling, and file send/reveal actions.
- Git push, pull, fetch, stash, discard, and branch creation actions.
- Theme presets, Ghostty theme synchronization, and live theme switcher.
- Lightweight declarative plugin system.
- CLI formatters, editor gutter git diff indicators, and editor ergonomics improvements.
- Inline diff review comments and sending editor context to agents.
- Confirmation dialogs when closing terminals and workspaces.
- `agy` and `codex` agent hooks.
- Local control API and enhanced Terminal Works.

### Changed
- Promoted task actions in Terminal Works and cleaned up the diff context menu.
- Automatically refresh Git state on `.git` metadata changes.

### Fixed
- Hover state and file watcher reliability issues.

## [0.2.0] - 2026-11-28

### Added
- Initial release of Phasm.

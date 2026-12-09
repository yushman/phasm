# Workspaces, Tabs & Splits

Phasm replaces the traditional fixed editor-plus-bottom-terminal layout with a single unified tab space shared by code editors, Git diffs, Ghostty terminals, and AI agents.

## Multiple Workspaces in One Window

Open multiple repositories in the same window via **File → Open...** (`⌘O`) or the workspace switcher in the sidebar. Each workspace maintains its own:

- **Project Files tree** (`⌘1`) with live filesystem watching and Git status badges
- **Git sidebar** (`⌘9`) with ToolRail switching across **Branches**, **Changes**, and **History** for branch tree/merge, staging, diffs, stashes, and commit history
- **Per-project configuration** (`.phasm.toml` and `.phasm/plugins/`)

Meanwhile, the **Workspaces** sidebar (`⌘2` / `⌥F12`) gives you a live overview of all open repositories with their running terminals and AI agent sessions nested under classic tree connectors, and `⌘J` jumps to the next terminal needing attention regardless of which workspace owns it:

- **Project Switcher & Workspaces `•••` Menu** — Switch projects from the clickable project title in the sidebar header, or open the Workspaces section's `•••` menu for **Open Workspace Folder…** (`⌘O`), **Expand All Workspaces**, **Collapse All Workspaces**, and the persisted **Show Non-Agent Terminals** toggle.
- **Collapsible Workspaces** — Click a workspace's folder icon to collapse or expand its nested worktrees, terminals, and subagents (collapse state is persisted across launches).
- **Workspace & Terminal Context Menus** — Right-click any workspace row for **New Terminal**, **New File**, **Launch Agent ▸**, **New Worktree…**, **Prune Stale Worktrees**, **Reveal in Finder**, and **Close Workspace**; right-click any terminal row for **Expand/Collapse Subagents** (when subagents are present), **Close Terminal**, and **Close Other Terminals**.

Use **File → New Window** when you want a separate macOS window.

## Git Worktrees

Phasm automatically discovers linked Git worktrees for any open Git workspace via `git worktree list` — including worktrees created externally by CLI agents in `.claude/worktrees` or `$CODEX_HOME/worktrees`:

- **Nested Sidebar Rows** — Worktrees appear nested directly under their parent repository in the **Workspaces** sidebar (`⌘2` / `⌥F12`) with branch name, dirty file count, ahead/behind (`↑`/`↓`) counters, and locked/prunable indicators.
- **Lazy Workspace Open** — Worktrees do not consume editor tabs or terminals until you click one, which opens (or focuses) it as a linked child workspace with its own file tree, Git sidebar, and terminals.
- **Create (`New Worktree…`)** — Right-click a parent Git workspace and choose **New Worktree…** to create a branch and worktree under `../<repo>-worktrees/<branch>` from a chosen base branch, with an option to immediately launch an agent preset or a shell-only terminal.
- **Worktree Actions** — Right-click any worktree row for **Open Terminal**, **Launch Agent**, **Merge into `<parent-branch>` & Remove** (requires a clean worktree; aborts the merge and keeps the worktree intact on conflict), **Remove Worktree** (prompts before force-removing dirty or locked worktrees; keeps the Git branch), and **Reveal in Finder**.
- **Cleanup (`Prune Stale Worktrees`)** — Right-click the parent workspace and choose **Prune Stale Worktrees** (`git worktree prune`) when a worktree directory has been deleted on disk.

> Note: `.phasm.toml` `worktree_setup` / `worktree_teardown` lifecycle hooks are not yet implemented.

## Unified Tab Bar & Pane Splits

Code files, Git diffs, Ghostty terminals, and AI agent sessions all open as tabs in the main area:

- **Split Pane Right** — `⌘\`
- **Split Pane Down** — `⌘⇧\`
- **Close Tab** — `⌘W`

You can also split inside a single Ghostty terminal tab itself:

- **Split Terminal Vertically** — `⌘D`
- **Split Terminal Horizontally** — `⌘⇧D`
- **New Terminal Tab** — `⌘T`

### Tab Grouping & Sorting

Use the header `⋮` menu to organize tabs into five categories in strict order: **Files**, **Agents**, **Terminals**, **CodeEditors**, and **Diffs**.

- **Group Tabs** — Persisted toggle (enabled by default) that groups tabs across all workspaces with subtle vertical dividers between non-empty categories, inserts new tabs into their category, clamps drag-and-drop reordering to the tab's category, and automatically re-sorts when a terminal transitions between shell and agent status.
- **Sort Tabs** — One-shot action that sorts the active workspace's tabs into the five categories without enabling persistent grouping.

Tab pills cap at `180pt` width with tail truncation and show full title/path tooltips on hover.

### Drag-and-Drop Across Panes

Drag any tab to reorder it within its tab bar (or within its category when **Group Tabs** is enabled) or drop it onto another split pane to move it between panes.

### Tab Context Menu

Right-click any tab in the main area for quick actions:

- **Close**, **Close Other Tabs**, **Close All Tabs**, and **Close Unmodified Tabs**
- **Copy Path**, **Copy Relative Path**, **Reveal in Finder**, and **Open in Workspace** (opens any file, scratch, or diff tab's file in another open workspace in the current window while keeping the source tab open)
- **Split Right** and **Split Down** (moves the clicked tab into a new split pane)

## Automatic LRU Tab Cleanup

To prevent dozens of agent-opened or briefly inspected files from cluttering your tab bar, Phasm automatically evicts least-recently-used tabs per pane when the tab count exceeds `tab_limit` (default: `10`).

Eviction rules:
- **Eligible for eviction:** unmodified, unpinned file and diff tabs that are not currently active.
- **Never evicted:** the active tab, dirty (unsaved) tabs, pinned tabs, terminal tabs, and project tree tabs.

Configure `tab_limit` in **Settings** (`⌘,`) → **General** or in `config.toml` (`0` disables automatic cleanup; range `0`–`100`):

```toml
tab_limit = 12
```

## Terminals, Font & Updates

- **Restore terminals on relaunch (with cold agent resume)** — By default, Phasm restores open file, diff, and project tree tabs when reopening the app or switching projects, while starting with fresh terminals. Enable **Restore terminals on relaunch** in **Settings** (`⌘,`) → **Terminals** (or set `restore_terminals = true` in `config.toml`) to automatically re-launch open terminal tabs, split panes, working directories, and initial commands — and cold-resume supported CLI agent sessions (**Claude Code**, **Codex**, **Antigravity**, and **OpenCode**) when Agent Control hooks have captured a session ID.
- **Terminal font overrides** — Configure `terminal_font_name` and `terminal_font_size` in **Settings** (`⌘,`) → **Terminals** or `config.toml`. When set, they layer cleanly on top of `~/.config/ghostty/config`; when unset, Phasm falls back to your Ghostty defaults.
- **In-app updates** — Check manually via **Phasm → Check for Updates…** or **Settings → Updates → Check Now**, or leave `check_for_updates_automatically = true` for silent 24-hour checks on launch. Updates download release assets via the GitHub API (with automatic browser fallback if direct download is blocked), verify SHA-256 checksums, perform an atomic `.app` swap and relaunch, and respect HTTP/HTTPS/SOCKS proxy settings.

## Markdown Preview & Scratch Files

- **Markdown Live Preview (`⌘⇧V`)** — Switch between source editing and themed GitHub-Flavored Markdown preview using the Edit/Preview icon switcher in the editor path bar or **View → Toggle Markdown Preview** (`⌘⇧V`). Inline `mermaid` code blocks and standalone `.mmd` / `.mermaid` files render offline as themed SVG diagrams with an **Expand** pan/zoom overlay, **Diagram / Source** toggle, **Copy SVG / Source** actions, and syntax error fallback. For `.html` / `.htm` files, the editor path bar also offers an **Open in Browser** button to launch the file in your default web browser.
- **Global Scratch Files (`⌘⇧N`)** — Create quick ephemeral notes or snippets via **File → New Scratch File** (`⌘⇧N`), the ToolRail `+` menu, or the tab bar `+` button. Scratch files are stored globally in `~/Library/Application Support/Phasm/scratches/`, listed under **File → Scratch Files**, deleted automatically when closed empty, and pruned after 30 days on startup.

## Fast Navigation & Search

| Feature | Shortcut | What It Does |
| --- | --- | --- |
| **Search Everywhere** | `⇧⇧` | Unified floating search with **All** / **Classes** / **Files** tabs (`Tab` or `⌘1`–`⌘3` to switch), `.gitignore`-aware file indexing, and fuzzy class/type symbol search across Swift, Kotlin, Java, TS/JS, Python, Go, Rust, C/C++, and more. |
| **Quick Open** | `⌘P` / `⌘⇧O` | Fuzzy-find any file in the active workspace (respects `.gitignore` and `ignored_directories`). |
| **Recent & Agent Files** | `⌘E` | Jump to recently opened files and files modified externally by AI agents. |
| **Find in Files** | `⌘⇧F` | Project-wide text search (`rg` with fallback to `git grep` and native Swift search), with a **Match Case** toggle (`Aa`, `⌥⌘C`), **Exclude binaries** enabled by default, file mask filters (`*.swift, *.ts`, exclusions like `!*.md`), and a live read-only syntax-highlighted preview pane below results. |
| **Command Palette** | `⌘⇧P` | Run built-in commands, Git actions, theme switches, and custom plugin actions. |
| **Project Files** | `⌘1` | Toggle or focus the Project Files sidebar. |
| **Workspaces Sidebar** | `⌘2` / `⌥F12` | Toggle or focus the Workspaces sidebar with nested terminals & agent indicators. |
| **Git Sidebar** | `⌘9` | Toggle or focus the unified Git sidebar (`Branches`, `Changes`, `History`). |

## Per-Project Overrides (`.phasm.toml`)

Drop a `.phasm.toml` file in any repository root to override global settings for that workspace only — for example, a repo-specific tab width, ignored directories, custom formatters, or project-scoped agent presets:

```toml
tab_width = 2
ignored_directories = [".DS_Store", ".git", "node_modules", "dist", ".next"]

[[formatters]]
name = "Prettier"
extensions = ["ts", "tsx", "js", "jsx", "json", "css"]
command = "prettier"
args = ["--stdin-filepath", "{file}"]
on_save = true

[[agents]]
name = "Claude (Repo)"
command = "claude --model sonnet"
```

You can also place repo-local declarative plugins in `<workspace>/.phasm/plugins/<plugin-name>/plugin.toml`.

---

See also: [Configuration](configuration.md) · [Keyboard Shortcuts](shortcuts.md) · [Themes, Formatters & Plugins](themes-and-plugins.md)

# Workspaces, Tabs & Splits

Phasm replaces the traditional fixed editor-plus-bottom-terminal layout with a single unified tab space shared by code editors, Git diffs, Ghostty terminals, and AI agents.

## Multiple Workspaces in One Window

Open multiple repositories in the same window via **File → Open...** (`⌘O`) or the workspace switcher in the sidebar. Each workspace maintains its own:

- **Project Files tree** (`⌘1`) with live filesystem watching and Git status badges
- **Git state** (`⌘9`) for staging, diffs, branches, and stashes
- **Per-project configuration** (`.phasm.toml` and `.phasm/plugins/`)

Meanwhile, the **Terminals** sidebar (`⌘2`) gives you a single live overview of all running terminals and AI agent sessions across every open workspace, and `⌘J` jumps to the next terminal needing attention regardless of which workspace owns it.

Use **File → New Window** when you want a separate macOS window.

## Unified Tab Bar & Pane Splits

Code files, Git diffs, Ghostty terminals, and AI agent sessions all open as tabs in the main area:

- **Split Pane Right** — `⌘\`
- **Split Pane Down** — `⌘⇧\`
- **Close Tab** — `⌘W`

You can also split inside a single Ghostty terminal tab itself:

- **Split Terminal Vertically** — `⌘D`
- **Split Terminal Horizontally** — `⌘⇧D`
- **New Terminal Tab** — `⌘T`

### Drag-and-Drop Across Panes

Drag any tab to reorder it within its tab bar or drop it onto another split pane to move it between panes.

## Automatic LRU Tab Cleanup

To prevent dozens of agent-opened or briefly inspected files from cluttering your tab bar, Phasm automatically evicts least-recently-used tabs per pane when the tab count exceeds `tab_limit` (default: `10`).

Eviction rules:
- **Eligible for eviction:** unmodified, unpinned file and diff tabs that are not currently active.
- **Never evicted:** the active tab, dirty (unsaved) tabs, pinned tabs, terminal tabs, and project tree tabs.

Configure `tab_limit` in **Settings** (`⌘,`) → **General** or in `config.toml` (`0` disables automatic cleanup; range `0`–`100`):

```toml
tab_limit = 12
```

## Restoring Terminals on Relaunch

By default, Phasm restores open file, diff, and project tree tabs when reopening the app or switching projects, while starting with fresh terminals. To automatically re-launch open terminal tabs (including split panes, last working directory, and initial command), enable **Restore terminals on relaunch** in **Settings** (`⌘,`) → **General & Editor** or set in `config.toml`:

```toml
restore_terminals = true
```

## Markdown Preview & Scratch Files

- **Markdown Live Preview (`⌘⇧V`)** — Switch between source editing and themed GitHub-Flavored Markdown preview using the Edit/Preview icon switcher in the editor path bar or **View → Toggle Markdown Preview** (`⌘⇧V`). For `.html` / `.htm` files, the editor path bar also offers an **Open in Browser** button to launch the file in your default web browser.
- **Global Scratch Files (`⌘⇧N`)** — Create quick ephemeral notes or snippets via **File → New Scratch File** (`⌘⇧N`), the ToolRail `+` menu, or the tab bar `+` button. Scratch files are stored globally in `~/Library/Application Support/Phasm/scratches/`, listed under **File → Scratch Files**, deleted automatically when closed empty, and pruned after 30 days on startup.

## Fast Navigation & Search

| Feature | Shortcut | What It Does |
| --- | --- | --- |
| **Search Everywhere** | `⇧⇧` | Unified floating search with **All** / **Classes** / **Files** tabs (`Tab` or `⌘1`–`⌘3` to switch) and fuzzy class/type symbol search across Swift, Kotlin, Java, TS/JS, Python, Go, Rust, C/C++, and more. |
| **Quick Open** | `⌘⇧O` | Fuzzy-find any file in the active workspace (respects `ignored_directories`). |
| **Recent & Agent Files** | `⌘E` | Jump to recently opened files and files modified externally by AI agents. |
| **Find in Files** | `⌘⇧F` | Project-wide text search (`rg` with fallback to `git grep` and native Swift search), with a **Match Case** toggle (`Aa`, `⌥⌘C`), file mask filters (`*.swift, *.ts`, exclusions like `!*.md`), and a live read-only syntax-highlighted preview pane below results. |
| **Command Palette** | `⌘⇧P` | Run built-in commands, Git actions, theme switches, and custom plugin actions. |
| **Project Files** | `⌘1` | Toggle or focus the Project Files sidebar. |
| **Terminals Sidebar** | `⌘2` | Toggle or focus the live Terminals & Agents sidebar. |
| **Git Sidebar** | `⌘9` | Toggle or focus the Git sidebar. |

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

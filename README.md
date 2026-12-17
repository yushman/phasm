<p align="center">
  <img src="Packaging/AppIcon.png" width="96" height="96" alt="Phasm Icon">
</p>

<h1 align="center">Phasm</h1>

<p align="center">
  English | <a href="README.ru.md">Русский</a> · <a href="https://yushman.github.io/phasm/">Website</a> · <a href="docs/cookbook/README.md">Cookbook</a>
</p>

<p align="center">
  A ~28 MB, 100% native macOS 15+ AppKit &amp; Swift IDE built around CLI AI agents — pairing an embedded GPU-accelerated <a href="https://ghostty.org/">Ghostty</a> terminal, TextMate syntax highlighting across 45 formats, built-in Git with inline agent review, and one unified tab space with zero Electron overhead.
</p>

<p align="center">
  <img src="docs/assets/screenshot.png" alt="Phasm Screenshot">
</p>

## Why Phasm

- **Tiny Footprint, 100% Native (~28 MB)** — Pure macOS 15+ AppKit & Swift with an embedded GPU-accelerated Ghostty terminal. Zero Electron, zero Chromium, zero WebView overhead — instant startup and virtually free on disk, RAM, and CPU.
- **CLI AI Agent Integration via OSC 7501 & Hooks** — Zero-config native `OSC 7501` Program Status support plus hooks for **Claude Code**, **Codex**, **Antigravity**, and **OpenCode**, and custom CLI agents via config. Track live states (`Working` with `%` progress, `Permission` / `Question` / `Auth` / `Needs Input`, `Done`, `Error`, `Idle`) via brand-colored agent icons, compact status icons in tabs and the **Workspaces** sidebar, the top-right **In-App Notification Center**, and desktop notifications, jump to the next terminal needing attention (`⌘J`), inspect session journals, browse/resume past sessions, insert `@` files or `/ Skills`, and compose multiline prompts in the floating **Agent Companion Panel** (`⌘⇧E`), send context with `⌘⇧L` (`@path:L10` or `@path`), and spot agent-edited files via live indicators.
- **Built-in VCS & Syntax Highlighting for Most Formats** — Unified Git sidebar (`⌘9`) switched from the left rail between **Branches** (grouped branch tree & merge), **Changes** (unified & side-by-side diffs, multi-file checkbox or classic staging, folder batch actions, hunk stage/revert, stash, commit/amend), and **History** (searchable date-grouped commits with inline commit details and `Checkout` / `Cherry-pick` / `Revert`), plus **Git Blame** (`⌥⌘B`), pre-push diff preview, non-blocking Git status notifications, file-tree Git status, and inline diff review comments sent straight to an active agent terminal. TextMate (`ShikiCore`) highlighting covers 45 built-in languages and formats (Swift, TypeScript, Python, Go, Rust, Dockerfile, Terraform/HCL, Groovy, Gradle, Jenkinsfile, Kotlin, Scala, Protobuf, GraphQL, Nginx, Nix, Zig, and more) with filename pattern and shebang auto-detection.
- **Everything in Tabs — No Legacy Clutter** — No rigid bottom terminal dock vs. editor split. Code files, Git diffs, Ghostty terminals, and AI agents share one unified tab space with flexible splits (`⌘\`, `⌘⇧\`), drag-and-drop across panes, automatic LRU cleanup of old unmodified tabs, and multi-workspace support in one window.

### App Size Comparison

| App | `.app` Size |
| --- | ---: |
| **Phasm** | **~28 MB** |
| Sublime Text | ~120 MB |
| Warp | ~900 MB |
| VS Code | ~1.5 GB |

## Highlights

### In Action

Watch a quick end-to-end walkthrough of workspaces, unified tabs, Ghostty terminals, and inline Git review.

<p align="center">
  <img src="docs/assets/demo-workflow.gif" alt="Phasm workflow demo">
</p>

### CLI AI Agents, OSC 7501 & Live Hooks

Zero-config native `OSC 7501` Program Status support works out of the box for compatible CLI agents and tools (even with `enable_agent_control = false`), alongside native hooks for **Claude Code**, **Codex**, **Antigravity**, and **OpenCode**, plus custom CLI agents. Monitor `Working` (with `%` progress), `Permission` / `Question` / `Auth` / `Needs Input`, `Done`, `Error`, and `Idle` states via brand-colored agent icons, compact status icons in tabs and the sidebar, the top-right **Notification Center** floating cards (with **Pin Important Notifications** in the top-right `⋮` **More Actions** menu or `pin_important_notifications`), and unfocused desktop notifications, jump to the next terminal needing attention with `⌘J`, use the floating 2-tab **Agent Companion Panel** (`⌘⇧E` or bottom-right FAB, configurable via `show_prompt_button`) — featuring **Compose** (live session timeline journal with search, expandable prompts/responses/code blocks/tools, inline `@` project files and `/ Skills` + MCP browser, `+` attachments, `⌘V` clipboard image chips, **Paste** `⇧⌘↩` and **Send** `⌘↩`) and **Sessions** (searchable date-grouped history across projects with in-tab journal preview and **Resume in TUI**) — and press `⌘⇧L` (or **Send to Terminal**) to pass `@path:L10` or `@path` directly to an agent.

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/agent-hooks.png" width="360" alt="Terminals & Agent Hooks">
</p>

### Built-in Git, Inline Review & 45+ Formats

Use the unified Git sidebar (`⌘9`) — switched from the left rail between **Branches**, **Changes**, and **History** — to browse grouped local/remote branches and merge, inspect syntax-highlighted unified and side-by-side diffs, compare any two files from the project tree, stage/unstage/discard files, folders, or individual hunks, inspect line history with **Git Blame** (`⌥⌘B`), stash changes, fetch/pull/push (with a pre-push diff preview tab for both Push and Force Push, plus non-blocking status notifications in the Notification Center), and expand commit history inline with `Checkout`, `Cherry-pick`, and `Revert`. Click any diff line to write an inline review comment and dispatch it straight to an active agent terminal with exact file and line context. Powered by TextMate (`ShikiCore`) grammars with filename and shebang auto-detection.

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/git-inline-review.png" alt="Git & Inline Code Review">
</p>

### Everything in Tabs

Code editors, Git diffs, Ghostty terminals, and AI agents live in one unified tab bar — no separate bottom terminal drawer. Split panes right (`⌘\`) or down (`⌘⇧\`), drag tabs across panes, organize tabs by category (**Files**, **Agents**, **Terminals**, **CodeEditors**, **Diffs**, **Plugins**) with **Group Tabs** (enabled by default) and **Sort Tabs** in the header `⋮` menu, use the right-click tab menu (close others/unmodified, copy path, reveal in Finder, open in another workspace, or move into a split), and rely on automatic LRU cleanup to keep old unmodified tabs out of the way.

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/unified-tabs.png" alt="Unified Tab Space">
</p>

### Multiple Workspaces in One Window

Keep multiple repositories open side by side in a single window with isolated file trees, Git status, and `.phasm.toml` overrides while supervising running terminals and agent tasks nested under classic tree connectors in the **Workspaces** sidebar. Collapse/expand workspaces by clicking their folder icon, filter non-agent shells or expand/collapse all from the Workspaces `•••` menu (**Show Non-Agent Terminals**), and manage workspaces or terminals via right-click context menus. Linked Git worktrees (including agent-created worktrees) are auto-discovered via `git worktree list`, shown nested with dirty and ahead/behind counts, opened lazily on click, and managed from right-click menus (**New Worktree…**, **Merge into `<branch>` & Remove**, **Remove Worktree**, and **Prune Stale Worktrees**).

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/workspaces-terminal-works.png" width="360" alt="Workspaces & Terminals">
</p>

### Fast Navigation & Search

- **Search Everywhere (`⇧⇧`)** — Unified floating search with **All** / **Classes** / **Files** tabs (`Tab` or `⌘1`–`⌘3` to switch), `.gitignore`-aware file indexing, and fuzzy class/type symbol search across Swift, Kotlin, Java, TS/JS, Python, Go, Rust, C/C++, and more.
- **Find in Files (`⌘⇧F`)** — Project-wide text search (`rg` with `git grep` and native Swift fallbacks) featuring a **Match Case** toggle (`Aa`, `⌥⌘C`), **Exclude binaries** enabled by default, file mask filters (`*.swift, *.ts`, exclusions like `!*.md`), and a live read-only syntax-highlighted preview pane below results.
- **Native Code Editor** — Phasm-styled **Find & Replace** (`⌘F` / `⌘⌥F`, Case Sensitive, Whole Word, Regex), **Multi-cursor editing** (`⌘D`, `⌥Click`, `⌥⌘↑/↓`), **Smart Home** (`Home` / `⌘←`), **Go to Line** (`⌘L`), and indent-based **Code Folding** (`⌘⌥[` / `⌘⌥]`) with a custom gutter for line numbers, fold chevrons, and Git markers.

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/assets/search-everywhere.png" alt="Search Everywhere (⇧⇧)">
      <br>
      <sub>Search Everywhere (<code>⇧⇧</code>)</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/assets/find-in-files.png" alt="Find in Files (⌘⇧F)">
      <br>
      <sub>Find in Files (<code>⌘⇧F</code>)</sub>
    </td>
  </tr>
</table>

### Markdown Preview & Custom Themes

- **Markdown Live Preview (`⌘⇧V`) & Scratch Files (`⌘⇧N`)** — Toggle themed GitHub-Flavored Markdown preview with inline offline Mermaid diagrams (and standalone `.mmd`/`.mermaid` files) directly in the editor path bar (or open HTML files in your default browser), and jot down ephemeral notes in global Scratch files with automatic empty-file cleanup and 30-day TTL pruning.
- **One Monokai Dark, Ghostty Sync & Custom Theme Editor** — Ships with a crisp One Monokai Dark default palette, automatic **Ghostty (Auto)** theme sync, and a visual **Custom Theme Editor (`Custom...`)** to tweak UI and syntax colors with live preview.
- **Terminal Font, Cold Resume & In-App Updates** — Customize terminal font family/size (`terminal_font_name`, `terminal_font_size`) layered over `~/.config/ghostty/config`, enable `restore_terminals = true` to re-launch open terminal tabs/splits and cold-resume supported CLI agent sessions on relaunch, and stay up to date via **Phasm → Check for Updates…** with automatic SHA-256 verification.
- **WebView & TypeScript Plugin Views (`[[views]]`)** — Declare `[[views]]` in `plugin.toml` to open interactive HTML/CSS/TypeScript UIs as native `WKWebView` tabs via Command Palette (`⇧⌘P`), with live theme CSS variables and a `window.phasm` JS bridge (context, files, terminal paste, `exec`, streaming `spawn`; example in [examples/plugins/android-logcat](examples/plugins/android-logcat)).

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/assets/markdown-preview.png" alt="Markdown Live Preview">
      <br>
      <sub>Markdown Live Preview (<code>⌘⇧V</code>)</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/assets/custom-theme.png" alt="Custom Theme Editor">
      <br>
      <sub>Custom Theme Editor</sub>
    </td>
  </tr>
</table>

## Requirements

- macOS 15.0+ (Apple Silicon / `arm64`)
- Optional: [`rg` (ripgrep)](https://github.com/BurntSushi/ripgrep) for **Find in Files**
- Building from source: Xcode / Swift 6.0+ toolchain

## Installation

### Homebrew

```bash
brew install --cask yushman/tap/phasm
```

Installs `Phasm.app` into `/Applications` and links the `phasm` CLI binary without Gatekeeper quarantine.

### Quick Install (recommended)

```bash
curl -fsSL https://yushman.github.io/phasm/install.sh | bash
```

Downloads the latest release, verifies its SHA-256 checksum, and installs `Phasm.app` into `/Applications` without Gatekeeper quarantine.

### Manual Download

1. Download `Phasm-0.4.40-arm64.zip` from [GitHub Releases](../../releases).
2. Unzip and drag `Phasm.app` into `/Applications`.
3. Release builds are ad-hoc signed. If macOS Gatekeeper blocks the app on first launch, clear quarantine:

```bash
xattr -cr /Applications/Phasm.app
```

## Building from Source

```bash
swift test
./Scripts/build-app.sh --release --no-install
```

Pass `--install` instead of `--no-install` to copy `dist/Phasm.app` directly to `/Applications/Phasm.app`.

## Configuration

Phasm reads global settings from `~/.config/phasm/config.toml` and optional per-project overrides from `.phasm.toml` in the workspace root (themes, custom CLI agents, formatters, and plugins).

```toml
theme = "system" # "system", "dark", or "light"
editor_font_name = "SFMono-Regular"
editor_font_size = 13
tab_width = 4
restore_terminals = false

[[agents]]
name = "Claude Code"
command = "claude"

[[agents]]
name = "Codex"
command = "codex"
```

Built-in agent presets: `Claude Code` (`claude`), `Codex` (`codex`), `Antigravity` (`agy`), and `OpenCode` (`opencode`).

For recipes, full configuration reference, shortcuts, themes, plugins, and troubleshooting, see the **[Phasm Cookbook](docs/cookbook/README.md)** — also built directly into the app via **Help → Phasm Cookbook** or **Command Palette** (`⌘⇧P`, prefix `?` to search docs).

## Architecture (Core vs Platform)

Phasm separates shared domain logic from native OS shells:

- **`PhasmCore`** (`Sources/PhasmCore/`) — owns all domain state, coordinators, services, parsers, and platform-agnostic presentation models (`Config`, `Control`, `Editor`, `Git`, `Notifications`, `Platform`, `Search`, `Terminal`, `Updater`, `Workspace`). It must stay free of UI frameworks (`AppKit`, `QuartzCore`, `WebKit`, `STTextView`, `UserNotifications`, `GhosttyTerminal`).
- **Platform shells** (`Sources/PhasmApp/` on macOS, future Linux/Windows shells) — thin native adapters for windows, menus, views, widget hosting (`STTextView`, `WKWebView`, `GhosttyTerminal`), and OS APIs wired through `PhasmCore/Platform` protocols and coordinator callbacks.

**Rule:** place all new business logic, state machines, coordinators, and validation in `PhasmCore` (covered by `PhasmCoreTests`); keep platform targets strictly for UI rendering and OS integration.

## License

[MIT](LICENSE)

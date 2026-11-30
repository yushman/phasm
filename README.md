<p align="center">
  <img src="Packaging/AppIcon.png" width="96" height="96" alt="Phasm Icon">
</p>

<h1 align="center">Phasm</h1>

<p align="center">
  English | <a href="README.ru.md">Русский</a> · <a href="https://yushman.github.io/phasm/">Website</a>
</p>

<p align="center">
  A lightweight, 100% native macOS 15+ AppKit &amp; Swift IDE built around CLI AI agents — pairing an embedded GPU-accelerated <a href="https://ghostty.org/">Ghostty</a> terminal and <a href="https://github.com/krzyzanowskim/STTextView">STTextView</a> editor with Tree-sitter highlighting, multi-workspace support, keyboard-first navigation, and Git inline review.
</p>

<p align="center">
  <img src="docs/assets/screenshot.png" alt="Phasm Screenshot">
</p>

## Why Phasm

- **Lightweight & Native** — 100% native macOS 15+ AppKit & Swift with zero Electron or WebView bloat. Instant startup, GPU-accelerated embedded Ghostty terminal, STTextView with Tree-sitter syntax highlighting, and automatic LRU cleanup of unmodified tabs.
- **Fast, Effortless Navigation** — Built for a keyboard-first workflow: Quick Open (`⌘⇧O`), Recent & Agent Files (`⌘E`), ripgrep-powered Find in Files (`⌘⇧F`), Command Palette (`⌘⇧P`), unified tabs with flexible splits (`⌘\`, `⌘⇧\`) and drag-and-drop across panes, sidebar toggles (`⌘1` Files, `⌘2` Terminals, `⌘9` Git), and instant jump (`⌘J`) to the next terminal needing attention.
- **Multiple Workspaces** — Open and work across multiple repositories side by side in a single window, monitor all terminals and agent tasks live across workspaces, and apply per-workspace `.phasm.toml` overrides.
- **Deep CLI AI Agent Integration** — Native hook support for **Claude Code**, **Codex**, and **Antigravity**, built-in preset for **OpenCode**, custom CLI agents via config, live activity states (`Working`, `Needs Input`, `Done`, `Error`, `Idle`), `⌘⇧L` / **Send to Terminal** (`@path:L10` or `@path`), inline Git diff review comments sent straight to an active agent terminal, and live badges on agent-edited files.

## Highlights

### Multiple Workspaces & Live Terminal Monitoring

Open and manage multiple repositories side by side in a single window. Track every running terminal and AI agent task live from the sidebar across all workspaces, and jump straight to the next terminal needing attention with `⌘J`.

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/workspaces-terminal-works.png" width="360" alt="Workspaces & Terminals">
</p>

### Unified Tab Space & Keyboard Navigation

Project files, Tree-sitter code editors, Git diffs, and terminals/agents share one unified tab space with flexible splits (`⌘\` right, `⌘⇧\` down), drag-and-drop tab movement across panes, and automatic LRU cleanup of old unmodified tabs. Toggle sidebars anytime with `⌘1` (Files), `⌘2` (Terminals), and `⌘9` (Git).

| Shortcut | Action |
| --- | --- |
| `⌘⇧O` | Quick Open |
| `⌘E` | Recent & Agent Files |
| `⌘⇧F` | Find in Files (`ripgrep`) |
| `⌘⇧P` | Command Palette |
| `⌘J` | Next Attention Terminal |
| `⌘⇧L` | Send Selection to Agent |
| `⌘\` / `⌘⇧\` | Split Pane Right / Down |

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/unified-tabs.png" alt="Unified Tab Space">
</p>

### CLI AI Agents & Live Hooks

Monitor live agent activity across workspaces with native hook support for **Claude Code**, **Codex**, and **Antigravity**, plus a built-in preset for **OpenCode** (or configure any custom CLI agent):

- **Working** — agent is actively running a task
- **Needs Input** — waiting for approval or reply (amber row; jump with `⌘J`)
- **Done** — task finished
- **Error** — command or hook reported an error
- **Idle** — ready for the next prompt

Press `⌘⇧L` or right-click any editor selection, diff, file, or Git entry and choose **Send to Terminal** to insert `@path:L10` or `@path` into an agent terminal, with live badges on agent-edited files.

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/agent-hooks.png" width="360" alt="Terminals & Agent Hooks">
</p>

### Git & Inline Code Review

Inspect diffs, stage or revert individual hunks, stash work, switch branches, and fetch/pull/push from the Git sidebar (`⌘9`). Click any diff line to write an inline review comment and send it straight to an active agent terminal with exact file and line context.

<p align="center">
  <img src="Sources/PhasmApp/Resources/Onboarding/git-inline-review.png" alt="Git & Inline Code Review">
</p>

### Config, Plugins & Themes

Customize global settings in `~/.config/phasm/config.toml` or per-project overrides in `.phasm.toml` to define custom CLI agents, formatters on save, declarative plugin actions, and built-in or custom themes (including live Ghostty theme sync).

> View all keyboard shortcuts anytime in-app via **Help → Keyboard Shortcuts**.

## Requirements

- macOS 15.0+ (Apple Silicon / `arm64`)
- Optional: [`rg` (ripgrep)](https://github.com/BurntSushi/ripgrep) for **Find in Files**
- Building from source: Xcode / Swift 6.0+ toolchain

## Installation

### Quick Install (recommended)

```bash
curl -fsSL https://yushman.github.io/phasm/install.sh | bash
```

Downloads the latest release, verifies its SHA-256 checksum, and installs `Phasm.app` into `/Applications` without Gatekeeper quarantine.

### Manual Download

1. Download `Phasm-0.4.7-arm64.zip` from [GitHub Releases](../../releases).
2. Unzip and drag `Phasm.app` into `/Applications`.
3. Release builds are ad-hoc signed. If macOS Gatekeeper blocks the app on first launch, remove the quarantine attribute:

```bash
xattr -cr /Applications/Phasm.app
```

## Building from Source

```bash
swift test
./Scripts/build-app.sh --release --no-install
```

Pass `--install` instead of `--no-install` (or omit the flag) to copy the built `dist/Phasm.app` directly to `/Applications/Phasm.app`.

## Configuration

Phasm reads global settings from `~/.config/phasm/config.toml` and optional per-project overrides from `.phasm.toml` in the workspace root.

```toml
theme = "system" # "system", "dark", or "light"
editor_font_name = "SFMono-Regular"
editor_font_size = 13
tab_width = 4
left_sidebar_width = 250
right_terminal_width = 420
ignored_directories = [".DS_Store", ".build", ".git", ".swiftpm", "node_modules"]
large_file_threshold_bytes = 1048576

[[agents]]
name = "Claude Code"
command = "claude"

[[agents]]
name = "Codex"
command = "codex"
```

Default built-in agent presets: `Claude Code` (`claude`), `Codex` (`codex`), `Antigravity` (`agy`), and `OpenCode` (`opencode`).

## License

[MIT](LICENSE)

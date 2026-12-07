# Phasm Roadmap

High-level direction for Phasm — a ~28 MB, 100% native macOS AppKit + `libghostty` IDE built around CLI AI agents, keeping a zero-LSP, zero-Electron, zero-telemetry design.

For the prioritized, actionable task list, see [BACKLOG.md](BACKLOG.md).

---

## Upcoming

### 1. Native `OSC 7501` & Scriptable `phasm` CLI
- Adopt `OSC 7501` (Program Status Protocol) directly through `libghostty` for reliable agent states (`idle`, `working`, `done`, `blocked`, `error`, `progress`) across Claude Code, Codex CLI, and OpenCode without brittle hook maintenance.
- Extend the existing `control.sock` + `phasm` CLI (`open`, `diff`, `notify`) with `status`, `split`, `send`, and `capture` JSON commands so CLI agents and Agent Teams can orchestrate panes and open files/diffs directly in native Phasm tabs.

### 2. Worktree Orchestrator (`1 Agent = 1 Git Worktree`)
- Auto-discover all worktrees via `git worktree list` (including `.claude/worktrees` and `$CODEX_HOME/worktrees`) nested under their parent workspace in the sidebar.
- One-click **New Worktree + Agent** launch, optional `.phasm.toml` setup/teardown hooks, and merge/prune cleanup.

### 3. Faster Review & Attention Loop
- Lightweight visual **"Last Turn Diff"** triggered on `OSC 7501` `working -> done` transitions.
- Pinned **Needs Input** attention section in the Workspaces sidebar and browser-like focus history (`Cmd+[` / `Cmd+]`).
- Per-workspace manual Account Profiles (`CLAUDE_CONFIG_DIR` / `CODEX_HOME`).

### 4. Release Distribution
- Signed and notarized macOS releases (Apple Developer ID) to eliminate `xattr -cr` quarantine steps on manual installs.

---

## Shipped Core Milestones

- **Local Control Socket & Agent Hooks**: `control.sock`, `PHASM_SOCKET` / `PHASM_SESSION_ID` / `PHASM_WORKSPACE_ID` / `PHASM_CLI`, native hook adapters for Claude Code, Codex, Antigravity, and OpenCode, `Terminal Works` subagent tree, macOS notifications, and `Cmd+J` attention cycling.
- **Inline Diff Review & Context Sending**: per-workspace inline diff comments, batched **Send Review -> Agent** via Ghostty bracketed paste, and `Cmd+Shift+L` editor selection reference sending.
- **Native Editor & Themes**: 45 bundled TextMate grammars (`ShikiCore`), Ghostty theme auto-sync + presets + custom theme editor, zero-LSP `[[formatters]]`, live Git gutter markers, auto-close brackets/quotes, smart indent, `Cmd+/`, `Opt+Up/Down`, and matching bracket highlight.
- **Declarative Plugins**: manifest-based `~/.config/phasm/plugins/` and `.phasm/plugins/` support for custom agents, actions, formatters, and themes.

# CLI AI Agents & Hooks

Phasm runs CLI AI agents inside embedded GPU-accelerated Ghostty terminals and tracks their live state across every open workspace via zero-config `OSC 7501` escape sequences and an optional local Unix control socket.

## Built-in Agent Presets

Phasm ships with four default agent presets:

| Preset | ID | Default Command | Native Hooks |
| --- | --- | --- | --- |
| **Claude Code** | `claude-code` | `claude` | Yes (`~/.claude/settings.json`) |
| **Codex** | `codex` | `codex` | Yes (`~/.codex/hooks.json` or `$CODEX_HOME/hooks.json`) |
| **Antigravity** | `antigravity` | `agy` | Yes (`~/.gemini/config/hooks.json`) |
| **OpenCode** | `opencode` | `opencode` | Yes (`~/.config/opencode/plugins/phasm.js` or `$OPENCODE_CONFIG_DIR/plugins/phasm.js`) |

Launch any preset from the **Workspaces** sidebar (`⌘2` / `⌥F12`) or Command Palette (`⌘⇧P`).

## Zero-Config OSC 7501 Program Status

Phasm's embedded Ghostty terminal natively implements the `OSC 7501` Program Status Protocol out of the box — **no hooks or `enable_agent_control = true` required**.

- **Capability query** — Emitting `OSC 7501 ; ? ST` (`\e]7501;?\e\\`) replies with `states=idle,working,done,blocked,error` and `kinds=permission,question,auth`.
- **Supported states & fields** — `state=idle|working|done|blocked|error|clear`, `kind=permission|question|auth`, `progress=<0-100>`, `id=<child-id>`, `app=<name>`, and Base64-encoded `title` / `msg` subtitles.
- **UI & notifications** — Automatically drives sidebar badges (`Working`, `Working <N>%`, `Permission`, `Question`, `Auth`, `Needs Input`, `Done`, `Error`), promoted `msg`/`title` subtitles, collapsible child records (`id=...`), tab pill status dots and tooltips, important In-App Notification Center cards (pinned by default via `pin_important_notifications`), unfocused macOS desktop notifications tailored by block kind, and `⌘J` attention jumping.
- **Coexistence with hooks** — If a terminal uses both `OSC 7501` and native hooks (`enable_agent_control = true`), both channels update the same session cleanly (last-write-wins for status and subtitle) while preserving hook-reported `subagents` and cold session resume IDs (`externalSessionID`, `externalAgentKind`).

## Enabling Agent Control & Native Hooks

While `OSC 7501` works with zero configuration, live hook reporting, hook-based subagents, cold session resume IDs, and the local `phasm` CLI require **Agent Control** to be enabled (`enable_agent_control = true` in `~/.config/phasm/config.toml` or **Settings** (`⌘,`) → **Agents**). When enabled, Phasm starts a local Unix domain socket at `~/Library/Caches/Phasm/control-<pid>.sock` (symlinked at `~/Library/Caches/Phasm/control.sock`) and injects `PHASM_SOCKET` and `PHASM_SESSION_ID` into every terminal session.

### Installing Hooks

You can install or remove hooks from **Settings** (`⌘,`) → **Agents** → **Native Hooks**, or via the bundled `phasm` CLI inside `Phasm.app/Contents/MacOS/phasm`:

```bash
/Applications/Phasm.app/Contents/MacOS/phasm install-hooks claude
/Applications/Phasm.app/Contents/MacOS/phasm install-hooks codex
/Applications/Phasm.app/Contents/MacOS/phasm install-hooks agy
/Applications/Phasm.app/Contents/MacOS/phasm install-hooks opencode
```

Pass `--uninstall` to remove Phasm's hook entries without touching your other settings:

```bash
/Applications/Phasm.app/Contents/MacOS/phasm install-hooks claude --uninstall
```

On launch, release builds of `Phasm.app` automatically refresh already-installed hooks if the app bundle path changes (for example after moving or updating `Phasm.app`).

### Hook Events & Target Files

| Agent | Config File | Hooked Events |
| --- | --- | --- |
| **Claude Code** | `~/.claude/settings.json` | `UserPromptSubmit`, `SubagentStart`, `SubagentStop`, `Notification`, `Stop` |
| **Codex** | `$CODEX_HOME/hooks.json` (default `~/.codex/hooks.json`) | `UserPromptSubmit`, `SubagentStart`, `SubagentStop`, `PermissionRequest`, `Notification`, `PreToolUse` (`request_user_input`), `PostToolUse` (`request_user_input`), `Stop` |
| **Antigravity** | `~/.gemini/config/hooks.json` (under `"phasm"` key) | `PreInvocation`, `PreToolUse` (`ask_question\|invoke_subagent`), `PostToolUse` (`ask_question\|invoke_subagent`), `Stop` |
| **OpenCode** | `$OPENCODE_CONFIG_DIR/plugins/phasm.js` (or `$XDG_CONFIG_HOME/opencode/plugins/phasm.js`, default `~/.config/opencode/plugins/phasm.js`) | `session.status`, `session.idle`, `session.error`, `permission.asked`, `permission.updated`, `permission.replied`, `question.asked`, `question.replied`, `question.rejected`, `tool.execute.before`/`after` (`task`, `question`) |

## Live Activity States & Attention Jumping

`OSC 7501` sequences (always enabled) and hook events (when `enable_agent_control = true`) drive brand-colored agent icons (Claude `#D97757`, Codex `#10A37F`, Antigravity `#4E8CFF`, OpenCode `#A1A1AA`), compact status icons in tabs and the **Workspaces** sidebar (`⌘2` / `⌥F12`), In-App Notification Center cards (for urgent `Needs Input` / `Error` states, auto-cleared when resolved), unfocused desktop notifications, and collapsible subagents nested under their workspace:

- **`Working`** — Calm breathing green dot for an active prompt or subagent (`working` via `OSC 7501`, or `task_start` / `subagent_start` via hooks). Displays numeric progress (`Working 42%`) in tooltips when `OSC 7501` reports `progress`.
- **`Permission` / `Question` / `Auth` / `Needs Input`** — Orange pause icon when the agent is blocked waiting for approval, an answer, or authentication (`blocked` with `kind=permission|question|auth` via `OSC 7501`, or `needs_input` via hooks). Marks the session as needing attention.
- **`Done`** — Blue checkmark icon when a task finishes (`done` / `task_end`). Marks the session as needing attention until inspected.
- **`Error`** — Red circle icon when an agent terminates with an error (`error`). Marks the session as needing attention.
- **`Idle`** — Status icon is hidden when freshly opened or idle (`idle` or `clear`). Subagent rows continue to display status dots.

Press **`⌘J`** (**Terminal → Next Attention Terminal**) from anywhere to jump straight to the next terminal needing attention (`Permission`/`Question`/`Auth`/`Needs Input` and `Error` prioritized over `Done`) across all open workspaces — works out of the box for `OSC 7501` terminals even when `enable_agent_control = false`. Focusing a tab clears `Done` and `Needs Input` states along with `blockKind` and `progress`. You can also trigger **Next Attention Terminal** from the top-right `⋮` (**More Actions**) menu or click any floating card in the **Notification Center** to jump directly to the corresponding terminal; toggle **Pin Important Notifications** or clear notifications anytime from the `⋮` (**More Actions**) menu or **Settings** (`⌘,`, `pin_important_notifications`).

## Cold Session Resume

When `restore_terminals = true` is enabled in **Settings** (`⌘,`) → **Terminals** (or `~/.config/phasm/config.toml`) and native hooks are active, Phasm records each agent's external session ID. On app relaunch or project switch, Phasm automatically resumes the previous conversation instead of starting a blank session:

- **Claude Code** — `claude --resume <session-id>`
- **Codex** — `codex resume <session-id>`
- **Antigravity** — `agy --resume <session-id>`
- **OpenCode** — `opencode --session <session-id>`

## Sending Context to an Agent

- **From the Editor (`⌘⇧L`)** — Sends the current file and cursor line or selection to the active agent terminal as `@relative/path:L10` or `@relative/path:L10-L24`.
- **From the Project Tree** — Right-click one or more files and choose **Send to Terminal** to insert `@relative/path` references into the active terminal.
- **From Git Diffs** — Click any diff line to attach inline review comments and send the batch to an agent terminal. See [Git & Inline Diff Review](git-and-review.md).

## Agent Prompt Overlay

Agent terminals include a bottom-right floating 2-tab **Agent Companion Panel** HUD (**Compose** and **Sessions**) for inspecting live session history, browsing or resuming past sessions, inserting project files or skills, and composing multi-paragraph prompts comfortably without fighting single-line TUI input:

- **Open / Toggle & Position** — Click the bottom-right animated Floating Action Button (FAB) in any agent terminal (hidden in regular non-agent shells) or press **`⌘⇧E`** (**Terminal → Toggle Prompt Editor**). Drag the header to reposition, drag edges to resize (double-click the header to reset), and hide/show the FAB anytime via **Settings** (`⌘,`) → **Agents** → **Show Prompt Button** (`show_prompt_button = true` by default). The panel stays open on focus loss; unsent drafts are preserved per terminal pane.
- **Compose Tab & Timeline Journal** — Pairs a pinned bottom composer dock with a live current-session **Timeline Journal** across **Claude Code**, **Codex**, **Antigravity**, and **OpenCode** (read-only SQLite3 + legacy JSON fallback). The journal renders a vertical rail with date headers, bold user prompts clamped to 2 lines (`+ N more`), assistant responses clamped to 3 lines (`</> lang · N lines` code badges when collapsed; 8-line clamped code blocks with `+ N more lines` and full-code Copy when expanded), tool calls clamped to 2 lines, lazy 40-item windowing (`Show earlier (+N)`), live search, and hover Copy & Insert actions.
- **Inline `@` Files, `/ Skills` & Attachments** — Type `@` to swap the upper container to inline project file mentions, or click **`/ Skills`** (or type `/`) to browse skills and read-only MCP servers (click a skill to insert `/skill`, or open its source file in the Phasm editor). Click **`+`** to attach project files, images, or disk files, or paste clipboard images (`⌘V`) as removable thumbnail chips.
- **Sessions Tab** — Browse past sessions for the active agent in a borderless date-grouped list with 2-line last-message previews, branch/message/tool metadata, live search, and an **All projects** toggle. Click any session to drill into its timeline journal in-tab and click **Resume in TUI** to resume it.
- **Paste & Send** — Press `Enter` for a newline, click **Paste** (**`⇧⌘↩`**) to insert the prompt into the terminal without submitting, or click **Send** (**`⌘↩`**) to dispatch it immediately.

## Agent-Edited File Badges

Phasm watches workspace files and distinguishes your own editor saves from external edits made by agents or tools. Files modified externally receive a compact `4.5pt` orange dot on open editor tabs (preserving the manual dirty `●`), a live badge in the Project Tree, and appear at the top of **Recent & Agent Files** (`⌘E`). If an open unmodified tab changes on disk, it reloads; if you have unsaved edits, an inline banner lets you **Reload** or **Keep** your changes.

## Custom CLI Agents

Add or override agent presets in `~/.config/phasm/config.toml` or a project's `.phasm.toml` using `[[agents]]` tables (or via **Settings → Agents → CLI Agents**). Click the star icon next to any agent in **Settings → Agents → CLI Agents** (or set `favorite_agent = "<id>"` in `config.toml`) to pin it first with a `★ ` prefix in **Launch Agent** menus and **New Worktree**:

```toml
[[agents]]
name = "Aider"
command = "aider --watch-files"
env = { AIDER_AUTO_COMMITS = "false" }

[[agents]]
id = "custom-claude"
name = "Claude (Sonnet)"
command = "claude --model sonnet"
config_path = "~/.claude-work"
# sessions_path = "~/.claude-work/projects"
install_hooks = "./scripts/install-hooks.sh"
uninstall_hooks = "./scripts/uninstall-hooks.sh"
[agents.env]
ANTHROPIC_LOG = "warn"
```

Fields:
- `name` (required) — Display name in menus and sidebars.
- `command` (required) — Shell command to launch the agent.
- `id` (optional) — Stable slug identifier; defaults to a slugified `name`. Matching an existing `id` or `name` overrides that preset and merges `env`.
- `config_path` (optional) — Custom config directory used for discovering skills, MCP servers, and (when `sessions_path` is unset) session transcripts.
- `sessions_path` (optional) — Custom directory (or OpenCode SQLite/storage root) for discovering session transcripts. Resolution precedence: `sessions_path` > `config_path` > environment (`CLAUDE_CONFIG_DIR` / `CODEX_HOME`) > agent defaults.
- `env` / `[agents.env]` (optional) — Environment variables prepended when launching the agent.
- `install_hooks` / `uninstall_hooks` (optional) — Shell commands exposed in **Settings → Agents** for custom or plugin-provided agents. They receive `PHASM_WORKSPACE`, `PHASM_SOCKET`, `PHASM_CLI`, and `PHASM_PLUGIN_DIR` (when defined in a plugin).

## Local Control CLI (`phasm`)

When **Agent Control** is enabled, scripts and custom agents running inside a Phasm terminal can talk to the running app using the bundled `phasm` CLI (`/Applications/Phasm.app/Contents/MacOS/phasm`):

```bash
# Report custom agent lifecycle events
phasm event task_start --title "Running integration tests"
phasm event needs_input --reason "Approve migration?"
phasm event task_end

# Open a file (with optional :line or :line:col) in Phasm
phasm open Sources/App.swift:42:5

# Open a file's Git diff tab
phasm diff Sources/App.swift

# Send a macOS notification through Phasm
phasm notify "Build complete" "All 120 tests passed"
```

Supported `event` types: `task_start`, `task_end`, `subagent_start`, `subagent_end`, `needs_input`, `idle`, `error`. Optional flags: `--session <uuid>`, `--title <text>`, `--agent-id <id>`, `--parent-agent-id <id>`, `--tool <name>`, `--reason <text>`.

`event` and `hook` commands read `PHASM_SOCKET` and `PHASM_SESSION_ID` from the environment (and exit silently if not running inside Phasm). `open`, `diff`, and `notify` fall back to `~/Library/Caches/Phasm/control.sock` when `PHASM_SOCKET` is not set.

---

See also: [Configuration](configuration.md) · [Git & Inline Diff Review](git-and-review.md) · [Troubleshooting](languages-and-troubleshooting.md#hooks-after-moving-or-updating-phasm)

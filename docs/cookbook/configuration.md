# Configuration (`config.toml` & `.phasm.toml`)

Phasm reads TOML configuration with a clear layered precedence — later sources override earlier ones:

1. Built-in defaults
2. Global plugins (`~/.config/phasm/plugins/*/plugin.toml`)
3. Global config (`~/.config/phasm/config.toml`)
4. Project plugins (`<workspace>/.phasm/plugins/*/plugin.toml`)
5. Project config (`<workspace>/.phasm.toml`)

Changes saved in **Settings** (`⌘,`) are written to `~/.config/phasm/config.toml`. You can open either file directly from the Settings footer.

## Top-Level Keys

| Key | Type | Default | Valid Range / Values |
| --- | --- | --- | --- |
| `theme` | String | `"system"` | `"system"`, `"dark"`, `"light"`, `"ghostty"`, a built-in preset ID (`ayu-dark`, `tokyo-night`, `catppuccin-mocha`, `catppuccin-latte`, `gruvbox-dark`, `nord`, `solarized-light`), or a custom theme ID/name |
| `editor_font_name` | String | `"SFMono-Regular"` | Any installed macOS font PostScript/family name |
| `editor_font_size` | Number | `13` | `6` – `72` |
| `terminal_font_name` | String | *(unset)* | Optional terminal font family/PostScript name; layers over `~/.config/ghostty/config` and falls back to Ghostty defaults when unset |
| `terminal_font_size` | Number | *(unset)* | Optional terminal font size (`9` – `32`); layers over `~/.config/ghostty/config` and falls back to Ghostty defaults when unset or `<= 0` |
| `tab_width` | Integer | `4` | `1` – `16` |
| `tab_limit` | Integer | `10` | `0` – `100` (`0` disables automatic LRU tab cleanup) |
| `left_sidebar_width` | Number | `250` | `120` – `1000` |
| `right_terminal_width` | Number | `420` | `120` – `1600` |
| `ignored_directories` | String[] | `[".DS_Store", ".build", ".git", ".swiftpm", "node_modules"]` | Directory/file names skipped by Project Tree, Quick Open, Search Everywhere, and Find in Files |
| `large_file_threshold_bytes` | Integer | `1048576` (1 MiB) | `> 0` — files larger than this disable syntax highlighting & bracket matching and switch to horizontal scrolling |
| `enable_agent_control` | Bool | `false` | Enables the local control socket (`~/Library/Caches/Phasm/control.sock`), native agent hook tracking, and cold session resume IDs (native `OSC 7501` terminal status badges, block kinds, progress, notifications, and `⌘J` attention jumping work automatically even when `false`) |
| `favorite_agent` | String | *(unset)* | Optional `id` of a favorite CLI agent preset (e.g. `"claude-code"`); pinned first with a `★ ` prefix in **Launch Agent** menus and **New Worktree** agent picker, and toggleable via the star button in **Settings → Agents → CLI Agents** |
| `show_prompt_button` | Bool | `true` | Shows the bottom-right floating **Agent Prompt Overlay** button (FAB) in agent terminals (`⌘⇧E` continues to toggle the overlay even when `false`) |
| `pin_important_notifications` | Bool | `true` | Keeps important in-app notification cards (agent requests and errors) pinned until clicked or dismissed; when `false`, important notifications still appear and auto-dismiss after `4.5s` like common notifications (also accepts legacy `enable_notifications`) |
| `format_on_save` | Bool | `true` | Enables running matching `[[formatters]]` with `on_save = true` on `⌘S` |
| `restore_terminals` | Bool | `false` | Re-launches previously open terminal tabs in their last directory using their original command (and cold-resumes supported CLI agent sessions when hooks captured a session ID) on relaunch or project switch |
| `check_for_updates_automatically` | Bool | `true` | Silently checks GitHub Releases on launch (at most once every 24 hours) for new Phasm versions |
| `git_staging_mode` | String | `"multi"` | `"multi"` (unified `Changes` list with file/folder checkboxes; aliases: `multi_file`, `unified`, `checkboxes`) or `"single"` (classic split `Staged` / `Changes` sections; aliases: `single_file`, `split`, `classic`) |

### Optional Section Aliases

The parser also accepts grouped TOML sections for convenience:

- `[editor]` — `font_name` → `editor_font_name`, `font_size` → `editor_font_size`
- `[terminal]` — `font_name` → `terminal_font_name`, `font_size` → `terminal_font_size`, `show_prompt_button` → `show_prompt_button`
- `[agents]` — `show_prompt_button` → `show_prompt_button`
- `[layout]` / `[ui]` / `[sidebar]` — `left_width` → `left_sidebar_width`, `right_width` → `right_terminal_width`
- `[features]` / `[experimental]` — `agent_control` → `enable_agent_control`, `show_prompt_button` → `show_prompt_button`, `notifications` / `enable_notifications` → `pin_important_notifications`
- `[notifications]` — `pin_important` / `enabled` / `enable` → `pin_important_notifications`
- `[git]` — `staging_mode` → `git_staging_mode`

## Array Tables

### `[[agents]]`

Defines or overrides CLI agent presets (matched by `id` or case-insensitive `name`).

| Key | Type | Required | Notes |
| --- | --- | --- | --- |
| `name` | String | Yes | Display name |
| `command` | String | Yes | Shell command to launch |
| `id` | String | No | Slug identifier (derived from `name` if omitted) |
| `config_path` | String | No | Custom agent config directory for skills/MCP discovery and default session root (overrides `CLAUDE_CONFIG_DIR` / `CODEX_HOME` and agent defaults) |
| `sessions_path` | String | No | Custom directory for session transcript discovery (takes precedence over `config_path`, env vars, and agent defaults) |
| `env` / `[agents.env]` | Table\<String, String\> | No | Environment variables merged onto existing preset env |
| `install_hooks` | String | No | Shell command for hook installation in Settings |
| `uninstall_hooks` | String | No | Shell command for hook removal in Settings |

### `[[formatters]]`

Defines stdin→stdout CLI formatters matched by file extension (last matching entry wins).

| Key | Type | Required | Notes |
| --- | --- | --- | --- |
| `command` | String | Yes | Executable name or path |
| `extensions` | String[] | Yes | File extensions with or without leading `.` |
| `args` | String[] | No | Supports `{file}`, `{path}`, `{relative_path}`, `{root}` |
| `name` | String | No | Defaults to command basename |
| `id` | String | No | Stable identifier |
| `on_save` | Bool | No | Defaults to `true` |

### `[[actions]]`

Defines custom commands surfaced in the Command Palette (`⌘⇧P`), editor, or file tree context menus.

| Key | Type | Required | Notes |
| --- | --- | --- | --- |
| `name` | String | Yes | Display title |
| `command` | String | Yes | Executable name or path |
| `args` | String[] | No | Command arguments |
| `id` | String | No | Slug identifier |
| `contexts` | String[] | No | Any of `"editor"`, `"file_tree"`, `"global"` (empty = all) |
| `extensions` | String[] | No | Restrict to matching file extensions |
| `in_terminal` | Bool | No | `true` runs in a terminal tab; `false` (default) runs in background |

### `[[themes]]`

Defines custom color palettes selectable via `theme = "<id>"`.

| Key | Type | Required | Notes |
| --- | --- | --- | --- |
| `id` / `name` | String | At least one | Palette identifier and display name |
| `background` (or `bg`) | Hex String | Yes | 3- or 6-digit hex (e.g. `#1a1b26`) |
| `appearance` | String | No | `"dark"` or `"light"` (auto-inferred from `background` luminance if omitted) |
| UI colors | Hex String | No | `elevated_background`, `foreground`, `secondary_foreground`, `tertiary_foreground`, `accent`, `selection_background`, `cursor` |
| Syntax colors | Hex String | No | `keyword`, `string`, `comment`, `number`, `type`, `function`, `property`, `constant`, `punctuation` |
| `ansi_palette` (or `palette`) | Hex String[] | No | Up to 16 ANSI terminal colors (missing slots derived automatically) |

## Complete Example

```toml
theme = "tokyo-night"
editor_font_name = "SFMono-Regular"
editor_font_size = 13
# terminal_font_name = "JetBrains Mono"
# terminal_font_size = 13
tab_width = 4
tab_limit = 10
left_sidebar_width = 250
right_terminal_width = 420
ignored_directories = [".DS_Store", ".build", ".git", ".swiftpm", "node_modules"]
large_file_threshold_bytes = 1048576
enable_agent_control = true
show_prompt_button = true
pin_important_notifications = true
format_on_save = true
restore_terminals = false
check_for_updates_automatically = true
git_staging_mode = "multi"

[[agents]]
name = "Claude Code"
command = "claude"

[[agents]]
name = "Codex"
command = "codex"

[[formatters]]
name = "Prettier"
extensions = ["ts", "tsx", "js", "jsx", "json"]
command = "prettier"
args = ["--stdin-filepath", "{file}"]
on_save = true

[[actions]]
name = "Run Tests"
command = "swift"
args = ["test"]
contexts = ["global"]
in_terminal = true
```

---

See also: [Themes, Formatters & Plugins](themes-and-plugins.md) · [CLI AI Agents & Hooks](agents.md) · [Workspaces, Tabs & Splits](workspaces-and-tabs.md)

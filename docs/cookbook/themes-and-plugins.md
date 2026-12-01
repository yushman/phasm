# Themes, Formatters & Plugins

Phasm lets you customize colors, sync directly with your Ghostty terminal theme, run CLI formatters on save, bundle reusable declarative plugins, and set Phasm as your default macOS editor for common file types.

## Themes

Select a theme from **View → Theme**, **Settings** (`⌘,`) → **General**, the **Command Palette** (`⌘⇧P`), or by setting `theme` in `config.toml`.

### Built-in Modes & Presets

- **Appearance modes:** `system` (default — uses **One Monokai Dark** in dark appearance), `dark` (One Monokai Dark), `light`, `ghostty` (**Ghostty (Auto)**)
- **Built-in color presets:**
  - `ayu-dark` — **Ayu Dark** (dark)
  - `tokyo-night` — **Tokyo Night** (dark)
  - `catppuccin-mocha` — **Catppuccin Mocha** (dark)
  - `catppuccin-latte` — **Catppuccin Latte** (light)
  - `gruvbox-dark` — **Gruvbox Dark** (dark)
  - `nord` — **Nord** (dark)
  - `solarized-light` — **Solarized Light** (light)

### Ghostty Theme Sync

Set `theme = "ghostty"` (or pick **Ghostty (Auto)** in Settings / View → Theme) to derive Phasm's UI, syntax, and terminal colors from your Ghostty configuration:

- Reads `~/.config/ghostty/config` (`theme`, `background`, `foreground`, `selection-background`, `cursor-color`, and `palette = 0..15`).
- Resolves named Ghostty themes from `~/.config/ghostty/themes` and `/Applications/Ghostty.app/Contents/Resources/ghostty/themes`.
- Automatically infers dark vs. light appearance from background luminance and maps ANSI palette slots to syntax tokens.

### Custom Theme Editor (`Custom...`)

Choose **Custom...** in **Settings → General → Theme** (or **View → Theme**) to open the live visual theme editor:

- Edit all **8 UI colors** (`background`, `elevated_background`, `foreground`, `secondary_foreground`, `tertiary_foreground`, `accent`, `selection_background`, `cursor`) and **9 syntax colors** (`keyword`, `string`, `comment`, `number`, `type`, `function`, `property`, `constant`, `punctuation`) with live preview and hex validation.
- Applying saves a `[[themes]]` entry directly into `~/.config/phasm/config.toml` and activates it immediately.

You can also define custom themes manually via `[[themes]]` in `config.toml`, `.phasm.toml`, or a plugin's `plugin.toml` (only `name` or `id` and `background` are required; omitted fields are derived automatically).

## CLI Formatters on Save

Phasm runs any stdin→stdout CLI formatter on save (`⌘S`) or on demand via **Format Document** (`⌥⇧F`).

```toml
format_on_save = true

[[formatters]]
name = "SwiftFormat"
extensions = ["swift"]
command = "swiftformat"
args = ["stdin", "--stdinpath", "{file}"]
on_save = true

[[formatters]]
name = "Prettier"
extensions = ["ts", "tsx", "js", "jsx", "json", "css", "md"]
command = "prettier"
args = ["--stdin-filepath", "{file}"]
on_save = true
```

Details:
- **Argument placeholders:** `{file}` / `{path}` (absolute file path), `{relative_path}` (workspace-relative path), `{root}` (workspace root).
- **Executable lookup:** searches `PATH`, then `/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin`, `~/.cargo/bin`, `/usr/bin`, `/bin`, and finally your login shell `$PATH`. Relative paths (`./...`) resolve against the workspace root (or plugin directory when defined in a plugin).
- **Timeout:** 10 seconds by default. If multiple formatters match an extension, the last matching entry wins (so `.phasm.toml` overrides `~/.config/phasm/config.toml`).

## Declarative Plugins & Actions

Phasm discovers declarative plugins automatically from two directories:

1. Global: `~/.config/phasm/plugins/<plugin-name>/plugin.toml`
2. Project: `<workspace>/.phasm/plugins/<plugin-name>/plugin.toml`

A `plugin.toml` manifest can contribute themes (`[[themes]]`), agent presets (`[[agents]]`), formatters (`[[formatters]]`), and custom actions (`[[actions]]`) without compiling any native code:

```toml
[plugin]
id = "swift-tools"
name = "Swift Tools"
version = "1.0.0"
description = "Quick Swift build and test actions"
enabled = true

[[actions]]
name = "Run Swift Tests"
command = "swift"
args = ["test"]
contexts = ["global", "editor"]
in_terminal = true

[[actions]]
name = "Lint Current File"
command = "./scripts/lint.sh"
contexts = ["editor", "file_tree"]
extensions = ["swift"]
in_terminal = false
```

### Action Fields & Environment

- `name` (required), `command` (required), `id` (optional), `args` (optional array).
- `contexts` — Where the action appears: `editor`, `file_tree`, `global` (Command Palette). Omit to match all contexts.
- `extensions` — Restrict to specific file extensions (e.g. `["swift", "ts"]`).
- `in_terminal` — When `true`, runs in a Phasm terminal; when `false` (default), runs in the background with a 30-second timeout.
- **Injected environment variables:** `PHASM_FILE`, `PHASM_LINE`, `PHASM_SELECTION`, `PHASM_WORKSPACE`, `PHASM_SOCKET`, `PHASM_PLUGIN_DIR`.
- Relative executable paths starting with `./` or `../` resolve against the plugin's directory.

Custom `[[actions]]` can also be declared directly in `~/.config/phasm/config.toml` or `.phasm.toml`.

## Default File Associations

In **Settings** (`⌘,`) → **File Types**, you can register `Phasm.app` as the default macOS handler for built-in file type groups or any custom extension:

- **Markdown & Text:** `.md`, `.txt`, `.log`
- **Config & Data:** `.json`, `.yaml`, `.yml`, `.toml`, `.xml`
- **Web:** `.html`, `.css`, `.js`, `.ts`, `.tsx`, `.jsx`
- **Systems & Mobile:** `.swift`, `.c`, `.h`, `.cpp`, `.rs`, `.go`
- **Scripting & Shell:** `.py`, `.rb`, `.sh`, `.zsh`

> Setting default file associations requires running the bundled `Phasm.app` (not a bare `swift run` binary).

---

See also: [Configuration](configuration.md) · [CLI AI Agents & Hooks](agents.md)

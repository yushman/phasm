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

A `plugin.toml` manifest can contribute themes (`[[themes]]`), agent presets (`[[agents]]`), formatters (`[[formatters]]`), custom actions (`[[actions]]`), and WebView plugin tabs (`[[views]]`) without compiling any native code:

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

## WebView & TypeScript Plugin Views (`[[views]]`)

Plugins can declare custom interactive tabs rendered in an embedded `WKWebView` using plain HTML/JS or TypeScript. Views appear in the **Command Palette** (`⇧⌘P`) and open as tabs in Phasm's main area.

```toml
[plugin]
id = "android-logcat"
name = "Android Logcat"
version = "0.1.0"

[[views]]
id = "logcat"
name = "Android Logcat"
entry = "dist/index.html"
icon = "list.bullet.rectangle"
singleton = true
# dev_url = "http://localhost:5173"
```

### `[[views]]` Manifest Fields

- `name` (required) — Display name shown in the Command Palette and tab bar.
- `entry` (required) — Plugin-relative path to the HTML entry file (served via `phasm-plugin://<plugin-id>/<entry>`; path traversal outside the plugin directory is blocked).
- `id` (optional) — Unique view identifier within the plugin (defaults to a slug of `name`). Project plugins override global views with the same `(plugin.id, view.id)`.
- `dev_url` (optional) — Local development server URL (`http(s)://localhost` or `http(s)://127.0.0.1` only). When set, Phasm loads `dev_url` instead of `entry`.
- `icon` (optional) — SF Symbol name for the tab icon.
- `singleton` (optional, default `true`) — When `true`, opening the view focuses an existing tab instead of creating a duplicate.

### `window.phasm` JS Bridge API

Phasm injects `window.phasm` at document start before your scripts execute:

| Method | Signature | Description |
| --- | --- | --- |
| `getContext` | `() => Promise<{ workspaceRoot: string \| null, pluginDir: string, pluginId: string, viewId: string, theme }>` | Returns current workspace root, plugin metadata, and active theme (`{ appearance: "dark" \| "light", colors }`). |
| `openFile` | `(path: string, line?: number, column?: number) => Promise<null>` | Opens a file in Phasm's editor. Relative paths resolve against `workspaceRoot` (or `pluginDir`); `~` is expanded. |
| `pasteToTerminal` | `(text: string, sendEnter?: boolean) => Promise<boolean>` | Pastes text into the active terminal tab (optionally pressing Enter). Returns `true` if pasted. |
| `exec` | `(command: string, args?: string[], options?: { cwd?: string, env?: Record<string, string> }) => Promise<{ exitCode: number, stdout: string, stderr: string }>` | Runs a command to completion and returns its exit code and output. |
| `spawn` | `(command: string, args?: string[], options?: { cwd?: string, env?: Record<string, string> }) => Promise<{ pid: string }>` | Spawns a long-running streaming process and returns a handle `pid`. All spawned processes are killed automatically when the tab closes. |
| `kill` | `(pid: string) => Promise<null>` | Terminates a spawned process by `pid`. |
| `onProcessOutput` | `(pid: string, cb: (event: { stream: "stdout" \| "stderr", data: string }) => void) => () => void` | Subscribes to stdout/stderr chunks for a spawned process. Returns an unsubscribe function. |
| `onProcessExit` | `(pid: string, cb: (event: { exitCode: number }) => void) => () => void` | Subscribes to process exit for a spawned process. Returns an unsubscribe function. |
| `onThemeChange` | `(cb: (theme: { appearance: "dark" \| "light", colors }) => void) => () => void` | Fires when Phasm's theme or macOS appearance changes. Returns an unsubscribe function. |
| `onContextChange` | `(cb: (ctx) => void) => () => void` | Fires when the active workspace root changes. Returns an unsubscribe function. |

### Theme CSS Variables & Debugging

Phasm automatically injects a `<style id="phasm-theme-vars">` sheet onto `:root` and keeps it synced when themes change:

- `color-scheme` (`dark` or `light`)
- `--phasm-bg`, `--phasm-surface`, `--phasm-surface-elevated`
- `--phasm-text`, `--phasm-text-secondary`, `--phasm-border`
- `--phasm-accent`, `--phasm-danger`, `--phasm-warning`, `--phasm-success`
- `--phasm-font-sans`, `--phasm-font-mono`

Debugging tips:
- Press **`⌘R`** inside a focused plugin tab to reload it.
- WebViews have `isInspectable` enabled: enable Safari's Develop menu and open **Safari → Develop → \<Your Mac\> → Phasm** to use Web Inspector, Console, and Network tools.

### Example Plugin

See [`examples/plugins/android-logcat/`](../../examples/plugins/android-logcat/) for a complete, zero-dependency TypeScript + prebuilt `dist/` example featuring live `adb logcat` streaming, level/regex filtering, clickable stacktrace links via `openFile`, and **Send to Agent** via `pasteToTerminal`.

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

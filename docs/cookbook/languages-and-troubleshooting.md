# Languages & Troubleshooting

## Built-in TextMate Languages (45 Formats)

Phasm uses bundled TextMate grammars (`ShikiCore`) for both the code editor and Git diff viewer. Detection runs in order: **exact/pattern filename → file extension → first-line / shebang**, and you can override the language manually from the editor path bar.

| Language | Extensions | Filename Patterns | Shebang / First Line |
| --- | --- | --- | --- |
| **Bash** | `.sh`, `.bash`, `.zsh`, `.ksh`, `.fish` | `.bashrc`, `.bash_profile`, `.bash_logout`, `.zshrc`, `.zprofile`, `.zshenv`, `.zlogin`, `.zlogout`, `.profile`, `.kshrc`, `.gitignore`, `.dockerignore`, `.npmignore` | `sh`, `bash`, `zsh`, `ksh`, `dash`, `ash`, `fish` |
| **C** | `.c`, `.h` | — | — |
| **C#** | `.cs`, `.csx` | — | — |
| **C++** | `.cc`, `.cpp`, `.cxx`, `.hpp`, `.hh`, `.hxx` | — | — |
| **CSS** | `.css`, `.scss`, `.less` | — | — |
| **Diff** | `.diff`, `.patch` | — | — |
| **Dockerfile** | `.dockerfile` | `Dockerfile`, `Containerfile`, `Dockerfile.*`, `*.dockerfile`, `Containerfile.*` | — |
| **Dotenv** | `.env` | `.env`, `.env.*`, `*.env` | — |
| **Elixir** | `.ex`, `.exs`, `.heex` | — | `elixir` |
| **Go** | `.go` | — | — |
| **GraphQL** | `.graphql`, `.gql` | — | — |
| **Groovy** | `.groovy`, `.gradle`, `.gvy`, `.gy`, `.gsh`, `.jenkinsfile` | `Jenkinsfile`, `Jenkinsfile.*`, `*.jenkinsfile` | `groovy` |
| **HCL** | `.hcl`, `.nomad` | — | — |
| **HTML** | `.html`, `.htm`, `.xhtml` | — | — |
| **INI** | `.ini`, `.cfg`, `.conf`, `.properties`, `.editorconfig`, `.gitconfig` | `.editorconfig`, `.gitconfig`, `.npmrc` | — |
| **Java** | `.java` | — | — |
| **JavaScript** | `.js`, `.mjs`, `.cjs` | — | `node`, `nodejs`, `deno`, `bun` |
| **JSON** | `.json`, `.webmanifest` | `Package.resolved` | — |
| **JSON with Comments** | `.jsonc`, `.json5` | — | — |
| **JSX** | `.jsx` | — | — |
| **Kotlin** | `.kt`, `.kts` | — | `kotlin`, `kotlinc` |
| **Lua** | `.lua` | — | `lua`, `luajit` |
| **Makefile** | `.mk`, `.mak`, `.make` | `Makefile`, `GNUmakefile`, `BSDmakefile`, `Makefile.*` | `make`, `gmake` |
| **Markdown** | `.md`, `.markdown`, `.mdx` | — | — |
| **Nginx** | `.nginx`, `.vhost` | `nginx.conf` | — |
| **Nix** | `.nix` | — | `nix`, `nix-shell` |
| **Objective-C** | `.m` | — | — |
| **Objective-C++** | `.mm` | — | — |
| **Perl** | `.pl`, `.pm`, `.t`, `.pod` | — | `perl` |
| **PHP** | `.php`, `.phtml` | — | `<?php`, `php` |
| **Prisma** | `.prisma` | — | — |
| **Protocol Buffers** | `.proto` | — | — |
| **Python** | `.py`, `.pyw`, `.pyi` | — | `python`, `pypy` (version suffixes stripped, e.g. `python3.12`) |
| **Ruby** | `.rb`, `.rake`, `.gemspec`, `.ru` | `Gemfile`, `Rakefile`, `Podfile`, `Vagrantfile`, `Fastfile`, `Appfile`, `Brewfile`, `Guardfile`, `Berksfile` | `ruby`, `jruby` |
| **Rust** | `.rs` | — | — |
| **Scala** | `.scala`, `.sc`, `.sbt` | — | `scala`, `scala-cli` |
| **SQL** | `.sql`, `.ddl`, `.dml` | — | — |
| **Swift** | `.swift` | — | `swift` |
| **Terraform** | `.tf`, `.tfvars` | — | — |
| **TOML** | `.toml` | — | — |
| **TSX** | `.tsx` | — | — |
| **TypeScript** | `.ts`, `.mts`, `.cts` | — | `ts-node`, `tsx` |
| **XML** | `.xml`, `.plist`, `.svg`, `.xaml`, `.xsd`, `.xsl`, `.xslt`, `.csproj`, `.fsproj`, `.vbproj` | — | `<?xml` |
| **YAML** | `.yaml`, `.yml` | — | — |
| **Zig** | `.zig`, `.zon` | — | — |

Shebangs with `/usr/bin/env` (including flags like `#!/usr/bin/env -S python3`) and trailing version numbers (such as `python3.12` or `ruby3.3`) are handled automatically.

---

## Troubleshooting

### Gatekeeper Blocks First Launch

Release builds are ad-hoc signed. If you downloaded the `.zip` manually and macOS Gatekeeper blocks `Phasm.app`, clear the quarantine attribute:

```bash
xattr -cr /Applications/Phasm.app
```

Alternatively, install with the quick installer script (`curl -fsSL https://yushman.github.io/phasm/install.sh | bash`), which installs without quarantine.

### Find in Files (`⌘⇧F`) Without `rg` (ripgrep)

Phasm searches for `rg` in `PATH`, standard install locations (`/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, `~/.cargo/bin`, `/nix/var/nix/profiles/default/bin`), and your login shell `$PATH`.

If `rg` is not installed, **Find in Files** automatically falls back in order:

1. **`rg` (ripgrep)** — fastest; recommended (`brew install ripgrep`)
2. **`git grep`** — used automatically inside Git repositories
3. **Native Swift search** — walks the workspace directly (skips binary files and files over 1 MiB)

### Hooks After Moving or Updating Phasm

Native hook entries in `~/.claude/settings.json`, `~/.codex/hooks.json`, `~/.gemini/config/hooks.json`, and `~/.config/opencode/plugins/phasm.js` point to the bundled `phasm` CLI executable inside `Phasm.app/Contents/MacOS/phasm`.

- On launch, release builds of `Phasm.app` automatically refresh any already-installed Phasm hooks if the executable path changed.
- If live agent badges still do not update:
  1. Confirm **Enable Agent Control** is checked in **Settings** (`⌘,`) → **Agents** (or `enable_agent_control = true` in `~/.config/phasm/config.toml`).
  2. Click **Install** / **Reinstall** for your agent in **Settings → Agents**, or re-run `/Applications/Phasm.app/Contents/MacOS/phasm install-hooks <claude|codex|agy|opencode>`.
  3. Restart the agent session inside Phasm so it picks up `PHASM_SOCKET` and `PHASM_SESSION_ID`.

### Large Files, Images & Binary Files

- **Large text files:** Files larger than `large_file_threshold_bytes` (default `1048576` bytes / 1 MiB) open with syntax highlighting and bracket matching disabled, horizontal scrolling enabled, and an informational banner. Raise or lower the threshold in `config.toml` if needed. Very long single lines (> 20,000 UTF-16 code units) are skipped by the TextMate tokenizer to keep typing responsive.
- **Images:** `.png`, `.jpg`, `.jpeg`, `.gif`, `.webp`, `.bmp`, `.tiff`, `.tif`, `.heic`, `.heif`, `.ico`, and `.icns` open in the built-in image previewer with zoom controls, pixel dimensions, file size, **Open in Default App**, and **Reveal in Finder**.
- **Binary files:** Known binary extensions and files containing NUL bytes or non-UTF-8 data (probed in the first 8 KiB) open with a safe binary summary view instead of garbled text, with quick actions to open in the default macOS app or reveal in Finder.

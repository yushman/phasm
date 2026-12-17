# Repository Guidelines

## Pre-Commit

- Always run the `slimspec:ground` skill before committing.

## Commit Messages

- Use short, lowercase, imperative messages with a type prefix: `<type>: <short description>`
- Types: `feat`, `fix`, `bug`, `refactor`, `docs`, `chore`, `test`, `ci`
- Keep the subject concise (single line, no trailing period)
- Do not add `Co-authored-by` trailers

## Build and CI

- `Package.swift` excludes `AGENTS.md` from all three targets (`PhasmCore`, `PhasmApp`, `PhasmCLI`) and keeps test/vendor specs outside `Tests/` and `Vendor/libghostty-spm/Sources/` so `swift build` and `swift test` compile cleanly with zero SwiftPM unhandled-file warnings.
- `Package.swift` defines `PhasmGhosttyTests` (`Tests/PhasmGhosttyTests/`) linked against `GhosttyKit` and `GhosttyTerminal` to verify live `InMemoryTerminalSession` `OSC 7501` capability replies and `TerminalSurfaceProgramStatusDelegate` callbacks.
- `Vendor/GhosttyKit.xcframework`, `Vendor/ghostty/`, `Vendor/libghostty-spm-build/`, and `.tmp/` are gitignored; building or testing from a fresh clone or CI requires `zig` and `xcodebuild` (Xcode.app) to run `./Scripts/build-ghosttykit.sh [--universal]` (or providing a prebuilt `Vendor/GhosttyKit.xcframework`).
- `Scripts/build-ghosttykit.sh` clones `Lakr233/libghostty-spm` (`Vendor/libghostty-spm-build`) and `ghostty-org/ghostty` at its pinned `Ghostty.ref` (`Vendor/ghostty`), installs `Scripts/patches/ghostty-osc-7501.patch` into the patch queue as `9001-osc-7501-program-status.patch`, pre-populates Zig's global cache via `curl` + `zig fetch` when HTTP(S) proxy environment variables are set, and emits a native (or `--universal`) `Vendor/GhosttyKit.xcframework`.
- Never capture `self` (including `[weak self]`) inside `Task.detached`; always wrap in an outer `@MainActor` `Task { [weak self] in let value = await Task.detached { ... }.value; ... }` and run `./Scripts/check-concurrency.sh` before committing/pushing.
- Linting and static checks are configured via `.swift-format` (full local/release config), `.swift-format.ci` (minimal `macos-15`-compatible config with identical `rules`), `.swiftlint.yml`, and `.periphery.yml`: `./Scripts/lint.sh [--require-all] [--periphery] [--swift-format-config <path>]` runs `check-concurrency.sh`, `xcrun swift-format lint`, `swiftlint lint --strict`, and optional Periphery dead-code scanning (`--periphery`). `.github/workflows/ci.yml` runs `./Scripts/lint.sh --require-all --swift-format-config .swift-format.ci` on `macos-15` for pull requests and pushes to `main`.
- Before running `./Scripts/release.sh <version>`, run the `code-review` skill in `medium` mode over `<last-tag>..HEAD` (plus any uncommitted changes).
- Use `./Scripts/release.sh <version>` to run local checks (`./Scripts/lint.sh --require-all` with full `.swift-format`, `swift build`, `swift test`, version/changelog/git checks), push `main`, and create and push the `v<version>` release tag.

## Cross-Module OSC 7501 Contract

- `libghostty` owns terminal PTY I/O directly rather than Phasm managing PTYs in Swift; `OSC 7501` capability queries (`OSC 7501 ; ? ST` -> `\x1b]7501;?:states=idle,working,done,blocked,error:kinds=permission,question,auth` with the query terminator) and `OSC 7501` status reports (`GHOSTTY_ACTION_PROGRAM_STATUS`) execute in patched `libghostty` (`Scripts/patches/ghostty-osc-7501.patch`), bridge through `GhosttyTerminal` (`TerminalSurfaceProgramStatusDelegate`) into `PhasmApp` (`TerminalTabContentView` -> `MainAreaViewController` -> `MainWindowController.handleProgramStatus`), and update `PhasmCore` (`AppWorkspaceState` / `TerminalSession` / `AgentSessionState`).
- `OSC 7501` coexists with `phasm` socket hooks (which remain supported for hook-reported subagents, cold session resume IDs, and unpatched CLI agents): both channels mutate `TerminalSession.agentState` with last-write-wins on status and subtitle while preserving `subagents`, `externalSessionID`, and `externalAgentKind`. `OSC 7501` status chrome, unfocused notifications, and `Cmd+J` attention routing stay active by default even when `enable_agent_control = false`, while socket hooks remain gated by `enable_agent_control`.

## Documentation

- When adding or changing user-facing features, shortcuts, config options, or releasing a new version, check and update:
  - `README.md` and `README.ru.md` (concise showcase of core features and install)
  - `site/index.html` and `site/ru/index.html` (GitHub Pages landing)
  - `docs/cookbook/` (detailed recipes and reference)

# Repository Guidelines

## Pre-Commit

- Always run the `slimspec:ground` skill before committing.

## Commit Messages

- Use short, lowercase, imperative messages with a type prefix: `<type>: <short description>`
- Types: `feat`, `fix`, `bug`, `refactor`, `docs`, `chore`, `test`, `ci`
- Keep the subject concise (single line, no trailing period)
- Do not add `Co-authored-by` trailers

## Build and CI

- `Package.swift` excludes `AGENTS.md` from all three targets (`PhasmCore`, `PhasmApp`, `PhasmCLI`) so `swift build` compiles cleanly with zero SwiftPM unhandled-file warnings.
- Never capture `self` (including `[weak self]`) inside `Task.detached`; always wrap in an outer `@MainActor` `Task { [weak self] in let value = await Task.detached { ... }.value; ... }` and run `./Scripts/check-concurrency.sh` before committing/pushing.
- Use `./Scripts/release.sh <version>` to run local checks (`check-concurrency.sh`, `swift build`, `swift test`, version/changelog/git checks), push `main`, and create and push the `v<version>` release tag.

## Documentation

- When adding or changing user-facing features, shortcuts, config options, or releasing a new version, check and update:
  - `README.md` and `README.ru.md` (concise showcase of core features and install)
  - `site/index.html` and `site/ru/index.html` (GitHub Pages landing)
  - `docs/cookbook/` (detailed recipes and reference)

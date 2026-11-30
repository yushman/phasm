# Repository Guidelines

## Commit Messages

- Use short, lowercase, imperative messages with a type prefix: `<type>: <short description>`
- Types: `feat`, `fix`, `bug`, `refactor`, `docs`, `chore`, `test`, `ci`
- Keep the subject concise (single line, no trailing period)
- Do not add `Co-authored-by` trailers

## Build and CI

- `Package.swift` excludes `AGENTS.md` from all three targets (`PhasmCore`, `PhasmApp`, `PhasmCLI`) so `swift build` compiles cleanly with zero SwiftPM unhandled-file warnings.
- `.github/workflows/ci.yml` restricts workflow `permissions` to `contents: read` and runs both `swift build` and `swift test`.

## Documentation

- When adding or changing user-facing features, shortcuts, config options, or releasing a new version, check and update:
  - `README.md` and `README.ru.md` (concise showcase of core features and install)
  - `site/index.html` and `site/ru/index.html` (GitHub Pages landing)
  - `docs/cookbook/` (detailed recipes and reference)

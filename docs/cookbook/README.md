# Phasm Cookbook

Practical recipes and technical reference for Phasm — the native macOS 15+ AppKit & Swift IDE built around CLI AI agents.

## Recipes

- [CLI AI Agents & Hooks](agents.md) — Connect Claude Code, Codex, Antigravity, OpenCode, or custom CLI agents; configure native hooks, live activity states, attention jumping (`⌘J`), the [Agent Prompt Overlay](agents.md#agent-prompt-overlay) (`⌘⇧E`), context sharing (`⌘⇧L`), and the local `phasm` CLI.
- [Workspaces, Tabs & Splits](workspaces-and-tabs.md) — Manage multiple repositories and [Git worktrees](workspaces-and-tabs.md#git-worktrees) in one window, use the unified tab bar, split panes (`⌘\`, `⌘⇧\`), drag tabs across panes, tune LRU tab cleanup, use Markdown preview (`⌘⇧V`) and Scratch files (`⌘⇧N`), restore terminals, and apply `.phasm.toml` overrides.
- [Git & Inline Diff Review](git-and-review.md) — Use the unified Git sidebar (`⌘9`), unified and side-by-side syntax-highlighted diffs, Compare Files, hunk and folder staging/reverting, Git Blame (`⌥⌘B`), Push Preview, stashes, branches, history, Git toasts & Console, and inline review comments dispatched to agents.
- [Themes, Formatters & Plugins](themes-and-plugins.md) — Switch built-in themes, build custom palettes with `Custom...`, sync with Ghostty, run CLI formatters on save, author declarative plugins, and set default macOS file associations.

## Reference

- [Configuration (`config.toml` & `.phasm.toml`)](configuration.md) — Complete schema for global and per-project TOML configuration with exact keys, types, ranges, defaults, and load order.
- [Keyboard Shortcuts](shortcuts.md) — Full keymap reference organized by Navigation, Tabs & Splits, Sidebars, Agents & Terminals, Editor, Project Tree, and Git.
- [Languages & Troubleshooting](languages-and-troubleshooting.md) — All 45 built-in TextMate languages with extension, filename, and shebang auto-detection rules, plus troubleshooting for Gatekeeper, search fallbacks, hooks, and large/binary files.

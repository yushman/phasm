# Git & Inline Diff Review

Phasm includes a native Git client in the sidebar (`⌘9`) and a syntax-highlighted diff viewer with inline review comments designed for human-in-the-loop agent workflows.

## Git Sidebar (`⌘9`)

Open the unified Git sidebar with `⌘9` or switch directly between **Branches**, **Changes** (with changed-file count badge), and **History** using the three Git icons in the left ToolRail:

- **Single-Row Repository Header** — Click the branch pill (shows the active branch and non-zero `↑ahead` / `↓behind` counters) to jump to **Branches**, or open the `⋯` menu for **Pull**, **Push** (shows unpushed `↑N` count), **Fetch** (`git fetch --prune`), **Force Push…** (`git push --force-with-lease`), **Stage All**, **Unstage All**, **Stash Changes…** (includes untracked files with `-u`), **Pop Latest Stash**, and **Git Console…**.
- **Branches** — Browse collapsible **Recent**, **Local**, and **Remote** branch sections grouped by `/` folders with branch counts, or search across local and remote branches with instant `+ Create … from …` creation when no branch matches. Click a branch to check it out, hover for `⋯` (**Checkout**, **Merge into …**, **New Branch from…**, **Update**, **Rename…**, **Delete…**), or use the **New Branch…** footer button.
- **Changes** — Filter files live (`Filter files…`), toggle between flat list and collapsible directory tree, stage/unstage files or folders via unified `Changes (staged/total)` checkboxes (or switch to classic staged/unstaged sections via `git_staging_mode`), discard worktree changes or delete untracked files, hover any tracked file to jump straight to its **Git History**, manage collapsible **Stashes** (apply/pop/drop), and commit or amend (`⌘K` to focus/submit; leave the message blank when amending to run `git commit --amend --no-edit`).
- **History** — Search commits by message, author, or hash (`Search: message, author, hash`), narrow by branch or active-file scope chips (or jump from **View → Git History**, **Git History for File**, editor/tab context menus, or blame), browse date-grouped commits (`Today`, `Yesterday`, formatted dates), and click any commit row to expand inline details: full commit message, copy-SHA button, changed files (click a file to open its commit diff, or click the hover history icon to filter History to that file), and **Checkout** (detached HEAD), **Cherry-pick**, and **Revert** actions.
- **Git Console** — Open **Git → Git Console...** (or `⋯ → Git Console…`) to inspect the exact `git` commands Phasm executed along with exit codes, `stdout`/`stderr`, and diagnostic hints when a command fails.

Git status badges also appear directly on files in the **Project Files** tree (`⌘1`).

## Diff Viewer (Unified & Side-by-Side)

Clicking any changed file in the Git sidebar opens its diff in the unified tab bar:

- **View Modes** — Toggle between **Unified** and **Side-by-Side** layouts in the diff header.
- **Syntax Highlighting** — Diff hunks are tokenized using Phasm's built-in TextMate (`ShikiCore`) grammars for the file's detected language.
- **Hunk Actions** — Stage, unstage, or revert individual hunks directly from the hunk header (`git apply --cached` / `--reverse`).
- **Change & File Navigation** — Jump between diff hunks with **`F7`** (**Next Change**) and **`⇧F7`** (**Previous Change**), or use the **`↑` / `↓`** file navigation buttons in the diff header to step through files in-place within the current Staged or Changes section.
- **Compare Any Two Files** — Select any two files in the **Project Files** tree (`⌘1`), right-click, and choose **Compare Files** to open a read-only unified or side-by-side diff tab (works even outside Git repositories), with a **Swap** button in the header to reverse left and right files.

## Push Preview

Triggering Push from the Git sidebar (`⌘9`), **Git → Push**, or the Command Palette opens a **Push Preview** tab before pushing to the remote:

- **Target Branch** — Shows the source and destination branch (`branch → remote/branch`).
- **Commits & Changed Files** — Inspect unpushed commits via **All Commits** (aggregate) or per-commit selection, alongside the changed files list with Git status badges.
- **Embedded Diff Viewer** — Review the read-only diff for the selected commit or aggregate directly in the tab.
- **Push Actions** — Confirm with **Push** or **Force Push…** (`--force-with-lease`).

## Inline Diff Review → Agent Terminal

Instead of copying file paths and line numbers into a chat prompt, review an agent's changes directly in the diff tab:

1. Open a modified file's diff from the Git sidebar (`⌘9`).
2. Click a line (or select a range of lines) in any hunk to add an inline review comment. Comments record the relative path, line range (`L10` or `L10-L18`, with `(old)` for deleted-side lines), and code snippet.
3. Repeat across as many hunks or files as needed.
4. Click **Send Review → Agent** in the diff toolbar to dispatch all pending review comments to an active agent terminal.

Phasm formats the batch into a structured prompt with exact file paths, line ranges, and code snippets:

````markdown
Please address the following review comments:

1. `Sources/App.swift:L42-L46`
```
...selected diff snippet...
```
Handle the nil case instead of force-unwrapping here.
````

You can pick which open terminal tab receives the review batch when multiple agents are running.

---

See also: [CLI AI Agents & Hooks](agents.md) · [Keyboard Shortcuts](shortcuts.md)

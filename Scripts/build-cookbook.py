#!/usr/bin/env python3
"""Static HTML generator for the Phasm Cookbook (docs/cookbook/*.md -> _site/cookbook/*.html)."""

from __future__ import annotations

import argparse
import html
import re
import sys
from pathlib import Path

BASE_URL = "https://yushman.github.io/phasm"

NAV_GROUPS: list[tuple[str, list[tuple[str, str]]]] = [
    (
        "Overview",
        [
            ("README.md", "Cookbook Home"),
        ],
    ),
    (
        "Recipes",
        [
            ("agents.md", "CLI AI Agents & Hooks"),
            ("workspaces-and-tabs.md", "Workspaces, Tabs & Splits"),
            ("git-and-review.md", "Git & Inline Diff Review"),
            ("themes-and-plugins.md", "Themes, Formatters & Plugins"),
        ],
    ),
    (
        "Reference",
        [
            ("configuration.md", "Configuration"),
            ("shortcuts.md", "Keyboard Shortcuts"),
            ("languages-and-troubleshooting.md", "Languages & Troubleshooting"),
        ],
    ),
]

FENCE_OPEN_RE = re.compile(r"^(`{3,}|~{3,})\s*(.*?)\s*$")
HEADING_RE = re.compile(r"^(#{1,4})\s+(.+?)\s*#*\s*$")
HR_RE = re.compile(r"^(\-{3,}|\*{3,}|_{3,})\s*$")
TABLE_SEP_RE = re.compile(r"^\s*\|?(\s*:?-{3,}:?\s*\|)+\s*:?-{3,}:?\s*\|?\s*$")
UL_RE = re.compile(r"^(\s*)[-*+]\s+(.*)$")
OL_RE = re.compile(r"^(\s*)\d+\.\s+(.*)$")
LINK_RE = re.compile(r"\[([^\]]+)\]\(([^)]+)\)")
BOLD_RE = re.compile(r"\*\*(.+?)\*\*")
ITALIC_RE = re.compile(r"(?<!\*)\*(?!\*)(.+?)(?<!\*)\*(?!\*)")
BACKSLASH_ESC_RE = re.compile(r"\\([\\`*_{}\[\]()#+\-.!<>|])")


def output_filename(md_name: str) -> str:
    if md_name == "README.md":
        return "index.html"
    return Path(md_name).stem + ".html"


def rewrite_href(href: str) -> tuple[str, bool]:
    href = href.strip()
    if href.startswith(("http://", "https://")):
        return href, True
    if href.startswith("#") or href.startswith("mailto:"):
        return href, False

    if "#" in href:
        path_part, frag = href.split("#", 1)
        frag_suffix = "#" + frag
    else:
        path_part, frag_suffix = href, ""

    normalized = path_part[2:] if path_part.startswith("./") else path_part
    if normalized == "README.md":
        return "index.html" + frag_suffix, False
    if normalized.endswith(".md"):
        return normalized[:-3] + ".html" + frag_suffix, False
    return href, False


def strip_markdown_for_text(text: str) -> str:
    text = re.sub(r"`([^`]*)`", r"\1", text)
    text = LINK_RE.sub(r"\1", text)
    text = BOLD_RE.sub(r"\1", text)
    text = ITALIC_RE.sub(r"\1", text)
    text = BACKSLASH_ESC_RE.sub(r"\1", text)
    return text.strip()


def slugify(text: str, seen: dict[str, int]) -> str:
    plain = strip_markdown_for_text(text).lower()
    slug = re.sub(r"[^\w\s-]", "", plain, flags=re.UNICODE)
    slug = re.sub(r"\s+", "-", slug).strip("-")
    if not slug:
        slug = "section"
    count = seen.get(slug, 0)
    seen[slug] = count + 1
    return slug if count == 0 else f"{slug}-{count}"


def split_table_row(line: str) -> list[str]:
    stripped = line.strip()
    if stripped.startswith("|"):
        stripped = stripped[1:]
    if stripped.endswith("|") and not stripped.endswith(r"\|"):
        stripped = stripped[:-1]

    cells: list[str] = []
    buf: list[str] = []
    i = 0
    while i < len(stripped):
        ch = stripped[i]
        if ch == "\\" and i + 1 < len(stripped) and stripped[i + 1] == "|":
            buf.append("|")
            i += 2
        elif ch == "|":
            cells.append("".join(buf).strip())
            buf = []
            i += 1
        else:
            buf.append(ch)
            i += 1
    cells.append("".join(buf).strip())
    return cells


def parse_table_alignments(sep_line: str) -> list[str]:
    alignments: list[str] = []
    for cell in split_table_row(sep_line):
        c = cell.strip()
        if c.startswith(":") and c.endswith(":"):
            alignments.append("center")
        elif c.endswith(":"):
            alignments.append("right")
        else:
            alignments.append("")
    return alignments


class MarkdownParser:
    def __init__(self) -> None:
        self.code_counter = 0
        self.seen_slugs: dict[str, int] = {}
        self.title: str = ""
        self.first_paragraph: str = ""

    def render_inline(self, text: str) -> str:
        placeholders: dict[str, str] = {}

        def stash(rendered: str) -> str:
            token = f"\x00PH{len(placeholders)}\x00"
            placeholders[token] = rendered
            return token

        # 1. Extract inline code spans first (protecting their content completely)
        def replace_code(match: re.Match[str]) -> str:
            return stash(f"<code>{html.escape(match.group(1), quote=False)}</code>")

        text = re.sub(r"``(.+?)``", replace_code, text)
        text = re.sub(r"`([^`]+)`", replace_code, text)

        # 2. Extract backslash escapes
        def replace_escape(match: re.Match[str]) -> str:
            return stash(html.escape(match.group(1), quote=False))

        text = BACKSLASH_ESC_RE.sub(replace_escape, text)

        # 3. Escape remaining raw HTML characters
        text = html.escape(text, quote=False)

        # 4. Links (formatting bold/italic inside link labels, protecting URLs)
        def replace_link(match: re.Match[str]) -> str:
            label = match.group(1)
            label = BOLD_RE.sub(r"<strong>\1</strong>", label)
            label = ITALIC_RE.sub(r"<em>\1</em>", label)
            raw_href = html.unescape(match.group(2))
            href, is_external = rewrite_href(raw_href)
            escaped_href = html.escape(href, quote=True)
            if is_external:
                return stash(
                    f'<a href="{escaped_href}" target="_blank" rel="noopener noreferrer">{label}</a>'
                )
            return stash(f'<a href="{escaped_href}">{label}</a>')

        text = LINK_RE.sub(replace_link, text)

        # 5. Bold and italic
        text = BOLD_RE.sub(r"<strong>\1</strong>", text)
        text = ITALIC_RE.sub(r"<em>\1</em>", text)

        # 6. Restore placeholders (multi-pass because links may contain code/escape tokens)
        for _ in range(3):
            if "\x00PH" not in text:
                break
            for token, value in placeholders.items():
                if token in text:
                    text = text.replace(token, value)

        return text

    def _is_table_start(self, lines: list[str], idx: int) -> bool:
        if idx + 1 >= len(lines):
            return False
        return "|" in lines[idx] and bool(TABLE_SEP_RE.match(lines[idx + 1]))

    def _is_block_start(self, lines: list[str], idx: int) -> bool:
        line = lines[idx]
        if not line.strip():
            return True
        if FENCE_OPEN_RE.match(line):
            return True
        if HEADING_RE.match(line):
            return True
        if HR_RE.match(line):
            return True
        if line.lstrip().startswith(">"):
            return True
        if UL_RE.match(line) or OL_RE.match(line):
            return True
        if self._is_table_start(lines, idx):
            return True
        return False

    def _parse_list(self, lines: list[str], start: int) -> tuple[str, int]:
        m_ul = UL_RE.match(lines[start])
        m_ol = OL_RE.match(lines[start])
        assert m_ul or m_ol
        is_ordered = m_ol is not None
        base_indent = len((m_ol or m_ul).group(1))
        tag = "ol" if is_ordered else "ul"
        item_re = OL_RE if is_ordered else UL_RE

        items_html: list[str] = []
        i = start
        while i < len(lines):
            line = lines[i]
            if not line.strip():
                # Look ahead: if next non-blank line continues this list at same indent, keep going
                j = i + 1
                while j < len(lines) and not lines[j].strip():
                    j += 1
                if j < len(lines):
                    nm = item_re.match(lines[j])
                    if nm and len(nm.group(1)) == base_indent:
                        i = j
                        continue
                break

            m = item_re.match(line)
            if not m or len(m.group(1)) != base_indent:
                break

            item_parts = [m.group(2).strip()]
            nested_blocks: list[str] = []
            i += 1

            while i < len(lines):
                nxt = lines[i]
                if not nxt.strip():
                    # Check if a nested list or continuation follows
                    j = i + 1
                    while j < len(lines) and not lines[j].strip():
                        j += 1
                    if j < len(lines):
                        nm_ul = UL_RE.match(lines[j])
                        nm_ol = OL_RE.match(lines[j])
                        if (nm_ul and len(nm_ul.group(1)) > base_indent) or (
                            nm_ol and len(nm_ol.group(1)) > base_indent
                        ):
                            i = j
                            continue
                    break

                nm_ul = UL_RE.match(nxt)
                nm_ol = OL_RE.match(nxt)
                if nm_ul and len(nm_ul.group(1)) > base_indent:
                    nested_html, i = self._parse_list(lines, i)
                    nested_blocks.append(nested_html)
                    continue
                if nm_ol and len(nm_ol.group(1)) > base_indent:
                    nested_html, i = self._parse_list(lines, i)
                    nested_blocks.append(nested_html)
                    continue

                if nm_ul or nm_ol:
                    break

                leading = len(nxt) - len(nxt.lstrip(" "))
                if leading > base_indent and not self._is_block_start(lines, i):
                    item_parts.append(nxt.strip())
                    i += 1
                    continue

                break

            rendered_text = self.render_inline(" ".join(item_parts))
            if nested_blocks:
                items_html.append(f"<li>{rendered_text}\n{''.join(nested_blocks)}</li>")
            else:
                items_html.append(f"<li>{rendered_text}</li>")

        return f"<{tag}>\n" + "\n".join(items_html) + f"\n</{tag}>", i

    def render_blocks(self, text: str) -> str:
        lines = text.splitlines()
        out: list[str] = []
        i = 0
        n = len(lines)

        while i < n:
            line = lines[i]

            if not line.strip():
                i += 1
                continue

            # Fenced code block
            fm = FENCE_OPEN_RE.match(line)
            if fm:
                fence = fm.group(1)
                fence_char = fence[0]
                fence_len = len(fence)
                lang = fm.group(2).strip().split()[0] if fm.group(2).strip() else ""
                close_re = re.compile(rf"^{re.escape(fence_char)}{{{fence_len},}}\s*$")
                i += 1
                code_lines: list[str] = []
                while i < n and not close_re.match(lines[i]):
                    code_lines.append(lines[i])
                    i += 1
                if i < n:
                    i += 1  # consume closing fence

                self.code_counter += 1
                code_id = f"code-{self.code_counter}"
                label = html.escape(lang or "text")
                code_body = html.escape("\n".join(code_lines), quote=False)
                out.append(
                    f'<div class="code-panel">\n'
                    f'  <div class="code-panel-header">\n'
                    f'    <span>{label}</span>\n'
                    f'    <button class="copy-btn" type="button" data-copy-target="{code_id}" '
                    f'data-label="Copy" data-copied-label="Copied">Copy</button>\n'
                    f'  </div>\n'
                    f'  <pre><code id="{code_id}">{code_body}</code></pre>\n'
                    f'</div>'
                )
                continue

            # Heading
            hm = HEADING_RE.match(line)
            if hm:
                level = len(hm.group(1))
                raw_heading = hm.group(2).strip()
                if level == 1 and not self.title:
                    self.title = strip_markdown_for_text(raw_heading)
                slug = slugify(raw_heading, self.seen_slugs)
                out.append(f'<h{level} id="{slug}">{self.render_inline(raw_heading)}</h{level}>')
                i += 1
                continue

            # Horizontal rule
            if HR_RE.match(line):
                out.append("<hr>")
                i += 1
                continue

            # Blockquote
            if line.lstrip().startswith(">"):
                quote_lines: list[str] = []
                while i < n and lines[i].lstrip().startswith(">"):
                    stripped = lines[i].lstrip()[1:]
                    if stripped.startswith(" "):
                        stripped = stripped[1:]
                    quote_lines.append(stripped)
                    i += 1
                inner_html = self.render_blocks("\n".join(quote_lines))
                out.append(f"<blockquote>\n{inner_html}\n</blockquote>")
                continue

            # GFM table
            if self._is_table_start(lines, i):
                headers = split_table_row(lines[i])
                aligns = parse_table_alignments(lines[i + 1])
                i += 2
                rows: list[list[str]] = []
                while i < n and lines[i].strip() and "|" in lines[i]:
                    rows.append(split_table_row(lines[i]))
                    i += 1

                def cell_tag(tag: str, content: str, col_idx: int) -> str:
                    align = aligns[col_idx] if col_idx < len(aligns) else ""
                    attr = f' style="text-align: {align};"' if align else ""
                    return f"<{tag}{attr}>{self.render_inline(content)}</{tag}>"

                thead = "<tr>" + "".join(cell_tag("th", h, idx) for idx, h in enumerate(headers)) + "</tr>"
                tbody_rows = []
                for row in rows:
                    padded = row + [""] * max(0, len(headers) - len(row))
                    tbody_rows.append(
                        "<tr>"
                        + "".join(cell_tag("td", padded[idx], idx) for idx in range(len(headers)))
                        + "</tr>"
                    )
                out.append(
                    '<div class="cookbook-table-wrap">\n'
                    "  <table>\n"
                    f"    <thead>{thead}</thead>\n"
                    f"    <tbody>\n      " + "\n      ".join(tbody_rows) + "\n    </tbody>\n"
                    "  </table>\n"
                    "</div>"
                )
                continue

            # List
            if UL_RE.match(line) or OL_RE.match(line):
                list_html, i = self._parse_list(lines, i)
                out.append(list_html)
                continue

            # Paragraph
            para_lines = [line.strip()]
            i += 1
            while i < n and not self._is_block_start(lines, i):
                para_lines.append(lines[i].strip())
                i += 1
            joined = " ".join(para_lines)
            if not self.first_paragraph:
                self.first_paragraph = strip_markdown_for_text(joined)
            out.append(f"<p>{self.render_inline(joined)}</p>")

        return "\n\n".join(out)


def build_sidebar(nav_groups: list[tuple[str, list[tuple[str, str]]]], current_md: str) -> str:
    sections: list[str] = []
    for group_title, items in nav_groups:
        links: list[str] = []
        for md_name, label in items:
            href = output_filename(md_name)
            is_active = md_name == current_md
            cls = ' class="active" aria-current="page"' if is_active else ""
            links.append(f'          <li><a href="{href}"{cls}>{html.escape(label)}</a></li>')
        sections.append(
            f'      <div class="cookbook-nav-group">\n'
            f'        <div class="cookbook-nav-title">{html.escape(group_title)}</div>\n'
            f'        <ul class="cookbook-nav-list">\n'
            + "\n".join(links)
            + "\n        </ul>\n"
            f"      </div>"
        )
    return "\n".join(sections)


def build_pager(flat_pages: list[tuple[str, str]], current_md: str) -> str:
    idx = next((i for i, (name, _) in enumerate(flat_pages) if name == current_md), -1)
    if idx == -1:
        return ""

    prev_html = '<div class="cookbook-pager-spacer"></div>'
    if idx > 0:
        prev_md, prev_label = flat_pages[idx - 1]
        prev_html = (
            f'<a class="cookbook-pager-link prev" href="{output_filename(prev_md)}">\n'
            f'          <span class="cookbook-pager-dir">← Previous</span>\n'
            f'          <span class="cookbook-pager-title">{html.escape(prev_label)}</span>\n'
            f"        </a>"
        )

    next_html = '<div class="cookbook-pager-spacer"></div>'
    if idx + 1 < len(flat_pages):
        next_md, next_label = flat_pages[idx + 1]
        next_html = (
            f'<a class="cookbook-pager-link next" href="{output_filename(next_md)}">\n'
            f'          <span class="cookbook-pager-dir">Next →</span>\n'
            f'          <span class="cookbook-pager-title">{html.escape(next_label)}</span>\n'
            f"        </a>"
        )

    return (
        '      <nav class="cookbook-pager" aria-label="Cookbook pagination">\n'
        f"        {prev_html}\n"
        f"        {next_html}\n"
        "      </nav>"
    )


def render_page(
    *,
    md_name: str,
    title: str,
    description: str,
    article_html: str,
    nav_groups: list[tuple[str, list[tuple[str, str]]]],
    flat_pages: list[tuple[str, str]],
) -> str:
    out_file = output_filename(md_name)
    page_title = "Phasm Cookbook" if md_name == "README.md" else f"{title} — Phasm Cookbook"
    canonical = f"{BASE_URL}/cookbook/" if md_name == "README.md" else f"{BASE_URL}/cookbook/{out_file}"
    meta_desc = description or "Practical recipes and technical reference for Phasm — the native macOS 15+ AppKit & Swift IDE built around CLI AI agents."
    sidebar_html = build_sidebar(nav_groups, md_name)
    pager_html = build_pager(flat_pages, md_name)

    return f"""<!DOCTYPE html>
<html lang="en" data-theme="dark">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>{html.escape(page_title)}</title>
  <meta name="description" content="{html.escape(meta_desc, quote=True)}">
  <link id="site-favicon" rel="icon" type="image/svg+xml" href="../assets/app-icon.svg" data-icon-dark="../assets/app-icon.svg" data-icon-light="../assets/app-icon-light.svg">
  <link rel="apple-touch-icon" href="../assets/app-icon.png">
  <link rel="canonical" href="{canonical}">
  <meta property="og:type" content="article">
  <meta property="og:title" content="{html.escape(page_title, quote=True)}">
  <meta property="og:description" content="{html.escape(meta_desc, quote=True)}">
  <meta property="og:url" content="{canonical}">
  <meta property="og:image" content="{BASE_URL}/assets/screenshot.png">
  <meta name="twitter:card" content="summary_large_image">
  <script>
    (function () {{
      try {{
        var saved = localStorage.getItem("phasm-theme");
        if (saved === "light" || saved === "dark") {{
          document.documentElement.setAttribute("data-theme", saved);
          if (saved === "light") {{
            var favicon = document.getElementById("site-favicon");
            if (favicon && favicon.dataset.iconLight) {{
              favicon.setAttribute("href", favicon.dataset.iconLight);
            }}
          }}
        }}
      }} catch (_) {{}}
    }})();
  </script>
  <link rel="stylesheet" href="../styles.css">
</head>
<body>
  <header class="site-header">
    <div class="container header-inner">
      <a class="brand" href="../">
        <img class="brand-icon-dark" src="../assets/app-icon.svg" alt="Phasm" width="28" height="28">
        <img class="brand-icon-light" src="../assets/app-icon-light.svg" alt="" width="28" height="28" aria-hidden="true">
        <span>Phasm</span>
      </a>

      <nav class="nav-links" aria-label="Primary">
        <a href="../">Home</a>
        <a href="./" class="active" aria-current="page">Cookbook</a>
        <a href="https://github.com/yushman/phasm/releases" target="_blank" rel="noopener noreferrer">Releases</a>
      </nav>

      <div class="header-actions">
        <button class="icon-btn" id="theme-toggle" type="button" aria-label="Toggle color theme" title="Toggle theme">
          <svg class="icon-sun" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
            <circle cx="12" cy="12" r="4"></circle>
            <path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41"></path>
          </svg>
          <svg class="icon-moon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
            <path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"></path>
          </svg>
        </button>

        <a class="icon-btn" href="https://github.com/yushman/phasm" target="_blank" rel="noopener noreferrer" aria-label="Phasm on GitHub" title="GitHub">
          <svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
            <path d="M12 .5C5.65.5.5 5.65.5 12c0 5.08 3.29 9.39 7.86 10.91.58.11.79-.25.79-.56 0-.28-.01-1.02-.02-2-3.2.7-3.88-1.54-3.88-1.54-.52-1.33-1.28-1.69-1.28-1.69-1.05-.72.08-.7.08-.7 1.16.08 1.77 1.19 1.77 1.19 1.03 1.77 2.71 1.26 3.37.96.1-.75.4-1.26.73-1.55-2.56-.29-5.25-1.28-5.25-5.7 0-1.26.45-2.29 1.19-3.1-.12-.29-.52-1.47.11-3.06 0 0 .97-.31 3.18 1.18a11.04 11.04 0 0 1 5.79 0c2.21-1.49 3.18-1.18 3.18-1.18.63 1.59.23 2.77.11 3.06.74.81 1.19 1.84 1.19 3.1 0 4.43-2.69 5.41-5.26 5.69.41.36.78 1.06.78 2.14 0 1.55-.01 2.79-.01 3.17 0 .31.21.67.8.56A11.51 11.51 0 0 0 23.5 12C23.5 5.65 18.35.5 12 .5Z"></path>
          </svg>
        </a>
      </div>
    </div>
  </header>

  <main class="container cookbook-layout">
    <aside class="cookbook-sidebar" aria-label="Cookbook navigation">
{sidebar_html}
    </aside>

    <div class="cookbook-main">
      <article class="cookbook-article">
{article_html}
      </article>

{pager_html}
    </div>
  </main>

  <footer class="site-footer">
    <div class="container footer-inner">
      <div>Phasm · MIT License · macOS 15+ Apple Silicon</div>
      <div class="footer-links">
        <a href="../">Home</a>
        <a href="./">Cookbook</a>
        <a href="https://github.com/yushman/phasm" target="_blank" rel="noopener noreferrer">GitHub</a>
        <a href="https://github.com/yushman/phasm/releases" target="_blank" rel="noopener noreferrer">Releases</a>
        <a href="../ru/" hreflang="ru">Русский</a>
      </div>
    </div>
  </footer>

  <script src="../app.js" defer></script>
</body>
</html>
"""


def build(input_dir: Path, output_dir: Path) -> list[Path]:
    if not input_dir.is_dir():
        raise FileNotFoundError(f"Input directory not found: {input_dir}")

    md_files = {p.name: p for p in sorted(input_dir.glob("*.md"))}
    if not md_files:
        raise RuntimeError(f"No markdown files found in {input_dir}")

    # Filter NAV_GROUPS to existing files and append any extra discovered .md files
    known: set[str] = set()
    active_groups: list[tuple[str, list[tuple[str, str]]]] = []
    for group_title, items in NAV_GROUPS:
        filtered = [(name, label) for name, label in items if name in md_files]
        if filtered:
            active_groups.append((group_title, filtered))
            known.update(name for name, _ in filtered)

    extras = sorted(name for name in md_files if name not in known)
    if extras:
        extra_items = [(name, Path(name).stem.replace("-", " ").title()) for name in extras]
        active_groups.append(("More", extra_items))

    flat_pages = [item for _, items in active_groups for item in items]

    output_dir.mkdir(parents=True, exist_ok=True)
    written: list[Path] = []

    for md_name, nav_label in flat_pages:
        source = md_files[md_name].read_text(encoding="utf-8")
        parser = MarkdownParser()
        article_html = parser.render_blocks(source)
        title = parser.title or nav_label

        page_html = render_page(
            md_name=md_name,
            title=title,
            description=parser.first_paragraph,
            article_html=article_html,
            nav_groups=active_groups,
            flat_pages=flat_pages,
        )

        out_path = output_dir / output_filename(md_name)
        out_path.write_text(page_html, encoding="utf-8")
        written.append(out_path)

    return written


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Build static HTML pages for the Phasm Cookbook.")
    ap.add_argument("--input", default="docs/cookbook", help="Input directory containing Markdown files.")
    ap.add_argument("--output", default="_site/cookbook", help="Output directory for generated HTML files.")
    args = ap.parse_args(argv)

    written = build(Path(args.input), Path(args.output))
    print(f"Built {len(written)} cookbook pages in {args.output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

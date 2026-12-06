#!/usr/bin/env python3
"""Turns the guides of docs/ into pages the app opens in the browser.

    python3 scripts/guide.py <folder>

A small subset of Markdown, which is all the guides use: titles, paragraphs, lists, tables,
fenced code, images, and inline code, bold, emphasis and links.
"""
import html
import os
import re
import shutil
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DOCS = os.path.join(ROOT, "docs")
STYLE = """
:root { color-scheme: light dark; }
body { font: 16px/1.6 -apple-system, system-ui, sans-serif; max-width: 820px; margin: 40px auto; padding: 0 24px 80px; }
h1 { font-size: 2em; } h2 { margin-top: 2.2em; border-bottom: 1px solid #8884; padding-bottom: .2em; } h3 { margin-top: 1.6em; }
code { font: 0.9em ui-monospace, Menlo, monospace; background: #8882; padding: .1em .35em; border-radius: 4px; }
pre { background: #8882; padding: 14px 16px; border-radius: 10px; overflow-x: auto; }
pre code { background: none; padding: 0; }
table { border-collapse: collapse; width: 100%; margin: 1em 0; } th, td { border: 1px solid #8885; padding: 6px 10px; text-align: left; vertical-align: top; }
th { background: #8882; } img { max-width: 100%; border-radius: 10px; } a { color: #089aa8; }
"""


def inline(text):
    parts = re.split(r"(`[^`]*`)", text)
    out = []
    for part in parts:
        if part.startswith("`") and part.endswith("`") and len(part) >= 2:
            out.append("<code>" + html.escape(part[1:-1]) + "</code>")
            continue
        part = html.escape(part, quote=False)
        part = re.sub(r"!\[([^\]]*)\]\(([^)]+)\)", r'<img alt="\1" src="\2">', part)
        part = re.sub(r"\[([^\]]+)\]\(([^)]+)\)", r'<a href="\2">\1</a>', part)
        part = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", part)
        part = re.sub(r"(?<![*\w])\*([^*\s][^*]*)\*(?![*\w])", r"<em>\1</em>", part)
        out.append(part)
    # A link to code inside a link: the code was split out, put the pieces back in order.
    return "".join(out)


def cells(line):
    # A pipe inside inline code does not cut a cell.
    row, cell, coded = [], "", False
    for char in line.strip().strip("|"):
        if char == "`":
            coded = not coded
        if char == "|" and not coded:
            row.append(cell.strip())
            cell = ""
        else:
            cell += char
    row.append(cell.strip())
    return row


def convert(text):
    lines = text.split("\n")
    out, paragraph, index = [], [], 0

    def flush():
        if paragraph:
            out.append("<p>" + inline(" ".join(paragraph)) + "</p>")
            paragraph.clear()

    while index < len(lines):
        line = lines[index]
        if line.startswith("```"):
            flush()
            block = []
            index += 1
            while index < len(lines) and not lines[index].startswith("```"):
                block.append(lines[index])
                index += 1
            out.append("<pre><code>" + html.escape("\n".join(block)) + "</code></pre>")
        elif re.match(r"#{1,3} ", line):
            flush()
            level = len(line) - len(line.lstrip("#"))
            out.append("<h%d>%s</h%d>" % (level, inline(line[level + 1:]), level))
        elif line.startswith("|"):
            flush()
            rows = []
            while index < len(lines) and lines[index].startswith("|"):
                rows.append(cells(lines[index]))
                index += 1
            index -= 1
            body = ["<tr>" + "".join("<th>%s</th>" % inline(c) for c in rows[0]) + "</tr>"]
            body += ["<tr>" + "".join("<td>%s</td>" % inline(c) for c in row) + "</tr>" for row in rows[2:]]
            out.append("<table>" + "".join(body) + "</table>")
        elif re.match(r"(- |\d+\. )", line):
            flush()
            tag = "ul" if line.startswith("- ") else "ol"
            items = []
            while index < len(lines) and (re.match(r"(- |\d+\. )", lines[index]) or (lines[index].startswith("  ") and items)):
                if re.match(r"(- |\d+\. )", lines[index]):
                    items.append(re.sub(r"^(- |\d+\. )", "", lines[index]))
                else:
                    items[-1] += " " + lines[index].strip()
                index += 1
            index -= 1
            out.append("<%s>%s</%s>" % (tag, "".join("<li>%s</li>" % inline(i) for i in items), tag))
        elif not line.strip():
            flush()
        else:
            paragraph.append(line.strip())
        index += 1
    flush()
    return "\n".join(out)


def main():
    target = sys.argv[1]
    os.makedirs(target, exist_ok=True)
    for name in sorted(os.listdir(DOCS)):
        if not name.endswith(".md"):
            continue
        text = open(os.path.join(DOCS, name), encoding="utf-8").read()
        title = text.split("\n", 1)[0].lstrip("# ").strip()
        # The folders the guide points to are in the app, beside it and one level up.
        body = convert(text).replace('href="../Visualizations"', 'href="../Visualizations/"').replace('href="examples"', 'href="examples/"')
        page = '<!DOCTYPE html>\n<html><head><meta charset="utf-8"><title>%s</title><style>%s</style></head><body>\n%s\n</body></html>\n' % (
            html.escape(title), STYLE, body)
        open(os.path.join(target, name[:-3] + ".html"), "w", encoding="utf-8").write(page)
    for folder in ("images", "examples"):
        source = os.path.join(DOCS, folder)
        if os.path.isdir(source):
            shutil.copytree(source, os.path.join(target, folder), dirs_exist_ok=True)


if __name__ == "__main__":
    main()

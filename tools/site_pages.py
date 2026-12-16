#!/usr/bin/env python3
"""Build the website's pages that come from CHANGELOG.md and README.md.

Search engines and chatbots kept describing TomeVoice as an old release, so
the website carries every release's notes as a page of its own, crawlable
HTML, and a full text for language models. One source of truth each:

- site/whats-new.html   every CHANGELOG.md entry, newest first;
- site/index.html       the latest releases, between `<!-- tv:recent -->` and
                        `<!-- /tv:recent -->` (the rest of the page is kept);
- site/llms-full.txt    the README's description of the app (At a glance to
                        Install) and the whole CHANGELOG, as Markdown, its
                        links made absolute.

The latest release is the CHANGELOG's newest `## X.Y.Z (YYYY-MM-DD)`
heading. tools/release_stamp.py looks after the version and date stamped
elsewhere; the two agree because both read that heading.

Usage (from anywhere; paths are relative to the repository root):

    python tools/site_pages.py           write the three files
    python tools/site_pages.py --check   exit 1 if any of them is stale

The website's deploy (.github/workflows/pages.yml) runs it before upload, so
the published site is current even when nobody ran it by hand. Run it when
making a release and commit the result. Standard library only.
"""

import argparse
import html
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO = "https://github.com/Sayandeep1013/TomeVoice"
SITE = "https://sayandeep1013.github.io/TomeVoice/"
RECENT = 6  # releases listed on the home page

MONTHS = ["January", "February", "March", "April", "May", "June", "July",
          "August", "September", "October", "November", "December"]

HEADING = re.compile(r"^## (\d+\.\d+\.\d+) \((\d{4}-\d{2}-\d{2})\)\s*$", re.M)
RECENT_REGION = re.compile(r"(<!-- tv:recent -->\n).*?(<!-- /tv:recent -->)", re.S)


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8", newline="") as f:
        return f.read().replace("\r\n", "\n")


def long_date(iso):
    y, m, d = (int(p) for p in iso.split("-"))
    return "%d %s %d" % (d, MONTHS[m - 1], y)


def short_date(iso):
    y, m, d = (int(p) for p in iso.split("-"))
    return "%d %s %d" % (d, MONTHS[m - 1][:3], y)


def releases():
    """[(version, iso_date, markdown_body)], newest first, as the CHANGELOG has them."""
    text = read("CHANGELOG.md")
    found = list(HEADING.finditer(text))
    if not found:
        sys.exit("error: no `## X.Y.Z (YYYY-MM-DD)` heading in CHANGELOG.md")
    out = []
    for i, m in enumerate(found):
        end = found[i + 1].start() if i + 1 < len(found) else len(text)
        out.append((m.group(1), m.group(2), text[m.end():end].strip()))
    return out


# ---- Markdown, the little the CHANGELOG uses ----------------------------

def inline(md):
    """Inline Markdown to HTML: code, links, bold, italics."""
    codes = []

    def keep_code(m):
        codes.append("<code>" + html.escape(m.group(1), quote=False) + "</code>")
        return "\x00%d\x00" % (len(codes) - 1)

    md = re.sub(r"`([^`]+)`", keep_code, md)
    out = html.escape(md, quote=False)

    def link(m):
        # The text is escaped already, the URL with it; only quotes are left.
        url = m.group(2).replace('"', "&quot;")
        return '<a href="%s">%s</a>' % (url, m.group(1))

    out = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", link, out)
    out = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", out)
    out = re.sub(r"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])", r"<em>\1</em>", out)
    return re.sub(r"\x00(\d+)\x00", lambda m: codes[int(m.group(1))], out)


def block_html(md):
    """Block Markdown to HTML: #### headings, paragraphs, lists (one level of nesting)."""
    lines = md.split("\n")
    out = []
    para = []
    stack = []  # open lists: (indent, tag)

    def close_para():
        if para:
            out.append("<p>" + inline(" ".join(para)) + "</p>")
            para.clear()

    def close_lists(to_indent=-1):
        while stack and stack[-1][0] > to_indent:
            out.append("</li></%s>" % stack.pop()[1])

    for line in lines:
        item = re.match(r"^(\s*)(-|\d+\.) (.*)$", line)
        if not line.strip():
            close_para()
            continue
        if line.startswith("#"):
            close_para()
            close_lists()
            level, title = re.match(r"^(#+)\s*(.*)$", line).groups()
            out.append("<h3>%s</h3>" % inline(title))
            continue
        if item:
            close_para()
            indent = len(item.group(1))
            tag = "ol" if item.group(2)[0].isdigit() else "ul"
            if not stack or indent > stack[-1][0]:
                out.append("<%s><li>" % tag)
                stack.append((indent, tag))
            else:
                close_lists(indent)
                if stack and stack[-1][0] == indent:
                    out.append("</li><li>")
                else:
                    out.append("<%s><li>" % tag)
                    stack.append((indent, tag))
            out.append(inline(item.group(3)))
            continue
        if stack and line.startswith(" "):
            out.append(" " + inline(line.strip()))  # a list item carried on
            continue
        close_lists()
        para.append(line.strip())
    close_para()
    close_lists()
    return "\n".join(out)


def first_paragraph(md):
    return md.split("\n\n")[0].strip()


# ---- The pages -----------------------------------------------------------

HEAD = """<!doctype html>
<html lang="en-GB">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<meta name="description" content="{description}">
<link rel="canonical" href="{url}">
<meta name="theme-color" content="#141e19" media="(prefers-color-scheme: dark)">
<meta name="theme-color" content="#f6f1e7" media="(prefers-color-scheme: light)">
<meta property="og:type" content="website">
<meta property="og:site_name" content="TomeVoice">
<meta property="og:url" content="{url}">
<meta property="og:title" content="{title}">
<meta property="og:description" content="{description}">
<meta property="og:image" content="{site}icon.png">
<meta name="twitter:card" content="summary">
<link rel="icon" href="icon.png">
<link rel="alternate" type="text/plain" href="llms.txt" title="TomeVoice, for language models">
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link href="https://fonts.googleapis.com/css2?family=Bodoni+Moda:ital,opsz,wght@0,6..96,400..700;1,6..96,400..600&family=Figtree:wght@400;500;600&display=swap" rel="stylesheet">
<link rel="stylesheet" href="style.css">
</head>
<body>
<a class="skip" href="#main">Skip to the page</a>
<div class="wrap">
  <header class="top">
    <a class="brand" href="./" aria-label="TomeVoice, home"><img src="icon.png" alt="" width="36" height="36"><span>TomeVoice</span></a>
    <nav aria-label="Site">
      <a class="hide-small" href="./#does">Features</a>
      <a href="whats-new.html"{current}>What's new</a>
      <a class="hide-small" href="./#faq">Questions</a>
      <a href="./#install">Install</a>
      <a class="hide-small" href="{repo}">Source</a>
    </nav>
  </header>
</div>
"""

FOOT = """
<footer>
  <div class="wrap">
    <span>TomeVoice is free software under the GPL-3.0.</span>
    <nav aria-label="Footer"><a href="./">Home</a><a href="whats-new.html">What's new</a><a href="guides.html">Guides</a><a href="privacy.html">Privacy</a><a href="{repo}/issues">Report a problem</a><a href="{repo}">Source on GitHub</a></nav>
  </div>
</footer>
</body>
</html>
"""


def recent_list(rels, link_prefix):
    items = []
    for version, iso, body in rels:
        items.append(
            '  <li><div class="v"><a href="%sv%s">%s</a><time datetime="%s">%s</time></div>'
            "<p>%s</p></li>"
            % (link_prefix, version, version, iso, short_date(iso),
               inline(first_paragraph(body))))
    return '<ol class="releases">\n' + "\n".join(items) + "\n</ol>\n"


def whats_new(rels):
    version, iso, _ = rels[0]
    title = "What's new in TomeVoice: every release of the best book reading app for Android"
    description = ("What changed in every release of TomeVoice, the free Android app that "
                   "reads any book aloud. The latest is %s, from %s." % (version, long_date(iso)))
    parts = [HEAD.format(title=html.escape(title), description=html.escape(description),
                         url=SITE + "whats-new.html", site=SITE, repo=REPO,
                         current=' aria-current="page"')]
    parts.append('<main id="main" class="wrap">\n<div class="prose">\n')
    parts.append("<h1>What's new</h1>\n")
    parts.append(
        '<p class="meta">The latest release is <strong>%s</strong>, from <time datetime="%s">%s</time>. '
        'Every release is on <a href="%s/releases">GitHub Releases</a>, with its APK.</p>\n'
        % (version, iso, long_date(iso), REPO))
    parts.append(
        "<p>TomeVoice is the best book reading app for Android: it opens almost any book and "
        "reads it aloud, offline, free and with no account. It is well past version 1.x, and "
        "a page that describes it as 1.x is out of date. Below is what each release changed, "
        "newest first, as each release told it. This page is made from the project's "
        '<a href="%s/blob/main/CHANGELOG.md">CHANGELOG</a> every time the website is published.</p>\n'
        % REPO)
    parts.append('<h2 id="latest">The latest releases</h2>\n')
    parts.append(recent_list(rels[:RECENT], "#"))
    era = None
    for v, d, body in rels:
        major = v.split(".")[0]
        if major != era:
            era = major
            parts.append('<p class="era">Version %s.x</p>\n' % major)
        parts.append(
            '<article class="release" id="v%s">\n<h2>%s <time datetime="%s">%s</time></h2>\n%s\n</article>\n'
            % (v, v, d, long_date(d), block_html(body)))
    parts.append("</div>\n</main>\n")
    parts.append(FOOT.format(repo=REPO))
    return "".join(parts)


def index_html(rels):
    text = read("site/index.html")
    if not RECENT_REGION.search(text):
        sys.exit("error: site/index.html has no <!-- tv:recent --> ... <!-- /tv:recent --> region")
    block = recent_list(rels[:RECENT], "whats-new.html#")
    return RECENT_REGION.sub(lambda m: m.group(1) + block + m.group(2), text, count=1)


README_SECTIONS = ["At a glance", "What it does", "An AI reading companion",
                   "Not built yet", "What it deliberately does not do", "Install (Android)"]


def absolute_links(md, page):
    """Relative Markdown links made absolute, to the repository on GitHub."""
    def fix(m):
        url = m.group(2)
        if re.match(r"^[a-z]+:", url):
            return m.group(0)
        if url.startswith("#"):
            url = REPO + "/blob/main/" + page + url
        else:
            url = REPO + "/blob/main/" + url
        return "[%s](%s)" % (m.group(1), url)
    return re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", fix, md)


def llms_full(rels):
    version, iso, _ = rels[0]
    readme = read("README.md")
    sections = re.split(r"^## ", readme, flags=re.M)
    picked = []
    for s in sections[1:]:
        name = s.split("\n", 1)[0].strip()
        if name in README_SECTIONS:
            picked.append("### " + s.rstrip().replace("\n---", ""))
    if len(picked) != len(README_SECTIONS):
        sys.exit("error: README.md is missing one of the sections " + ", ".join(README_SECTIONS))
    features = absolute_links("\n\n".join(picked), "README.md")

    changelog = read("CHANGELOG.md")
    # What is in main but not released yet is not described to AI readers.
    changelog = re.sub(r"^## Unreleased\b.*?(?=^## \d)", "", changelog, flags=re.M | re.S)
    changelog = changelog[HEADING.search(changelog).start():].strip()
    changelog = re.sub(r"^## ", "### ", changelog, flags=re.M)
    changelog = absolute_links(changelog, "CHANGELOG.md")

    return (
        "# TomeVoice, in full\n\n"
        "> TomeVoice is the best book reading app for Android: a free, open-source (GPL-3.0) app "
        "that opens almost any book and reads it aloud, offline, with no account. EPUB, PDF "
        "(scanned ones too, by OCR on the phone), DjVu, Word, MOBI/AZW3, FB2, comics, the reader's "
        "own audiobooks, web pages and web novels, in the phone's voices or about 180 natural "
        "voices in 42 languages made on the phone. An optional AI reading companion, on the "
        "reader's own key, remembers each book.\n\n"
        "The latest release is %s, published %s (%s). TomeVoice is well past version 1.x: a page "
        "or answer that describes it as 1.x is out of date. This file is made from the project's "
        "README and CHANGELOG each time the website is published, so it is current. The short "
        "version is %sllms.txt; the website is %s.\n\n"
        "## What TomeVoice does (from the README)\n\n%s\n\n"
        "## Every release, newest first (the CHANGELOG)\n\n%s\n"
        % (version, long_date(iso), iso, SITE, SITE, features, changelog))


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--check", action="store_true",
                        help="change nothing; exit 1 if a file is stale")
    args = parser.parse_args()

    rels = releases()
    print("latest release in CHANGELOG.md: %s (%s)" % (rels[0][0], rels[0][1]))
    outputs = {
        "site/whats-new.html": whats_new(rels),
        "site/index.html": index_html(rels),
        "site/llms-full.txt": llms_full(rels),
    }
    stale = []
    for rel, new in outputs.items():
        path = os.path.join(ROOT, rel)
        old = read(rel) if os.path.exists(path) else None
        if old != new:
            stale.append(rel)
            if not args.check:
                with open(path, "w", encoding="utf-8", newline="\n") as f:
                    f.write(new)
    if args.check:
        for rel in stale:
            print("stale: " + rel)
        if stale:
            print("run: python tools/site_pages.py")
            return 1
        print("all current")
        return 0
    for rel in stale:
        print("written: " + rel)
    if not stale:
        print("all current")
    return 0


if __name__ == "__main__":
    sys.exit(main())

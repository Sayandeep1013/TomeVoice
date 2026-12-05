#!/usr/bin/env python3
"""Stamp the latest release's version and date into the pages that name it.

Chatbots and search engines kept describing TomeVoice as an old version, so the
README, the docs index, the website, its llms.txt and its sitemap all say which
release is the latest, and this script keeps them right. One source of truth:

- the version is app/pubspec.yaml's `version:` (without its `+build` number);
- the date is that version's CHANGELOG.md heading, `## X.Y.Z (YYYY-MM-DD)`.

If the pubspec names a version the CHANGELOG has no heading for yet (a version
bumped before its release), the newest CHANGELOG heading is used instead, with
a warning: the pages should only ever name a release that is out.

What gets stamped: the text between `<!-- tv:release -->` and
`<!-- /tv:release -->` in each file of FILES. Inside such a region, and only
there, every token shaped like a version or a date is rewritten:

    2.13.0 / v2.13.0          -> the version (the v kept if it was there)
    #2130-2026-12-03          -> the CHANGELOG heading's GitHub anchor
    2026-12-03                -> the date
    3 December 2026           -> the date, month in full
    3 Dec 2026                -> the date, month short

So the words around them can be changed freely. Keep other version-shaped
numbers (x.y.z) out of a region. Every file in FILES must hold at least one
region, or the script stops: a region lost in an edit is caught, not skipped.

Usage (from anywhere; paths are relative to the repository root):

    python tools/release_stamp.py            rewrite the files in place
    python tools/release_stamp.py --check    exit 1 if any file is stale
    python tools/release_stamp.py --strip F  remove the markers from file F
                                             (the deploy does this to its own
                                             copy of llms.txt, never the repo's)

The website's deploy (.github/workflows/pages.yml) runs it before upload, so
the published site is current even when nobody ran it by hand. Run it when
making a release and commit the result, so README.md and docs/README.md on
GitHub are current too. Standard library only.
"""

import argparse
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

FILES = [
    "AGENTS.md",
    "README.md",
    "docs/README.md",
    "site/index.html",
    "site/llms.txt",
    "site/sitemap.xml",
]

START = "<!-- tv:release -->"
END = "<!-- /tv:release -->"
REGION = re.compile(re.escape(START) + r"(.*?)" + re.escape(END), re.S)
MARKER = re.compile(r"<!-- /?tv:release -->")

MONTHS = ["January", "February", "March", "April", "May", "June", "July",
          "August", "September", "October", "November", "December"]
MONTH_ALT = "|".join(MONTHS + [m[:3] for m in MONTHS])

VERSION_TOKEN = re.compile(r"(?<![\w.])(v?)\d+\.\d+\.\d+(?![\w.]*\d)")
ANCHOR_TOKEN = re.compile(r"#\d+-\d{4}-\d{2}-\d{2}\b")
ISO_TOKEN = re.compile(r"(?<![\d-])\d{4}-\d{2}-\d{2}(?![\d-])")
WORDS_TOKEN = re.compile(r"\b\d{1,2} (" + MONTH_ALT + r") \d{4}\b")


def warn(message):
    if os.environ.get("GITHUB_ACTIONS"):
        print("::warning::" + message)
    else:
        print("warning: " + message, file=sys.stderr)


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8", newline="") as f:
        return f.read()


def write(rel, text):
    with open(os.path.join(ROOT, rel), "w", encoding="utf-8", newline="") as f:
        f.write(text)


def latest_release():
    """(version, iso_date) from the pubspec and the CHANGELOG."""
    pubspec = read("app/pubspec.yaml")
    m = re.search(r"^version:\s*(\d+\.\d+\.\d+)", pubspec, re.M)
    if not m:
        sys.exit("error: no `version: X.Y.Z` in app/pubspec.yaml")
    version = m.group(1)

    headings = re.findall(r"^## (\d+\.\d+\.\d+) \((\d{4}-\d{2}-\d{2})\)",
                          read("CHANGELOG.md"), re.M)
    if not headings:
        sys.exit("error: no `## X.Y.Z (YYYY-MM-DD)` heading in CHANGELOG.md")
    dates = dict(headings)
    if version in dates:
        return version, dates[version]
    newest, date = headings[0]
    warn("app/pubspec.yaml is at %s but CHANGELOG.md has no heading for it; "
         "stamping the newest one, %s (%s)" % (version, newest, date))
    return newest, date


def stamp_region(text, version, iso):
    year, month, day = (int(p) for p in iso.split("-"))
    long_date = "%d %s %d" % (day, MONTHS[month - 1], year)
    short_date = "%d %s %d" % (day, MONTHS[month - 1][:3], year)
    # GitHub's anchor for "## 2.13.0 (2026-12-03)": punctuation dropped,
    # spaces to hyphens.
    anchor = "#" + version.replace(".", "") + "-" + iso

    text = ANCHOR_TOKEN.sub(anchor, text)
    text = VERSION_TOKEN.sub(lambda m: m.group(1) + version, text)
    text = ISO_TOKEN.sub(iso, text)

    def words(m):
        return long_date if len(m.group(1)) > 3 else short_date
    return WORDS_TOKEN.sub(words, text)


def stamp(text, version, iso):
    return REGION.sub(
        lambda m: START + stamp_region(m.group(1), version, iso) + END, text)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--check", action="store_true",
                        help="change nothing; exit 1 if a file is stale")
    parser.add_argument("--strip", nargs="+", metavar="FILE",
                        help="remove the tv:release markers from these files")
    args = parser.parse_args()

    if args.strip:
        for path in args.strip:
            with open(path, encoding="utf-8", newline="") as f:
                text = f.read()
            with open(path, "w", encoding="utf-8", newline="") as f:
                f.write(MARKER.sub("", text))
        return 0

    version, iso = latest_release()
    print("latest release: %s (%s)" % (version, iso))

    stale = []
    for rel in FILES:
        text = read(rel)
        if START not in text:
            sys.exit("error: %s has no %s ... %s region" % (rel, START, END))
        new = stamp(text, version, iso)
        if new != text:
            stale.append(rel)
            if not args.check:
                write(rel, new)

    if args.check:
        for rel in stale:
            print("stale: " + rel)
        if stale:
            print("run: python tools/release_stamp.py")
            return 1
        print("all current")
        return 0
    for rel in stale:
        print("stamped: " + rel)
    if not stale:
        print("all current")
    return 0


if __name__ == "__main__":
    sys.exit(main())

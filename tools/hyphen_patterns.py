#!/usr/bin/env python3
"""Make the reader's hyphenation patterns (app/assets/hyphenation) from hyph-utf8.

Justified text is hyphenated with TeX's patterns (Liang's algorithm,
app/lib/hyphenation.dart). Only sets whose licence is GPL-compatible are
taken: Russian (LPPL only) is not, and German (270 KB) is left out for size.

Usage: hyphen_patterns.py [DOWNLOAD_DIR]

The hyph-utf8 files are fetched into DOWNLOAD_DIR (a temporary folder when
none is given), then written to app/assets/hyphenation with their copyright
and licence at the top of each, and LICENCES.txt for the About screen.
"""
import os
import re
import sys
import tempfile
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BASE = 'https://raw.githubusercontent.com/hyphenation/tex-hyphen/master/hyph-utf8/tex/generic/hyph-utf8/patterns'
src = sys.argv[1] if len(sys.argv) > 1 else tempfile.mkdtemp(prefix='hyph-')
out = os.path.join(ROOT, 'app', 'assets', 'hyphenation')
os.makedirs(src, exist_ok=True)
os.makedirs(out, exist_ok=True)

# key -> (hyph-utf8 name, title, licence name)
LANGS = {
    'en-us': ('en-us', 'American English', 'GNU all-permissive (Knuth/Kuiken notice)'),
    'en-gb': ('en-gb', 'British English', 'MIT'),
    'fr': ('fr', 'French', 'MIT'),
    'es': ('es', 'Spanish', 'MIT'),
    'it': ('it', 'Italian', 'MIT (dual-licensed LPPL or MIT; used under MIT)'),
    'pt': ('pt', 'Portuguese', 'BSD-3-Clause'),
    'nl': ('nl', 'Dutch', 'MIT'),
}


def header(tex):
    """The copyright line and the licence block of a hyph-utf8 .tex header."""
    lines = open(tex, encoding='utf-8').read().split('\n')
    copyright_ = ''
    licence = []
    mins = None
    in_licence = False
    in_mins = False
    left = right = None
    for line in lines:
        if not line.startswith('%'):
            break
        body = line[1:]
        if body.startswith(' copyright:'):
            copyright_ = body.split(':', 1)[1].strip()
        if re.match(r'^ \w', body):
            in_licence = body.startswith(' licence:')
            in_mins = body.startswith(' hyphenmins:')
            continue
        if in_licence:
            licence.append(body.rstrip())
        if in_mins:
            m = re.match(r'\s+left:\s*(\d+)', body)
            if m and left is None:
                left = int(m.group(1))
            m = re.match(r'\s+right:\s*(\d+)', body)
            if m and right is None:
                right = int(m.group(1))
    return copyright_, licence, (left or 2, right or 2)


MIT = '''Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:
The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.
THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.'''


def fetch(name):
    """hyph-NAME's .tex header and .pat.txt / .hyp.txt, unless already there."""
    for kind, path in (('tex', f'tex/hyph-{name}.tex'), ('pat', f'txt/hyph-{name}.pat.txt'),
                       ('hyp', f'txt/hyph-{name}.hyp.txt')):
        target = os.path.join(src, os.path.basename(path))
        if os.path.exists(target):
            continue
        try:
            with urllib.request.urlopen(f'{BASE}/{path}') as r:
                data = r.read()
        except Exception:
            if kind == 'hyp':
                continue  # Not every language has exceptions.
            raise
        with open(target, 'wb') as f:
            f.write(data)


for _name, *_ in LANGS.values():
    fetch(_name)

notices = []
for key, (name, title, licence_name) in LANGS.items():
    copyright_, licence, (left, right) = header(os.path.join(src, f'hyph-{name}.tex'))
    if licence_name == 'MIT' and not any('Permission' in l for l in licence):
        licence = licence + ['        ' + l for l in MIT.split('\n')]
    pats = open(os.path.join(src, f'hyph-{name}.pat.txt'), encoding='utf-8').read().split()
    pats = [p for p in pats if "'" not in p and '’' not in p]
    hyp_path = os.path.join(src, f'hyph-{name}.hyp.txt')
    hyp = open(hyp_path, encoding='utf-8').read().split() if os.path.exists(hyp_path) else []
    text_licence = '\n'.join('# ' + l.strip() for l in licence if l.strip())
    with open(os.path.join(out, f'{key}.txt'), 'w', encoding='utf-8', newline='\n') as f:
        f.write(f'# Hyphenation patterns for {title}, from hyph-utf8 (hyph-{name}.tex),\n')
        f.write('# https://github.com/hyphenation/tex-hyphen. Patterns that match only after an\n')
        f.write('# apostrophe were left out; nothing else was changed.\n')
        f.write(f'# {copyright_}\n')
        f.write(f'# Licence: {licence_name}\n')
        f.write(text_licence + '\n')
        f.write(f'@mins {left} {right}\n')
        f.write('\n'.join(pats) + '\n')
        if hyp:
            f.write('@exceptions\n')
            f.write('\n'.join(hyp) + '\n')
    notices.append((key, title, name, copyright_, licence_name, licence))
    print(key, len(pats), 'patterns', len(hyp), 'exceptions', left, right,
          os.path.getsize(os.path.join(out, f'{key}.txt')), 'bytes')

with open(os.path.join(out, 'LICENCES.txt'), 'w', encoding='utf-8', newline='\n') as f:
    f.write('TomeVoice hyphenates justified text with patterns from the hyph-utf8 project\n')
    f.write('(https://github.com/hyphenation/tex-hyphen). Each set, its copyright and its licence:\n')
    for key, title, name, copyright_, licence_name, licence in notices:
        f.write(f'\n{title} (hyph-{name}) - {copyright_} - {licence_name}\n')
        for l in licence:
            s = l.strip()
            if s.startswith('name:') or s.startswith('url:') or s.startswith('text:') or s.startswith('version:') \
                    or s.startswith('or_later:') or s.startswith('-'):
                continue
            if s:
                f.write('  ' + s + '\n')

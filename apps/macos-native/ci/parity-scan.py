#!/usr/bin/env python3
"""Tauri-to-Native Mac parity gate.

Every user-visible string in the Tauri Mac components (JSX text, label/title/
placeholder/aria-label/description props) is looked up in the Swift the Mac
app compiles. A string Tauri shows and the Mac never does is a likely missing
piece (Mario 2026-12-18: the Connect Agents key, gone unnoticed for days).

ci/parity-baseline.txt lists the gaps known today. The gate fails when a NEW
Tauri string has no Mac counterpart, so a Tauri change can't silently skip
the Mac; fixing a gap means deleting its line (the list only shrinks). A
wording the Mac says differently goes in the baseline with `= reason`.

  python3 apps/macos-native/ci/parity-scan.py           # gate
  python3 apps/macos-native/ci/parity-scan.py --report  # gaps by area
  python3 apps/macos-native/ci/parity-scan.py --update  # rewrite the baseline (only when fixing)
"""
import os, re, sys, collections

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..', '..'))
TAURI = os.path.join(ROOT, 'apps/desktop/src/components')
BASELINE = os.path.join(os.path.dirname(__file__), 'parity-baseline.txt')
# What the Mac target compiles (project.yml): its own code and the shared iPhone folders.
MAC = ['apps/macos-native/KoreMac'] + [f'apps/ios-native/KoreNative/{d}' for d in
       ('Vault', 'Design', 'Search', 'Sync', 'Chat', 'Connectors', 'Memory')]

TEXT = re.compile(r'>\s*([A-Z][A-Za-z0-9 ,\'’.&/:()\-…]{3,80}?)\s*<')
PROP = re.compile(r'\b(?:label|title|placeholder|aria-label|description|confirmLabel|detail)\s*=\s*["\']([A-Z][^"\'{}<>]{3,80})["\']')
OBJ = re.compile(r'\b(?:label|title|placeholder|description):\s*["\']([A-Z][^"\'{}<>]{3,80})["\']')


def norm(s):
    """Case, curly quotes, spacing and a trailing ellipsis or full stop don't count."""
    s = re.sub(r'\s+', ' ', s.replace('’', "'").replace('…', '...')).strip().lower()
    return re.sub(r'(\.\.\.|[.:])$', '', s).strip()


def swift():
    parts = []
    for d in MAC:
        for dp, _, fs in os.walk(os.path.join(ROOT, d)):
            parts += [open(os.path.join(dp, f), errors='ignore').read() for f in fs if f.endswith('.swift')]
    return re.sub(r'\s+', ' ', '\n'.join(parts).replace('’', "'").replace('…', '...')).lower()


def tauri():
    found = collections.defaultdict(set)
    for dp, _, fs in os.walk(TAURI):
        rel = os.path.relpath(dp, TAURI)
        if rel.split(os.sep)[0] in ('mobile', 'dev'):
            continue
        for f in fs:
            if not f.endswith('.tsx') or '.test.' in f or 'mobile' in f:
                continue
            s = open(os.path.join(dp, f), errors='ignore').read()
            for m in [*TEXT.finditer(s), *PROP.finditer(s), *OBJ.finditer(s)]:
                t = m.group(1).strip()
                if len(t) >= 4 and not t.startswith('http'):
                    found[t].add(os.path.relpath(os.path.join(dp, f), TAURI))
    return found


def gaps():
    mac = swift()
    return {t: sorted(fs) for t, fs in tauri().items() if norm(t) not in mac}


def baseline():
    if not os.path.exists(BASELINE):
        return set()
    lines = [l.split(' = ')[0].split(' | ')[0].strip() for l in open(BASELINE)]
    return {l for l in lines if l and not l.startswith('#')}


def main():
    missing = gaps()
    if '--update' in sys.argv:
        with open(BASELINE, 'w') as out:
            out.write('# Tauri strings the Native Mac has no counterpart for yet (parity-scan.py).\n')
            out.write('# Delete a line when its piece lands on the Mac. Never add one to get green.\n')
            for t in sorted(missing, key=lambda t: (missing[t][0], t)):
                out.write(f'{t} | {missing[t][0]}\n')
        print(f'{len(missing)} gaps written')
        return 0
    if '--report' in sys.argv:
        by = collections.defaultdict(list)
        for t, fs in missing.items():
            by[fs[0].split('/')[0]].append((t, fs[0]))
        for area, rows in sorted(by.items(), key=lambda kv: -len(kv[1])):
            print(f'\n## {area} ({len(rows)})')
            for t, f in sorted(rows, key=lambda r: r[1]):
                print(f'- {t}  ({f})')
        return 0
    known = baseline()
    new = sorted(t for t in missing if t not in known)
    fixed = sorted(known - set(missing))
    print(f'[parity] {len(missing)} Tauri strings without a Mac counterpart, {len(new)} new, {len(fixed)} fixed since the baseline')
    for t in new:
        print(f'[parity] NEW GAP: "{t}" ({missing[t][0]})')
    for t in fixed:
        print(f'[parity] fixed, drop from baseline: "{t}"')
    return 1 if new or fixed else 0


if __name__ == "__main__":
    sys.exit(main())

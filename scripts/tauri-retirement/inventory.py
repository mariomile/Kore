#!/usr/bin/env python3
"""Tauri retirement gate: everything Tauri does, and what replaces it in Native.

Mario (2026-12-21): Tauri is dropped only when nothing is lost. Reading audits
kept missing pieces (the Worker update, the CLI sidecar), so this reads the
Tauri code mechanically instead. Each extractor below turns one kind of Tauri
surface into item ids (`command:note_read`, `setting:dailyLayout`, ...).
`map.json` assigns every id to a capability, and each capability says, per
Native app, whether it is covered (with the Swift file and the end-to-end test
that prove it), in progress (and where), missing, dropped by Mario, or not
applicable.

  python3 scripts/tauri-retirement/inventory.py                    # CI gate
  python3 scripts/tauri-retirement/inventory.py --json out.json    # data for the page
  python3 scripts/tauri-retirement/inventory.py --unmapped         # ids to add to map.json

The gate fails when a Tauri item has no capability (a new command, route,
setting, menu entry... landed without a Native answer), when map.json names an
item Tauri no longer has, or when a cited Native file, symbol or test is gone.
It does not fail on red capabilities: those are the work left. Tauri can be
dropped when `--json` reports `retire_ready: true` (every capability green).

Native code is read from checkouts of the two owner branches, passed with
--mac and --ios (CI fetches them; locally use `git worktree add`). UI text is
delegated to the Mac branch's own string gate, apps/macos-native/ci/parity-scan.py,
whose regexes also scan the Tauri iPhone screens against the iPhone app.
"""
import argparse, collections, json, os, re, sys, types

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
MAP = os.path.join(os.path.dirname(__file__), 'map.json')
DESKTOP = 'apps/desktop'
TAURI_RS = f'{DESKTOP}/src-tauri/src'
APPLE = f'{DESKTOP}/src-tauri/gen/apple'

STATUSES = ('covered', 'progress', 'missing', 'dropped', 'na')
PLATFORMS = ('mac', 'ios')


def read(rel):
    with open(os.path.join(ROOT, rel), errors='ignore') as f:
        return f.read()


def walk(rel, exts, skip_tests=True):
    base = os.path.join(ROOT, rel)
    for dp, dirs, fs in os.walk(base):
        dirs[:] = [d for d in dirs if d not in ('node_modules', 'tests', 'test-utils', 'dev', 'target')]
        for f in sorted(fs):
            if not f.endswith(exts):
                continue
            if skip_tests and ('.test.' in f or f == 'tests.rs' or f.endswith('_test.rs')):
                continue
            yield os.path.relpath(os.path.join(dp, f), ROOT)


def lineno(text, index):
    return text.count('\n', 0, index) + 1


def before_tests(text):
    """Rust source above its `#[cfg(test)]` module: test fixtures are not product."""
    cut = text.find('#[cfg(test)]')
    return text if cut < 0 else text[:cut]


def between(text, start, end):
    i = text.find(start)
    if i < 0:
        raise SystemExit(f'[retire] extractor anchor moved: {start!r}')
    j = text.find(end, i + len(start))
    return i, text[i:j]


class Inventory:
    def __init__(self):
        self.items = {}

    def add(self, kind, name, rel, line, note=''):
        key = f'{kind}:{name}'
        self.items.setdefault(key, {'id': key, 'kind': kind, 'name': name,
                                    'source': f'{rel}:{line}', 'note': note})

    # -- Rust shell -------------------------------------------------------

    def commands(self):
        rel = f'{TAURI_RS}/lib.rs'
        text = read(rel)
        i, block = between(text, 'tauri::generate_handler![', '])')
        for m in re.finditer(r'([a-z_:]+),', block):
            self.add('command', m.group(1).split('::')[-1], rel, lineno(text, i + m.start()))
        for rel in walk('plugins', '.rs'):
            text = read(rel)
            for m in re.finditer(r'#\[command\][^\n]*\n\s*pub\(crate\) async fn ([a-z_]+)', text):
                plugin = rel.split('/')[1].replace('tauri-plugin-', '')
                self.add('command', f'{plugin}.{m.group(1)}', rel, lineno(text, m.start()))

    def background(self):
        """Jobs the shell runs on its own: spawned loops, OS observers, the watcher."""
        for rel in walk(TAURI_RS, '.rs'):
            text = before_tests(read(rel))
            for m in re.finditer(r'pub(?:\(crate\))? fn (spawn_[a-z_]+|install)\b', text):
                name = rel.split('/')[-1][:-3] + '.' + m.group(1)
                self.add('job', name, rel, lineno(text, m.start()))
        for root in ('apps/desktop/src', 'packages/core/src'):
            for rel in walk(root, ('.ts', '.tsx')):
                text = read(rel)
                for m in re.finditer(r'\bsetInterval\(', text):
                    self.add('job', 'timer.' + rel.split('/')[-1].rsplit('.', 1)[0], rel, lineno(text, m.start()))

    def bundle(self):
        for conf in ('tauri.conf.json', 'tauri.macos.conf.json', 'tauri.windows.conf.json', 'tauri.linux.conf.json'):
            rel = f'{DESKTOP}/src-tauri/{conf}'
            doc = json.loads(read(rel))
            for binary in doc.get('bundle', {}).get('externalBin', []):
                self.add('sidecar', binary.split('/')[-1], rel, 1)
            for scheme in doc.get('plugins', {}).get('deep-link', {}).get('desktop', {}).get('schemes', []):
                self.add('url-scheme', scheme, rel, 1)
            if conf == 'tauri.windows.conf.json':
                self.add('platform', 'windows', rel, 1, 'Tauri is the only Windows build')
            if conf == 'tauri.linux.conf.json':
                self.add('platform', 'linux', rel, 1)
        rel = f'{DESKTOP}/src-tauri/Cargo.toml'
        text = read(rel)
        for m in re.finditer(r'^tauri-plugin-([a-z-]+)', text, re.M):
            self.add('tauri-plugin', m.group(1), rel, lineno(text, m.start()))

    def files_outside_vault(self):
        """File names the shell writes or edits outside the notes themselves."""
        for rel in walk(TAURI_RS, '.rs'):
            text = before_tests(read(rel))
            for m in re.finditer(r'"([A-Za-z0-9._/-]*[A-Za-z0-9_-]\.(?:json|plist|sqlite|toml))"', text):
                name = m.group(1)
                if name.startswith('.') and name.count('.') == 1:
                    continue
                self.add('file', name, rel, lineno(text, m.start()))
        rel = f'{TAURI_RS}/capture.rs'
        text = read(rel)
        for m in re.finditer(r'"([A-Za-z ]+/(?:User Data|Chrome[^"]*|Chromium|Edge[^"]*|BraveSoftware[^"]*))"', before_tests(text)):
            self.add('file', 'NativeMessagingHosts:' + m.group(1).split('/')[0], rel, lineno(text, m.start()))

    # -- React / core -----------------------------------------------------

    def routes(self):
        rel = f'{DESKTOP}/src/routing/route.ts'
        text = read(rel)
        i, block = between(text, 'export type Route =', 'export type NoteRoute')
        for m in re.finditer(r"\{ kind: '([A-Za-z]+)'", block):
            self.add('route', m.group(1), rel, lineno(text, i + m.start()))

    def settings(self):
        rel = f'{DESKTOP}/src/components/settings/sections.ts'
        text = read(rel)
        for m in re.finditer(r"\{ id: '([a-z-]+)', title: '([^']+)' \}", text):
            self.add('settings-section', m.group(1), rel, lineno(text, m.start()), m.group(2))
        rel = 'packages/core/src/settings/schema.ts'
        text = read(rel)
        i, block = between(text, 'const settingsDocumentSchema = z.looseObject({', '\n})')
        for m in re.finditer(r'^  ([a-zA-Z0-9]+):', block, re.M):
            self.add('setting', m.group(1), rel, lineno(text, i + m.start()))

    def app_commands(self):
        """Palette commands; the native menu and the ⌘/ sheet render from the same list."""
        for rel in (f'{DESKTOP}/src/lib/commands/app-commands.ts', f'{DESKTOP}/src/lib/commands/note-action-commands.ts'):
            text = read(rel)
            for m in re.finditer(r"\bid: '([a-zA-Z.]+)'", text):
                rest = text[m.end():m.end() + 600]
                key = re.search(r"keybinding: '([^']+)'", rest.split('\n  },')[0])
                self.add('app-command', m.group(1), rel, lineno(text, m.start()), key.group(1) if key else '')
        rel = f'{DESKTOP}/src/editor/keymap.ts'
        text = read(rel)
        i, block = between(text, 'const KORE_EDITOR_BINDINGS', '}\n')
        for m in re.finditer(r"\[([A-Z_]+)\]: '([^']+)'", block):
            self.add('editor-shortcut', m.group(1), rel, lineno(text, i + m.start()), m.group(2))
        for rel in walk(f'{DESKTOP}/src/editor', '.ts'):
            if re.search(r'use-[a-z-]+-slash-items\.ts$', rel):
                self.add('slash-items', rel.split('/')[-1][4:-15], rel, 1)
        rel = f'{DESKTOP}/src/lib/native-menu/context-menu.ts'
        text = read(rel)
        for m in re.finditer(r"\bid: '([a-zA-Z.-]+)'", text):
            self.add('context-menu', m.group(1), rel, lineno(text, m.start()))

    def deep_links(self):
        rel = f'{DESKTOP}/src/lib/deep-links/parse.ts'
        text = read(rel)
        for m in re.finditer(r"case '([a-z]+)':", text):
            self.add('deep-link', m.group(1), rel, lineno(text, m.start()))

    def stores(self):
        """App data that lives outside the notes and must reach Native."""
        for root in ('apps/desktop/src', 'packages/core/src'):
            for rel in walk(root, ('.ts', '.tsx')):
                text = read(rel)
                for m in re.finditer(r"['`](kore\.[a-zA-Z][a-zA-Z0-9.-]*[a-zA-Z])['`.]", text):
                    if m.group(1) not in ('kore.md', 'kore.test-flag', 'kore.other-flag'):
                        self.add('local-storage', m.group(1), rel, lineno(text, m.start()))
                for m in re.finditer(r"\b[A-Z_]*SECRET[A-Z_]*\s*=\s*'([a-z0-9-]+)'", text):
                    self.add('keychain', m.group(1), rel, lineno(text, m.start()))
                for m in re.finditer(r'export function ([a-zA-Z]+SecretName)\(', text):
                    self.add('keychain', m.group(1), rel, lineno(text, m.start()))
        for rel in walk('crates/index-schema', '.sql', skip_tests=False):
            text = read(rel)
            for m in re.finditer(r'CREATE TABLE(?: IF NOT EXISTS)? (chat_[a-z_]+)', text):
                self.add('durable-table', m.group(1), rel, lineno(text, m.start()), 'not derivable from markdown')

    def cloud(self):
        """Kore Cloud Worker endpoints the app calls, and the Cloudflare API it drives."""
        for root in ('packages/core/src/cloud', 'packages/core/src/sync', f'{DESKTOP}/src/lib'):
            for rel in walk(root, ('.ts', '.tsx')):
                text = read(rel)
                for m in re.finditer(r"(?:#request(?:<[^>]*>)?\(\s*|\$\{(?:this\.#url|url[^}]*|base[^}]*|workerUrl[^}]*)\})['`]?(/[a-z][a-zA-Z0-9/_${}().-]*)", text):
                    path = re.sub(r'\$\{[^}]*\}', ':p', m.group(1)).split('?')[0].rstrip('/')
                    self.add('worker-endpoint', path, rel, lineno(text, m.start()))
                for m in re.finditer(r"['`](/(?:accounts|user|zones|memberships)[^'`?]*)", text):
                    path = re.sub(r'\$\{[^}]*\}', ':p', m.group(1))
                    self.add('cloudflare-api', path, rel, lineno(text, m.start()))

    # -- CLI, MCP ---------------------------------------------------------

    def cli(self):
        rel = 'apps/cli/src/main.rs'
        text = read(rel)
        i, block = between(text, 'enum Command', '\n}\n')
        for m in re.finditer(r'^    ([A-Z][A-Za-z]+)(?: \{|,|\()', block, re.M):
            self.add('cli', m.group(1).lower(), rel, lineno(text, i + m.start()))
        rel = 'apps/cli/src/mcp/tools.rs'
        text = read(rel)
        for m in re.finditer(r'name: "([a-z_]+)"', text):
            self.add('mcp-tool', m.group(1), rel, lineno(text, m.start()))
        rel = 'apps/cli/src/mcp/prompts.rs'
        text = before_tests(read(rel))
        for m in re.finditer(r'Prompt \{\s*name: "([a-z_]+)"', text):
            self.add('mcp-prompt', m.group(1), rel, lineno(text, m.start()))

    # -- iPhone and Mac OS integration ---------------------------------------

    def apple(self):
        for rel in [*walk(APPLE, '.swift'), *walk('plugins', '.swift')]:
            if 'Tests' in rel:
                continue
            text = read(rel)
            for m in re.finditer(r'struct ([A-Za-z]+): (AppIntent|LiveActivityIntent|AppShortcutsProvider|Widget|WidgetBundle)\b', text):
                self.add('ios-extension', m.group(1), rel, lineno(text, m.start()), m.group(2))
        for rel in walk(APPLE, '.swift'):
            if '/ShareExtension/' in rel and rel.endswith('ShareViewController.swift'):
                self.add('ios-extension', 'ShareExtension', rel, 1, 'share sheet')
        for rel in (f'{APPLE}/kore-open_iOS/Info.plist', f'{DESKTOP}/src-tauri/Info.plist'):
            if not os.path.exists(os.path.join(ROOT, rel)):
                continue
            text = read(rel)
            for m in re.finditer(r'<key>(NS[A-Za-z]+UsageDescription|UIBackgroundModes|NSUserActivityTypes|BGTaskSchedulerPermittedIdentifiers|LSApplicationQueriesSchemes)</key>', text):
                where = 'ios' if 'apple' in rel else 'mac'
                self.add('os-permission', f'{where}.{m.group(1)}', rel, lineno(text, m.start()))
        for rel in walk(f'{DESKTOP}/src-tauri', ('.entitlements', 'Entitlements.plist')):
            if '/gen/apple/build' in rel:
                continue
            text = read(rel)
            for m in re.finditer(r'<key>(com\.apple\.[a-z.-]+)</key>', text):
                where = 'ios' if '/gen/apple/' in rel else 'mac'
                self.add('entitlement', f'{where}.{m.group(1)}', rel, lineno(text, m.start()))

    def native_sources(self, roots):
        """Tauri files a Native app compiles in place: deleting apps/desktop breaks that app."""
        for platform, root, rel in (('mac', roots.get('mac'), 'apps/macos-native/project.yml'),
                                    ('ios', roots.get('ios'), 'apps/ios-native/project.yml')):
            text = root and native_text(root, rel)
            for m in re.finditer(r'path: (\.\./desktop/[^\s]+)', text or ''):
                self.add('native-uses-tauri-source', f'{platform}:{m.group(1)[3:]}', f'{rel} ({platform} branch)',
                         lineno(text, m.start()))

    def build(self):
        for step in ('commands', 'background', 'bundle', 'files_outside_vault', 'routes', 'settings',
                     'app_commands', 'deep_links', 'stores', 'cloud', 'cli', 'apple'):
            getattr(self, step)()
        return self.items


# -- UI text, through the Mac branch's string gate --------------------------

def load_parity_scan(mac_root):
    """The Mac branch's string gate as a module (it ends in a bare sys.exit(main()))."""
    path = os.path.join(mac_root, 'apps/macos-native/ci/parity-scan.py')
    if not os.path.exists(path):
        return None
    source = open(path).read()
    if '\nsys.exit(main())' not in source:
        raise SystemExit('[retire] parity-scan.py no longer ends in sys.exit(main()): load it as a module directly')
    module = types.ModuleType('parity_scan')
    module.__file__ = path
    exec(compile(source.replace('\nsys.exit(main())', '\n'), path, 'exec'), module.__dict__)
    return module


def ui_text(mac_root, ios_root):
    """Tauri UI strings with no counterpart in each Native app's Swift.

    Mac: parity-scan.py's own answer (its baseline lists the same set). iPhone:
    the same regexes over the Tauri iPhone screens (`mobile/` folders) and the
    iPhone app's Swift. A string the Native app words differently is listed in
    map.json `ui_text_reasons` with why; the rest stay amber until checked.
    """
    scan = load_parity_scan(mac_root)
    if scan is None:
        return None
    scan.ROOT = mac_root
    scan.TAURI = os.path.join(ROOT, DESKTOP, 'src/components')
    mac = scan.gaps()
    ios_swift = []
    for dp, _, fs in os.walk(os.path.join(ios_root, 'apps/ios-native/KoreNative')):
        ios_swift += [open(os.path.join(dp, f), errors='ignore').read() for f in fs if f.endswith('.swift')]
    ios_text = re.sub(r'\s+', ' ', '\n'.join(ios_swift).replace('’', "'").replace('…', '...')).lower()
    ios = collections.defaultdict(set)
    for root in ('src/mobile', 'src/components/mobile'):
        for rel in walk(f'{DESKTOP}/{root}', '.tsx'):
            text = read(rel)
            for m in [*scan.TEXT.finditer(text), *scan.PROP.finditer(text), *scan.OBJ.finditer(text)]:
                t = m.group(1).strip()
                if len(t) >= 4 and not t.startswith('http') and scan.norm(t) not in ios_text:
                    ios[t].add(rel)
    return {'mac': {t: fs[0] for t, fs in mac.items()}, 'ios': {t: sorted(fs)[0] for t, fs in ios.items()}}


# -- Native evidence --------------------------------------------------------

def native_text(root, rel):
    path = os.path.join(root, rel)
    if not os.path.isfile(path):
        return None
    with open(path, errors='ignore') as f:
        return f.read()


def check_ref(root, ref):
    """`path` or `path#needle`: the file exists on the branch and holds the needle."""
    rel, _, needle = ref.partition('#')
    text = native_text(root, rel)
    if text is None:
        return f'file not on branch: {rel}'
    if needle and needle not in text:
        return f'"{needle}" not in {rel}'
    return None


def evaluate(capabilities, roots):
    problems, rows = [], []
    for cid, cap in capabilities.items():
        row = {'id': cid, 'title': cap['title'], 'area': cap.get('area', ''), 'items': cap.get('items', []),
               'note': cap.get('note', '')}
        for platform in PLATFORMS:
            entry = cap.get(platform)
            if entry is None:
                problems.append(f'{cid}: no {platform} entry')
                continue
            status = entry.get('status')
            if status not in STATUSES:
                problems.append(f'{cid}.{platform}: status {status!r} is not one of {STATUSES}')
            if status in ('progress', 'missing', 'dropped', 'na') and not entry.get('why'):
                problems.append(f'{cid}.{platform}: {status} needs a "why" (thread, decision or reason)')
            if status == 'covered' and not entry.get('code'):
                problems.append(f'{cid}.{platform}: covered needs the Native code that does it')
            for ref in [*entry.get('code', []), *entry.get('tests', [])]:
                err = roots.get(platform) and check_ref(roots[platform], ref)
                if err:
                    problems.append(f'{cid}.{platform}: {err}')
            tested = bool(entry.get('tests'))
            light = {'covered': 'green' if tested else 'amber', 'progress': 'amber', 'missing': 'red',
                     'dropped': 'grey', 'na': 'grey'}.get(status, 'red')
            row[platform] = {**entry, 'light': light}
        lights = [row[p]['light'] for p in PLATFORMS if p in row]
        row['light'] = 'red' if 'red' in lights else 'amber' if 'amber' in lights else 'green' if 'green' in lights else 'grey'
        rows.append(row)
    return rows, problems


def write_summary(path, rows, lights, ui_open, probes, ready, unmapped, problems):
    dot = {'green': '🟢', 'amber': '🟡', 'red': '🔴', 'grey': '⚪'}
    out = [f'## Tauri retirement: {"READY" if ready else "not ready"}', '',
           f'{lights["green"]} green, {lights["amber"]} amber, {lights["red"]} red, {lights["grey"]} dropped or n/a.']
    if ui_open is not None:
        out.append(f'UI text without a Native counterpart: Mac {len(ui_open["mac"])}, iPhone {len(ui_open["ios"])}.')
    if probes is not None:
        out.append(f'Clean Mac: {sum(p["ok"] for p in probes)} of {len(probes)} probes pass.')
    out += ['', '| | Capability | Mac | iPhone |', '|---|---|---|---|']
    order = {'red': 0, 'amber': 1, 'green': 2, 'grey': 3}
    for row in sorted(rows, key=lambda r: (order[r['light']], r['area'], r['title'])):
        cell = lambda e: f"{dot[e['light']]} {e['status']}" + (f": {e['why']}" if e.get('why') and e['status'] != 'covered' else '')
        out.append(f"| {dot[row['light']]} | {row['title']} ({len(row['items'])}) | {cell(row['mac'])} | {cell(row['ios'])} |")
    for key in unmapped:
        out.append(f'- UNMAPPED `{key}`')
    for p in problems:
        out.append(f'- {p}')
    with open(path, 'a') as f:
        f.write('\n'.join(out) + '\n')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--mac', help='checkout of the Native Mac owner branch')
    parser.add_argument('--ios', help='checkout of the Native iPhone owner branch')
    parser.add_argument('--json', help='write the evaluated inventory here')
    parser.add_argument('--clean-mac', help='clean-mac.py results; Tauri is retired only when every probe passes')
    parser.add_argument('--summary', help='append a Markdown summary here (GITHUB_STEP_SUMMARY)')
    parser.add_argument('--unmapped', action='store_true', help='print the unmapped ids, grouped by kind')
    args = parser.parse_args()

    inventory = Inventory()
    items = inventory.build()
    inventory.native_sources({'mac': args.mac, 'ios': args.ios})
    doc = json.load(open(MAP))
    capabilities = doc['capabilities']
    owner = {}
    problems = []
    for cid, cap in capabilities.items():
        for item in cap.get('items', []):
            if item in owner:
                problems.append(f'{item} is in both {owner[item]} and {cid}')
            owner[item] = cid
    unmapped = sorted(set(items) - set(owner))
    gone = sorted(i for i in set(owner) - set(items)
                  if not (i.startswith('native-uses-tauri-source:') and not (args.mac and args.ios)))

    if args.unmapped:
        by = collections.defaultdict(list)
        for key in unmapped:
            by[items[key]['kind']].append(key)
        for kind, keys in sorted(by.items()):
            print(f'\n## {kind} ({len(keys)})')
            for key in keys:
                print(f'  "{key}",  # {items[key]["source"]}')
        return 0

    roots = {'mac': args.mac, 'ios': args.ios}
    rows, evidence = evaluate(capabilities, {k: v for k, v in roots.items() if v})
    problems += evidence
    text = ui_text(args.mac, args.ios) if args.mac and args.ios else None
    reasons = doc.get('ui_text_reasons', {})

    probes = json.load(open(args.clean_mac)) if args.clean_mac and os.path.exists(args.clean_mac) else None
    for row in rows:
        row['probes'] = [p for p in probes or [] if p['capability'] == row['id']]
        if any(not p['ok'] for p in row['probes']) and row['light'] == 'green':
            row['light'] = 'amber'
    for p in probes or []:
        if p['capability'] not in capabilities:
            problems.append(f'clean-mac probe names an unknown capability: {p["capability"]}')

    counts = collections.Counter(items[i]['kind'] for i in items)
    lights = collections.Counter(r['light'] for r in rows)
    ui_open = {p: sorted(t for t in text[p] if t not in reasons.get(p, {})) for p in PLATFORMS} if text else None
    ready = lights['red'] == 0 and lights['amber'] == 0 and not unmapped and not problems and ui_open is not None \
        and not ui_open['mac'] and not ui_open['ios'] and probes is not None and all(p['ok'] for p in probes)

    print(f'[retire] {len(items)} Tauri items in {len(counts)} kinds: ' + ', '.join(f'{k} {n}' for k, n in sorted(counts.items())))
    print(f'[retire] {len(rows)} capabilities: {lights["green"]} green, {lights["amber"]} amber, {lights["red"]} red, {lights["grey"]} dropped or n/a')
    if ui_open is not None:
        print(f'[retire] UI text without a Native counterpart: Mac {len(ui_open["mac"])}, iPhone {len(ui_open["ios"])}')
    for key in unmapped:
        print(f'[retire] UNMAPPED: {key} ({items[key]["source"]}): add it to a capability in map.json')
    for key in gone:
        print(f'[retire] GONE from Tauri, drop from map.json: {key}')
    for p in problems:
        print(f'[retire] {p}')
    if probes is not None:
        print(f'[retire] clean Mac: {sum(p["ok"] for p in probes)} of {len(probes)} probes pass')
    print(f'[retire] Tauri can be retired: {"YES" if ready else "no"}')
    if args.summary:
        write_summary(args.summary, rows, lights, ui_open, probes, ready, unmapped, problems)

    if args.json:
        with open(args.json, 'w') as out:
            json.dump({'items': items, 'capabilities': rows, 'ui_text': text, 'ui_text_open': ui_open,
                       'unmapped': unmapped, 'problems': problems, 'retire_ready': ready,
                       'lights': dict(lights), 'clean_mac': probes}, out, indent=1, ensure_ascii=False)
    return 1 if unmapped or gone or problems else 0


if __name__ == '__main__':
    sys.exit(main())

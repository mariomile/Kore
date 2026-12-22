#!/usr/bin/env python3
"""Clean-Mac probes: what still works on a Mac where Tauri Kore was never installed.

Runs on a macOS CI runner after the Native Mac app is built from its owner
branch. Each probe drives the real app bundle and the real files the other
tools see (the `kore` binary, the MCP stdio server, the URL scheme, Chrome's
native-messaging manifest, the capture inbox) and names the map.json
capability it proves. The flows only the app's UI can show (restoring a Tauri
backup, importing Tauri settings and chats, Kore Cloud sync, connectors) run
as the Mac branch's RetirementFlowTestCase flows; one with no flow fails its
probe, so nothing counts as proven by default.

  python3 scripts/tauri-retirement/clean-mac.py --app "path/Kore Native.app" --vault ci-vault --out clean-mac.json
"""
import argparse, base64, datetime, glob, json, os, plistlib, select, shutil, struct, subprocess, time

TAURI_BUNDLES = ('/Applications/Kore.app', '/Applications/Kore Beta.app', os.path.expanduser('~/Applications/Kore.app'))
CHROME = os.path.expanduser('~/Library/Application Support/Google/Chrome')
CHROME_HOSTS = os.path.join(CHROME, 'NativeMessagingHosts/app.kore.capture.json')
RESULTS = []


def probe(capability, name):
    def wrap(fn):
        def run(*args):
            try:
                detail = fn(*args)
                RESULTS.append({'capability': capability, 'probe': name, 'ok': True, 'detail': detail or ''})
            except Exception as err:  # every failure is a finding, never a crash of the run
                RESULTS.append({'capability': capability, 'probe': name, 'ok': False, 'detail': str(err)[:400]})
        return run
    return wrap


def find_kore(app):
    """The CLI the app ships beside its executable (its ci/bundle-cli.sh)."""
    path = os.path.join(app, 'Contents/MacOS/kore')
    if not os.access(path, os.X_OK):
        raise RuntimeError(f'no kore binary in {os.path.basename(app)}')
    return path


def wait_for(check, seconds):
    """Runs `check` until it stops raising; past `seconds` its last error stands."""
    deadline = time.time() + seconds
    while True:
        try:
            return check()
        except Exception:
            if time.time() > deadline:
                raise
        time.sleep(2)


def in_index(kore, vault, word, title):
    """`title` answers a search for `word`, from an index that knows every note.

    `kore search` reads notes the index misses straight from disk and says so
    with `stale`, so a hit alone would not prove the app keeps the index.
    """
    out = subprocess.run([kore, '--graph', vault, '--json', 'search', word], capture_output=True, text=True, timeout=60)
    found = json.loads(out.stdout) if out.returncode == 0 else {}
    if found.get('stale') is not False or title not in [hit['title'] for hit in found['results']]:
        raise RuntimeError(f'{word}: {out.stdout[:200]} {out.stderr[:200]}')


def mcp_session(kore, args, calls, timeout=20):
    proc = subprocess.Popen([kore, 'mcp', *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    msgs = [{'jsonrpc': '2.0', 'id': 0, 'method': 'initialize', 'params': {
        'protocolVersion': '2025-06-18', 'capabilities': {}, 'clientInfo': {'name': 'retire-probe', 'version': '1'}}},
        {'jsonrpc': '2.0', 'method': 'notifications/initialized'}]
    msgs += [{'jsonrpc': '2.0', 'id': i + 1, 'method': m, 'params': p} for i, (m, p) in enumerate(calls)]
    proc.stdin.write(''.join(json.dumps(m) + '\n' for m in msgs).encode())
    proc.stdin.flush()
    replies, deadline, buf = {}, time.time() + timeout, b''
    while len(replies) < len(calls) + 1 and time.time() < deadline:
        ready, _, _ = select.select([proc.stdout], [], [], 1)
        if not ready:
            continue
        chunk = os.read(proc.stdout.fileno(), 65536)
        if not chunk:
            break
        buf += chunk
        while b'\n' in buf:
            line, buf = buf.split(b'\n', 1)
            if line.strip():
                reply = json.loads(line)
                if 'id' in reply:
                    replies[reply['id']] = reply
    proc.kill()
    if len(replies) < len(calls) + 1:
        raise RuntimeError(f'kore mcp answered {len(replies)} of {len(calls) + 1} requests: {proc.stderr.read().decode()[:200]}')
    return [replies[i + 1] for i in range(len(calls))]


def app_info(app):
    with open(os.path.join(app, 'Contents/Info.plist'), 'rb') as f:
        return plistlib.load(f)


def launch(app, vault):
    """Opens the app on `vault` as the vault this Mac remembers.

    The remembered path is a default, given here for one launch. The flow
    tests' -KoreVaultPath would not do: such a run leaves the recent vaults,
    the browsers and the agents alone, which is what the probes look at.
    """
    # A debug build keeps its code in an executable-bit .dylib beside the app's own binary.
    exe = os.path.join(app, 'Contents/MacOS', app_info(app)['CFBundleExecutable'])
    return subprocess.Popen([exe, '-kore.mac.vaultPath', vault, '-ApplePersistenceIgnoreState', 'YES'],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


@probe('cli-mcp', 'runner has no Tauri Kore')
def no_tauri():
    present = [b for b in TAURI_BUNDLES if os.path.exists(b)]
    if present:
        raise RuntimeError('Tauri is installed: ' + ', '.join(present))


@probe('agent-index', 'runner has no Node')
def no_node():
    present = shutil.which('node', path=os.environ['PATH'] + ':/opt/homebrew/bin:/usr/local/bin')
    if present:
        raise RuntimeError(f'Node is installed: {present}')


@probe('agent-index', 'Native indexes the vault it opens')
def index_built(app, vault):
    kore = find_kore(app)
    wait_for(lambda: in_index(kore, vault, 'Retirementprobe', 'Retirement probe'), 90)


@probe('cli-mcp', 'kore CLI from the Native bundle reads the vault')
def cli_reads(app, vault):
    kore = find_kore(app)
    out = subprocess.run([kore, '--graph', vault, '--json', 'read', 'Retirement probe'], capture_output=True, text=True, timeout=60)
    if 'Retirementprobe' not in out.stdout:
        raise RuntimeError(f'read missed the seeded note: {out.stdout[:200]} {out.stderr[:200]}')
    return kore


@probe('cli-mcp', 'kore mcp lists its tools and reads a note')
def mcp_reads(app, vault):
    kore = find_kore(app)
    tools, read = mcp_session(kore, ['--graph', vault], [('tools/list', {}), ('tools/call', {'name': 'read_note', 'arguments': {'note': 'Retirement probe'}})])
    count = len(tools.get('result', {}).get('tools', []))
    if count < 30 or 'Retirementprobe' not in json.dumps(read):
        raise RuntimeError(f'{count} tools; read_note: {json.dumps(read)[:200]}')
    return f'{count} tools'


@probe('cli-mcp', 'kore mcp without --graph serves the vault Native opened (G3)')
def mcp_follows(app, vault):
    kore = find_kore(app)
    (read,) = mcp_session(kore, [], [('tools/call', {'name': 'read_note', 'arguments': {'note': 'Retirement probe'}})])
    if 'Retirementprobe' not in json.dumps(read):
        raise RuntimeError(f'read_note did not reach the Native vault: {json.dumps(read)[:200]}')


@probe('agent-index', 'a note Native saw is in the index kore mcp reads (G2)')
def index_fresh(app, vault):
    kore = find_kore(app)
    with open(os.path.join(vault, 'Fresh probe.md'), 'w') as f:
        f.write('# Fresh probe\n\nFreshprobeword appears after launch.\n')
    # Native indexes once the vault has been quiet for 30 s.
    wait_for(lambda: in_index(kore, vault, 'Freshprobeword', 'Fresh probe'), 120)


@probe('deep-links', 'the app registers kore://')
def url_scheme(app):
    schemes = [s for t in app_info(app).get('CFBundleURLTypes', []) for s in t.get('CFBundleURLSchemes', [])]
    if 'kore' not in schemes:
        raise RuntimeError(f'schemes: {schemes}')


@probe('chrome-capture', 'Chrome native-messaging host registered by Native')
def chrome_manifest():
    if not os.path.exists(CHROME_HOSTS):
        raise RuntimeError('no app.kore.capture.json in Chrome NativeMessagingHosts (G4)')
    host = json.load(open(CHROME_HOSTS))['path']
    if '/Kore.app/' in host or not os.access(host, os.X_OK):
        raise RuntimeError(f'manifest points at {host}')
    return host


@probe('chrome-capture', 'a capture sent through the host lands in today\'s daily')
def chrome_capture(vault):
    host = json.load(open(CHROME_HOSTS))['path']
    url = 'https://example.com/retire-probe'
    envelope = {'version': 1, 'id': '7c9e6679-7425-40de-944b-e07fc1f90ae7', 'url': url, 'title': 'Retireprobe capture',
                'capturedAt': datetime.datetime.now(datetime.timezone.utc).isoformat().replace('+00:00', 'Z'), 'source': 'extension'}
    payload = json.dumps({'envelope': envelope, 'screenshotBase64': base64.b64encode(b'probe').decode()}).encode()
    ack = subprocess.run([host], input=struct.pack('=I', len(payload)) + payload, capture_output=True, timeout=20).stdout[4:]

    def landed():
        # The page becomes a note of its own, linked from its day.
        left = glob.glob(os.path.join(vault, '.kore/inbox/*.json'))
        notes = [n for n in glob.glob(os.path.join(vault, '**/*.md'), recursive=True) if url in open(n).read()]
        daily = os.path.join(vault, 'daily', datetime.date.today().isoformat() + '.md')
        day = open(daily).read() if os.path.exists(daily) else ''
        if left or not any(os.path.basename(n)[:-3] in day for n in notes):
            raise RuntimeError(f'host said {ack.decode()[:150]}; {len(left)} left in the inbox; {len(notes)} note(s) hold the page; daily: {day[:150]!r}')
    wait_for(landed, 60)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--app', required=True)
    parser.add_argument('--vault', required=True)
    parser.add_argument('--out', required=True)
    parser.add_argument('--ui-results', help='the [retire-ui] lines of the flows, as JSON lines {probe, capability, ok}')
    args = parser.parse_args()
    os.makedirs(args.vault, exist_ok=True)
    with open(os.path.join(args.vault, 'Retirement probe.md'), 'w') as f:
        f.write('# Retirement probe\n\nRetirementprobe body for the CLI and MCP.\n')

    no_tauri()
    no_node()
    url_scheme(args.app)
    os.makedirs(CHROME, exist_ok=True)  # a Mac with Chrome: Native registers only with installed browsers
    app = launch(args.app, args.vault)
    try:
        index_built(args.app, args.vault)
        cli_reads(args.app, args.vault)
        mcp_reads(args.app, args.vault)
        mcp_follows(args.app, args.vault)
        index_fresh(args.app, args.vault)
        chrome_manifest()
        chrome_capture(args.vault)
    finally:
        app.terminate()

    ui = []
    if args.ui_results and os.path.exists(args.ui_results):
        ui = [json.loads(l) for l in open(args.ui_results) if l.strip()]
    expected = {'backup-restore': 'restores a Tauri backup archive (notes, chats, settings)',
                'settings-import': 'imports Tauri settings.json and automations',
                'chat-history-import': 'shows the chats from the Tauri backup',
                'kore-cloud-sync': 'syncs two edits through a local Kore Cloud Worker',
                'connectors': 'a connector run writes its note'}
    for capability, name in expected.items():
        got = [r for r in ui if r.get('capability') == capability]
        RESULTS.extend(got or [{'capability': capability, 'probe': name, 'ok': False,
                                'detail': 'the Mac branch has no RetirementFlowTestCase flow for this yet'}])

    json.dump(RESULTS, open(args.out, 'w'), indent=1)
    for r in RESULTS:
        print(f"[clean-mac] {'PASS' if r['ok'] else 'FAIL'} {r['capability']}: {r['probe']} {r['detail']}")
    return 0


if __name__ == '__main__':
    raise SystemExit(main())

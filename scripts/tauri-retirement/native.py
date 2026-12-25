"""What the two Native apps prove, read from checkouts of their owner branches.

A capability is green only when all of this holds, so one good test can never
speak for a whole page of features:

- its `code` refs are on the branch;
- every behaviour item it owns (a setting, page, command, link, chat tool,
  editor feature: BEHAVIOUR_KINDS) has its own answer in map.json `native`:
  `path#needle` where that app does it, `gap: ...` or `na: ...`;
- its `tests` exist and are proven: they belong to a suite that must be green
  before a release (a workflow on the owner branch, a release gate script), or
  they passed in the app's last full pass, whose log is given. One of them is
  a UI flow: unit tests alone do not prove it on the real app;
- it lists no `gaps`, and nothing `untested`.
"""
import glob, os, re

STATUSES = ('covered', 'progress', 'missing', 'dropped', 'na')
PLATFORMS = ('mac', 'ios')
# Items a person would miss one by one. The other kinds (Rust commands, files,
# permissions...) are plumbing: Native answers them once per capability.
BEHAVIOUR_KINDS = {'ios': {'setting', 'route', 'deep-link', 'slash-items', 'editor-feature', 'chat-tool'}}
# The iPhone has no palette, menu bar or keyboard shortcuts, in Tauri either.
BEHAVIOUR_KINDS['mac'] = BEHAVIOUR_KINDS['ios'] | {'app-command', 'editor-shortcut'}
OWNER_BRANCH = {'mac': 'claude/project-thread-95ndvb', 'ios': 'claude/project-thread-8mb9ds'}
UI_TESTS = {'mac': 'KoreMacUITests', 'ios': 'KoreNativeUITests'}
UNIT_TESTS = {'mac': 'KoreMacTests', 'ios': 'KoreNativeTests'}
RELEASE_GATES = {'mac': [], 'ios': ['apps/ios-native/scripts/*gate*.sh']}
LIGHT = {'progress': 'amber', 'missing': 'red', 'dropped': 'grey', 'na': 'grey'}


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


def settled(root, answer):
    """An answer that closes its item: `na: why`, or a `path#needle` still on the branch."""
    if answer is None or answer.startswith('gap: '):
        return False
    return answer.startswith('na: ') or check_ref(root, answer) is None


def gated_suites(platform, root):
    """What runs before a release: `Target`, `Target/Class` and `Target/Class/test` names."""
    targets = f'{UI_TESTS[platform]}|{UNIT_TESTS[platform]}'
    runs = [text for path in glob.glob(os.path.join(root, '.github/workflows/*.yml'))
            if OWNER_BRANCH[platform] in (text := native_text(root, os.path.relpath(path, root)))]
    for pattern in RELEASE_GATES[platform]:
        runs += [native_text(root, os.path.relpath(p, root)) for p in glob.glob(os.path.join(root, pattern))]
    lines = [line for line in '\n'.join(runs).splitlines() if not line.lstrip().startswith('#')]
    # A selector built at run time (`/$class`, `/%s`) names nothing here, so it proves nothing.
    text = '\n'.join(lines)
    names = re.findall(rf'-only-testing:((?:{targets})(?:/\w+){{0,2}})(?![\w/$%])', text)
    # A run that skips one suite of a target runs the rest of it.
    return set(names) | set(re.findall(rf'-skip-testing:({targets})/', text))


def passed_flows(platform, log):
    """The UI flows an xcodebuild log says passed, as `Target/Class/test` names.

    A full pass that is red as a whole still proves each flow it passed."""
    target = UI_TESTS[platform]
    return {f'{target}/{suite}/{name}'
            for suite, name in re.findall(rf"Test Case '-\[{target}\.(\w+) (\w+)\]' passed", log)}


def check_test(platform, root, ref, gated):
    """A test ref is `file#testName`; returns (problem, runs before a release, is a UI flow)."""
    rel, _, name = ref.partition('#')
    text = native_text(root, rel)
    declared = text and re.search(rf'\bfunc {re.escape(name)}\b', text)
    if not name or not declared:
        return f'no test {name or "name"} in {rel}', False, False
    suite = re.findall(r'^(?:@\w+ )*(?:final )?(?:class|extension) (\w+)', text[:declared.start()], re.M)[-1]
    target = next((t for t in (UI_TESTS[platform], UNIT_TESTS[platform]) if f'/{t}/' in rel), None)
    runs = bool(gated & {target, f'{target}/{suite}', f'{target}/{suite}/{name}'})
    return None, runs, target == UI_TESTS[platform]


def evaluate_entry(platform, entry, behaviours, answers, root, gated):
    """One capability on one app: its light, the reasons it is not green, map problems."""
    status, problems = entry.get('status'), []
    if status not in STATUSES:
        problems.append(f'status {status!r} is not one of {STATUSES}')
    if status in LIGHT and not entry.get('why'):
        problems.append(f'{status} needs a "why" (thread, decision or reason)')
    if status == 'covered' and not entry.get('code'):
        problems.append('covered needs the Native code that does it')
    problems += [err for ref in entry.get('code', []) if root and (err := check_ref(root, ref))]

    gaps, unanswered, ungated, flows = list(entry.get('gaps', [])), [], [], 0
    for item in behaviours if status in ('covered', 'progress') else []:
        answer = answers.get(item)
        if answer is None:
            unanswered.append(item)
        elif answer.startswith('gap: '):
            gaps.append(f'{item}: {answer[5:]}')
        elif not answer.startswith('na: ') and root and (err := check_ref(root, answer)):
            problems.append(f'{item}: {err}')
    for ref in entry.get('tests', []) if root else []:
        err, runs, is_flow = check_test(platform, root, ref, gated)
        if err:
            problems.append(err)
        elif not runs:
            ungated.append(ref.partition('#')[2])
        flows += is_flow and runs

    proven = flows > 0 and not ungated and not entry.get('untested')
    whole = not gaps and not unanswered
    light = LIGHT.get(status, 'red') if status != 'covered' else 'green' if proven and whole else 'amber'
    return {**entry, 'gaps': gaps, 'unanswered': unanswered, 'ungated': ungated, 'flows': flows, 'light': light}, problems


def evaluate(doc, items, roots, passes):
    """Every capability with its lights, and what is wrong in map.json.

    `passes` holds, per app, the xcodebuild log of its last full pass."""
    rows, problems = [], []
    gated = {p: gated_suites(p, root) | passed_flows(p, passes.get(p, '')) for p, root in roots.items()}
    owned = {item for cap in doc['capabilities'].values() for item in cap.get('items', [])}
    for platform in PLATFORMS:
        problems += [f'native.{platform}: {item} is not a behaviour item of any capability'
                     for item in doc['native'][platform]
                     if item not in owned or item.split(':')[0] not in BEHAVIOUR_KINDS[platform]]
    for cid, cap in doc['capabilities'].items():
        row = {'id': cid, 'title': cap['title'], 'area': cap.get('area', ''), 'items': cap.get('items', []),
               'note': cap.get('note', '')}
        for platform in PLATFORMS:
            behaviours = [i for i in row['items'] if i in items and i.split(':')[0] in BEHAVIOUR_KINDS[platform]]
            row[platform], found = evaluate_entry(platform, cap.get(platform, {}), behaviours,
                                                  doc['native'][platform], roots.get(platform), gated.get(platform, set()))
            problems += [f'{cid}.{platform}: {p}' for p in found]
        lights = [row[p]['light'] for p in PLATFORMS]
        row['light'] = next(light for light in ('red', 'amber', 'green', 'grey') if light in lights)
        rows.append(row)
    return rows, problems

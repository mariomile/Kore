#!/usr/bin/env python3
"""Read-only analysis of a kore-diag recorder folder. Prints a compact report.

usage: analyze.py <record-folder> [--from HH:MM:SS] [--to HH:MM:SS]
                  [--window HH:MM:SS-HH:MM:SS]... [--trees N]

"In use" means the seconds when Kore was the front app and there was keyboard,
mouse or trackpad input in the last 3 s, plus any --window given by hand.
"""
import collections
import glob
import gzip
import os
import re
import sys

IDLE = ('mach_msg2_trap', '__psynch_cvwait', '__workq_kernreturn', 'kevent', '__semwait_signal',
        'semaphore_wait_trap', 'read  ', '__select', 'start_wqthread', '__ulock_wait',
        'semaphore_timedwait_trap', '__sigwait', 'poll  ', '__psynch_mutexwait', 'mach_msg_trap',
        '__sigsuspend', 'accept  ', '__accept  ', 'recvfrom  ', '__recvfrom  ')
KEYS = collections.OrderedDict([
    ('memory-pressure', ('MemoryPressureHandler', 'releaseMemory', 'releaseCriticalMemory', 'releaseNoncriticalMemory')),
    ('gc', ('JSC::Heap::collect', 'JSC::Heap::runCurrentPhase', 'JSC::Heap::sweep', 'JSC::Heap::stopThePeriphery',
            'IncrementalSweeper', 'JSC::Heap::finalize', 'MarkedBlock', 'SlotVisitor')),
    ('jit-discard', ('deleteAllCode', 'deleteAllCodeBlocks', 'deleteAllLinkedCode')),
    ('style', ('Style::TreeResolver', 'Document::resolveStyle', 'Document::updateStyleIfNeeded')),
    ('layout', ('LocalFrameViewLayoutContext::layout', 'LocalFrameViewLayoutContext::performLayout')),
    ('paint+compositing', ('RenderLayerCompositor::', 'GraphicsLayerCA::', 'RenderLayerBacking::paint',
                           'LocalFrameView::paintContents', 'RemoteLayerTreeDrawingArea')),
    ('rendering-update', ('Page::updateRendering', 'Page::doAfterUpdateRendering', 'ScriptedAnimationController')),
    ('js', ('JSC::Interpreter::execute', 'vmEntryToJavaScript', 'llint_', 'JSC::JSLockHolder')),
    ('dom-change', ('ContainerNode::appendChild', 'ContainerNode::insertBefore', 'ContainerNode::removeChild',
                    'ContainerNode::replaceChild', 'MutationObserver', 'replaceChildrenWithFragment')),
    ('text', ('ComplexTextController', 'FontCascade::', 'WidthIterator', 'CTLineCreate', 'CTTypesetter')),
    ('editing', ('TypingCommand', 'CompositeEditCommand', 'FrameSelection::', 'Editor::')),
    ('events', ('EventDispatcher::dispatchEvent',)),
    ('timers', ('DOMTimer::fired',)),
    ('ipc-recv', ('IPC::Connection::dispatch',)),
    ('sync-wait', ('sendSyncMessage', 'waitForAndDispatchImmediately', 'waitForSyncReply', 'BinarySemaphore::wait')),
])
BORING = ('CFRunLoop', '__CFRUNLOOP_IS', 'start  ', 'xpc_main', 'NSApplicationMain', 'WTF::RunLoop::', '_dispatch_',
          'WebKit::XPCServiceMain', 'XPCServiceEventHandler', '-[NSApplication', '_xpc_', 'thread_start',
          '_pthread_start', 'WTF::Thread::entryPoint', '_pthread_wqthread', 'main  ', '__NSRunLoop', 'RunLoop::perform',
          'WTF::Detail::CallableWrapper', 'DYLD-STUB', 'tauri', 'tao::', 'wry::', 'objc_msgSend')


def to_seconds(text):
    digits = re.sub(r'\D', '', text)
    return int(digits[0:2]) * 3600 + int(digits[2:4]) * 60 + int(digits[4:6])


def clock(value):
    return '%02d:%02d:%02d' % (value // 3600 % 24, value // 60 % 60, value % 60)


def is_idle(symbol):
    return any(symbol.startswith(word.strip()) for word in IDLE)


def is_entry_point(symbol):
    """Frames that say what the page asked the engine to do (DOM API bindings and the big phases)."""
    if 'WebCore::js' in symbol or 'WebCore::setJS' in symbol:
        return True
    return any(word in symbol for words in KEYS.values() for word in words)


def read_sample(path):
    """(interval_ms, [(thread_name, total, [(depth, count, symbol)])]) of one `sample` report."""
    opener = gzip.open if path.endswith('.gz') else open
    interval, threads = 1.0, []
    name, total, rows, on = None, 0, [], False
    with opener(path, 'rt', errors='replace') as handle:
        for line in handle:
            if not on:
                found = re.search(r'every (\d+) millisecond', line)
                if found:
                    interval = float(found.group(1))
                if line.startswith('Call graph:'):
                    on = True
                continue
            if line.startswith('Total number in stack') or line.startswith('Sort by top of stack'):
                break
            match = re.match(r'^(\D*?)(\d+) (.*)$', line.rstrip('\n'))
            if not match:
                continue
            prefix, count, rest = match.group(1), int(match.group(2)), match.group(3)
            if rest.startswith('Thread_'):
                if name is not None:
                    threads.append((name, total, rows))
                label = re.sub(r'^Thread_\w+:?\s*', '', rest).strip()
                label = re.sub(r'DispatchQueue_\d+: ', '', label)
                name, total, rows = (label or 'unnamed'), count, []
            else:
                symbol = re.sub(r'\s+\+ [\d,]+\s+\[0x[0-9a-f,]+\].*$', '', rest)
                symbol = re.sub(r'\s+\[0x[0-9a-f,]+\].*$', '', symbol)
                rows.append((len(prefix), count, symbol))
    if name is not None:
        threads.append((name, total, rows))
    return interval, threads


def own_counts(rows):
    """[own samples] per row: samples that stopped in this frame itself."""
    own = []
    for index, (depth, count, _) in enumerate(rows):
        child_sum = 0
        for later_depth, later_count, _ in rows[index + 1:]:
            if later_depth <= depth:
                break
            if later_depth == depth + 2:
                child_sum += later_count
        own.append(max(count - child_sum, 0))
    return own


def busy_and_self(rows, total, is_main=False):
    """(busy samples, {symbol: own samples}) for one thread.

    A wait counts as idle, except on a main thread outside the run loop's own
    wait: there the thread is stuck inside work (a synchronous call to another
    process, a lock) and cannot take input, so it counts as busy.
    """
    idle, selfs, stack = 0, collections.Counter(), []
    for (depth, count, symbol), own in zip(rows, own_counts(rows)):
        while stack and stack[-1][0] >= depth:
            stack.pop()
        stack.append((depth, symbol))
        if own <= 0:
            continue
        if not is_idle(symbol):
            selfs[short(symbol)] += own
            continue
        waiting_for_work = any('__CFRunLoopServiceMachPort' in name or 'nextEventMatchingMask' in name
                               for _, name in stack)
        if not is_main or waiting_for_work or len(stack) <= 3:
            idle += own
            continue
        caller = next((name for _, name in reversed(stack[:-1])
                       if '(in libsystem_' not in name and '(in libdispatch' not in name and 'mach_msg' not in name), symbol)
        selfs['STUCK WAITING in ' + short(caller, 70)] += own
    return max(total - idle, 0), selfs


def short(symbol, width=96):
    text = re.sub(r'\s+\(in ([^)]*)\)', r' [\1]', symbol)
    text = re.sub(r'\((?:[^()]|\([^()]*\))*\)', '()', text)
    return text[:width]


def keyword_samples(rows):
    out = collections.Counter()
    for key, words in KEYS.items():
        skip_below = None
        for depth, count, symbol in rows:
            if skip_below is not None and depth > skip_below:
                continue
            skip_below = None
            if any(word in symbol for word in words):
                out[key] += count
                skip_below = depth
    return out


def entry_samples(rows):
    """Inclusive samples per engine entry point, outermost occurrence only."""
    out = collections.Counter()
    stack = []
    for depth, count, symbol in rows:
        while stack and stack[-1][0] >= depth:
            stack.pop()
        if is_entry_point(symbol):
            label = short(symbol, 80)
            if not any(name == label for _, name in stack):
                out[label] += count
            stack.append((depth, label))
    return out


def tree(rows, busy, floor=0.05, limit=60):
    """The hot paths of one thread, with straight runs of frames collapsed to their last frame."""
    if busy <= 0:
        return []
    lines, shown_depths = [], []
    for index, (depth, count, symbol) in enumerate(rows):
        if count < busy * floor or is_idle(symbol):
            continue
        if '__CFRunLoopServiceMachPort' in symbol or symbol.startswith('mach_msg'):
            continue
        biggest_child = 0
        for later_depth, later_count, later_symbol in rows[index + 1:]:
            if later_depth <= depth:
                break
            if later_depth == depth + 2 and not is_idle(later_symbol):
                biggest_child = max(biggest_child, later_count)
        straight = biggest_child >= count * 0.97
        if straight and not is_entry_point(symbol):
            continue
        if any(symbol.startswith(word) or word in symbol[:40] for word in BORING) and straight:
            continue
        while shown_depths and shown_depths[-1] >= depth:
            shown_depths.pop()
        lines.append('%s%d %s' % ('  ' * min(len(shown_depths), 24), count, short(symbol, 110)))
        shown_depths.append(depth)
        if len(lines) >= limit:
            lines.append('  (cut at %d lines)' % limit)
            break
    return lines


def section(title):
    print('\n===== %s =====' % title)


def stats(values):
    if not values:
        return 'n=0'
    ordered = sorted(values)
    pick = lambda share: ordered[min(len(ordered) - 1, int(len(ordered) * share))]
    return 'n=%d mean=%.0f%% p50=%.0f%% p90=%.0f%% max=%.0f%%' % (
        len(ordered), sum(ordered) / len(ordered), pick(0.5), pick(0.9), ordered[-1])


def load_user(folder):
    """{second of day: (front app, seconds since last input)}"""
    out = {}
    path = os.path.join(folder, 'user.txt')
    if not os.path.exists(path):
        return out
    text = open(path, errors='replace').read()
    for record in re.split(r'(?m)^(?=\d\d:\d\d:\d\d front=)', text):
        head = re.match(r'(\d\d:\d\d:\d\d) front=(?:"([^"\n]*)"|(\S*))', record)
        if not head:
            continue
        idle = re.search(r'idle=([\d.]+)s', record)
        app = head.group(2) if head.group(2) is not None else (head.group(3) or '')
        out[to_seconds(head.group(1))] = (app.strip(), float(idle.group(1)) if idle else 9e9)
    return out


def runs(seconds_set):
    out, start, last = [], None, None
    for value in sorted(seconds_set):
        if start is None:
            start = last = value
        elif value - last <= 2:
            last = value
        else:
            out.append((start, last))
            start = last = value
    if start is not None:
        out.append((start, last))
    return out


def number(text):
    text = text.rstrip('+-')
    scale = {'K': 1e3, 'M': 1e6, 'G': 1e9, 'B': 1}.get(text[-1:], 1)
    return float(text.rstrip('KMGB')) * scale


class Recording(object):
    def __init__(self, folder, start, end, windows):
        self.folder = folder
        self.user = load_user(folder)
        self.start, self.end = start, end
        self.in_use = set(second for second, (app, idle) in self.user.items() if app == 'Kore' and idle < 3)
        for low, high in windows:
            self.in_use.update(range(low, high + 1))
        self.in_use = set(second for second in self.in_use if self.inside(second))
        self.web = self.sample_files('web')
        self.native = self.sample_files('main')

    def inside(self, second):
        return (self.start is None or second >= self.start) and (self.end is None or second <= self.end)

    def sample_files(self, kind):
        out = []
        for path in sorted(glob.glob(os.path.join(self.folder, kind + '-*.txt*'))):
            stamp = os.path.basename(path).split('-')[1][:6]
            if stamp.isdigit() and self.inside(to_seconds(stamp)):
                out.append((to_seconds(stamp), path))
        return out

    def used(self, second, length=5):
        return sum(1 for offset in range(length) if second + offset in self.in_use) >= 2


def report_when(rec):
    section('recording')
    seconds = sorted(rec.user)
    print('folder: %s' % rec.folder)
    if seconds:
        print('user activity log: %s to %s (%d s)' % (clock(seconds[0]), clock(seconds[-1]), len(seconds)))
    print('web samples: %d   native samples: %d   window: %s to %s' % (
        len(rec.web), len(rec.native), clock(rec.start) if rec.start is not None else 'start',
        clock(rec.end) if rec.end is not None else 'end'))
    fronts = collections.Counter(app for second, (app, idle) in rec.user.items() if rec.inside(second))
    print('front app, seconds: ' + ', '.join('%s=%d' % pair for pair in fronts.most_common(8)))
    active = sum(1 for second, (app, idle) in rec.user.items() if rec.inside(second) and idle < 3)
    print('seconds with input in the last 3 s: %d;  of those with Kore in front ("in use"): %d' % (active, len(rec.in_use)))
    spans = [(low, high) for low, high in runs(rec.in_use) if high - low >= 2]
    print('in-use runs: ' + (', '.join('%s-%s' % (clock(low), clock(high)) for low, high in spans[:40]) or 'none'))


def collect(rec, files, main_only):
    """Per sample file: (second, used, {thread: (total, busy, selfs, rows)}, interval)."""
    out = []
    for second, path in files:
        try:
            interval, threads = read_sample(path)
        except Exception as error:
            print('(could not read %s: %r)' % (os.path.basename(path), error))
            continue
        per_thread = {}
        for name, total, rows in threads:
            if total == 0:
                continue
            is_main = 'main-thread' in name
            busy, selfs = busy_and_self(rows, total, is_main)
            keep_rows = rows if (is_main or not main_only) else None
            per_thread.setdefault(name, []).append((total, busy, selfs, keep_rows))
        out.append((second, rec.used(second), per_thread, interval))
    return out


def main_thread(per_thread):
    for name, entries in per_thread.items():
        if 'main-thread' in name:
            return entries[0]
    return None


def report_group(title, group, trees):
    """One block of the report for a set of web samples (in use, or not in use)."""
    section('%s: web main thread' % title)
    shares, key_total, sample_total, selfs_total, entries_total = [], collections.Counter(), 0, collections.Counter(), collections.Counter()
    lines, interval = [], 4.0
    for second, _, per_thread, interval in group:
        main = main_thread(per_thread)
        if main is None:
            continue
        total, busy, selfs, rows = main
        share = 100.0 * busy / total
        shares.append(share)
        keys = keyword_samples(rows)
        key_total.update(keys)
        entries_total.update(entry_samples(rows))
        selfs_total.update(selfs)
        sample_total += total
        tags = ' '.join('%s=%.0f' % (key, 100.0 * value / total) for key, value in keys.items() if value >= total * 0.03)
        lines.append((share, '%s busy=%.0f%% %s' % (clock(second), share, tags)))
    print('busy share per 5 s sample: ' + stats(shares))
    if not shares:
        return
    print('samples at 50%% busy or more: %d;  at 90%% or more: %d' % (
        sum(1 for share in shares if share >= 50), sum(1 for share in shares if share >= 90)))
    print('of all main-thread samples: ' + ' '.join(
        '%s=%.1f%%' % (key, 100.0 * value / sample_total) for key, value in key_total.items() if value))
    keep = sorted(lines, reverse=True)[:45]
    floor = keep[-1][0] if keep else 0
    print('-- the %d busiest samples, in time order (time, busy, what, %% of the sample) --' % len(keep))
    for share, text in lines:
        if share >= floor and share >= 3:
            print(text)
    seconds_sampled = sample_total * interval / 1000.0
    section('%s: what the page asked the engine for (ms per second sampled, inclusive)' % title)
    for label, count in entries_total.most_common(26):
        if count * interval / seconds_sampled >= 1.0:
            print('%7.1f  %s' % (count * interval / seconds_sampled, label))
    section('%s: where the main thread itself was (ms per second sampled, own time)' % title)
    for label, count in selfs_total.most_common(22):
        if count * interval / seconds_sampled >= 0.5:
            print('%7.1f  %s' % (count * interval / seconds_sampled, label))
    section('%s: other threads of the web process, busy mean%% / max%%' % title)
    others = collections.defaultdict(list)
    for _, _, per_thread, _ in group:
        for name, entries in per_thread.items():
            if 'main-thread' in name:
                continue
            total = sum(entry[0] for entry in entries)
            busy = sum(entry[1] for entry in entries)
            others[re.sub(r'\d+', 'N', name)].append(100.0 * busy / max(total, 1))
    for name, values in sorted(others.items(), key=lambda item: -sum(item[1]))[:10]:
        if max(values) >= 3:
            print('%5.1f / %5.1f  n=%d  %s' % (sum(values) / len(values), max(values), len(values), name))
    busiest = sorted(group, key=lambda item: -(100.0 * main_thread(item[2])[1] / main_thread(item[2])[0]) if main_thread(item[2]) else 0)
    for second, _, per_thread, _ in busiest[:trees]:
        main = main_thread(per_thread)
        if main is None or main[1] < main[0] * 0.08:
            break
        section('%s: hot paths of the web main thread at %s (busy %.0f%%, counts are samples of %d)' % (
            title, clock(second), 100.0 * main[1] / main[0], main[0]))
        print('\n'.join(tree(main[3], main[1])))


def report_native(title, group):
    section('%s: kore-open (native) threads, busy mean%% / max%%, then own frames in ms per second sampled' % title)
    shares, selfs, totals = collections.defaultdict(list), collections.defaultdict(collections.Counter), collections.Counter()
    interval = 5.0
    for _, _, per_thread, interval in group:
        for name, entries in per_thread.items():
            key = re.sub(r'\d+', 'N', name)
            total = sum(entry[0] for entry in entries)
            busy = sum(entry[1] for entry in entries)
            shares[key].append(100.0 * busy / max(total, 1) * len(entries))
            totals[key] += total / max(len(entries), 1)
            for entry in entries:
                selfs[key].update(entry[2])
    for name, values in sorted(shares.items(), key=lambda item: -sum(item[1]))[:9]:
        if max(values) < 3:
            continue
        print('%5.1f / %5.1f  n=%d  %s' % (sum(values) / len(values), max(values), len(values), name))
        seconds_sampled = max(totals[name] * interval / 1000.0, 0.001)
        for label, count in selfs[name].most_common(6):
            if count * interval / seconds_sampled >= 0.5:
                print('        %7.1f  %s' % (count * interval / seconds_sampled, label))


def report_native_trees(title, group, trees):
    ranked = []
    for second, _, per_thread, _ in group:
        main = main_thread(per_thread)
        if main is not None and main[3] is not None:
            ranked.append((100.0 * main[1] / main[0], second, main))
    for share, second, main in sorted(ranked, key=lambda item: -item[0])[:trees]:
        if share < 8:
            break
        section('%s: hot paths of the kore-open main thread at %s (busy %.0f%%)' % (title, clock(second), share))
        print('\n'.join(tree(main[3], main[1], limit=40)))


def report_cpu(rec):
    section('CPU %, mean / max, in use vs not: kore-open, WebContent, GPU process, WindowServer')
    roles = {}
    path = os.path.join(rec.folder, 'webkit-procs.txt')
    if os.path.exists(path):
        for line in open(path, errors='replace'):
            parts = line.split()
            if len(parts) >= 6:
                roles[parts[0]] = parts[5].replace('com.apple.WebKit.', '')
    series = {True: collections.defaultdict(list), False: collections.defaultdict(list)}
    for path in sorted(glob.glob(os.path.join(rec.folder, 'top-*.txt'))):
        second, block = None, 0
        for line in open(path, errors='replace'):
            match = re.match(r'^\d{4}/\d\d/\d\d (\d\d:\d\d:\d\d)', line)
            if match:
                second, block = to_seconds(match.group(1)), block + 1
                continue
            parts = line.split()
            if block < 2 or second is None or len(parts) < 3 or not parts[0].isdigit() or not rec.inside(second):
                continue
            role = parts[1] if parts[1] in ('kore-open', 'WindowServer') else roles.get(parts[0])
            if role:
                try:
                    series[second in rec.in_use][role].append(float(parts[2]))
                except ValueError:
                    pass
    for used in (True, False):
        cells = []
        for role in ('kore-open', 'WebContent', 'GPU', 'WindowServer'):
            values = series[used].get(role) or []
            cells.append('%s %.0f/%.0f (n=%d)' % (role, sum(values) / max(len(values), 1), max(values or [0]), len(values)))
        print(('in use:     ' if used else 'not in use: ') + '  '.join(cells))
    path = os.path.join(rec.folder, 'gpu.txt')
    if os.path.exists(path):
        device = {True: [], False: []}
        for line in open(path, errors='replace'):
            match = re.match(r'^(\d\d:\d\d:\d\d) .*?Device Utilization %"=(\d+)', line)
            if match and rec.inside(to_seconds(match.group(1))):
                device[to_seconds(match.group(1)) in rec.in_use].append(float(match.group(2)))
        for used in (True, False):
            values = device[used]
            print('GPU device utilization %s: mean %.0f%% max %.0f%% (n=%d)' % (
                'in use' if used else 'not in use', sum(values) / max(len(values), 1), max(values or [0]), len(values)))


def report_paging(rec):
    path = os.path.join(rec.folder, 'vmstat.txt')
    if not os.path.exists(path) or not rec.user:
        return
    section('paging, MB per minute: decompressed / compressed / page-ins / swap-ins / swap-outs, and least free MB')
    rows = []
    for line in open(path, errors='replace'):
        parts = line.split()
        if len(parts) == 22 and re.match(r'^[\d.]+[KMG]?$', parts[0]):
            try:
                rows.append([number(part) for part in parts])
            except ValueError:
                pass
    rows = rows[1:]
    first = min(rec.user)
    page = 16384 / 1e6
    buckets = collections.OrderedDict()
    used_sum, used_seconds, idle_sum, idle_seconds = 0.0, 0, 0.0, 0
    for index, row in enumerate(rows):
        second = first + index
        if not rec.inside(second):
            continue
        entry = buckets.setdefault(clock(second)[:5], [0.0, 0.0, 0.0, 0.0, 0.0, 9e9])
        for slot, column in enumerate((16, 17, 18, 20, 21)):
            entry[slot] += row[column] * page
        entry[5] = min(entry[5], row[0] * page)
        if second in rec.in_use:
            used_sum += (row[16] + row[18] + row[20]) * page
            used_seconds += 1
        else:
            idle_sum += (row[16] + row[18] + row[20]) * page
            idle_seconds += 1
    keys = list(buckets)
    step = max(1, len(keys) // 40)
    for index in range(0, len(keys), step):
        merged = [0.0, 0.0, 0.0, 0.0, 0.0, 9e9]
        for key in keys[index:index + step]:
            for slot in range(5):
                merged[slot] += buckets[key][slot]
            merged[5] = min(merged[5], buckets[key][5])
        print('%s (%d min): %7.0f %7.0f %7.0f %7.0f %7.0f   free %5.0f' % tuple([keys[index], step] + [value / step for value in merged[:5]] + [merged[5]]))
    print('brought back into memory (decompress + page-in + swap-in): %.1f MB/s in use (%d s), %.1f MB/s otherwise (%d s)' % (
        used_sum / max(used_seconds, 1), used_seconds, idle_sum / max(idle_seconds, 1), idle_seconds))


def report_hogs(rec):
    section('programs most often among the top CPU users (times seen, mean % when seen)')
    seen = collections.defaultdict(list)
    for path in glob.glob(os.path.join(rec.folder, 'hogs-*.txt')):
        stamp = os.path.basename(path)[5:11]
        if stamp.isdigit() and not rec.inside(to_seconds(stamp)):
            continue
        for line in open(path, errors='replace'):
            match = re.match(r'\s*([\d.]+)%\s+\d+MB\s+(.*)$', line)
            if match and float(match.group(1)) >= 5:
                seen[match.group(2).strip()].append(float(match.group(1)))
    for name, values in sorted(seen.items(), key=lambda item: -sum(item[1]))[:14]:
        print('%4d  %6.1f%%  %s' % (len(values), sum(values) / len(values), name))


def main(argv):
    if not argv:
        print(__doc__)
        return 2
    folder, start, end, windows, trees = argv[0], None, None, [], 4
    index = 1
    while index < len(argv):
        flag, value = argv[index], argv[index + 1] if index + 1 < len(argv) else ''
        if flag == '--from':
            start = to_seconds(value)
        elif flag == '--to':
            end = to_seconds(value)
        elif flag == '--window':
            low, high = value.split('-')
            windows.append((to_seconds(low), to_seconds(high)))
        elif flag == '--trees':
            trees = int(value)
        index += 2
    rec = Recording(folder, start, end, windows)
    steps = [lambda: report_when(rec)]
    web = collect(rec, rec.web, main_only=True)
    native = collect(rec, rec.native, main_only=False)
    used_web = [item for item in web if item[1]]
    idle_web = [item for item in web if not item[1]]
    used_native = [item for item in native if item[1]]
    idle_native = [item for item in native if not item[1]]
    if used_web:
        steps.append(lambda: report_group('IN USE', used_web, trees))
        steps.append(lambda: report_native('IN USE', used_native))
        steps.append(lambda: report_native_trees('IN USE', used_native, 2))
    steps.append(lambda: report_group('NOT IN USE', idle_web, max(trees - 1, 1)))
    steps.append(lambda: report_native('NOT IN USE', idle_native))
    steps.append(lambda: report_native_trees('NOT IN USE', idle_native, 1))
    steps.extend([lambda: report_cpu(rec), lambda: report_paging(rec), lambda: report_hogs(rec)])
    for step in steps:
        try:
            step()
        except Exception as error:  # each part stands alone
            print('(a report part failed: %r)' % (error,))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))

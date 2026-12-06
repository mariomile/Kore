#!/usr/bin/env python3
"""Read-only picture of this Mac's memory and of the running Kore app. Compact text.

usage: state.py [--log-minutes N] [--pressure-minutes N] [--vault PATH]

It runs ps, top, vmmap, log show and sqlite3 (read-only). It changes nothing.
"""
import collections
import ctypes
import glob
import os
import re
import subprocess
import sys
import time


def run(args, timeout=60):
    try:
        done = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
        return done.stdout.decode('utf-8', 'replace')
    except Exception as error:
        return '(%s failed: %r)\n' % (args[0], error)


def section(title):
    print('\n===== %s =====' % title)


def number(text):
    text = text.rstrip('+-')
    scale = {'K': 1e3, 'M': 1e6, 'G': 1e9, 'T': 1e12, 'B': 1}.get(text[-1:], 1)
    return float(text.rstrip('KMGTB') or 0) * scale


def responsible_lookup():
    try:
        lib = ctypes.CDLL('/usr/lib/libSystem.B.dylib')
        function = lib.responsibility_get_pid_responsible_for_pid
        function.restype = ctypes.c_int
        return lambda pid: function(int(pid))
    except Exception:
        return lambda pid: -1


def app_name(path):
    found = re.search(r'/([^/]+)\.app/', path)
    if found:
        return found.group(1)
    return path.rsplit('/', 1)[-1]


def processes():
    """{pid: dict(ppid, rss_mb, comm)}"""
    out = {}
    for line in run(['ps', '-Ao', 'pid=,ppid=,rss=,comm=']).splitlines():
        parts = line.split(None, 3)
        if len(parts) == 4 and parts[0].isdigit():
            out[parts[0]] = {'ppid': parts[1], 'rss': float(parts[2]) / 1024.0, 'comm': parts[3]}
    return out


def footprints():
    """{pid: (footprint MB, compressed MB)} from top's MEM and CMPRS columns."""
    out = {}
    text = run(['top', '-l', '1', '-n', '8000', '-stats', 'pid,mem,cmprs'])
    with_compressed = 'CMPRS' in text
    if not with_compressed:
        text = run(['top', '-l', '1', '-n', '8000', '-stats', 'pid,mem'])
    for line in text.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[0].isdigit():
            try:
                out[parts[0]] = (number(parts[1]) / 1e6, number(parts[2]) / 1e6 if with_compressed and len(parts) > 2 else 0.0)
            except ValueError:
                pass
    return out, text


def report_system():
    section('system memory now')
    print(time.strftime('%Y-%m-%d %H:%M:%S %Z'))
    print(run(['sysctl', 'vm.swapusage', 'kern.memorystatus_vm_pressure_level']).strip())
    for line in run(['top', '-l', '1', '-n', '0']).splitlines():
        if line.startswith(('Processes', 'Load Avg', 'CPU usage', 'PhysMem')):
            print(line.strip())
    print(run(['memory_pressure']).strip().splitlines()[-1:])
    print(' '.join(run(['pmset', '-g', 'batt']).split()[:14]))
    booted = run(['xcrun', 'simctl', 'list', 'devices', 'booted'], timeout=30)
    print('booted simulators: %d' % booted.count('(Booted)'))


def report_memory(table, sizes):
    section('memory by app (footprint GB, of which compressed GB, processes), helpers counted with their app')
    responsible = responsible_lookup()
    sims = set(pid for pid, row in table.items() if row['comm'].endswith('launchd_sim'))
    by_app, by_program = collections.defaultdict(lambda: [0.0, 0.0, 0]), collections.defaultdict(lambda: [0.0, 0.0, 0])
    total = [0.0, 0.0]
    for pid, row in table.items():
        size, compressed = sizes.get(pid, (0.0, 0.0))
        total[0] += size
        total[1] += compressed
        owner = responsible(pid)
        if row['ppid'] in sims or pid in sims or 'CoreSimulator' in row['comm']:
            name = 'iOS Simulators'
        elif str(owner) in table and owner > 1:
            name = app_name(table[str(owner)]['comm'])
        else:
            name = app_name(row['comm'])
        for bucket, key in ((by_app, name), (by_program, app_name(row['comm']) + ' / ' + row['comm'].rsplit('/', 1)[-1][:28])):
            bucket[key][0] += size
            bucket[key][1] += compressed
            bucket[key][2] += 1
    print('all processes: %.1f GB footprint, %.1f GB of it compressed, %d processes' % (total[0] / 1e3, total[1] / 1e3, len(table)))
    for name, (size, compressed, count) in sorted(by_app.items(), key=lambda item: -item[1][0])[:18]:
        print('%6.2f %6.2f %4d  %s' % (size / 1e3, compressed / 1e3, count, name[:40]))
    section('memory by program (footprint GB, compressed GB, processes)')
    for name, (size, compressed, count) in sorted(by_program.items(), key=lambda item: -item[1][0])[:14]:
        print('%6.2f %6.2f %4d  %s' % (size / 1e3, compressed / 1e3, count, name[:60]))


def kore_pids(table):
    responsible = responsible_lookup()
    main = None
    for pid, row in table.items():
        if row['comm'].endswith('/kore-open') and '/Applications/Kore.app/' in row['comm']:
            main = pid
    if main is None:
        for pid, row in table.items():
            if row['comm'].endswith('/kore-open'):
                main = pid
    helpers = {}
    if main is not None:
        for pid, row in table.items():
            if 'com.apple.WebKit' in row['comm'] and responsible(pid) == int(main):
                helpers[pid] = row['comm'].rsplit('.', 1)[-1]
    return main, helpers


def report_vmmap(pid, label):
    text = run(['vmmap', '--summary', str(pid)], timeout=90)
    section('vmmap of %s (pid %s): regions with 8 MB or more dirty+swapped' % (label, pid))
    for line in text.splitlines():
        if line.startswith('Physical footprint'):
            print(line.strip())
    rows = []
    for line in text.splitlines():
        match = re.match(r'^(\S.*?)\s+((?:[\d.]+[KMGT]?\s+){7})(\d+)', line)
        if not match or match.group(1).startswith(('REGION TYPE', 'MALLOC ZONE', '=')):
            continue
        cells = match.group(2).split()
        try:
            values = [number(cell) / 1e6 for cell in cells]
        except ValueError:
            continue
        rows.append((values[2] + values[3], match.group(1).strip(), values))
    if not rows:
        print(text[:600])
        return
    print('%-34s %8s %8s %8s %8s' % ('region', 'virtual', 'resident', 'dirty', 'swapped'))
    seen = set()
    for weight, name, values in sorted(rows, reverse=True):
        if (weight >= 8 or name == 'TOTAL') and name not in seen:
            seen.add(name)
            print('%-34s %8.0f %8.0f %8.0f %8.0f' % (name[:34], values[0], values[1], values[2], values[3]))


def report_kore(table, sizes, top_text):
    section('Kore processes (role, pid, resident MB, footprint MB, compressed MB, started)')
    main, helpers = kore_pids(table)
    if main is None:
        print('Kore is not running')
        return None, {}
    for pid, role in [(main, 'app')] + sorted(helpers.items()):
        started = run(['ps', '-o', 'lstart=,etime=,time=', '-p', pid]).strip()
        size, compressed = sizes.get(pid, (0.0, 0.0))
        print('%-11s %6s %7.0f %7.0f %7.0f  %s' % (role, pid, table[pid]['rss'], size, compressed, started))
    others = [(pid, row) for pid, row in table.items() if '/Kore.app/Contents/MacOS/kore' in row['comm'] and pid != main]
    print('kore CLI / MCP processes: %d' % len(others))
    for pid, role in sorted(helpers.items()):
        if role == 'WebContent':
            report_vmmap(pid, 'Kore web process')
    report_vmmap(main, 'kore-open')
    return main, helpers


def report_pressure(main, minutes):
    section('WebKit memory pressure events seen by Kore, last %d min (level 2 = critical, 1 = warning)' % minutes)
    text = run(['log', 'show', '--last', '%dm' % minutes, '--style', 'compact', '--predicate',
                'process == "kore-open" AND subsystem == "com.apple.WebKit" AND category == "MemoryPressure"'], timeout=170)
    buckets, relief, events = collections.OrderedDict(), [], 0
    for line in text.splitlines():
        stamp = re.match(r'^\d{4}-\d\d-\d\d (\d\d:\d)\d:\d\d', line)
        if not stamp:
            continue
        key = stamp.group(1) + '0'
        entry = buckets.setdefault(key, collections.Counter())
        level = re.search(r'Received memory pressure event: (\d)', line)
        if level:
            events += 1
            entry[('web ' if 'WebContent[' in line else 'app ') + 'level ' + level.group(1)] += 1
        found = re.search(r'(WebContent\[\d+\] )?Memory pressure relief: Total: res = (\d+)/(\d+)/(-?\d+), res\+swap = (\d+)/(\d+)/(-?\d+)', line)
        if found and found.group(1):
            relief.append('%s web resident %.0f -> %.0f MB, resident+swap %.0f -> %.0f MB' % (
                line[11:19], int(found.group(2)) / 1e6, int(found.group(3)) / 1e6, int(found.group(5)) / 1e6, int(found.group(6)) / 1e6))
    print('events: %d' % events)
    for key, entry in buckets.items():
        if entry:
            print('%s  %s' % (key, '  '.join('%s x%d' % pair for pair in sorted(entry.items()))))
    for line in relief[-14:]:
        print(line)
    if not buckets:
        print(text[:400])


def report_log(minutes):
    folder = os.path.expanduser('~/Library/Logs/app.kore.desktop')
    logs = sorted(glob.glob(os.path.join(folder, 'kore.*.log')), key=os.path.getmtime)
    if not logs:
        print('no Kore log found')
        return
    path = logs[-1]
    section('Kore log %s (%.1f MB), its clock is UTC when lines end in Z' % (os.path.basename(path), os.path.getsize(path) / 1e6))
    per_minute = collections.OrderedDict()
    others, groups, levels, sessions, last_seen = [], collections.Counter(), collections.Counter(), [], None
    with open(path, errors='replace') as handle:
        for line in handle:
            match = re.match(r'^(\d{4}-\d\d-\d\dT(\d\d):(\d\d):(\d\d)\S*)\s+(\w+)\s+(.*)$', line.rstrip('\n'))
            if not match:
                continue
            second = int(match.group(2)) * 3600 + int(match.group(3)) * 60 + int(match.group(4))
            if last_seen is None or second - last_seen > 600 or second < last_seen:
                sessions.append(line.rstrip('\n')[:200])
            last_seen = second
            minute = match.group(2) + ':' + match.group(3)
            entry = per_minute.setdefault(minute, [0, 0])
            llama = 'llama' in line
            entry[0 if llama else 1] += 1
            levels[match.group(5) + (' llama.cpp' if llama else '')] += 1
            if not llama:
                others.append(line.rstrip('\n'))
                text = re.sub(r'\d+', 'N', match.group(6))
                text = re.sub(r'/[^ :"\']+', '/PATH', text)
                groups[match.group(5) + ' ' + text[:150]] += 1
    print('lines by level: ' + ', '.join('%s=%d' % pair for pair in levels.most_common(8)))
    print('-- first line after each quiet gap of 10 min or more (app starts show up here) --')
    for line in sessions[-12:]:
        print(line)
    keys = list(per_minute)[-minutes:]
    print('-- lines per minute, last %d minutes with any line: minute llama.cpp/other --' % len(keys))
    for index in range(0, len(keys), 8):
        print('  '.join('%s %d/%d' % (key, per_minute[key][0], per_minute[key][1]) for key in keys[index:index + 8]))
    print('-- other lines grouped (count, level, text with numbers and paths blanked), top 28 --')
    for text, count in groups.most_common(28):
        print('%6d  %s' % (count, text))
    print('-- last 30 other lines --')
    for line in others[-30:]:
        print(line[:230])


def report_index(vault):
    section('vault index')
    folder = os.path.join(vault, '.kore')
    for name in ('index.sqlite', 'index.sqlite-wal', 'index.sqlite-shm'):
        path = os.path.join(folder, name)
        if os.path.exists(path):
            print('%-18s %8.1f MB  changed %s' % (name, os.path.getsize(path) / 1e6, time.strftime('%H:%M:%S', time.localtime(os.path.getmtime(path)))))
    database = os.path.join(folder, 'index.sqlite')
    queries = [
        ('notes', "select kind, count(*) from notes group by 1"),
        ('embedding chunks by model', "select model_id, count(*), count(distinct note_path) from embedding_chunks group by 1"),
        ('notes with no chunk', "select count(*) from notes where kind != 'template' and path not in (select note_path from embedding_chunks)"),
        ('largest notes by chunk count', "select count(*), note_path from embedding_chunks group by 2 order by 1 desc limit 8"),
        ('chunk text MB', "select round(sum(length(text))/1e6, 1) from embedding_chunks"),
    ]
    for label, query in queries:
        print('-- %s --' % label)
        print(run(['sqlite3', '-readonly', database, query], timeout=60).strip()[:900])


def main(argv):
    options = {'--log-minutes': 150, '--pressure-minutes': 0, '--vault': os.path.expanduser('~/Vaults/marioverse.ai')}
    index = 0
    while index + 1 < len(argv):
        if argv[index] in options:
            options[argv[index]] = argv[index + 1] if argv[index] == '--vault' else int(argv[index + 1])
        index += 2
    table = processes()
    sizes, top_text = footprints()
    main_pid = [None]

    def kore():
        main_pid[0], _ = report_kore(table, sizes, top_text)

    steps = [report_system, lambda: report_memory(table, sizes), kore,
             lambda: report_log(options['--log-minutes']), lambda: report_index(options['--vault'])]
    if options['--pressure-minutes']:
        steps.append(lambda: report_pressure(main_pid[0], options['--pressure-minutes']))
    for step in steps:
        try:
            step()
        except Exception as error:  # each part stands alone
            print('(a report part failed: %r)' % (error,))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))

#!/usr/bin/env python3
"""Sums an `xctrace export` time-profile table into where the main thread's
time went: the heaviest functions by inclusive and by self time.

    python3 time-profile.py tp.xml "Kore Native" [top] [focus,focus]

With focus names, it also prints who calls each one: the four frames above
it and what it calls straight away, heaviest first.

xctrace writes each thread, backtrace and frame once with an `id` and refers
back to it with `ref`; both are followed here.
"""
import sys
import xml.etree.ElementTree as ET
from collections import Counter


def main(path, process, top, focus):
    seen = {}  # id -> element, for refs
    frames_of = {}  # backtrace id -> [frame names], leaf first
    inclusive, own = Counter(), Counter()
    labels = Counter()
    missing = Counter()  # rows of the main thread with no backtrace, by their columns
    callers = {f: Counter() for f in focus}
    callees = {f: Counter() for f in focus}
    total = 0
    for _, el in ET.iterparse(path, events=("end",)):
        if el.get("id"):
            seen[el.get("id")] = el
        if el.tag != "row":
            continue
        thread = el.find("thread")
        if thread is not None and thread.get("ref"):
            thread = seen.get(thread.get("ref"))
        label = (thread.get("fmt") or "") if thread is not None else ""
        if thread is not None and not label:
            # Newer exports spell the thread out in children, not in `fmt`.
            label = " ".join(filter(None, [c.get("fmt") for c in thread.iter()]))
        labels[label] += 1
        if process not in label or "Main Thread" not in label:
            continue
        weight = el.find("weight")
        if weight is not None and weight.get("ref"):
            weight = seen.get(weight.get("ref"))
        ns = int(weight.text) if weight is not None and weight.text else 1_000_000
        trace = next((c for c in el if c.tag in ("backtrace", "tagged-backtrace", "kperf-bt")), None)
        if trace is not None and trace.get("ref"):
            trace = seen.get(trace.get("ref"), trace)
        if trace is not None and trace.tag != "backtrace":
            inner = trace.find("backtrace")
            if inner is not None and inner.get("ref"):
                inner = seen.get(inner.get("ref"), inner)
            trace = inner if inner is not None else trace
        if trace is None:
            if not missing:
                print("[time-profile] a row without a backtrace:", ET.tostring(el)[:1500])
            missing[",".join(c.tag for c in el)] += 1
            continue
        key = trace.get("id") or str(id(trace))
        names = frames_of.get(key)
        if names is None:
            names = []
            for frame in trace.iter("frame"):
                if frame.get("ref"):
                    frame = seen.get(frame.get("ref"), frame)
                names.append(frame.get("name") or frame.get("addr") or "?")
            frames_of[key] = names
        total += ns
        if names:
            own[names[0]] += ns
        for name in set(names):
            inclusive[name] += ns
        for f in focus:
            at = next((i for i, n in enumerate(names) if f in n), None)
            if at is not None:
                callers[f][" < ".join(n[:70] for n in names[at + 1:at + 5])] += ns
                callees[f][names[at - 1][:110] if at > 0 else "(self)"] += ns
    ms = lambda v: v / 1e6
    for label, count in labels.most_common(8):
        print(f"[time-profile] thread {count} samples: {label[:160]}")
    for columns, count in missing.most_common(3):
        print(f"[time-profile] {count} rows without a backtrace: {columns}")
    print(f"[time-profile] main thread of {process}: {ms(total):.0f} ms sampled")
    for title, table in (("inclusive", inclusive), ("self", own)):
        for name, ns in table.most_common(top):
            print(f"[time-profile] {title} {ms(ns):8.1f} ms {100 * ns / max(total, 1):5.1f}%  {name[:160]}")
    for f, table in callers.items():
        for chain, ns in table.most_common(12):
            print(f"[time-profile] caller of {f}: {ms(ns):8.1f} ms  {chain}")
        for name, ns in callees[f].most_common(12):
            print(f"[time-profile] callee of {f}: {ms(ns):8.1f} ms  {name}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else 60,
         [f for f in (sys.argv[4] if len(sys.argv) > 4 else "").split(",") if f])

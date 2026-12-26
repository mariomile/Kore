import Foundation

/// The store's own costs on a large vault, for `scripts/perf-gate.sh`:
/// `korenative://bench?do=save`, `do=tick` and `do=burst`. Only with
/// `-KorePerfBench YES`, on the harness's copy of a vault; each puts back
/// what it changed.
@MainActor
enum StoreBench {
    static func run(_ name: String, store: VaultStore) async {
        MainThreadWatch.shared.reset()
        switch name {
        case "save":
            await save(store, "Projects/", 20, as: "note_save")
            await save(store, "Long/Long note 300", 1, as: "long_save")
        case "tick": await tick(store)
        case "burst": await burst(store)
        default: return
        }
        Perf.shared.record("\(name)_stall_max", ms: MainThreadWatch.shared.longest)
        print("[kore-native] bench_done \(name)")
    }

    /// `note_save`, and `long_save` for the 300 KB note: new first words, so
    /// the note's row changes and moves up, from the write to the frame after
    /// the list has them; `…_indexed`: until a search finds them. Then each
    /// text as it was.
    private static func save(_ store: VaultStore, _ prefix: String, _ count: Int, as name: String) async {
        let vault = store.vault, paths = store.notes.filter { $0.path.hasPrefix(prefix) }.suffix(count).map(\.path)
        guard paths.count == count else { return failed("no_note") }
        for path in paths {
            guard let first = try? store.vault.read(path), let body = first.range(of: "\n\n")?.upperBound else { return failed("no_body") }
            var text = first
            for round in 1...max(1, 20 / count) {
                let next = first.replacingCharacters(in: body..<body, with: "Edit \(round). "), base = text
                let start = DispatchTime.now()
                guard (try? await Task.detached(priority: .userInitiated, operation: { try vault.save(next, to: path, base: base) }).value) != nil else { return failed("save") }
                text = next
                store.didSave(path: path, text: next)
                repeat {
                    guard start.elapsed < 5_000 else { return failed("not_listed") }
                    await frame()
                } while store.note(at: path)?.preview.hasPrefix("Edit \(round).") != true
                Perf.shared.record(name, ms: start.elapsed)
                _ = await vault.index?.settled()
                Perf.shared.record("\(name)_indexed", ms: start.elapsed)
                await rest()
            }
            guard (try? vault.save(first, to: path, base: text)) != nil else { return failed("restore") }
            store.didSave(path: path, text: first)
            await rest()
        }
    }

    /// `task_tick`: a task ticked, until the frame after the open notes and
    /// the lists heard of it. An even count leaves it as it was.
    private static func tick(_ store: VaultStore) async {
        await store.loadTasks()
        guard let task = store.tasks?.first(where: { $0.notePath.hasPrefix("Projects/") }) else { return failed("no_task") }
        for _ in 1...20 {
            let start = DispatchTime.now()
            guard await store.toggle(task) else { return failed("tick") }
            await frame()
            Perf.shared.record("task_tick", ms: start.elapsed)
            await rest()
        }
    }

    /// `search_quiet`, then `search_burst`: the first answer to a search
    /// while 200 notes a sync wrote are read into the index and the list;
    /// `…_full`: the answer with those notes in it.
    private static func burst(_ store: VaultStore) async {
        let vault = store.vault, paths = store.notes.filter { $0.path.hasPrefix("Projects/") }.prefix(200).map(\.path)
        guard paths.count == 200 else { return failed("no_notes") }
        for _ in 1...20 { await search("search_quiet", store); await rest() }
        for round in 1...20 {
            await Task.detached(priority: .userInitiated) {
                for path in paths {
                    guard let text = try? vault.read(path) else { continue }
                    let line = "\nSynced.\n"
                    let next = round.isMultiple(of: 2) ? String(text.dropLast(line.count)) : text + line
                    try? next.write(to: vault.url(for: path), atomically: true, encoding: .utf8)
                }
            }.value
            let sync = Task { await store.notesChangedOnDisk(paths, removed: []) }
            // The sync's turn first: it tells the index before the search asks.
            for _ in 0..<10_000 where vault.index?.isBehind == false { await Task.yield() }
            guard vault.index?.isBehind == true else { return failed("no_burst") }
            await search("search_burst", store)
            await sync.value
            await rest()
        }
    }

    private static func search(_ name: String, _ store: VaultStore) async {
        let start = DispatchTime.now()
        var isAnswered = false
        await store.lookup("design") { _ in
            if !isAnswered { Perf.shared.record(name, ms: start.elapsed) }
            isAnswered = true
        }
        Perf.shared.record("\(name)_full", ms: start.elapsed)
    }

    private static func frame() async { await withCheckedContinuation { done in PerfBench.afterNextFrame { done.resume() } } }
    private static func rest() async { try? await Task.sleep(for: .milliseconds(150)) }
    private static func failed(_ reason: String) { print("[kore-native] bench_error \(reason)") }
}

private extension DispatchTime {
    /// Milliseconds since this moment.
    var elapsed: Double { Double(DispatchTime.now().uptimeNanoseconds - uptimeNanoseconds) / 1_000_000 }
}

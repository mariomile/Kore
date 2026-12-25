import SwiftUI

/// The memory's own files.
enum MemoryFiles {
    /// The month's log an agent's write is in; `day` starts with `yyyy-MM`.
    static func runLog(of day: String, in config: CyberBrainConfig) -> String { "\(config.systemPath)/runs/\(day.prefix(7)).md" }
}

/// Memory's Overview: what matters now, what is open, decided, waiting and
/// left out, and who wrote last. Every row opens the file it came from.
struct MemoryOverviewPage: View {
    let data: MemoryOverview
    let config: CyberBrainConfig
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            identity
            section("Now") {
                if let now = data.now {
                    MemoryRow(path: now.path) {
                        Text(now.body).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else { quiet("Nothing here yet.") }
            }
            section("Still open", data.openLoops.count) {
                if data.openLoops.isEmpty { quiet("Nothing is open.") }
                ForEach(data.openLoops, id: \.id) { loop in
                    let date = loop.resurface ?? loop.opened
                    line(loop.title, MemoryWords.waitsFor(loop), date: date, yours: loop.status == "waiting-user", path: data.loopsPath)
                }
                if data.closedLoops > 0 { quiet(MemoryWords.closed(data.closedLoops)) }
            }
            section("Decisions", data.decisions.count) {
                if data.decisions.isEmpty { quiet("No decisions yet.") }
                ForEach(data.decisions.prefix(20), id: \.path) { decision in
                    line(decision.title, decision.description, date: decision.date, path: decision.path)
                }
            }
            if !data.transit.isEmpty {
                section("Waiting to be filed", data.transit.count) {
                    ForEach(Array(data.transit.prefix(20).enumerated()), id: \.offset) { _, entry in
                        line(entry.text, MemoryWords.waiting(entry), date: entry.since, path: entry.path)
                    }
                }
            }
            if !data.exclusions.isEmpty {
                section("Never remembered", data.exclusions.count) {
                    ForEach(data.exclusions, id: \.topic) { exclusion in
                        line(exclusion.topic, exclusion.reason, date: exclusion.since, path: data.exclusionsPath)
                    }
                }
            }
            section("Latest writes") {
                if data.runs.isEmpty { quiet("No agent has written memory yet.") }
                ForEach(data.runs, id: \.key) { write($0) }
            }
            section("Health") { MemoryHealthCheck(root: store.vault.root) }
        }
    }

    /// USER.md and SOUL.md, where the vault has them.
    @ViewBuilder private var identity: some View {
        let files = [("Who you are", "Sym-user", "USER.md"), ("How agents behave", "Bot", "SOUL.md")]
            .map { (title: $0.0, icon: $0.1, file: $0.2, path: "\(config.systemPath)/identity/\($0.2)") }
            .filter { FileManager.default.fileExists(atPath: store.vault.url(for: $0.path).path) }
        if !files.isEmpty {
            HStack(spacing: MacTokens.space2) {
                ForEach(files, id: \.path) { file in
                    SettingsButton(title: file.title, icon: file.icon, kind: .soft) { session.go(.note(file.path)) }
                        .help(file.file)
                }
            }
            .padding(.horizontal, MacTokens.space3)
            .padding(.top, MacTokens.space2)
        }
    }

    /// One agent's write: what it did, then the notes it wrote.
    @ViewBuilder private func write(_ run: MemoryRun) -> some View {
        MemoryRow(path: MemoryFiles.runLog(of: run.at, in: config)) {
            words(run.summary, MemoryWords.writer(run), lines: 2)
            Text(MemoryWords.moment(run.at)).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).fixedSize()
                .help([run.at, run.commit.map { String($0.prefix(7)) }].compactMap(\.self).joined(separator: ", "))
        }
        ForEach(run.writes, id: \.path) { written in
            MemoryRow(path: written.path, height: MacTokens.rowSingle) {
                KoreIcon(name: "Note", size: 14).foregroundStyle(MacTokens.textSecondary)
                Text(MemoryText.stem(written.path)).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
    }

    private func section<C: View>(_ title: String, _ count: Int? = nil, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                Text(title).font(MacTokens.row).accessibilityAddTraits(.isHeader)
                if let count, count > 0 { Text("\(count)").font(MacTokens.meta).monospacedDigit() }
            }
            .foregroundStyle(MacTokens.textSecondary)
            .padding(.horizontal, MacTokens.space3)
            .padding(.bottom, MacTokens.space1)
            content()
        }
        .padding(.top, MacTokens.space8)
    }

    /// A line of the memory. The day as people write it, as the file has it
    /// under the pointer; in full ink when it waits for you.
    private func line(_ title: String, _ detail: String?, date: String?, yours: Bool = false, path: String) -> some View {
        MemoryRow(path: path) {
            words(title, detail)
            if let date, let day = MemoryWords.day(date) {
                Text(day).font(MacTokens.meta).foregroundStyle(yours ? MacTokens.text : MacTokens.textSecondary).fixedSize()
                    .help(date)
            }
        }
    }

    private func words(_ title: String, _ detail: String?, lines: Int = 1) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(lines)
            if let detail, !detail.isEmpty {
                Text(detail).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func quiet(_ text: String) -> some View {
        Text(text).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
            .padding(.horizontal, MacTokens.space3)
            .frame(minHeight: MacTokens.rowSingle)
    }
}

/// A row that opens the vault file it came from.
private struct MemoryRow<Label: View>: View {
    let path: String
    var height: CGFloat = 36
    @ViewBuilder let label: () -> Label
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        Button { session.go(.note(path)) } label: {
            HStack(spacing: MacTokens.space3) { label() }
                .padding(.horizontal, MacTokens.space3)
                .padding(.vertical, height > MacTokens.rowSingle ? 6 : 0)
                .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
    }
}

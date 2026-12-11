import SwiftUI

/// "On this day" under a daily note, as Kore's iPhone section
/// (mobile/on-this-day.tsx, core's loadOnThisDay): the notes created on
/// this day, then each earlier year's daily note as a card with the notes
/// created that day under it, newest year first, ten years at most.
struct OnThisDay: Equatable {
    struct Year: Equatable {
        let year: Int
        let daily: NoteSummary?
        /// The daily's opening lines, one per line, as Tauri's card reads them.
        var excerpt: String = ""
        let made: [NoteSummary]
    }
    var made: [NoteSummary] = []
    var years: [Year] = []
    var isEmpty: Bool { made.isEmpty && years.isEmpty }
}

/// Every note's created day (`created:` or `date:` in its frontmatter, as
/// `YYYY-MM-DD`), read from the notes' heads once per vault load.
@MainActor
final class CreatedDays {
    static let shared = CreatedDays()
    private var key: (root: URL, revision: Int, count: Int)?
    private var days: [String: [String]] = [:]
    private var building: Task<[String: [String]], Never>?

    func days(in store: VaultStore) async -> [String: [String]] {
        let now = (store.vault.root, store.revision, store.notes.count)
        if let key, key == now { return days }
        if let building { return await building.value }
        let vault = store.vault, paths = store.notes.map(\.path)
        let task = Task.detached(priority: .utility) { vault.createdDays(of: paths) }
        building = task
        days = await task.value
        key = now
        building = nil
        return days
    }
}

extension Vault {
    /// Every `created:` and `date:` day of each note: core takes the earliest
    /// of those on the asked calendar day (`min(madeDay)`), not the first key.
    nonisolated func createdDays(of paths: [String]) -> [String: [String]] {
        var out = [[String]](repeating: [], count: paths.count)
        out.withUnsafeMutableBufferPointer { buffer in
            let buffer = buffer
            DispatchQueue.concurrentPerform(iterations: paths.count) { i in
                guard let handle = try? FileHandle(forReadingFrom: url(for: paths[i])) else { return }
                defer { try? handle.close() }
                let head = String(decoding: (try? handle.read(upToCount: 2048)) ?? Data(), as: UTF8.self)
                guard head.hasPrefix("---") else { return }
                for line in head.split(separator: "\n").dropFirst() {
                    if line.hasPrefix("---") { break }
                    guard line.hasPrefix("created:") || line.hasPrefix("date:") else { continue }
                    let value = line.drop { $0 != ":" }.dropFirst().trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                    let day = String(value.prefix(10))
                    if day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil { buffer[i].append(day) }
                }
            }
        }
        var map: [String: [String]] = [:]
        for (i, days) in out.enumerated() where !days.isEmpty { map[paths[i]] = days }
        return map
    }
}

extension VaultStore {
    func onThisDay(_ date: Date, yearLimit: Int = 10) async -> OnThisDay {
        let calendar = Calendar.current
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = c.year, let month = c.month, let day = c.day else { return OnThisDay() }
        let iso = String(format: "%04d-%02d-%02d", year, month, day)
        let monthDay = String(iso.dropFirst(4))
        let byPath = Dictionary(notes.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var result = OnThisDay()
        var years: [Int: (daily: NoteSummary?, made: [NoteSummary])] = [:]
        for (path, days) in await CreatedDays.shared.days(in: self) {
            guard let made = days.filter({ $0.hasSuffix(monthDay) && $0 <= iso }).min() else { continue }
            // Notes only: not a daily, not a template (core: kind = 'note').
            guard let note = byPath[path], daily.date(of: path) == nil, !NoteTemplates.isTemplate(path, in: vault) else { continue }
            if made == iso { result.made.append(note) } else { years[Int(made.prefix(4)) ?? 0, default: (nil, [])].made.append(note) }
        }
        for back in 1...50 {
            guard let earlier = calendar.date(byAdding: .year, value: -back, to: date) else { break }
            let path = daily.path(for: earlier)
            if let note = byPath[path], !note.preview.isEmpty {
                years[year - back, default: (nil, [])].daily = note
            } else {
                // That year's daily still in iCloud: asked for, and the
                // section reads again once it lands (the list reloads).
                let url = vault.url(for: path)
                if Vault.present(url), !FileManager.default.fileExists(atPath: url.path) {
                    try? FileManager.default.startDownloadingUbiquitousItem(at: url)
                }
            }
        }
        result.made.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        result.years = years.keys.sorted(by: >).prefix(yearLimit).map { y in
            Year(year: y, daily: years[y]?.daily, excerpt: years[y]?.daily.map { Self.excerpt(of: $0, in: vault) } ?? "", made: (years[y]?.made ?? []).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
        }
        return result
    }

    /// A note's first lines of text, markers off: Tauri's daily card.
    nonisolated static func excerpt(of note: NoteSummary, in vault: Vault, characters limit: Int = 400) -> String {
        guard let text = try? vault.read(note.path) else { return note.preview }
        let lines = NoteText.splitFrontmatter(text).1.components(separatedBy: "\n").compactMap { raw -> String? in
            var line = raw.trimmingCharacters(in: .whitespaces)
            for prefix in [#"^#{1,6}\s+"#, #"^[-*+]\s+(\[[ xX]\]\s+)?"#, #"^\d+[.)]\s+"#, #"^>\s?"#] {
                if let r = line.range(of: prefix, options: .regularExpression) { line.removeSubrange(r) }
            }
            line = line.replacingOccurrences(of: #"\[\[([^\]|]+)\|([^\]]+)\]\]"#, with: "$2", options: .regularExpression)
                .replacingOccurrences(of: #"\[\[([^\]]+)\]\]"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: #"\*\*|__|`"#, with: "", options: .regularExpression)
            return line.isEmpty ? nil : line
        }
        // One paragraph, as Tauri's card: every line joins it and the view
        // cuts it at 3 lines with "…", so short lines never end it early.
        var out = ""
        for line in lines where out.count < limit { out += out.isEmpty ? line : " " + line }
        return out.isEmpty ? note.preview : out
    }
}

private typealias Year = OnThisDay.Year

/// The section: a 44pt header that folds it, then the groups indented to
/// line up with the header's label.
struct OnThisDayFooter: View {
    let model: NoteChromeModel
    @State private var expanded = true

    var body: some View {
        if let day = model.onThisDay, !day.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    HStack(spacing: Tokens.space2) {
                        KoreIcon(name: "ChevronRight", size: 16)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        Text("On this day").font(.inter(14, .medium))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")

                if expanded {
                    VStack(alignment: .leading, spacing: Tokens.space4) {
                        if !day.made.isEmpty {
                            group("Created this day", detail: nil) { rows(day.made) }
                        }
                        ForEach(day.years, id: \.year) { year in
                            group(year.year == thisYear - 1 ? "1 year ago" : "\(thisYear - year.year) years ago", detail: detail(year.year)) {
                                if let daily = year.daily { card(daily, text: year.excerpt) }
                                rows(year.made)
                            }
                        }
                    }
                    .padding(.top, Tokens.space1)
                    .padding(.leading, 24)
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, Tokens.space4)
            .padding(.top, Tokens.space6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var thisYear: Int { model.onThisDayYear }

    private static let detailFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE yyyy"
        return f
    }()

    /// "Wed 2025": the weekday that day fell on, and its year.
    private func detail(_ year: Int) -> String {
        var c = Calendar.current.dateComponents([.month, .day], from: model.onThisDayDate)
        c.year = year
        guard let date = Calendar.current.date(from: c) else { return String(year) }
        return Self.detailFormat.string(from: date)
    }

    private func group<Content: View>(_ label: String, detail: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                Spacer(minLength: Tokens.space2)
                if let detail { Text(detail).monospacedDigit() }
            }
            .font(.inter(12, .medium))
            .foregroundStyle(Color(token: Tokens.textMuted))
            .padding(.bottom, Tokens.space1)
            content()
        }
        .accessibilityElement(children: .contain)
    }

    private func card(_ note: NoteSummary, text: String) -> some View {
        Button { model.openSource(note) } label: {
            Text(text.isEmpty ? note.preview : text)
                .font(.inter(14))
                .lineSpacing(3)
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, Tokens.space3)
                .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surfaceHover).opacity(0.6)))
                .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .padding(.bottom, Tokens.space1)
        .accessibilityLabel(note.displayTitle)
    }

    private func rows(_ notes: [NoteSummary]) -> some View {
        ForEach(notes) { note in
            Button { model.openSource(note) } label: {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: "Note", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                    Text(note.displayTitle)
                        .font(.inter(14))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

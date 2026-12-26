import SwiftUI

/// Insights (insights-screen.tsx): a read-only dashboard over the vault:
/// headline counts, a writing-activity heatmap, the most linked notes and
/// the most used tags. Computed on this Mac; nothing leaves it.
struct InsightsPage: View {
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var linked: [(path: String, title: String, links: Int)] = []
    @State private var tags: [TagCount] = []
    /// Every Markdown file's day of last edit, daily notes included (the
    /// note list leaves those out): feeds the daily count and the heatmap.
    @State private var files: [(path: String, modified: Date)] = []

    /// A year of weeks, across the page's width.
    private static let weeks = 53
    private static let gap: CGFloat = 3
    @State private var heatWidth: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack { PageTitle("Insights"); Spacer(minLength: 0) }
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, MacTokens.space6)
                .frame(height: MacTokens.pageBar)
            PageScroll {
                VStack(alignment: .leading, spacing: 0) {
                    totals
                    section("Your year", note: "Each note counts on the day it was last edited") {
                        heatmap
                        legend
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: MacTokens.space12) {
                            mostLinked.frame(minWidth: 280, idealWidth: 280, maxWidth: .infinity, alignment: .leading)
                            mostUsed.frame(minWidth: 280, idealWidth: 280, maxWidth: .infinity, alignment: .leading)
                        }
                        VStack(alignment: .leading, spacing: 0) { mostLinked; mostUsed }
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.top, MacTokens.space2)
                .padding(.bottom, MacTokens.space10)
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, MacTokens.space6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: store.revision) {
            if store.tasks == nil { await store.loadTasks() }
            if store.completedTasks == nil { await store.loadCompletedTasks() }
            tags = Array((await store.tags()).sorted { $0.count > $1.count }.prefix(10))
            let notes = store.notes
            let vault = store.vault
            files = await Task.detached(priority: .utility) { Self.markdownFiles(in: vault.root) }.value
            let map = await Task.detached(priority: .utility) { GraphMap.build(notes: notes, tags: [:], vault: vault, layout: false) }.value
            linked = zip(map.nodes, map.incoming).filter { $0.1 > 0 }
                .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.title < $1.0.title }
                .prefix(10).map { ($0.0.path, $0.0.title, $0.1) }
        }
    }

    private var totals: some View {
        let daily = files.filter { store.daily.date(of: $0.path) != nil }.count
        let open = store.tasks?.count ?? 0, done = store.completedTasks?.count ?? 0
        let numbers = [(store.notes.count, "note"), (daily, "daily note"), (open, "open task"), (done, "done task"), (store.types.count, "type")]
        // Five across when they fit, else two columns.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 56) { ForEach(numbers, id: \.1) { total($0.0, $0.1) } }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 2), alignment: .leading, spacing: MacTokens.space4) {
                ForEach(numbers, id: \.1) { total($0.0, $0.1) }
            }
        }
    }

    private func total(_ value: Int, _ thing: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value.formatted()).font(MacTokens.font(MacTokens.text2xl, .semibold)).monospacedDigit().foregroundStyle(MacTokens.text)
            Text(value == 1 ? thing : thing + "s").font(MacTokens.row).foregroundStyle(MacTokens.textSecondary)
        }
        .lineLimit(1).fixedSize()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var mostLinked: some View {
        if !linked.isEmpty {
            section("Most linked notes") {
                ForEach(linked, id: \.path) { note in
                    InsightRow(action: { session.go(.note(note.path)) }) {
                        KoreIcon(name: "Note", size: 16).foregroundStyle(MacTokens.textSecondary)
                        Text(note.title).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                        Spacer(minLength: MacTokens.space3)
                        Text(note.links == 1 ? "1 link" : "\(note.links) links").font(MacTokens.meta).monospacedDigit()
                            .foregroundStyle(MacTokens.textSecondary).fixedSize()
                    }
                }
            }
        }
    }

    @ViewBuilder private var mostUsed: some View {
        if let top = tags.first?.count, top > 0 {
            section("Most used tags") {
                ForEach(tags) { tag in
                    InsightRow(action: { session.go(.tag(tag.tag)) }) {
                        Text("#\(tag.tag)").font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                        Spacer(minLength: MacTokens.space3)
                        Capsule().fill(MacTokens.surfaceHover).frame(width: Self.bar, height: 4)
                            .decoration(alignment: .leading) {
                                Capsule().fill(MacTokens.textMuted).frame(width: max(4, Self.bar * CGFloat(tag.count) / CGFloat(top)))
                            }
                            .accessibilityHidden(true)
                        Text(tag.count.formatted()).font(MacTokens.meta).monospacedDigit().foregroundStyle(MacTokens.textSecondary)
                            .frame(minWidth: MacTokens.space6, alignment: .trailing).fixedSize()
                    }
                }
            }
        }
    }

    private static let bar: CGFloat = 112

    private var legend: some View {
        HStack(spacing: Self.gap) {
            Text("Less").padding(.trailing, Self.gap)
            ForEach([0, 1, 2, 4, 7], id: \.self) { edited in
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Self.heat(edited)).frame(width: 11, height: 11)
            }
            Text("More").padding(.leading, Self.gap)
        }
        .font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityHidden(true)
    }

    private nonisolated static func markdownFiles(in root: URL) -> [(path: String, modified: Date)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let prefix = root.standardizedFileURL.path + "/"
        var found: [(path: String, modified: Date)] = []
        for case let url as URL in walker where url.pathExtension == "md" {
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(prefix) else { continue }
            found.append((String(path.dropFirst(prefix.count)), values?.contentModificationDate ?? .distantPast))
        }
        return found
    }

    private func section<Content: View>(_ title: String, note: String? = nil, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: MacTokens.space2) {
                Text(title).font(MacTokens.row).accessibilityAddTraits(.isHeader)
                if let note { Text(note).font(MacTokens.meta) }
            }
            .foregroundStyle(MacTokens.textSecondary).lineLimit(1)
            .padding(.bottom, 10)
            content()
        }
        .padding(.top, 36)
    }

    /// One column per week (the person's week start), one cell per day,
    /// filled by how many notes changed that day; days after today stay
    /// blank. A year across the page's whole width, the months named over
    /// their first week.
    private var heatmap: some View {
        let calendar = DateDisplay.calendar
        let today = calendar.startOfDay(for: .now)
        let sinceWeekStart = (calendar.component(.weekday, from: today) - calendar.firstWeekday + 7) % 7
        let start = calendar.date(byAdding: .day, value: -(sinceWeekStart + (Self.weeks - 1) * 7), to: today) ?? today
        var edited: [Date: Int] = [:]
        for file in files where file.modified >= start {
            edited[calendar.startOfDay(for: file.modified), default: 0] += 1
        }
        let cell = min(16, max(6, ((heatWidth > 0 ? heatWidth : 720) - Self.gap * CGFloat(Self.weeks - 1)) / CGFloat(Self.weeks)))
        let weekStarts = (0..<Self.weeks).map { calendar.date(byAdding: .day, value: $0 * 7, to: start) ?? start }
        // The month each week column belongs to (its last day's), and the
        // columns that open one with room for its name: a month cut to a
        // week or two at the year's far edge stays unnamed, never "Dec Jan".
        let months = weekStarts.map { calendar.component(.month, from: calendar.date(byAdding: .day, value: 6, to: $0) ?? $0) }
        return VStack(alignment: .leading, spacing: MacTokens.space1) {
            HStack(spacing: Self.gap) {
                ForEach(0..<Self.weeks, id: \.self) { week in
                    let month = months[week]
                    let opens = (week == 0 || months[week - 1] != month) && months[min(week + 2, Self.weeks - 1)] == month
                    Text(opens ? calendar.shortMonthSymbols[month - 1] : "")
                        .font(MacTokens.meta)
                        .foregroundStyle(MacTokens.textSecondary)
                        .fixedSize()
                        .frame(width: cell, alignment: .leading)
                }
            }
            HStack(spacing: Self.gap) {
                ForEach(0..<Self.weeks, id: \.self) { week in
                    VStack(spacing: Self.gap) {
                        ForEach(0..<7, id: \.self) { day in
                            let date = calendar.date(byAdding: .day, value: week * 7 + day, to: start) ?? start
                            let count = edited[date] ?? 0
                            RoundedRectangle(cornerRadius: cell / 4, style: .continuous)
                                .fill(date > today ? Color.clear : Self.heat(count))
                                .frame(width: cell, height: cell)
                                .help(date > today ? "" : "\(date.formatted(.dateTime.weekday(.wide).month(.wide).day())): \(count) edited")
                        }
                    }
                }
            }
        }
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { heatWidth = $0 }
    }

    private static func heat(_ edited: Int) -> Color {
        switch edited {
        case 0: MacTokens.surfaceActive
        case 1: MacTokens.accent.opacity(0.25)
        case 2...3: MacTokens.accent.opacity(0.45)
        case 4...6: MacTokens.accent.opacity(0.7)
        default: MacTokens.accent
        }
    }
}

/// A row of Insights' two lists.
private struct InsightRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space3) { content }
                .padding(.horizontal, MacTokens.space3)
                .frame(height: MacTokens.space8)
                .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).fill(hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .padding(.horizontal, -MacTokens.space3)
        .onPointer { hovering = $0 }
    }
}

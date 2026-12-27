import SwiftUI

/// Memory (components/memory/memory-screen.tsx): what a cyber-brain vault
/// remembers, read from the kit's own files (the shared `MemoryStore`).
/// Sessions (each time an agent worked, with the lines it changed) beside
/// the selected one's detail, and Overview.
struct MemoryPage: View {
    private enum Phase { case loading, unset, ready(CyberBrainConfig, MemoryOverview) }
    private enum Shown: String, CaseIterable, Identifiable {
        case sessions, overview
        var id: Self { self }
        var title: String { rawValue.capitalized }
    }

    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.pageVisibility) private var visibility
    @State private var loadedRevision: Int?
    @State private var phase = Phase.loading
    @State private var view: Shown?
    @State private var selected: String?
    @State private var prompts: MemoryPromptsRequest?
    @State private var script = MemoryKitState()

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unset:
                VStack(spacing: 0) {
                    header(nil, nil)
                    EmptyState(icon: "Bot", title: "Memory isn’t set up in this vault",
                               detail: "What your agents remember, decide and leave open shows here once the vault’s AGENTS.md sets up a memory contract.")
                    Spacer()
                }
            case let .ready(config, overview):
                content(config, overview)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .koreDialog(item: $prompts) { request in
            MemoryPromptsSheet(vaultName: store.vault.root.lastPathComponent, systemPath: systemPath, kind: request.kind)
        }
        .task(id: store.vault.root) { await script.load(store.vault.root) }
        .task(id: visibility.front ? store.revision : nil) {
            guard visibility.front, loadedRevision != store.revision else { return }
            let revision = store.revision
            let result = await MemoryStore.load(root: store.vault.root)
            guard !Task.isCancelled, visibility.front, revision == store.revision else { return }
            loadedRevision = revision
            phase = result.map { .ready($0.0, $0.1) } ?? .unset
        }
    }

    private func header(_ config: CyberBrainConfig?, _ overview: MemoryOverview?) -> some View {
        ViewThatFits(in: .horizontal) {
            headerRow(config, overview, titled: true)
            headerRow(config, overview, titled: false)
        }
        .padding(.leading, NotesTable.inset)
        .padding(.trailing, visibility.split ? MacTokens.space6 : PaneCorner.room(for: .memory))
        .frame(height: MacTokens.pageBar)
    }

    /// Sessions and Overview always show: a narrow pane, named by its own
    /// bar, drops the title instead.
    private func headerRow(_ config: CyberBrainConfig?, _ overview: MemoryOverview?, titled: Bool) -> some View {
        HStack(spacing: MacTokens.space3) {
            if titled { PageTitle("Memory") }
            if let overview {
                SegmentedPicker(Shown.allCases, selected: Binding(get: { shown(overview).rawValue }, set: { view = Shown(rawValue: $0) }),
                                label: \.title, count: { $0 == .sessions ? overview.episodes.count : nil })
            }
            Spacer(minLength: MacTokens.space3)
            if let config { more(config) }
        }
    }

    private func more(_ config: CyberBrainConfig) -> some View {
        Menu {
            MenuItems(items: [
                .button("Import memories…", icon: "ArrowDown") { prompts = MemoryPromptsRequest(kind: .importMemories) },
                .button("Agent instructions…", icon: "Bot") { prompts = MemoryPromptsRequest(kind: .instructions) },
            ])
            Divider()
            Text("Your agents write these as notes in this vault.")
            Text("cyber-brain \(config.version)")
        } label: {
            KoreIcon(name: "MoreHorizontal", size: 16, spoken: "More")
                .foregroundStyle(MacTokens.textSecondary)
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .iconHelp("More")
        .accessibilityIdentifier("memory.more")
    }

    private var systemPath: String {
        if case let .ready(config, _) = phase { return config.systemPath }
        return "System"
    }

    private func shown(_ overview: MemoryOverview) -> Shown { view ?? (overview.episodes.isEmpty ? .overview : .sessions) }

    @ViewBuilder private func content(_ config: CyberBrainConfig, _ overview: MemoryOverview) -> some View {
        VStack(spacing: 0) {
            header(config, overview)
            if let kit = script.status, let newer = kit.update {
                MemoryKitUpdateCard(kit: script, current: kit.version, version: newer, root: store.vault.root) {
                    loadedRevision = nil
                    store.noteChangedOnDisk(CyberBrainConfig.contractPath)
                }
                .padding(.leading, NotesTable.inset)
                .padding(.trailing, MacTokens.space6)
                .padding(.bottom, MacTokens.space4)
            }
            if shown(overview) == .sessions {
                if overview.episodes.isEmpty {
                    EmptyState(icon: "Bot", title: "No sessions yet",
                               detail: config.writesEpisodes
                                   ? "Each agent writes one at the end of a working session: what it did, what it learned, and every line it changed."
                                   : "This vault runs cyber-brain \(config.version). Agents write up their sessions from 0.3: update the vault’s kit to start.")
                    Spacer()
                } else {
                    let entry = overview.episodes.first { $0.path == selected } ?? overview.episodes[0]
                    GeometryReader { geo in
                        // Narrow (a split pane or a small window): the list, and
                        // a picked session in its place with a way back.
                        let narrow = geo.size.width < 700
                        HStack(alignment: .top, spacing: MacTokens.space6) {
                            if !narrow || selected == nil {
                                PageScroll {
                                    MemorySessionList(episodes: overview.episodes, selected: narrow ? "" : entry.path) { selected = $0 }
                                        .padding(.bottom, MacTokens.space8)
                                }
                                .scrollIndicators(.never)
                                .frame(width: narrow ? nil : min(320, max(240, geo.size.width * 0.32)))
                                .frame(maxWidth: narrow ? 520 : nil, alignment: .leading)
                            }
                            if !narrow || selected != nil {
                                PageScroll {
                                    VStack(alignment: .leading, spacing: MacTokens.space3) {
                                        if narrow {
                                            Button { selected = nil } label: {
                                                HStack(spacing: 4) {
                                                    KoreIcon(name: "ChevronLeft", size: 14)
                                                    Text("Sessions").font(MacTokens.secondary)
                                                }
                                                .foregroundStyle(MacTokens.textSecondary)
                                            }
                                            .buttonStyle(.korePlain)
                                        }
                                        MemorySessionDetail(entry: entry, config: config) { loadedRevision = nil; store.noteChangedOnDisk(entry.path) }
                                            .id(entry.path)
                                    }
                                    .padding(.leading, narrow ? MacTokens.space3 : MacTokens.space4)
                                    .padding(.top, MacTokens.space2)
                                    .padding(.bottom, MacTokens.space8)
                                    .frame(maxWidth: 640 + MacTokens.space4, alignment: .leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .scrollIndicators(.never)
                            }
                        }
                    }
                    .padding(.leading, NotesTable.inset - MacTokens.space3)
                    .padding(.trailing, MacTokens.space6)
                }
            } else {
                PageScroll {
                    MemoryOverviewPage(data: overview, config: config)
                        .frame(maxWidth: 720, alignment: .leading)
                        .padding(.leading, NotesTable.inset - MacTokens.space3)
                        .padding(.trailing, MacTokens.space6)
                        .padding(.bottom, MacTokens.space12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

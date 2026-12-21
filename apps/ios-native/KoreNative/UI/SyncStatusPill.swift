import SwiftUI

/// The sync indicator (mobile/sync-status-pill.tsx): a small round glass
/// button in the tab bar, between the tabs and Chat, so it never sits over
/// the note. It appears only while sync has something to say, and nothing in
/// the quiet "Synced" state. The label is its accessible name; a tap opens
/// Settings, Sync, where the detail lives.
struct SyncStatusPill: View {
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(GitHubSync.self) private var github
    @Environment(VaultStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let open: () -> Void
    /// A cycle shows its turning arrows only once it has run a second: the
    /// routine ones end before that and the tab bar stays still.
    @State private var longSync = false
    /// What showed before the cycle began (offline, an error, a note to
    /// review): it stays while a short cycle runs instead of blinking away.
    @State private var held: SyncStatusLine?

    private var line: SyncStatusLine? {
        guard let line = currentLine else { return nil }
        return line.kind == .syncing && !longSync ? held : line
    }

    private var syncing: Bool { currentLine?.kind == .syncing }

    private var currentLine: SyncStatusLine? {
        let cloudLine = SyncStatusLine(cloud.status, step: cloud.step, connected: cloud.connected)?.waiting(cloud.notUploaded.count)
        let githubLine = SyncStatusLine(github.status, step: github.step, connected: github.connected, lastSyncedAt: github.lastSyncedAt)
        // Harness only, `-KoreDemoSyncStatus error|review|offline`: shows that state.
        if let demo = UserDefaults.standard.string(forKey: "KoreDemoSyncStatus"), let kind = SyncStatusLine.Kind(demo) {
            return SyncStatusLine(demo: kind)
        }
        return [cloudLine, githubLine].compactMap { $0?.reviewing(store.conflicts.count) }.first { !$0.quiet }
    }

    var body: some View {
        ZStack {
            if let line {
                Button(action: open) {
                    glyph(line.kind)
                        .frame(width: 34, height: 34)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(line.label)
                .accessibilityHint("Opens sync settings")
                .accessibilityIdentifier("sync-status-pill")
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .animation(.koreSnappy, value: line?.kind)
        .onChange(of: currentLine?.kind, initial: true) {
            if currentLine?.kind != .syncing { held = currentLine }
        }
        .task(id: syncing) {
            longSync = false
            guard syncing, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            longSync = true
        }
    }

    /// One glyph per state, told apart by shape first and colour second: the
    /// arrows turn while notes move, the cloud is crossed out while there is
    /// no connection, the triangle is amber for a note to review, red when
    /// sync failed.
    @ViewBuilder private func glyph(_ kind: SyncStatusLine.Kind) -> some View {
        switch kind {
        case .syncing:
            TimelineView(.animation(paused: reduceMotion)) { context in
                let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                KoreIcon(name: "Refresh", size: 18)
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .rotationEffect(.degrees(reduceMotion ? 0 : turn * 360))
            }
        case .offline:
            KoreIcon(name: "CloudOff", size: 18).foregroundStyle(Color(token: Tokens.warning))
        case .review:
            KoreIcon(name: "AlertTriangle", size: 18).foregroundStyle(Color(token: Tokens.warning))
        case .error:
            KoreIcon(name: "AlertTriangle", size: 18).foregroundStyle(Color(token: Tokens.destructive))
        case .synced:
            EmptyView()
        }
    }
}

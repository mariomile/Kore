import SwiftUI

/// What sync has to say, for a view that shows it: nil in the quiet "Synced"
/// state, and while a cycle has run for less than a second.
struct SyncStatusReader<Content: View>: View {
    @ViewBuilder let content: (SyncStatusLine?) -> Content
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(GitHubSync.self) private var github
    @Environment(VaultStore.self) private var store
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
        // A view that shows nothing runs no task: the stack is always there.
        ZStack { content(line) }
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
}

/// One glyph per state, told apart by shape first and colour second: the
/// arrows turn while notes move, the cloud is crossed out while there is
/// no connection, the triangle is amber for a note to review, red when
/// sync failed.
struct SyncStatusGlyph: View {
    let kind: SyncStatusLine.Kind
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch kind {
        case .syncing:
            TimelineView(.animation(paused: reduceMotion)) { context in
                let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                KoreIcon(name: "Refresh", size: size)
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .rotationEffect(.degrees(reduceMotion ? 0 : turn * 360))
            }
        case .offline:
            KoreIcon(name: "CloudOff", size: size).foregroundStyle(Color(token: Tokens.warning))
        case .review:
            KoreIcon(name: "AlertTriangle", size: size).foregroundStyle(Color(token: Tokens.warning))
        case .error:
            KoreIcon(name: "AlertTriangle", size: size).foregroundStyle(Color(token: Tokens.destructive))
        case .synced:
            EmptyView()
        }
    }
}

/// The small mark on the bar's Notes icon while sync has something to say:
/// the words are in Notes, in the row under its search field.
struct SyncStatusMark: View {
    let kind: SyncStatusLine.Kind

    var body: some View {
        SyncStatusGlyph(kind: kind, size: 14)
            .frame(width: 18, height: 18)
            .background(Circle().fill(Color(token: Tokens.surface)))
            .transition(.scale(scale: 0.8).combined(with: .opacity))
            .accessibilityHidden(true)
    }
}

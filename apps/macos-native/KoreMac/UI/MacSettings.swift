import SwiftUI

/// Settings (⌘,): the vault, and what this build is.
struct MacSettings: View {
    @Environment(MacSession.self) private var session

    var body: some View {
        Form {
            LabeledContent("Vault") {
                VStack(alignment: .leading, spacing: MacTokens.space1) {
                    Text(session.store?.vault.root.path ?? "None open")
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                        .textSelection(.enabled)
                    HStack {
                        Button("Open another vault…") { session.chooseVault() }
                        if session.store != nil { Button("Close vault") { session.closeVault() } }
                    }
                }
            }
            if let cloud = session.cloud {
                KoreCloudSettings(cloud: cloud)
            }
            LabeledContent("Version") {
                Text("Kore Native for Mac \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.textSecondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .padding(MacTokens.space4)
    }
}

/// Kore Cloud on this Mac: paste the pairing link from the Kore app
/// (Settings, Sync, Add iPhone, Copy link), then the vault syncs while this
/// app is open, the way it does on the iPhone.
private struct KoreCloudSettings: View {
    let cloud: KoreCloudSync
    @Environment(MacSession.self) private var session
    @State private var link = ""
    @State private var joining = false
    @State private var problem: String?

    var body: some View {
        LabeledContent("Kore Cloud") {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                if cloud.connected {
                    Text(status)
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                    if case .paused = cloud.status {
                        Button("Apply the deletions") { cloud.confirmDeletions() }
                    }
                    HStack {
                        Button("Sync now") { cloud.syncSoon(force: true) }
                            .disabled(session.koreAppRunning)
                        Button("Disconnect") { cloud.disconnect() }
                    }
                } else {
                    Text("Paste the pairing link from Kore: Settings, Sync, Add iPhone, Copy link.")
                        .font(MacTokens.font(MacTokens.textXs))
                        .foregroundStyle(MacTokens.textSecondary)
                    HStack {
                        TextField("kore://pair?…", text: $link)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 240)
                        Button(joining ? "Connecting…" : "Connect") { join() }
                            .disabled(joining || link.isEmpty)
                    }
                    if let problem {
                        Text(problem).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
                    }
                }
            }
        }
    }

    private var status: String {
        if session.koreAppRunning { return "Kore is open and syncing this Mac, so this app waits." }
        switch cloud.status {
        case .off: return "Off"
        case .syncing: return "Syncing…"
        case .synced(let at): return "\(cloud.notesInSync) notes in sync · \(RelativeDay.recency(at))"
        case .offline(let why): return "Offline: \(why)"
        case .failed(let why): return "Kore Cloud answered with an error: \(why)"
        case .paused(let held):
            switch held {
            case .incoming(let deleted, let tracked): return "Held: Kore Cloud would delete \(deleted) of \(tracked) notes here."
            case .outgoing(let deleted, let tracked, _): return "Held: this Mac would delete \(deleted) of \(tracked) notes in Kore Cloud."
            }
        }
    }

    private func join() {
        joining = true
        problem = nil
        Task {
            do {
                try await cloud.connect(link: link)
                link = ""
                session.resumeCloud()
            } catch {
                problem = "That link did not work. Make a new one in Kore and paste it here."
            }
            joining = false
        }
    }
}

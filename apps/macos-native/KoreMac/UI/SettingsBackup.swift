import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings > Sync, the vault's history on GitHub: connecting it, then the
/// switch, the last backup and Back up now.
struct GitBackupSection: View {
    @State private var backup = GitBackup.shared
    @State private var on = GitBackup.enabled
    @State private var connecting = false
    @State private var signedIn = GitHubAuth.saved != nil

    var body: some View {
        SettingsSection("GitHub backup", footer: "Private notes are in this backup too.") {
            if let remote = backup.remote { connected(remote) } else {
                LabeledRow("Keep every version of every note", "In a private repository of yours. It does not sync your devices.", tile: { SettingsTile(icon: "GithubMark") }) {
                    SettingsButton(title: "Connect GitHub") { connecting = true }
                        .accessibilityIdentifier("settings.connectGitHub")
                }
            }
            if signedIn {
                LabeledRow("GitHub account", "Sign out to connect a different one.") { SettingsButton(title: "Sign out…", action: signOut) }
            }
        }
        .koreDialog(isPresented: $connecting) {
            ConnectGitHubSheet { connecting = false; on = true; signedIn = GitHubAuth.saved != nil }
        }
    }

    @ViewBuilder private func connected(_ remote: String) -> some View {
        SettingsSwitch("Back up to GitHub", "Every version of every note, in your private repository.", isOn: $on)
            .onChange(of: on) {
                GitBackup.enabled = on
                if on { backup.soon(delay: 0) }
            }
        if on {
            LabeledRow(headline, Self.short(remote)) {
                HStack(spacing: MacTokens.space2) {
                    if let url = Self.webURL(remote) {
                        SettingsButton(title: "Open GitHub", kind: .soft) { NSWorkspace.shared.open(url) }
                    }
                    SettingsButton(title: "Back up now", working: backup.state == .saving) { Task { await backup.cycle() } }
                }
            }
            switch backup.state {
            case .paused(let why):
                SettingsProblem(why)
                LabeledRow("Did you delete them yourself?", "GitHub’s history still keeps every note.") {
                    SettingsButton(title: "Back up anyway", kind: .removal) { Task { await backup.cycle(allowDeletions: true) } }
                }
            case .failed(let why):
                SettingsProblem(why)
                LabeledRow("Connect again", "Sign in again, or choose another repository.") {
                    SettingsButton(title: "Connect GitHub") { connecting = true }
                }
            case .offline(let why): SettingsNote(why)
            case .off, .saving, .idle: EmptyView()
            }
        }
    }

    private var headline: String {
        switch backup.state {
        case .saving: "Backing up now"
        case .paused: "Backup is paused"
        case .failed: "The last backup failed"
        case .off, .offline, .idle: backup.lastBackup.map { "Last backup \($0.formatted(.relative(presentation: .named)))" } ?? "Backs up by itself"
        }
    }

    private func signOut() {
        let alert = NSAlert()
        alert.messageText = "Sign out of GitHub?"
        alert.informativeText = "Backups stop until you connect again. The repository and its history stay."
        alert.addButton(withTitle: "Sign out")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        GitHubAuth.saved = nil
        signedIn = false
    }

    /// The repository's page, for a GitHub remote.
    static func webURL(_ remote: String) -> URL? {
        let path = short(remote)
        return path.hasPrefix("github.com/") ? URL(string: "https://" + path) : nil
    }

    /// `github.com/owner/repo` from any remote spelling.
    static func short(_ remote: String) -> String {
        var text = remote.replacingOccurrences(of: "git@github.com:", with: "github.com/")
        for prefix in ["https://", "http://", "ssh://git@"] where text.hasPrefix(prefix) { text = String(text.dropFirst(prefix.count)) }
        if text.hasSuffix(".git") { text = String(text.dropLast(4)) }
        if let at = text.firstIndex(of: "@"), text[..<at].contains(":") || !text[..<at].contains("/") { text = String(text[text.index(after: at)...]) }
        return text
    }
}

/// Settings > Sync, the whole vault in one file: its notes, saved chats,
/// attachments and automations to a zip, and a zip opened as a new vault so
/// nothing that exists is touched. Reads the Tauri app's backups too
/// (`VaultBackup`).
struct BackupSection: View {
    @Environment(MacSession.self) private var session
    @State private var working: Work?
    @State private var message: String?

    private enum Work { case export, restore }

    var body: some View {
        SettingsSection("Backup file", footer: "Private notes are in the zip: keep it somewhere safe. Keys, device settings and Git history stay out.") {
            LabeledRow("Export everything to a zip", "Notes, chats, attachments and automations.") {
                SettingsButton(title: "Export…", working: working == .export, disabled: working != nil || session.store == nil) { export() }
            }
            LabeledRow("Restore from a zip", "Opens as a new vault. Nothing here is replaced.") {
                SettingsButton(title: "Restore…", working: working == .restore, disabled: working != nil) { restore() }
            }
            if let message { SettingsNote(message) }
        }
    }

    private func export() {
        guard let store = session.store else { return }
        // The open note's last keystrokes reach disk while the panel is up.
        session.liveHandle?.flush()
        let root = store.vault.root
        let panel = NSSavePanel()
        let day = MacSession.dayFormatter.string(from: .now)
        panel.nameFieldStringValue = "\(root.lastPathComponent) backup \(day).zip"
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        working = .export
        message = nil
        let conversations = session.chat.history.conversations
        let routines = Routines.shared.mine(root.path)
        Task {
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do { try VaultBackup.export(root, to: url, conversations: conversations, routines: routines); return nil } catch { return error.localizedDescription }
            }.value
            working = nil
            message = failure ?? "Saved \(url.lastPathComponent)."
        }
    }

    private func restore() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.zip]
        open.message = "Choose a Kore backup"
        guard open.runModal() == .OK, let zip = open.url else { return }
        let place = NSOpenPanel()
        place.canChooseDirectories = true
        place.canChooseFiles = false
        place.canCreateDirectories = true
        place.prompt = "Restore Here"
        place.message = "Choose where the restored vault goes"
        guard place.runModal() == .OK, let parent = place.url else { return }
        working = .restore
        message = nil
        let known = Set(session.chat.history.conversations.map(\.id))
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<VaultBackup.Restored, Error> in
                Result { try VaultBackup.restore(zip, into: parent, known: known) }
            }.value
            working = nil
            switch result {
            case .failure(let error):
                message = error.localizedDescription
            case .success(let restored):
                session.chat.history.adopt(restored.conversations)
                TauriChats.markImported(restored.root)
                Routines.shared.adopt(restored.routines)
                session.open(restored.root)
                let paused = restored.routines.isEmpty ? "" : " Its automations are paused: review them in Settings."
                // The page behind Settings is the restored vault now: said over
                // it, as the switch draws Settings anew and drops its message.
                session.showsSettings = false
                session.notify("Restored to \(restored.root.lastPathComponent).\(paused)", seconds: 10)
            }
        }
    }
}

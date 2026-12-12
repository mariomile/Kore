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
            AISettings()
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
                        TextField("", text: $link, prompt: Text("kore://pair?…"))
                            .labelsHidden()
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

/// AI (Settings, AI in the Kore app): Claude Code on this Mac's
/// subscription, the providers added with a key, and the chat's own
/// instructions. Keys go to the Keychain through the shared AIStore.
private struct AISettings: View {
    @State private var store = AIStore.shared
    @State private var claudeCode: Bool?
    @State private var codex: Bool?
    @State private var provider: AIProviderID = .anthropic
    @State private var key = ""
    @State private var model = ""
    @State private var baseURL = AICatalog.defaultCompatibleBaseURL
    @State private var instructions = ChatSettings.customInstructions

    /// ChatGPT sign-in is the iPhone's own flow; the Mac adds keys.
    private static let addable = AICatalog.providers.filter { $0.id != .chatgpt }

    var body: some View {
        Section("AI") {
            CLIRow(name: "Claude Code", logo: "Logo-claude", installed: claudeCode,
                   ready: "Installed: chat answers on your Claude subscription.",
                   missing: "Not installed. Get it at claude.com/claude-code, then run `claude` once in Terminal to sign in.")
            CLIRow(name: "Codex", logo: "Logo-openai", installed: codex,
                   ready: "Installed: chat answers on your ChatGPT plan.",
                   missing: "Not installed. Run `npm i -g @openai/codex`, then `codex login` once in Terminal.")
            ForEach(store.providers) { config in
                LabeledContent {
                    HStack {
                        Text(AICatalog.modelLabel(config.provider, config.model) + (config.keyHint.isEmpty ? "" : "  ·  …" + config.keyHint))
                            .font(MacTokens.font(MacTokens.textXs))
                            .foregroundStyle(MacTokens.textSecondary)
                        Spacer()
                        Button("Remove") { store.remove(config.id) }
                    }
                } label: {
                    HStack(spacing: MacTokens.space2) {
                        if let logo = config.info.logo {
                            Image(logo).resizable().scaledToFit().frame(width: 14, height: 14)
                        }
                        Text(config.label)
                    }
                }
            }
            Picker("Add a provider", selection: $provider) {
                ForEach(Self.addable, id: \.id) { Text($0.label).tag($0.id) }
            }
            .onChange(of: provider) { model = AICatalog.info(provider).models.first?.id ?? "" }
            Picker("Model", selection: $model) {
                ForEach(AICatalog.info(provider).models, id: \.id) { Text($0.label).tag($0.id) }
            }
            if provider == .openAICompatible {
                TextField("Base URL", text: $baseURL)
            }
            SecureField("API key", text: $key, prompt: Text(AICatalog.info(provider).keyPlaceholder))
            HStack {
                Spacer()
                Button("Add") {
                    _ = store.add(provider: provider, model: model.isEmpty ? (AICatalog.info(provider).models.first?.id ?? "") : model,
                                  baseURL: provider == .openAICompatible ? baseURL : nil, apiKey: key, makeDefault: store.providers.isEmpty)
                    key = ""
                }
                .disabled(AICatalog.requiresKey(provider) && key.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            LabeledContent("Instructions") {
                TextEditor(text: $instructions)
                    .font(MacTokens.font(MacTokens.textXs))
                    .frame(height: 64)
                    .onChange(of: instructions) { ChatSettings.customInstructions = instructions }
            }
        }
        .task {
            if model.isEmpty { model = AICatalog.info(provider).models.first?.id ?? "" }
            claudeCode = await Task.detached { ClaudeCodeEngine.installed }.value
            codex = await Task.detached { CodexEngine.installed }.value
        }
    }
}

/// An agent CLI on this Mac: its logo, name and whether chat can use it.
private struct CLIRow: View {
    let name: String
    let logo: String
    let installed: Bool?
    let ready: String
    let missing: String

    var body: some View {
        LabeledContent {
            Text(installed == nil ? "Checking…" : installed == true ? ready : missing)
                .font(MacTokens.font(MacTokens.textXs))
                .foregroundStyle(MacTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } label: {
            HStack(spacing: MacTokens.space2) {
                Image(logo).resizable().scaledToFit().frame(width: 14, height: 14)
                Text(name)
            }
        }
    }
}

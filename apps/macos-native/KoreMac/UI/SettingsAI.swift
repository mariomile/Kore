import AppKit
import SwiftUI

/// Settings > AI in Kore: the models, who answers, your instructions and
/// prompts, the tools, personalities and automations, and voice memos. Keys
/// go to the Keychain through the shared AIStore.
struct AISettings: View {
    @Environment(MacSession.self) private var session
    @State private var store = AIStore.shared

    var body: some View {
        ModelSettings(store: store)
        WhoAnswersSettings(store: store)
        InstructionsSettings()
        PromptsSettings()
        McpToolsSettings()
        if let vault = session.store {
            PersonalitiesSettings().environment(vault)
            AutomationsSettings().environment(vault)
        }
        VoiceMemoSettings(store: store)
    }
}

/// The agents on this Mac and the providers with a key or a plan.
private struct WhoAnswersSettings: View {
    let store: AIStore
    @State private var adding = false
    /// Asks every agent on this Mac again where it stands.
    @State private var checks = 0

    var body: some View {
        SettingsSection("Who answers", footer: "Kore’s AI edits your notes directly, with an Undo in the chat. Private notes stay off limits.") {
            ForEach(CLISignIn.allCases) { flow in CLIAccountRow(flow: flow, check: checks) }
            CursorRow(check: checks)
            ForEach(store.providers) { config in ProviderRow(config: config, store: store) }
            if adding {
                AddProvider(store: store) { adding = false }
            } else {
                SettingsAddRow("Add a provider", tile: true) { adding = true }
            }
        } accessory: {
            SettingsButton(title: "Check again", kind: .quiet) { checks += 1 }
        }
        .task(id: checks) { await store.findHosts() }
    }
}

private struct InstructionsSettings: View {
    @State private var text = ChatSettings.customInstructions

    var body: some View {
        SettingsSection("Your instructions", footer: "Sent with every chat.") {
            SettingsTextArea("Be concise. Challenge my assumptions and ask clarifying questions.", text: $text)
                .accessibilityLabel("Instructions")
                .onChange(of: text) { ChatSettings.customInstructions = text }
        } accessory: {
            SettingsButton(title: "Use default", kind: .quiet, disabled: text.isEmpty) { text = "" }
        }
    }
}

private struct VoiceMemoSettings: View {
    let store: AIStore

    var body: some View {
        SettingsSection("Voice memos") {
            SettingsSwitch("Tidy up transcriptions", "Adds punctuation and paragraphs. The meaning stays.",
                           isOn: Binding(get: { store.transcriptionFormat }, set: { store.transcriptionFormat = $0 }))
            let configured = store.configuredTranscriptionProviders
            if configured.isEmpty {
                SettingsNote("Add an OpenAI or Google provider above to choose the model that transcribes your voice notes.")
            }
            ForEach(configured, id: \.self) { provider in
                let name = "\(AICatalog.info(provider).label) transcription model"
                SettingsField(name, "Pick a listed one or type any speech-to-text model the provider has.") {
                    // Empty follows the provider's default, shown as the placeholder.
                    ModelCombo(model: Binding(get: { store.transcriptionModels[provider.rawValue] ?? "" },
                                              set: { store.setTranscriptionModel(provider, $0.trimmingCharacters(in: .whitespaces)) }),
                               options: AICatalog.transcriptionModels(provider), placeholder: AICatalog.defaultTranscriptionModel(provider),
                               label: name)
                }
            }
        }
    }
}

/// Tauri's ai-direction-hero.tsx: the AIs on one side, an arrow, Kore on the other.
struct DirectionHero: View {
    let from: [String]
    let to: [String]

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            stack(from)
            KoreIcon(name: "ArrowRight", size: 14).foregroundStyle(MacTokens.textMuted)
            stack(to)
        }
    }

    private func stack(_ marks: [String]) -> some View {
        HStack(spacing: -8) {
            ForEach(marks, id: \.self) { mark in
                ZStack {
                    Circle().fill(MacTokens.surfaceActive)
                    Circle().strokeBorder(MacTokens.surface, lineWidth: 2)
                    if mark == "Kore" {
                        Image("KoreLogo").resizable().scaledToFit().frame(width: 16, height: 16).foregroundStyle(MacTokens.text)
                    } else {
                        Image(mark).resizable().scaledToFit().frame(width: 16, height: 16)
                    }
                }
                .frame(width: 36, height: 36)
            }
        }
    }
}

/// Tauri's ModelCombobox: a model id typed freely, or picked from the listed
/// ones in the menu at its end. An empty field falls back to the default.
struct ModelCombo: View {
    @Binding var model: String
    let options: [AIModelOption]
    let placeholder: String
    let label: String
    var width: CGFloat = 300

    var body: some View {
        HStack(spacing: MacTokens.space1) {
            SettingsTextField(placeholder: placeholder, text: $model, mono: true, width: width - 32)
                .accessibilityLabel(label)
            Menu {
                ForEach(options, id: \.id) { option in
                    Toggle(option.label, isOn: Binding(get: { option.id == (model.isEmpty ? placeholder : model) }, set: { _ in model = option.id }))
                }
            } label: {
                KoreIcon(name: "ChevronDown", size: 12, spoken: "Listed models").foregroundStyle(MacTokens.textMuted)
                    .frame(width: 28, height: 28).contentShape(Circle())
            }
            .menuStyle(.button).buttonStyle(.korePlain).menuIndicator(.hidden).fixedSize()
            .iconHelp("Listed models")
        }
    }
}

/// Cursor's agent on this Mac, which signs in on its own in Terminal.
private struct CursorRow: View {
    /// Changes to look for it again.
    let check: Int
    @State private var installed: Bool?

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            SettingsTile(icon: nil, image: "MarkCursor")
            VStack(alignment: .leading, spacing: 1) {
                Text("Cursor").font(MacTokens.row).foregroundStyle(MacTokens.text)
                Text(detail).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                    .tint(MacTokens.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if installed == false { SettingsCopyPill("cursor-agent login") }
        }
        .modifier(SettingsRowFrame())
        .task(id: check) { installed = await Task.detached { CursorEngine.installed }.value }
    }

    /// Markdown, for its link.
    private var detail: LocalizedStringKey {
        switch installed {
        case nil: "Checking…"
        case true?: "Answers on your Cursor plan. It only reads your notes."
        case false?: "Not installed. Get it at [cursor.com/cli](https://cursor.com/cli), then run this."
        }
    }
}

/// Claude Code or Codex on this Mac, with its own sign-in: the CLI runs its
/// login, Kore relays the page and reads back who is signed in.
private struct CLIAccountRow: View {
    let flow: CLISignIn
    /// Changes to read its sign-in again.
    let check: Int
    @State private var installed: Bool?
    @State private var status: CLISignIn.Status?
    @State private var problem: String?
    @State private var signing: Task<Void, Never>?
    @State private var page: URL?
    @State private var signFailed: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LabeledRow(flow.cliName, detail, tile: { SettingsTile(icon: nil, image: flow == .claude ? "Logo-claude" : "Logo-openai") }) {
                HStack(spacing: MacTokens.space2) { actions }
            }
            if let problem { SettingsProblem(problem) }
        }
        .task(id: check) { await refresh() }
        .onDisappear { signing?.cancel() }
    }

    private var detail: String {
        if signing != nil { return "Finish signing in with \(flow.accountName) in your browser…" }
        guard let installed else { return "Checking…" }
        if !installed { return "Not installed. Run this in Terminal." }
        guard let status else { return problem == nil ? "Checking…" : "Not answering" }
        if status.loggedIn { return status.detail.isEmpty ? "Signed in with \(flow.accountName)" : status.detail }
        return "Uses your \(flow.accountName) plan"
    }

    @ViewBuilder private var actions: some View {
        if signing != nil {
            if flow.cliOpensBrowser, let page {
                SettingsButton(title: "Open page", kind: .link) { NSWorkspace.shared.open(page) }
            }
            SettingsButton(title: "Cancel") { cancel() }
        } else if installed == false {
            SettingsCopyPill(flow.installCommand)
        } else if let status {
            if status.loggedIn {
                SettingsButton(title: "Sign out") { signOut() }
            } else {
                SettingsButton(title: "Sign in with \(flow.accountName)", kind: .primary) { signIn() }
            }
        }
    }

    /// Reads the CLI's sign-in again. A sign-in's own failure stays shown
    /// unless the CLI now reports it signed in after all.
    private func refresh() async {
        let flow = flow
        installed = await Task.detached { flow.installed }.value
        await AIStore.shared.findHosts()
        guard installed == true else { status = nil; return }
        do {
            let read = try await flow.status()
            status = read
            if read.loggedIn || signFailed == nil { problem = nil }
            signFailed = nil
        } catch {
            status = nil
            problem = "Couldn’t run \(flow.cliName) (\(error.localizedDescription))."
        }
    }

    private func signIn() {
        problem = nil
        page = nil
        let flow = flow
        signing = Task {
            do {
                let failed = try await flow.signIn { url in
                    Task { @MainActor in
                        page = url
                        if !flow.cliOpensBrowser { NSWorkspace.shared.open(url) }
                    }
                }
                signFailed = failed
            } catch {
                signFailed = error.localizedDescription
            }
            // Cancelled: the row has moved on, maybe to a new sign-in.
            if Task.isCancelled { signFailed = nil; return }
            signing = nil
            problem = signFailed
            await refresh()
        }
    }

    private func cancel() {
        signing?.cancel()
        signing = nil
        Task { await refresh() }
    }

    private func signOut() {
        let flow = flow
        Task {
            await flow.signOut()
            await refresh()
        }
    }
}

/// A provider added with a key or a plan: its mark, how it is paid, remove.
private struct ProviderRow: View {
    let config: AIProviderConfig
    let store: AIStore

    var body: some View {
        LabeledRow(config.label, detail, tile: { SettingsTile(icon: "Sparkles", image: config.info.logo) }) {
            StripButton(icon: "Trash", help: "Remove \(config.label)") { remove() }
                .padding(.trailing, -6)
        }
    }

    private var signedIn: Bool { config.provider == .chatgpt }

    private var detail: String {
        if signedIn {
            guard let session = ChatGPTAuth.session else { return "Signed out. Add it again to sign in." }
            return session.email.map { "Signed in as \($0)" } ?? "Signed in with ChatGPT"
        }
        return config.keyHint.isEmpty ? "No API key" : "API key ·····\(config.keyHint)"
    }

    /// The last ChatGPT provider takes its sign-in with it (revoked, then forgotten).
    private func remove() {
        let lastPlan = signedIn && store.providers.filter { $0.provider == .chatgpt }.count == 1
        store.remove(config.id)
        if lastPlan { Task { await ChatGPTAuth.signOut() } }
    }
}

/// Adding a provider: which one, its model, its key.
private struct AddProvider: View {
    let store: AIStore
    let done: () -> Void
    @State private var provider = AIProviderID.anthropic.rawValue
    @State private var model = ""
    @State private var key = ""
    @State private var baseURL = AICatalog.defaultCompatibleBaseURL
    @State private var signing: Task<Void, Never>?
    private var signingIn: Bool { signing != nil }
    @State private var problem: String?

    private var id: AIProviderID { AIProviderID(rawValue: provider) ?? .anthropic }
    /// ChatGPT pays with the user's plan: a sign-in page instead of a key
    /// (the shared ChatGPTAuth, the iPhone's own flow).
    private var chatgpt: Bool { id == .chatgpt }

    var body: some View {
        SettingsField("Add a provider", chatgpt
                      ? "Sign in on OpenAI’s page: your ChatGPT plan pays, no API key. The sign-in stays in this Mac’s Keychain."
                      : "Your key goes to this Mac’s Keychain and is sent only to the provider.") {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                HStack(spacing: MacTokens.space2) {
                    SettingsMenu(selection: $provider, options: AICatalog.providers.map { ($0.id.rawValue, $0.label) }, inForm: true)
                    SettingsMenu(selection: $model, options: AICatalog.info(id).models.map { ($0.id, $0.label) }, inForm: true)
                }
                if id == .openAICompatible {
                    SettingsTextField(placeholder: "Base URL", text: $baseURL, width: 408)
                }
                if chatgpt {
                    HStack(spacing: MacTokens.space2) {
                        SettingsButton(title: signingIn ? "Finish in your browser…" : "Sign in with ChatGPT", kind: .primary, disabled: signingIn) { signIn() }
                        SettingsButton(title: "Cancel", kind: .quiet) { signing?.cancel(); done() }
                    }
                    if let problem {
                        Text(problem).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.destructive)
                    }
                } else {
                    HStack(spacing: MacTokens.space2) {
                        SettingsTextField(placeholder: AICatalog.info(id).keyPlaceholder, text: $key, width: 300, secure: true)
                        SettingsButton(title: "Add", kind: .primary, disabled: AICatalog.requiresKey(id) && key.trimmingCharacters(in: .whitespaces).isEmpty) {
                            _ = store.add(provider: id, model: model.isEmpty ? (AICatalog.info(id).models.first?.id ?? "") : model,
                                          baseURL: id == .openAICompatible ? baseURL : nil, apiKey: key, makeDefault: false)
                            done()
                        }
                        SettingsButton(title: "Cancel", kind: .quiet, action: done)
                    }
                }
            }
        }
        .onAppear { model = AICatalog.info(id).models.first?.id ?? "" }
        .onChange(of: provider) { model = AICatalog.info(id).models.first?.id ?? ""; problem = nil }
    }

    /// OpenAI's page in the system sign-in sheet; the plan's models decide
    /// which one the provider starts on (the iPhone's AddProviderSheet).
    private func signIn() {
        problem = nil
        signing = Task {
            defer { signing = nil }
            do {
                let chosen = try await ChatGPTAuth.connect(wantedModel: model)
                // Cancel closed the form while the page was still open.
                guard !Task.isCancelled else { return }
                _ = store.add(provider: .chatgpt, model: chosen, baseURL: nil, apiKey: "", makeDefault: false)
                done()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

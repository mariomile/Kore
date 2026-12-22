import AppKit
import SwiftUI

/// Settings > AI in Kore (Tauri's ai-providers-section.tsx, ai-chat-section.tsx,
/// audio-memos-section.tsx): who answers, how it works, voice memos. Keys go
/// to the Keychain through the shared AIStore.
struct AISettings: View {
    @Environment(MacSession.self) private var session
    @State private var store = AIStore.shared
    @State private var claudeCode: Bool?
    @State private var codex: Bool?
    @State private var adding = false
    @State private var instructions = ChatSettings.customInstructions

    var body: some View {
        DirectionHero(from: ["Logo-claude", "Logo-openai", "Logo-gemini"], to: ["Kore"])
            .padding(.top, -MacTokens.space4)
            .padding(.bottom, MacTokens.space8)
        SettingsSection("Who answers") {
            CLIRow(name: "Claude Code", logo: "Logo-claude", installed: claudeCode,
                   ready: "On this Mac · answers on your Claude subscription",
                   missing: "Not installed. Get it at claude.com/claude-code, then run `claude` once in Terminal.")
            CLIRow(name: "Codex", logo: "Logo-openai", installed: codex,
                   ready: "On this Mac · answers on your ChatGPT plan",
                   missing: "Not installed. Run `npm i -g @openai/codex`, then `codex login` once in Terminal.")
            ForEach(store.providers) { config in ProviderRow(config: config, store: store) }
            if adding {
                AddProvider(store: store) { adding = false }
            } else {
                SettingsButton(title: "Add provider", icon: "Plus", kind: .link) { adding = true }
                    .padding(.horizontal, MacTokens.space4 + 4).padding(.vertical, 10)
            }
        }
        SettingsSection("How it works") {
            LabeledRow("Changes notes for you", "Directly, with an Undo in the chat. Private notes stay off limits.") {
                SettingsPill(text: "Always on")
            }
            SettingsField("Instructions", "Sent with every AI chat (up to 20,000 characters). Kore’s note-search, citation, and privacy rules still apply.") {
                TextEditor(text: $instructions)
                    .font(MacTokens.font(MacTokens.textSm))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(height: 110)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(MacTokens.textMuted.opacity(0.22), lineWidth: 1).allowsHitTesting(false))
                    .overlay(alignment: .topLeading) {
                        if instructions.isEmpty {
                            Text("Be concise. Challenge my assumptions and ask clarifying questions.")
                                .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textMuted)
                                .padding(.horizontal, 13).padding(.vertical, 8).allowsHitTesting(false)
                        }
                    }
                    .onChange(of: instructions) { ChatSettings.customInstructions = instructions }
                HStack {
                    Spacer()
                    SettingsButton(title: "Use default", kind: .link, disabled: instructions.isEmpty) { instructions = "" }
                }
            }
        }
        PromptsSettings()
        McpToolsSettings()
        if let vault = session.store {
            PersonalitiesSettings().environment(vault)
            AutomationsSettings().environment(vault)
        }
        SettingsSection("Voice memos") {
            SettingsSwitch("Transcription auto-format", "Use AI to add punctuation, paragraphs, and light Markdown while preserving the original meaning.",
                           isOn: Binding(get: { store.transcriptionFormat }, set: { store.transcriptionFormat = $0 }))
            if let provider = store.providers.map(\.provider).first(where: { !AICatalog.transcriptionModels($0).isEmpty }) {
                SettingsField("\(AICatalog.info(provider).label) transcription model", "The speech-to-text model for voice notes. Chat models are a separate choice and never used here.") {
                    SettingsMenu(selection: Binding(get: { store.transcriptionModel(provider) }, set: { store.setTranscriptionModel(provider, $0) }),
                                 options: AICatalog.transcriptionModels(provider).map { ($0.id, $0.label) }, width: 280)
                }
            } else {
                SettingsNote("Add an OpenAI or Google provider above to choose the model that transcribes your voice notes.")
            }
        }
        .task {
            claudeCode = await Task.detached { ClaudeCodeEngine.installed }.value
            codex = await Task.detached { CodexEngine.installed }.value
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

/// An agent CLI on this Mac: its logo, name and whether chat can use it.
private struct CLIRow: View {
    let name: String
    let logo: String
    let installed: Bool?
    let ready: String
    let missing: String

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            SettingsTile(icon: nil, image: logo)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(name).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                    Text("CLI").font(MacTokens.font(11, .medium)).foregroundStyle(MacTokens.textMuted)
                        .padding(.horizontal, 5).frame(height: 16)
                        .background(RoundedRectangle(cornerRadius: 4).fill(MacTokens.surfaceActive))
                }
                Text(installed == nil ? "Checking…" : installed == true ? ready : missing)
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: MacTokens.space2)
            if installed == true { SettingsPill(text: "Ready") }
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, 10)
    }
}

/// A provider added with a key: its mark, key hint, model menu, Default, remove.
private struct ProviderRow: View {
    let config: AIProviderConfig
    let store: AIStore

    var body: some View {
        let isDefault = store.defaultProvider?.id == config.id
        HStack(spacing: MacTokens.space3) {
            SettingsTile(icon: "Sparkles", image: config.info.logo)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(config.label).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                    Text("API key").font(MacTokens.font(11, .medium)).foregroundStyle(MacTokens.textMuted)
                        .padding(.horizontal, 5).frame(height: 16)
                        .background(RoundedRectangle(cornerRadius: 4).fill(MacTokens.surfaceActive))
                }
                Text(config.keyHint.isEmpty ? "No API key" : "API key ·····\(config.keyHint)")
                    .font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted)
            }
            Spacer(minLength: MacTokens.space2)
            SettingsMenu(selection: Binding(get: { config.model }, set: { store.setDefaultModel(config.id, $0) }),
                         options: store.models(for: config).map { ($0.id, $0.label) }, width: 190)
            if isDefault {
                Text("Default").font(MacTokens.font(MacTokens.text2xs, .medium)).foregroundStyle(MacTokens.accentSoftText)
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(Capsule().fill(MacTokens.accentSoft))
            } else {
                SettingsButton(title: "Make default", kind: .link) { store.makeDefault(config.id) }
            }
            StripButton(icon: "Close", help: "Remove \(config.label)") { store.remove(config.id) }
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, 10)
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

    /// ChatGPT sign-in is the iPhone's own flow; the Mac adds keys.
    private static let addable = AICatalog.providers.filter { $0.id != .chatgpt }
    private var id: AIProviderID { AIProviderID(rawValue: provider) ?? .anthropic }

    var body: some View {
        SettingsField("Add provider", "Your key goes to this Mac’s Keychain and is sent only to the provider.") {
            VStack(alignment: .leading, spacing: MacTokens.space2) {
                HStack(spacing: MacTokens.space2) {
                    SettingsMenu(selection: $provider, options: Self.addable.map { ($0.id.rawValue, $0.label) }, width: 180)
                    SettingsMenu(selection: $model, options: AICatalog.info(id).models.map { ($0.id, $0.label) }, width: 220)
                }
                if id == .openAICompatible {
                    SettingsTextField(placeholder: "Base URL", text: $baseURL, width: 408)
                }
                HStack(spacing: MacTokens.space2) {
                    SecureField("", text: $key, prompt: Text(AICatalog.info(id).keyPlaceholder).foregroundStyle(MacTokens.textMuted))
                        .textFieldStyle(.plain)
                        .font(MacTokens.font(MacTokens.textSm))
                        .padding(.horizontal, 10).frame(width: 300, height: 32)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(MacTokens.surface))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(MacTokens.textMuted.opacity(0.22), lineWidth: 1).allowsHitTesting(false))
                    SettingsButton(title: "Add", kind: .primary, disabled: AICatalog.requiresKey(id) && key.trimmingCharacters(in: .whitespaces).isEmpty) {
                        _ = store.add(provider: id, model: model.isEmpty ? (AICatalog.info(id).models.first?.id ?? "") : model,
                                      baseURL: id == .openAICompatible ? baseURL : nil, apiKey: key, makeDefault: store.providers.isEmpty)
                        done()
                    }
                    SettingsButton(title: "Cancel", action: done)
                }
            }
        }
        .onAppear { model = AICatalog.info(id).models.first?.id ?? "" }
        .onChange(of: provider) { model = AICatalog.info(id).models.first?.id ?? "" }
    }
}

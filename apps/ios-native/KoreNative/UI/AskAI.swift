import Observation
import SwiftUI
import UIKit

// Ask AI on selected text: the editor's selection menu entry. The user's
// saved prompts, then the built-in set, run on the default provider; the
// answer streams into a preview, and Accept puts it in the note the way the
// prompt says (replace the selection, or insert below it). The same flow as
// the Tauri editor's AI menu (editor/ai-menu, ai/selection-prompts.ts).


/// The streaming run behind the preview.
@MainActor
@Observable
final class AskAIRun {
    enum Phase { case idle, streaming, done, failed(String) }

    private(set) var phase = Phase.idle
    private(set) var text = ""
    private(set) var prompt: AIPrompt?
    private(set) var config: AIProviderConfig?
    private var task: Task<Void, Never>?
    private let selection: String
    private let isPrivate: () -> Bool

    init(selection: String, isPrivate: @escaping () -> Bool) {
        self.selection = selection
        self.isPrivate = isPrivate
    }

    var streaming: Bool { if case .streaming = phase { true } else { false } }

    /// Runs `prompt` on `override` or the default provider.
    func start(_ prompt: AIPrompt, on override: AIProviderConfig? = nil) {
        task?.cancel()
        self.prompt = prompt
        text = ""
        guard var config = override ?? AIStore.shared.defaultProvider else {
            phase = .failed("Add an AI provider in Settings to use AI prompts.")
            return
        }
        // The privacy gate, checked live and failing closed: a private note's
        // content never reaches a provider.
        guard !isPrivate() else {
            phase = .failed("This note is marked private, so its content is never sent to an AI provider.")
            return
        }
        if override == nil { config = AIStore.shared.defaultProvider ?? config }
        self.config = config
        phase = .streaming
        let rendered = AIBuiltIns.render(prompt.body, selection: selection)
        task = Task {
            do {
                for try await delta in LLM.stream(config, system: LLMWire.transformSystemPrompt, prompt: rendered) {
                    text += delta
                }
                phase = .done
            } catch is CancellationError {
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() { task?.cancel() }
}

/// The sheet: pick a prompt, watch the answer stream, accept it where it belongs.
struct AskAISheet: View {
    let selection: String
    /// Puts the result in the note; false when the selection is gone.
    let apply: (String, AIPrompt.Mode) -> Bool
    let dismissed: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var store = AIStore.shared
    @State private var run: AskAIRun
    @State private var query = ""
    @State private var settings = false
    @State private var applyFailed = false
    @FocusState private var searching: Bool

    init(selection: String, isPrivate: @escaping () -> Bool, apply: @escaping (String, AIPrompt.Mode) -> Bool, dismissed: @escaping () -> Void) {
        self.selection = selection
        self.apply = apply
        self.dismissed = dismissed
        _run = State(initialValue: AskAIRun(selection: selection, isPrivate: isPrivate))
    }

    var body: some View {
        NavigationStack {
            Group {
                if run.prompt == nil { picker } else { preview }
            }
            .background(Color(token: Tokens.surfaceApp))
            .navigationTitle(run.prompt?.label ?? "Ask AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { discard() } label: { Label("Close", image: "Close") }
                        .accessibilityIdentifier("ask-ai-close")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(28)
        .sheet(isPresented: $settings) { NavigationStack { AIPage() } }
        .onDisappear { run.cancel(); dismissed() }
    }

    // MARK: Picker

    private var picker: some View {
        List {
            Section {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: "Search", size: 18).foregroundStyle(Color(token: Tokens.textMuted))
                    TextField("Filter, or ask anything", text: $query)
                        .focused($searching)
                        .submitLabel(.go)
                        .onSubmit { adHoc() }
                        .accessibilityIdentifier("ask-ai-query")
                }
                .frame(minHeight: 44)
            }
            if store.providers.isEmpty {
                Section {
                    Button { settings = true } label: {
                        Label { Text("Add an AI provider in Settings…").foregroundStyle(Color(token: Tokens.text)) } icon: {
                            KoreIcon(name: "Plus", size: 20).foregroundStyle(Color(token: Tokens.accent))
                        }
                        .frame(minHeight: 44)
                    }
                }
            } else {
                Section {
                    ForEach(AIBuiltIns.filtered(saved: store.prompts, query: query)) { prompt in
                        Button { run.start(prompt) } label: {
                            HStack(spacing: Tokens.space3) {
                                KoreIcon(name: "Sparkles", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                                Text(prompt.label).font(.inter(16)).foregroundStyle(Color(token: Tokens.text))
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("ask-ai-prompt-\(prompt.id)")
                        .listRowSeparator(.hidden)
                    }
                    if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button { adHoc() } label: {
                            HStack(spacing: Tokens.space3) {
                                KoreIcon(name: "Pencil", size: 20).foregroundStyle(Color(token: Tokens.accent))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(query.trimmingCharacters(in: .whitespaces)).font(.inter(16)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                                    Text("Run as a prompt").font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted))
                                }
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                    }
                }
            }
        }
        .font(.inter(15))
        .listRowSeparator(.hidden)
        .koreList()
    }

    private func adHoc() {
        let asked = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty, !store.providers.isEmpty else { return }
        run.start(AIPrompt(id: "ad-hoc-query", label: asked, body: asked, mode: .replace))
    }

    // MARK: Preview

    private var preview: some View {
        VStack(spacing: 0) {
            PageScroll {
                VStack(alignment: .leading, spacing: Tokens.space3) {
                    if case .failed(let message) = run.phase {
                        notice(message, tone: Tokens.destructive)
                    }
                    if applyFailed {
                        notice("The selection changed in the note, so there is nowhere to put this. Run it again.", tone: Tokens.warning)
                    }
                    if run.text.isEmpty, run.streaming {
                        HStack(spacing: Tokens.space2) {
                            ProgressView()
                            Text("Thinking…").font(.inter(15)).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                    } else if !run.text.isEmpty {
                        Text(run.text)
                            .font(.inter(16))
                            .foregroundStyle(Color(token: Tokens.text))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Tokens.space4)
                            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
                            .accessibilityIdentifier("ask-ai-result")
                    }
                }
                .padding(.horizontal, Tokens.space4)
                .padding(.top, Tokens.space3)
            }
            actions
        }
    }

    private func notice(_ text: String, tone: UIColor) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
            KoreIcon(name: "AlertTriangle", size: 18).foregroundStyle(Color(token: tone))
                .onFirstTextLine(capHeight: Tokens.inter(14).capHeight)
            Text(text).font(.inter(14)).foregroundStyle(Color(token: tone)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(Tokens.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: tone).opacity(0.1)))
    }

    private var actions: some View {
        let mode = run.prompt?.mode ?? .replace
        let ready = !run.text.isEmpty && !run.streaming
        return VStack(spacing: Tokens.space2) {
            Button { accept(mode) } label: {
                Text(mode == .replace ? "Replace selection" : "Insert below")
                    .font(.inter(16, .semibold))
                    .foregroundStyle(Color(token: Tokens.textOnAccent))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Capsule().fill(Color(token: Tokens.accentFill)).opacity(ready ? 1 : 0.4))
            }
            .buttonStyle(PressScaleStyle())
            .disabled(!ready)
            .accessibilityIdentifier("ask-ai-accept")
            HStack(spacing: Tokens.space2) {
                pill("Retry", icon: "Refresh") { if let prompt = run.prompt { run.start(prompt, on: run.config) } }
                    .accessibilityIdentifier("ask-ai-retry")
                Menu {
                    ForEach(store.providers) { config in
                        Menu(config.label) {
                            ForEach(models(config)) { option in
                                Button(option.label) {
                                    var picked = config
                                    picked.model = option.id
                                    if let prompt = run.prompt { run.start(prompt, on: picked) }
                                }
                            }
                        }
                    }
                } label: {
                    pillLabel("Another model", icon: "ChevronDown")
                }
                .accessibilityLabel("Retry with another model")
                pill(mode == .replace ? "Insert below" : "Replace selection", icon: nil) { accept(mode == .replace ? .append : .replace) }
                    .disabled(!ready)
                    .opacity(ready ? 1 : 0.4)
                    .accessibilityIdentifier("ask-ai-accept-alternate")
            }
            Button("Discard") { discard() }
                .font(.inter(15, .medium))
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .frame(minHeight: 44)
                .accessibilityIdentifier("ask-ai-discard")
        }
        .padding(.horizontal, Tokens.space4)
        .padding(.top, Tokens.space2)
        .padding(.bottom, Tokens.space2)
    }

    private func models(_ config: AIProviderConfig) -> [AIModelOption] {
        var list = store.models(for: config)
        if !list.contains(where: { $0.id == config.model }) {
            list.insert(AIModelOption(id: config.model, label: AICatalog.modelLabel(config.provider, config.model), contextWindow: 0), at: 0)
        }
        return list
    }

    private func pill(_ title: String, icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) { pillLabel(title, icon: icon) }.buttonStyle(PressScaleStyle())
    }

    private func pillLabel(_ title: String, icon: String?) -> some View {
        HStack(spacing: Tokens.space1) {
            if let icon { KoreIcon(name: icon, size: 14) }
            Text(title).font(.inter(13, .medium)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(Color(token: Tokens.textSecondary))
        .padding(.horizontal, Tokens.space3)
        .frame(minHeight: 36)
        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
        .frame(minHeight: 44)
        .contentShape(Capsule())
    }

    private func accept(_ mode: AIPrompt.Mode) {
        if apply(run.text, mode) { dismiss() } else { applyFailed = true }
    }

    private func discard() {
        run.cancel()
        dismiss()
    }
}

// MARK: - From the editor

enum AskAI {
    /// Whether the selection menu offers Ask AI: never in a private note.
    static func available(text: String) -> Bool { !NoteText.isPrivate(text) }

    /// Shows the sheet over the editor. `isPrivate` re-reads the note at
    /// run time (the live flag, failing closed); `apply` edits the note.
    @MainActor
    static func present(from view: UIView, selection: String, isPrivate: @escaping () -> Bool, apply: @escaping (String, AIPrompt.Mode) -> Bool, dismissed: @escaping () -> Void) {
        let host = UIHostingController(rootView: AskAISheet(selection: selection, isPrivate: isPrivate, apply: apply, dismissed: dismissed))
        host.modalPresentationStyle = .pageSheet
        var top = view.window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        top?.present(host, animated: true)
    }
}

import Observation
import SwiftUI
import UIKit

// Ask AI on selected text: the editor's selection menu entry. The user's
// saved prompts, then the built-in set, run on the default provider; the
// answer streams into a preview, and Accept puts it in the note the way the
// prompt says (replace the selection, or insert below it). The same flow as
// the Tauri editor's AI menu (editor/ai-menu, ai/selection-prompts.ts).

/// The built-in prompt set (`BUILT_IN_AI_PROMPTS`), with the same bodies.
enum AIBuiltIns {
    private static let filler = "Do not wrap the response in quotes. Do not translate the text. Preserve the original Markdown formatting, including [[wikilinks]] and #tags."

    private static func prompt(_ slug: String, _ label: String, _ mode: AIPrompt.Mode, _ body: String) -> AIPrompt {
        AIPrompt(id: "built-in:\(slug)", label: label, body: body, mode: mode)
    }

    private static let quoted = "\"\"\"\n{{selectedText}}\n\"\"\""

    static let all: [AIPrompt] = [
        prompt("fix-grammar", "Fix spelling and grammar", .replace, "Correct the text in triple quotes below into standard English and fix the grammar. Make your best effort; change nothing that is already correct.\n\n\(quoted)\n\nDo not return anything other than the corrected text. \(filler)"),
        prompt("copy-editor", "Act as a copy editor", .replace, "Act as a copy editor. Go through the text in triple quotes below. Edit it for spelling mistakes, grammar issues, punctuation, and generally for readability and flow. Format the text into appropriately sized paragraphs. Make your best effort.\n\n\(quoted)\n\nReturn only the edited text. If in doubt, or you can't make edits, just return the original text. \(filler)"),
        prompt("rephrase", "Rephrase my writing", .replace, "Rewrite the text in triple quotes below in your own words. Rephrase the text, keeping the meaning.\n\n\(quoted)\n\nDo not return anything other than the rephrased text. \(filler)"),
        prompt("simplify", "Simplify and condense my writing", .replace, "The following text in triple quotes below has already been written:\n\n\(quoted)\n\nSimplify and condense the writing. Do not return anything other than the simplified writing. \(filler)"),
        prompt("format-paragraphs", "Format paragraphs", .replace, "Format the text in triple quotes below into paragraphs.\n\n\(quoted)\n\nDo not return anything other than the formatted text. \(filler)"),
        prompt("short-summary", "Write a short summary", .append, "Summarize the text in triple quotes below but keep it concise. Summarize using plain and simple language and keep the same tense.\n\n\(quoted)\n\nDo not return anything other than the summary. \(filler)"),
        prompt("takeaways", "List key takeaways", .append, "My notes are below in triple quotes:\n\n\(quoted)\n\nWrite a Markdown list (using dashes) of key takeaways from my notes. Write at least 3 items. Do not return anything other than the list. \(filler)"),
        prompt("action-items", "List action items", .append, "My note is below in triple quotes:\n\n\(quoted)\n\nWrite a todo list of action items from my note using the following format:\n\n- [ ] <first action item>\n- [ ] <second action item>\n\nOnly include actions actually implied by the note. Do not return anything other than the todo list. \(filler)"),
        prompt("points-to-document", "Points to document", .replace, "Turn the points in triple quotes below into a quick document on the subject. Try to be as pithy and straightforward as possible. Bold key arguments. Use Markdown to cleanly format the output.\n\n\(quoted)\n\nDo not return anything other than the document. \(filler)"),
        prompt("continuation", "Write the next paragraph", .append, "The following text in triple quotes below has already been written:\n\n\(quoted)\n\nWrite the next paragraph, keeping the same voice and style. Stay on the same topic. Write at least 3 sentences. Do not repeat the existing text. \(filler)"),
        prompt("backlinks", "Decorate my writing with backlinks", .replace, "Decorate the text in triple quotes below with backlinks. Keep the original text, but surround each person name, company name, place, and project with double square brackets, so a person named Jerry becomes [[Jerry]]. If it starts with a capital letter, backlink it. Do not include actions or verbs.\n\n\(quoted)\n\nDo not return anything other than the decorated text. \(filler)"),
    ]

    private static let placeholder = try! NSRegularExpression(pattern: #"\{\{\s*selectedText\s*\}\}"#)

    /// `renderSelectionPrompt`: every `{{selectedText}}` is replaced by the
    /// selection, verbatim; a body without one gets the selection appended
    /// as fenced context.
    static func render(_ body: String, selection: String) -> String {
        let whole = NSRange(body.startIndex..., in: body)
        let matches = placeholder.matches(in: body, range: whole)
        guard !matches.isEmpty else {
            return "\(body)\n\nUse the following text in triple quotes as context for your response:\n\"\"\"\n\(selection)\n\"\"\""
        }
        var out = body as NSString
        for match in matches.reversed() { out = out.replacingCharacters(in: match.range, with: selection) as NSString }
        return out as String
    }

    /// The menu's order: the user's saved prompts, then the built-ins, filtered on the label.
    static func filtered(saved: [AIPrompt], query: String) -> [AIPrompt] {
        let all = saved + Self.all
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return needle.isEmpty ? all : all.filter { $0.label.lowercased().contains(needle) }
    }
}

/// Where an accepted result goes in the note, as a pure edit.
enum SelectionEdit {
    /// The range to change and what to put there: the selection replaced
    /// (its outer spaces kept), or the result below the selection's last line.
    static func edit(in text: String, range: NSRange, result: String, mode: AIPrompt.Mode) -> (range: NSRange, replacement: String) {
        let ns = text as NSString
        let answer = result.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .replace:
            let selected = ns.substring(with: range)
            let lead = String(selected.prefix { $0 == " " || $0 == "\t" })
            let trail = String(selected.reversed().prefix { $0 == " " || $0 == "\t" || $0 == "\n" }.reversed())
            return (range, lead + answer + trail)
        case .append:
            let line = ns.lineRange(for: NSRange(location: NSMaxRange(range), length: 0))
            var end = NSMaxRange(line)
            if end > line.location, ns.substring(with: NSRange(location: end - 1, length: 1)) == "\n" { end -= 1 }
            return (NSRange(location: end, length: 0), "\n\n" + answer)
        }
    }

    /// The selection where it is now: its range if the text there still
    /// matches, else its first occurrence; nil when it is gone.
    static func locate(_ selected: String, near range: NSRange, in text: String) -> NSRange? {
        let ns = text as NSString
        if NSMaxRange(range) <= ns.length, ns.substring(with: range) == selected { return range }
        let found = ns.range(of: selected)
        return found.location == NSNotFound ? nil : found
    }
}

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
            ScrollView {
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
        HStack(alignment: .top, spacing: Tokens.space2) {
            KoreIcon(name: "AlertTriangle", size: 18).foregroundStyle(Color(token: tone))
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

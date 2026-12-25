import AppKit
import SwiftUI

/// The editor's AI menu (Tauri's ⌘⇧J): select text, pick a prompt (yours,
/// then the built-ins, shared Chat/AIPrompts.swift), read the answer in a card under
/// the selection, then Replace or Insert below. Nothing touches the note
/// until you choose, and the change is one Undo.
@MainActor
enum AISelection {
    private static var popover: NSPopover?
    private static let privacy = "Its content is never sent to an AI."

    static func show(in view: MacNoteTextView, vault: Vault) {
        let text = view.string as NSString
        var range = view.selectedRange()
        // No selection: the caret's paragraph.
        if range.length == 0 {
            range = text.paragraphRange(for: range)
            if range.length > 0, text.character(at: NSMaxRange(range) - 1) == 10 { range.length -= 1 }
        }
        let selection = text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selection.isEmpty else { NSSound.beep(); return }
        let menu = NSMenu(title: "AI")
        let header = NSMenuItem(title: "Ask AI about the selection", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        guard !NoteText.isPrivate(view.string) else {
            let alert = NSAlert()
            alert.messageText = "This note is private"
            alert.informativeText = privacy
            alert.runModal()
            return
        }
        let saved = AIStore.shared.prompts
        for (index, prompt) in AIBuiltIns.filtered(saved: saved, query: "").enumerated() {
            if index == saved.count, !saved.isEmpty { menu.addItem(.separator()) }
            let item = NSMenuItem(title: prompt.label, action: #selector(Target.pick(_:)), keyEquivalent: "")
            item.target = Target.shared
            item.representedObject = Pick(prompt: prompt, range: range, selection: selection, view: view, vault: vault)
            item.showIcon(NSImage.kore(prompt.mode == .replace ? "Pencil" : "Plus", size: 14, color: MacTokens.ns(.textSecondary)))
            menu.addItem(item)
        }
        let rect = anchor(in: view, range: range)
        menu.popUp(positioning: nil, at: NSPoint(x: rect.minX, y: rect.maxY + 4), in: view)
    }

    private static func anchor(in view: MacNoteTextView, range: NSRange) -> NSRect {
        guard let window = view.window else { return .zero }
        let screen = view.firstRect(forCharacterRange: NSRange(location: range.location, length: 0), actualRange: nil)
        let inWindow = window.convertFromScreen(screen)
        let local = view.convert(inWindow, from: nil)
        let end = view.convert(window.convertFromScreen(view.firstRect(forCharacterRange: NSRange(location: NSMaxRange(range), length: 0), actualRange: nil)), from: nil)
        return NSRect(x: local.minX, y: min(local.minY, end.minY), width: max(1, abs(end.maxX - local.minX)), height: abs(end.maxY - local.minY) + local.height)
    }

    fileprivate final class Pick: NSObject {
        let prompt: AIPrompt, range: NSRange, selection: String
        /// The text under `range` as picked, to find it again after edits.
        let original: String
        weak var view: MacNoteTextView?
        let vault: Vault
        init(prompt: AIPrompt, range: NSRange, selection: String, view: MacNoteTextView, vault: Vault) {
            self.prompt = prompt; self.range = range; self.selection = selection; self.view = view; self.vault = vault
            original = (view.string as NSString).substring(with: range)
        }
    }

    fileprivate final class Target: NSObject {
        static let shared = Target()
        @objc func pick(_ item: NSMenuItem) {
            guard let pick = item.representedObject as? Pick else { return }
            MainActor.assumeIsolated { AISelection.run(pick) }
        }
    }

    fileprivate static func run(_ pick: Pick) {
        guard let view = pick.view else { return }
        popover?.close()
        let model = AIResultModel(prompt: pick.prompt) { answer(pick, by: $0) }
        let card = AIResultCard(model: model,
                                replace: { apply(pick, model.text, replace: true) },
                                insert: { apply(pick, model.text, replace: false) },
                                close: { popover?.close() })
        let host = NSHostingController(rootView: card)
        host.sizingOptions = [.preferredContentSize]
        let pop = NSPopover()
        pop.contentViewController = host
        pop.behavior = .transient
        pop.animates = true
        popover = pop
        pop.show(relativeTo: anchor(in: view, range: pick.range), of: view, preferredEdge: .maxY)
        model.start()
    }

    /// The prompt's answer from `choice` itself: on the device, as an agent
    /// CLI, or from its provider. The note may have turned private since the
    /// card opened, so every run asks again.
    private static func answer(_ pick: Pick, by choice: ChatModelChoice) -> AsyncThrowingStream<String, Error> {
        guard let view = pick.view, !NoteText.isPrivate(view.string) else {
            return AsyncThrowingStream { $0.finish(throwing: LLM.Failure(message: "This note is private. \(privacy)")) }
        }
        let system = LLMWire.transformSystemPrompt
        let prompt = AIBuiltIns.render(pick.prompt.body, selection: pick.selection)
        func text(from engine: ChatEngine) -> AsyncThrowingStream<String, Error> {
            engine.text(for: prompt, tools: VaultTools(vault: pick.vault, allowPrivate: false))
        }
        if DemoEngine.on { return text(from: DemoEngine()) }
        if let host = choice.host {
            return text(from: host.engine(system: system + " Do not use any tools.", model: choice.model, effort: ChatSettings.effort))
        }
        if choice.onDevice { return AppleEngine.stream(system: system, prompt: prompt) }
        guard let config = choice.config else { return AsyncThrowingStream { $0.finish(throwing: ChatError.noKey) } }
        return LLM.stream(config, system: system, prompt: prompt)
    }

    private static func apply(_ pick: Pick, _ result: String, replace: Bool) {
        popover?.close()
        guard let view = pick.view, !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let range = SelectionEdit.locate(pick.original, near: pick.range, in: view.string)
        else { return }
        let edit = SelectionEdit.edit(in: view.string, range: range, result: result, mode: replace ? .replace : .append)
        guard view.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        view.textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
        view.didChangeText()
        view.setSelectedRange(NSRange(location: edit.range.location + (edit.replacement as NSString).length, length: 0))
        view.window?.makeFirstResponder(view)
    }
}

/// One prompt's run behind the card: its words as they stream in, and the
/// model they come from.
@MainActor
@Observable
final class AIResultModel {
    typealias Answer = @MainActor (ChatModelChoice) -> AsyncThrowingStream<String, Error>

    let prompt: AIPrompt
    private(set) var choice: ChatModelChoice
    private(set) var text = ""
    private(set) var error: String?
    private(set) var working = false
    private let answer: Answer
    @ObservationIgnored nonisolated(unsafe) private var task: Task<Void, Never>?

    init(prompt: AIPrompt, choice: ChatModelChoice = ChatSettings.model, answer: @escaping Answer) {
        self.prompt = prompt
        self.choice = choice
        self.answer = answer
    }

    /// Runs the prompt, afresh when it already ran: on `other`, else on the
    /// model of the last run. The default model stays what it is.
    func start(on other: ChatModelChoice? = nil) {
        task?.cancel()
        if let other { choice = other }
        text = ""
        error = nil
        working = true
        let stream = answer(choice)
        task = Task { [weak self] in
            var failure: String?
            do {
                for try await chunk in stream {
                    guard let self, !Task.isCancelled else { return }
                    self.text += chunk
                }
            } catch is CancellationError {
            } catch {
                failure = error.localizedDescription
            }
            // A run that a retry replaced says nothing about the new one.
            guard let self, !Task.isCancelled else { return }
            self.error = failure
            self.working = false
        }
    }

    func cancel() { task?.cancel() }

    deinit { task?.cancel() }
}

private struct AIResultCard: View {
    let model: AIResultModel
    let replace: () -> Void
    let insert: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: "Sparkles", size: 14).foregroundStyle(MacTokens.accent)
                Text(model.prompt.label).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.textSecondary)
                Spacer()
                if model.working { ProgressView().controlSize(.small) }
            }
            ScrollView {
                Text(model.error ?? (model.text.isEmpty ? "Thinking…" : model.text))
                    .font(MacTokens.font(MacTokens.textSm))
                    .foregroundStyle(model.error != nil ? MacTokens.destructive : model.text.isEmpty ? MacTokens.textMuted : MacTokens.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 40, maxHeight: 260)
            HStack(spacing: MacTokens.space2) {
                HStack(spacing: 0) {
                    SettingsButton(title: "Retry", icon: "Refresh", kind: .link) { model.start() }
                    RetryModelMenu(current: model.choice) { model.start(on: $0) }
                }
                Spacer()
                SettingsButton(title: "Discard", kind: .link, action: close)
                let ready = !model.working && model.error == nil && !model.text.isEmpty
                if model.prompt.mode == .replace {
                    SettingsButton(title: "Insert below", disabled: !ready, action: insert)
                    SettingsButton(title: "Replace", kind: .primary, disabled: !ready, action: replace)
                } else {
                    SettingsButton(title: "Replace", disabled: !ready, action: replace)
                    SettingsButton(title: "Insert below", kind: .primary, disabled: !ready, action: insert)
                }
            }
        }
        .popoverCard(width: 420)
        // Discard, a choice or a click outside: the model stops there.
        .onDisappear { model.cancel() }
    }
}

/// The arrow beside Retry: the models of the chat's menu, the one that
/// answered marked. A pick runs the prompt again on that model, this once.
private struct RetryModelMenu: View {
    let current: ChatModelChoice
    let pick: (ChatModelChoice) -> Void

    var body: some View {
        Menu {
            ModelOptions(sections: AIStore.shared.modelSections(current: current), shown: \.listed, picked: current, pick: pick)
        } label: {
            KoreIcon(name: "ChevronDown", size: 12, spoken: "Retry with another model, now \(current.macName)")
                .foregroundStyle(MacTokens.accent)
                .frame(width: 24, height: 26)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Retry with another model")
        .accessibilityIdentifier("ai-retry-model")
    }
}

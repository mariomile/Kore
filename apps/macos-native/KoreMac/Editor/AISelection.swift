import AppKit
import SwiftUI

/// The editor's AI menu (Tauri's ⌘⇧J): select text, pick a prompt (yours,
/// then the built-ins, shared Chat/AIPrompts.swift), read the answer in a card under
/// the selection, then Replace or Insert below. Nothing touches the note
/// until you choose, and the change is one Undo.
@MainActor
enum AISelection {
    private static var popover: NSPopover?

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
            alert.informativeText = "Its content is never sent to an AI."
            alert.runModal()
            return
        }
        let saved = AIStore.shared.prompts
        for (index, prompt) in AIBuiltIns.filtered(saved: saved, query: "").enumerated() {
            if index == saved.count, !saved.isEmpty { menu.addItem(.separator()) }
            let item = NSMenuItem(title: prompt.label, action: #selector(Target.pick(_:)), keyEquivalent: "")
            item.target = Target.shared
            item.representedObject = Pick(prompt: prompt, range: range, selection: selection, view: view, vault: vault)
            item.image = NSImage.kore(prompt.mode == .replace ? "Pencil" : "Plus", size: 14, color: MacTokens.ns(.textSecondary))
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
        let model = AIResultModel(prompt: pick.prompt)
        let card = AIResultCard(model: model,
                                replace: { apply(pick, model.text, replace: true) },
                                insert: { apply(pick, model.text, replace: false) },
                                retry: { model.start(pick.selection, vault: pick.vault) },
                                close: { popover?.close() })
        let host = NSHostingController(rootView: card)
        host.sizingOptions = [.preferredContentSize]
        let pop = NSPopover()
        pop.contentViewController = host
        pop.behavior = .transient
        pop.animates = true
        popover = pop
        pop.show(relativeTo: anchor(in: view, range: pick.range), of: view, preferredEdge: .maxY)
        model.start(pick.selection, vault: pick.vault)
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

@MainActor
@Observable
final class AIResultModel {
    let prompt: AIPrompt
    var text = ""
    var error: String?
    var working = false
    @ObservationIgnored nonisolated(unsafe) private var task: Task<Void, Never>?

    init(prompt: AIPrompt) { self.prompt = prompt }

    /// The default provider streams one answer; without one, the chat's agent CLI.
    func start(_ selection: String, vault: Vault) {
        task?.cancel()
        text = ""
        error = nil
        let rendered = AIBuiltIns.render(prompt.body, selection: selection)
        let stream: AsyncThrowingStream<String, Error>
        if let config = AIStore.shared.defaultProvider, AIStore.shared.apiKey(for: config) != nil || config.provider == .chatgpt {
            stream = LLM.stream(config, system: LLMWire.transformSystemPrompt, prompt: rendered)
        } else if let engine = MacChatEngine.make(system: LLMWire.transformSystemPrompt + " Do not use any tools.", profile: nil, vault: vault) {
            let replies = engine.reply(to: [ChatMessage(role: .user, text: rendered)], tools: VaultTools(vault: vault, allowPrivate: false))
            stream = AsyncThrowingStream { continuation in
                let inner = Task {
                    do {
                        for try await event in replies { if case .text(let chunk) = event { continuation.yield(chunk) } }
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
                continuation.onTermination = { _ in inner.cancel() }
            }
        } else {
            error = "Install Claude Code or Codex, or add a provider in Settings > AI in Kore."
            return
        }
        working = true
        task = Task { [weak self] in
            do {
                for try await chunk in stream {
                    guard let self, !Task.isCancelled else { break }
                    self.text += chunk
                }
            } catch is CancellationError {
            } catch {
                self?.error = error.localizedDescription
            }
            self?.working = false
        }
    }

    deinit { task?.cancel() }
}

private struct AIResultCard: View {
    let model: AIResultModel
    let replace: () -> Void
    let insert: () -> Void
    let retry: () -> Void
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
                SettingsButton(title: "Retry", icon: "Refresh", kind: .link, disabled: model.working, action: retry)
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
        .padding(MacTokens.space4)
        .frame(width: 420)
    }
}

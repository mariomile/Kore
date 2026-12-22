import SwiftUI

/// What opens Replace in vault, and the text it starts from.
struct VaultReplaceRequest: Identifiable {
    let seed: String
    let id = UUID()
}

/// Replace across every note (Tauri vault-replace-dialog.tsx over core
/// replace-scan.ts, the shared Vault/ReplaceScan.swift): scan, review, apply.
/// Nothing is written before the preview; a note changed since its preview is
/// refused and listed, and code, link addresses, frontmatter and titles are
/// counted but never rewritten. Match case and whole word start on, every
/// time, so an old "off" never widens today's replace.
struct VaultReplaceSheet: View {
    let seed: String
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.koreDismiss) private var dismiss
    @State private var needle = ""
    @State private var replacement = ""
    @State private var matchCase = true
    @State private var wholeWord = true
    @State private var preview: (options: ReplaceScan.Options, result: ReplacePreview)?
    @State private var busy = false
    @State private var undo: ReplaceLog?
    @State private var outcome: String?
    @FocusState private var focused: Bool

    private var options: ReplaceScan.Options { .init(needle: needle, matchCase: matchCase, wholeWord: wholeWord) }
    /// The preview only stands for the inputs it was made from.
    private var current: ReplacePreview? { preview?.options == options ? preview?.result : nil }
    private var ready: Bool { (current?.changeable ?? 0) > 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            Text("Replace in vault").font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
            HStack(spacing: MacTokens.space2) {
                SettingsTextField(placeholder: "Find", text: $needle, width: 262)
                    .focused($focused)
                    .accessibilityIdentifier("replace.find")
                    .onSubmit { Task { await scan() } }
                SettingsTextField(placeholder: "Replace with", text: $replacement, width: 262)
                    .accessibilityIdentifier("replace.with")
                    .onSubmit { Task { await scan() } }
            }
            HStack(spacing: MacTokens.space2) {
                OptionChip(title: "Match case", on: $matchCase)
                OptionChip(title: "Whole word", on: $wholeWord)
                Spacer()
                SettingsButton(title: busy ? "Scanning…" : "Preview", disabled: busy || needle.isEmpty) { Task { await scan() } }
                    .accessibilityIdentifier("replace.preview")
            }
            results
                .frame(maxWidth: .infinity, minHeight: 180, maxHeight: 300, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(MacTokens.surface))
            HStack(spacing: MacTokens.space2) {
                if let undo, !undo.isEmpty {
                    SettingsButton(title: "Undo last replace", icon: "Undo", disabled: busy) { Task { await revert(undo) } }
                }
                Spacer()
                SettingsButton(title: "Cancel", disabled: busy) { dismiss() }.keyboardShortcut(.cancelAction)
                SettingsButton(title: applyTitle, kind: .danger, disabled: busy || !ready) { Task { await apply() } }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("replace.apply")
            }
        }
        .padding(MacTokens.space6)
        .frame(width: 600)
        .onAppear { needle = seed; focused = true }
    }

    private var applyTitle: String {
        guard let current, ready else { return "Replace" }
        return "Replace \(current.liveMatches) in \(current.changeable) \(current.changeable == 1 ? "note" : "notes")"
    }

    @ViewBuilder private var results: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                if let outcome {
                    Text(outcome).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text)
                        .accessibilityIdentifier("replace.outcome")
                } else if let current {
                    if current.notes.isEmpty {
                        Text("No matches.").font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textMuted)
                    } else {
                        Text(summary(current)).font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.text)
                            .padding(.bottom, MacTokens.space2)
                            .accessibilityIdentifier("replace.summary")
                        ForEach(current.notes) { note in
                            HStack {
                                Text(note.title).lineLimit(1).truncationMode(.tail)
                                    .strikethrough(note.live == 0, color: MacTokens.textMuted.opacity(0.4))
                                Spacer()
                                Text(note.live > 0 ? "\(note.live)" : "\(note.matches.count) protected").monospacedDigit()
                                    .foregroundStyle(MacTokens.textMuted)
                            }
                            .font(MacTokens.font(MacTokens.textSm))
                            .foregroundStyle(note.live > 0 ? MacTokens.text : MacTokens.textMuted)
                            .padding(.horizontal, MacTokens.space2).frame(height: 24)
                        }
                    }
                } else {
                    Text("Nothing is written until you preview and confirm. Code, link targets, frontmatter and each note’s own title are never rewritten.")
                        .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(MacTokens.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func summary(_ result: ReplacePreview) -> String {
        var text = "\(result.liveMatches) \(result.liveMatches == 1 ? "match" : "matches") in \(result.changeable) \(result.changeable == 1 ? "note" : "notes")"
        if result.skippedMatches > 0 { text += " · \(result.skippedMatches) protected in code, links, frontmatter or titles" }
        return text
    }

    private func scan() async {
        guard !needle.isEmpty, !busy else { return }
        busy = true
        outcome = nil
        // The open note's last keystrokes reach disk first: the preview
        // describes what is on screen.
        session.liveHandle?.flush()
        let vault = store.vault, options = options
        let result = await Task.detached(priority: .userInitiated) { vault.replacePreview(options) }.value
        preview = (options, result)
        busy = false
    }

    private func apply() async {
        guard let current, ready, !busy else { return }
        busy = true
        let vault = store.vault, replacement = replacement
        let done = await Task.detached(priority: .userInitiated) { vault.applyReplace(current, replacement: replacement) }.value
        settle(done.log.writes.map(\.path))
        undo = done.log
        preview = nil
        let changed = done.log.writes.count
        outcome = "Replaced in \(changed) \(changed == 1 ? "note" : "notes")."
            + (done.failures.isEmpty ? "" : " Skipped: " + done.failures.joined(separator: ", ") + ".")
        busy = false
    }

    private func revert(_ log: ReplaceLog) async {
        busy = true
        let vault = store.vault
        let done = await Task.detached(priority: .userInitiated) { vault.undoReplace(log) }.value
        settle(log.writes.map(\.path))
        undo = nil
        outcome = "Put back \(done.restored) \(done.restored == 1 ? "note" : "notes")."
            + (done.failures.isEmpty ? "" : " Kept newer text in: " + done.failures.joined(separator: ", ") + ".")
        busy = false
    }

    /// Open editors, the list and Kore Cloud hear about every file written.
    private func settle(_ paths: [String]) {
        for path in Set(paths) {
            store.noteChangedOnDisk(path)
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        }
    }
}

/// An on/off option as a pill: on is a step up the surface ramp with a check.
private struct OptionChip: View {
    let title: String
    @Binding var on: Bool

    var body: some View {
        HStack(spacing: 4) {
            if on { KoreIcon(name: "Check", size: 12) }
            Text(title).font(MacTokens.font(MacTokens.textXs, .medium))
        }
        .foregroundStyle(on ? MacTokens.text : MacTokens.textSecondary)
        .padding(.horizontal, 10).frame(height: 26)
        .background(Capsule().fill(on ? MacTokens.surfaceActive : MacTokens.surface))
        .contentShape(Capsule())
        .onTapGesture { on.toggle() }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "on" : "off")
        .accessibilityAction(.default) { on.toggle() }
    }
}

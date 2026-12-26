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
    /// What a replace or its undo did, and the notes it left alone.
    @State private var outcome: (title: String, left: String?)?

    private var options: ReplaceScan.Options { .init(needle: needle, matchCase: matchCase, wholeWord: wholeWord) }
    /// The preview only stands for the inputs it was made from.
    private var current: ReplacePreview? { preview?.options == options ? preview?.result : nil }

    var body: some View {
        DialogCard(title: "Replace in vault", width: 560) {
            HStack(spacing: MacTokens.space3) {
                labeled("Find") {
                    DialogField(text: $needle, name: "Find", identifier: "replace.find", opens: true, submit: scanIfNew)
                }
                labeled("Replace with") {
                    DialogField(text: $replacement, name: "Replace with", identifier: "replace.with", submit: scanIfNew)
                }
            }
            HStack(spacing: MacTokens.space2) {
                OptionChip(title: "Match case", on: $matchCase)
                OptionChip(title: "Whole word", on: $wholeWord)
            }
            .padding(.top, MacTokens.space3)
            .padding(.bottom, MacTokens.space1)
            results
                .frame(height: 184)
                .padding(.top, MacTokens.space2)
        } foot: {
            if let undo, !undo.isEmpty {
                SettingsButton(title: "Undo", kind: .soft, disabled: busy) { Task { await revert(undo) } }
                    .accessibilityIdentifier("replace.undo")
            }
            if outcome != nil {
                SettingsButton(title: "Done", kind: .primary) { dismiss() }.keyboardShortcut(.defaultAction)
            } else {
                SettingsButton(title: "Cancel", kind: .soft, disabled: busy) { dismiss() }.keyboardShortcut(.cancelAction)
                if let current, current.changeable > 0 {
                    // Return only previews: writing over notes takes ⌘↩.
                    SettingsButton(title: applyTitle(current), kind: .danger, disabled: busy, keys: "⌘↩") { Task { await apply(current) } }
                        .keyboardShortcut(.return, modifiers: .command)
                        .accessibilityIdentifier("replace.apply")
                } else {
                    SettingsButton(title: busy ? "Reading the vault…" : "Preview", kind: .primary, disabled: busy || needle.isEmpty || current != nil, action: scanIfNew)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("replace.preview")
                }
            }
        }
        .onAppear { needle = seed }
        .onChange(of: options) { _, _ in outcome = nil }
        .onChange(of: replacement) { _, _ in outcome = nil }
    }

    private func labeled(_ label: String, @ViewBuilder field: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            Text(label).font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary).accessibilityHidden(true)
            field()
        }
    }

    private func applyTitle(_ preview: ReplacePreview) -> String {
        "Replace \(preview.liveMatches) in \(Self.notes(preview.changeable))"
    }

    private static func notes(_ count: Int) -> String { count == 1 ? "1 note" : "\(count) notes" }

    @ViewBuilder private var results: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 0) {
                if let outcome {
                    heading(outcome.title).accessibilityIdentifier("replace.outcome")
                    if let left = outcome.left { DialogText(left) }
                } else if let current {
                    if current.notes.isEmpty {
                        DialogText("No matches.")
                    } else {
                        heading(current.changeable == 0 ? "Nothing to replace"
                                : "\(current.liveMatches) \(current.liveMatches == 1 ? "match" : "matches") in \(Self.notes(current.changeable))")
                            .accessibilityIdentifier("replace.summary")
                        ForEach(current.notes) { ReplaceRow(note: $0) }
                    }
                } else {
                    DialogText("Nothing is written until you preview and confirm. Code, link targets, properties and each note’s own title are never rewritten.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func heading(_ words: String) -> some View {
        Text(words).font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text).frame(minHeight: MacTokens.rowSingle)
    }

    /// Return previews once: with its matches or what it did on screen, it does nothing.
    private func scanIfNew() {
        guard outcome == nil, current == nil else { return }
        Task { await scan() }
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

    private func apply(_ current: ReplacePreview) async {
        guard !busy else { return }
        busy = true
        let vault = store.vault, replacement = replacement
        let done = await Task.detached(priority: .userInitiated) { vault.applyReplace(current, replacement: replacement) }.value
        settle(done.log.writes.map(\.path))
        undo = done.log
        preview = nil
        outcome = ("Replaced in \(Self.notes(done.log.writes.count))", done.failures.isEmpty ? nil : "Skipped: " + done.failures.joined(separator: ", ") + ".")
        busy = false
    }

    private func revert(_ log: ReplaceLog) async {
        busy = true
        let vault = store.vault
        let done = await Task.detached(priority: .userInitiated) { vault.undoReplace(log) }.value
        settle(log.writes.map(\.path))
        undo = nil
        outcome = ("Put back \(Self.notes(done.restored))", done.failures.isEmpty ? nil : "Kept newer text in: " + done.failures.joined(separator: ", ") + ".")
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

/// A note with matches: how many change, and how many stay as they are.
private struct ReplaceRow: View {
    let note: ReplaceHits

    var body: some View {
        let changes = note.live > 0, kept = note.matches.count - note.live
        HStack(spacing: MacTokens.space2) {
            KoreIcon(name: changes ? "Note" : "Lock", size: 16)
                .foregroundStyle(changes ? MacTokens.textSecondary : MacTokens.textMuted)
            Text(note.title).lineLimit(1).truncationMode(.tail)
                .foregroundStyle(changes ? MacTokens.text : MacTokens.textSecondary)
            Text((note.path as NSString).deletingLastPathComponent)
                .font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary)
                .lineLimit(1).truncationMode(.head)
            Spacer(minLength: MacTokens.space2)
            if kept > 0 { Text("\(kept) protected").font(MacTokens.secondary).foregroundStyle(MacTokens.textSecondary) }
            if changes { Text(note.live, format: .number).foregroundStyle(MacTokens.textSecondary) }
        }
        .font(MacTokens.row)
        .monospacedDigit()
        .frame(height: 32)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("replace.note")
    }
}

/// An on/off option as a pill: on is a step up the surface ramp with a check.
private struct OptionChip: View {
    let title: String
    @Binding var on: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            if on { KoreIcon(name: "Check", size: 12) }
            Text(title).font(MacTokens.secondary)
        }
        .foregroundStyle(on ? MacTokens.text : MacTokens.textSecondary)
        .padding(.horizontal, MacTokens.space3).frame(height: MacTokens.rowSingle)
        .background(Capsule().fill(on || hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
        .onPointer { hovering = $0 }
        .contentShape(Capsule())
        .onTapGesture { on.toggle() }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "on" : "off")
        .accessibilityAction(.default) { on.toggle() }
    }
}

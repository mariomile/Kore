import SwiftUI

struct RenamingTag: Identifiable {
    let tag: String
    var id: String { tag }
}

/// Renaming a tag across the vault (Tauri's rename-tag dialog over core
/// tags/tag-rename.ts, the shared Vault/TagRename.swift): the new name, what
/// it will change before anything is written, then the result with Undo.
/// Nested tags follow; onto a tag that exists, the two merge.
struct TagRenameSheet: View {
    let tag: String
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @Environment(\.koreDismiss) private var dismiss
    @State private var name = ""
    @State private var plan: TagRenamePlan?
    @State private var busy = false
    @State private var log: TagRenameLog?
    @State private var outcome: TagRenameOutcome?
    @FocusState private var focused: Bool

    private var request: TagRenameRequest { TagRenameRequest(from: tag, to: TagRename.normalize(name)) }
    private var problem: String? { TagRename.problem(request) }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            Text("Rename #\(tag)").font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
            if let outcome {
                result(outcome)
            } else {
                SettingsTextField(placeholder: "New name", text: $name, width: nil)
                    .focused($focused)
                    .onSubmit { Task { await apply() } }
                Text(summary).font(MacTokens.font(MacTokens.textXs)).foregroundStyle(problem == nil ? MacTokens.textSecondary : MacTokens.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: MacTokens.space2) {
                Spacer()
                if outcome != nil {
                    if let log, !log.isEmpty { SettingsButton(title: "Undo", disabled: busy) { Task { await undo(log) } } }
                    SettingsButton(title: "Done", kind: .primary) { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    SettingsButton(title: "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    SettingsButton(title: busy ? "Renaming…" : "Rename", kind: .primary,
                                   disabled: busy || problem != nil || plan?.hasWork != true) { Task { await apply() } }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.top, MacTokens.space2)
        }
        .dialogCard(width: 440)
        .onAppear { name = tag; focused = true }
        .task(id: request.to) {
            plan = nil
            guard problem == nil else { return }
            // Typing settles before the vault is read for the preview.
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let vault = store.vault, request = request
            plan = await Task.detached(priority: .userInitiated) { vault.tagRenamePlan(request) }.value
        }
    }

    private var summary: String {
        if let problem { return problem }
        guard let plan else { return "Reading the vault…" }
        guard plan.hasWork else { return "No note carries this tag." }
        var parts = ["\(plan.writes.count) \(plan.writes.count == 1 ? "note" : "notes") change"]
        if !plan.nestedTags.isEmpty { parts.append("\(plan.nestedTags.count) nested \(plan.nestedTags.count == 1 ? "tag follows" : "tags follow")") }
        if !plan.baseWrites.isEmpty { parts.append("\(plan.baseWrites.count) \(plan.baseWrites.count == 1 ? "base" : "bases") too") }
        return parts.joined(separator: ", ") + "." + (plan.merges ? " #\(request.to) already exists: the two become one." : "")
    }

    private func result(_ outcome: TagRenameOutcome) -> some View {
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            Text(log == nil ? "Rename undone in \(outcome.changed) \(outcome.changed == 1 ? "note" : "notes")."
                            : "Renamed in \(outcome.changed) \(outcome.changed == 1 ? "note" : "notes").")
                .font(MacTokens.font(MacTokens.textSm)).foregroundStyle(MacTokens.textSecondary)
            ForEach(outcome.failures, id: \.self) { failure in
                Text(failure).font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted).lineLimit(2)
            }
        }
    }

    private func apply() async {
        guard let plan, plan.hasWork, problem == nil, !busy else { return }
        busy = true
        let vault = store.vault
        let done = await Task.detached(priority: .userInitiated) { vault.applyTagRename(plan) }.value
        await settle(plan.writes.map(\.path) + plan.baseWrites.map(\.path) + plan.moves.flatMap { [$0.from, $0.to] })
        for move in done.log.moves { session.follow(from: move.from, to: move.to) }
        log = done.log
        outcome = done.outcome
        busy = false
        let to = request.to
        if case .tag = session.route { session.go(.tag(to)) }
        if case .type = session.route { session.go(.type(NoteType.fold(to))) }
    }

    private func undo(_ log: TagRenameLog) async {
        busy = true
        let vault = store.vault
        outcome = await Task.detached(priority: .userInitiated) { vault.undoTagRename(log) }.value
        await settle(log.writes.map(\.path) + log.baseWrites.map(\.path) + log.moves.flatMap { [$0.from, $0.to] })
        for move in log.moves where store.exists(move.from) { session.follow(from: move.to, to: move.from) }
        self.log = nil
        busy = false
        if case .tag = session.route { session.go(.tag(tag)) }
        if case .type = session.route { session.go(.type(NoteType.fold(tag))) }
    }

    /// The list, open editors and Kore Cloud hear about every file touched.
    private func settle(_ paths: [String]) async {
        for path in Set(paths) {
            if store.exists(path) {
                NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
            } else {
                store.noteRemovedOnDisk(path)
            }
        }
        if paths.contains(where: { $0.hasPrefix("tags/") }) { await store.reloadTypes() }
    }
}

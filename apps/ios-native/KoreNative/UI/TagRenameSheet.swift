import SwiftUI

/// Renaming a tag on the phone, as Tauri's TagRenameSheet: Cancel, "Rename
/// #tag", Rename (Merge when the name is taken); the new name after a `#`,
/// what it will change, then the result with Undo and Done. The logic is
/// Vault/TagRename.swift; this only shows it.
struct TagRenameSheet: View {
    let tag: String
    /// Leaves with the name the rename landed on, or nil.
    let close: (String?) -> Void
    @Environment(VaultStore.self) private var store
    @State private var value: String
    /// The preview for the name it was read for.
    @State private var preview: (to: String, plan: TagRenamePlan)?
    @State private var result: (renamed: Bool, to: String, outcome: TagRenameOutcome)?
    @State private var log: TagRenameLog?
    @State private var busy = false
    @State private var height: CGFloat = 240
    @FocusState private var focused: Bool

    init(tag: String, close: @escaping (String?) -> Void) {
        self.tag = tag
        self.close = close
        _value = State(initialValue: TagRename.normalize(tag))
    }

    private var fromTag: String { "#" + TagRename.normalize(tag) }
    private var request: TagRenameRequest { TagRenameRequest(from: tag, to: value) }
    private var problem: String? { value == TagRename.normalize(tag) ? nil : TagRename.problem(request) }
    /// The preview while it still describes the name as typed.
    private var plan: TagRenamePlan? {
        guard let preview, preview.to == value, TagRename.problem(request) == nil else { return nil }
        return preview.plan
    }
    private var canSubmit: Bool { !busy && (plan?.hasWork ?? false) }

    var body: some View {
        NavigationStack {
            PageScroll {
                VStack(alignment: .leading, spacing: Tokens.space3) {
                    HStack(spacing: Tokens.space1) {
                        Text("#").font(.kore(.row)).foregroundStyle(Color(token: Tokens.textMuted))
                        TextField("New tag name", text: $value)
                            .font(.kore(.row))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($focused)
                            .disabled(result != nil)
                            .onSubmit { if result == nil, canSubmit { submit() } }
                            .accessibilityLabel("New tag name")
                            .accessibilityIdentifier("tag-rename-field")
                    }
                    .padding(.horizontal, Tokens.space3)
                    .frame(minHeight: KoreLayout.target)
                    .background(RoundedRectangle(cornerRadius: Tokens.radiusMd, style: .continuous).fill(Color(token: Tokens.surface)))
                    Text("Every note that carries it changes, and nested tags follow. Use an existing name to merge the two.")
                        .font(.kore(.secondary))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .padding(.horizontal, Tokens.space1)
                    summary
                        .padding(.horizontal, Tokens.space1)
                }
                .padding(.horizontal, KoreLayout.margin)
                .padding(.vertical, Tokens.space3)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Color(token: Tokens.surfaceApp))
            .navigationTitle("Rename \(fromTag)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if result == nil {
                        Button("Cancel") { close(nil) }
                    } else if result?.renamed == true, log != nil {
                        Button("Undo", action: undo).disabled(busy).accessibilityIdentifier("tag-rename-undo")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if result != nil {
                        Button("Done") { close(result?.renamed == true ? result?.to : nil) }
                            .fontWeight(.semibold)
                            .disabled(busy)
                            .accessibilityIdentifier("tag-rename-done")
                    } else {
                        Button(plan?.merges == true ? "Merge" : "Rename", action: submit)
                            .fontWeight(.semibold)
                            .disabled(!canSubmit)
                            .accessibilityIdentifier("tag-rename-submit")
                    }
                }
            }
        }
        .koreFittedDetent(height + 72)
        .interactiveDismissDisabled(busy)
        .onAppear { focused = true }
        // Read the vault 250ms after the last keystroke (PREVIEW_DELAY_MS).
        .task(id: value) {
            guard result == nil, TagRename.problem(request) == nil else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let vault = store.vault, r = request
            let next = await Task.detached(priority: .userInitiated) { vault.tagRenamePlan(r) }.value
            if !Task.isCancelled { preview = (r.to, next) }
        }
        .accessibilityIdentifier("tag-rename")
    }

    // MARK: What it will do, or did (tag-rename-summary.tsx)

    private func plural(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    @ViewBuilder private var summary: some View {
        if let result {
            VStack(alignment: .leading, spacing: Tokens.space1) {
                Text(result.renamed
                     ? "\(fromTag) is now #\(result.to) in \(plural(result.outcome.changed, "note", "notes"))."
                     : "Undone: \(plural(result.outcome.changed, "note is", "notes are")) back on \(fromTag).")
                    .foregroundStyle(Color(token: Tokens.text))
                ForEach(result.outcome.failures, id: \.self) { failure in
                    Text(failure).lineLimit(1).foregroundStyle(Color(token: Tokens.destructive))
                }
            }
            .font(.kore(.secondary))
            .accessibilityIdentifier("tag-rename-result")
        } else if let problem {
            Text(problem).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.destructive))
        } else if let plan {
            let to = "#" + TagRename.normalize(value)
            VStack(alignment: .leading, spacing: Tokens.space1) {
                Text(plan.writes.isEmpty && plan.moves.isEmpty
                     ? "No note carries \(fromTag)."
                     : plan.merges
                     ? "\(to) already exists: \(fromTag) merges into it in \(plural(plan.writes.count, "note", "notes"))."
                     : "Changes \(plural(plan.writes.count, "note", "notes")).")
                    .foregroundStyle(Color(token: Tokens.text))
                if !plan.baseWrites.isEmpty {
                    Text("\(plural(plan.baseWrites.count, "saved view filters", "saved views filter")) by \(fromTag) and \(plan.baseWrites.count == 1 ? "follows" : "follow") the new name.")
                }
                if !plan.nestedTags.isEmpty {
                    Text("Nested tags follow: \(plan.nestedTags.prefix(3).map { "#" + $0 }.joined(separator: ", "))\(plan.nestedTags.count > 3 ? " and \(plan.nestedTags.count - 3) more" : "").")
                }
                ForEach(plan.keptDefinitions, id: \.self) { path in
                    Text("\(to) keeps its own fields. The fields of \(fromTag) stay in \(path).")
                }
            }
            .font(.kore(.secondary))
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .accessibilityIdentifier("tag-rename-summary")
        } else {
            Text(value == TagRename.normalize(tag) ? "Type the new name." : "Counting notes\u{2026}")
                .font(.kore(.secondary))
                .foregroundStyle(Color(token: Tokens.textMuted))
        }
    }

    // MARK: Apply and undo (use-tag-rename.ts)

    private func submit() {
        guard let plan, canSubmit else { return }
        busy = true
        let vault = store.vault, to = TagRename.normalize(value)
        Task {
            let (outcome, landed) = await Task.detached(priority: .userInitiated) { vault.applyTagRename(plan) }.value
            await refresh(landed)
            log = landed.isEmpty ? nil : landed
            result = (true, to, outcome)
            focused = false
            busy = false
            Haptics.notify(outcome.failures.isEmpty ? .success : .warning)
        }
    }

    private func undo() {
        guard let log else { return }
        busy = true
        let vault = store.vault, to = result?.to ?? value
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { vault.undoTagRename(log) }.value
            await refresh(log)
            self.log = nil
            preview = nil
            result = (false, to, outcome)
            busy = false
            Haptics.notify(.success)
        }
    }

    /// The store and the index learn every note the rename touched.
    private func refresh(_ log: TagRenameLog) async {
        for path in log.writes.map(\.path) + log.moves.flatMap({ [$0.from, $0.to] }) {
            if FileManager.default.fileExists(atPath: store.vault.url(for: path).path) {
                store.noteChangedOnDisk(path)
            } else {
                store.noteRemovedOnDisk(path)
            }
        }
        // Listed again by the vault's own rule: a rename also writes daily
        // notes, templates, definitions and bases, which the list leaves out.
        await store.load()
        await store.reloadTypes()
    }
}

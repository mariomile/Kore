import SwiftUI

/// "Add a property" (Tauri's AddPropertyPopover): a name and a kind. On a
/// typed note the field joins the type, which the card says first, and the
/// fields this note already has outside the type are one click away.
struct AddPropertyForm: View {
    let type: NoteType?
    /// The keys and names the note's fields already go by.
    let taken: [String]
    /// This note's own fields that can join the type.
    let found: [PropertyLine]
    let add: (_ name: String, _ kind: String) -> Void
    let join: (PropertyLine) -> Void
    @State private var name = ""
    @State private var kind = "text"
    @FocusState private var focused: Bool

    private var key: String { NoteField.key(for: name) }

    /// Why the name can't be used, nil when it can.
    private var problem: String? { NoteField.problem(naming: name, taken: taken, in: type?.name ?? "This note") }

    private var ready: Bool { !key.isEmpty && problem == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space2) {
            if let type {
                VStack(alignment: .leading, spacing: 2) {
                    Text("New property in \(type.name)").font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.text)
                    Text("Every \(type.name) note gets it.").font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                }
                .padding(.horizontal, MacTokens.space2)
            }
            TextField("", text: $name)
                .textFieldStyle(.plain)
                .font(MacTokens.row)
                // Not the field's own prompt: AppKit draws that one in its own grey.
                .overlay(alignment: .leading) {
                    if name.isEmpty { Text("Property name").font(MacTokens.row).foregroundStyle(MacTokens.textMuted).allowsHitTesting(false).accessibilityHidden(true) }
                }
                .accessibilityLabel("Property name")
                .padding(.horizontal, MacTokens.space2)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(MacTokens.surfaceHover))
                .focused($focused)
                .onSubmit(submit)
            if let problem {
                Text(problem).font(MacTokens.meta).foregroundStyle(MacTokens.destructive).padding(.horizontal, MacTokens.space2)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 2) {
                // Typeless notes keep a value in the file, so only kinds a loose key can hold.
                ForEach(type == nil ? ["text", "number", "checkbox", "date"] : TypeKinds.onTypedNote, id: \.self) { entry in
                    FormOption(icon: PropertyKindIcons.of(entry), label: TypeKinds.label(entry), picked: kind == entry) { kind = entry }
                }
            }
            HStack {
                Spacer()
                Button("Add", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!ready)
            }
            if !found.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Already in this note").font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                        .padding(.horizontal, MacTokens.space2)
                        .padding(.bottom, 2)
                    ForEach(found.prefix(Self.mostFound)) { line in
                        FormOption(icon: PropertyKindIcons.of(line.type), label: line.name, picked: false) { join(line) }
                            .help("Add to all \(type?.name ?? "") notes")
                    }
                }
            }
        }
        .popoverCard(width: 280)
        .onAppear { focused = true }
    }

    /// More would push the card off a small window; the rest have their "+".
    private static let mostFound = 5

    private func submit() {
        guard ready else { return }
        add(name, kind)
    }
}

/// A row of the form: a kind to pick, or a field to add.
private struct FormOption: View {
    let icon: String
    let label: String
    let picked: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space2) {
                KoreIcon(name: icon, size: 14).foregroundStyle(picked ? MacTokens.accent : MacTokens.textMuted)
                Text(label).foregroundStyle(MacTokens.text).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(MacTokens.row)
            .padding(.horizontal, MacTokens.space2)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous)
                .fill(picked ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
    }
}

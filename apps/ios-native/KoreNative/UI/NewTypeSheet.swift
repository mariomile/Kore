import SwiftUI

/// "New type": a name, and a ready schema to start from. Its properties are
/// then changed on the Mac or in the type's settings.
struct NewTypeSheet: View {
    /// Opens the type made.
    let made: (String) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var new = NewType()
    @State private var busy = false
    @State private var failed = false
    @FocusState private var focused: Bool

    private var canCreate: Bool { !busy && new.canCreate(among: store.types) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: Tokens.space2) {
                        TextField("Project or Book", text: $new.name)
                            .font(.kore(.row))
                            .submitLabel(.done)
                            .focused($focused)
                            .onSubmit(create)
                            .accessibilityLabel("Name")
                            .accessibilityIdentifier("type-name")
                        KoreTextButton(title: "Create", action: create).disabled(!canCreate)
                    }
                    .padding(.leading, Tokens.rowPadding)
                    .frame(minHeight: KoreLayout.rowSingle)
                    .sheetRow(trailing: Tokens.rowPadding)
                } header: { SectionTitle(text: "Name") } footer: {
                    if failed {
                        SheetFooter("Couldn’t create the type.")
                    } else if let problem = new.problem(among: store.types) {
                        SheetFooter(problem)
                    } else if !new.tag.isEmpty {
                        SheetFooter("Its notes carry the tag #\(new.tag).")
                    }
                }
                Section {
                    ForEach(TypePreset.all) { preset in
                        let chosen = new.preset?.id == preset.id
                        Button {
                            Haptics.selection()
                            if chosen { new.preset = nil } else { new.pick(preset) }
                        } label: {
                            KoreRow(glyph: preset.icon, title: preset.name, subtitle: preset.summary, accessory: chosen ? .check : .none)
                                .padding(.horizontal, Tokens.rowPadding)
                        }
                        .buttonStyle(KorePressStyle())
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                        .accessibilityIdentifier("type-preset-\(preset.id)")
                        .sheetRow()
                    }
                } header: { SectionTitle(text: "Start from a schema") }
            }
            .koreList()
            .navigationTitle("New type")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { SheetDoneButton(dismiss: dismiss) }
        }
        .onAppear { focused = true }
    }

    private func create() {
        guard canCreate else { return }
        busy = true
        Task {
            do {
                let key = try await store.create(new)
                Haptics.notify(.success)
                dismiss()
                made(key)
            } catch {
                busy = false
                failed = true
                Haptics.notify(.error)
            }
        }
    }
}

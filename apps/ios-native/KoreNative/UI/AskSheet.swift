import SwiftUI

/// Asks for a name: a note's, a folder's, a template's.
struct NameAsk: Identifiable {
    let id = UUID()
    let title: String
    /// The name it has now; empty for something new.
    var name = ""
    /// The most letters it takes.
    var limit = Int.max
    /// One line under the field, on what else the name changes.
    var hint: String?
    /// Why a name can't be taken, in the hint's place; nil when it can.
    var problem: (String) -> String? = { _ in nil }
    let save: (String) -> Void
}

/// Asks before something goes to the trash.
struct TrashAsk: Identifiable {
    let id = UUID()
    /// What goes, as the sentence starts: “Route colors” goes to …
    let name: String
    /// A folder takes its notes with it.
    var isFolder = false
    /// Kore Cloud never had it, so only the vault’s trash folder keeps it.
    var onlyHere = false
    var title = "Move to Trash?"
    /// What to say in place of where it goes and how it comes back.
    var words: String?
    let confirm: () -> Void

    @MainActor static func onlyHere(_ path: String, in store: VaultStore) -> Bool {
        (try? store.vault.read(path)).map { !CloudSyncEngine.sends($0) } ?? false
    }

    /// A note in a list: it leaves the list, nothing else changes.
    @MainActor static func note(_ note: NoteSummary, in store: VaultStore) -> TrashAsk {
        TrashAsk(name: note.displayTitle, onlyHere: onlyHere(note.path, in: store)) {
            Task {
                do { _ = try await store.trash(note) } catch { Operations.shared.fail("Moving to Trash", error.localizedDescription) }
            }
        }
    }
}

extension View {
    /// The sheet over the keyboard that asks for a name.
    func asksName(_ ask: Binding<NameAsk?>) -> some View {
        modifier(AskSheet(ask: ask) { NameSheet(ask: $0, answer: $1) })
    }

    /// The sheet that asks before moving something to the trash.
    func asksTrash(_ ask: Binding<TrashAsk?>) -> some View {
        modifier(AskSheet(ask: ask) { TrashSheet(ask: $0, answer: $1) })
    }
}

/// Shows `form` while something is asked. The answer runs once the sheet is
/// down, so it can close the page or open another.
struct AskSheet<Ask: Identifiable, Form: View>: ViewModifier {
    @Binding var ask: Ask?
    @ViewBuilder let form: (Ask, @escaping (@escaping () -> Void) -> Void) -> Form
    @State private var answer: (() -> Void)?

    func body(content: Content) -> some View {
        content.sheet(item: $ask) {
            answer?()
            answer = nil
        } content: { asked in
            form(asked) { answer = $0 }
        }
    }
}

/// The field and the buttons of these sheets, a step taller than a row.
private let askHeight = KoreLayout.target + Tokens.space2

private struct NameSheet: View {
    let ask: NameAsk
    let answer: (@escaping () -> Void) -> Void
    @State private var name: String
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(ask: NameAsk, answer: @escaping (@escaping () -> Void) -> Void) {
        self.ask = ask
        self.answer = answer
        _name = State(initialValue: ask.name)
    }

    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isNew: Bool { !typed.isEmpty && typed != ask.name }

    var body: some View {
        let problem = isNew ? ask.problem(typed) : nil
        KoreSheet(title: ask.title, leading: ("Cancel", { dismiss() }), done: save, doneDisabled: !isNew || problem != nil) {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                TextField("Name", text: $name)
                    .font(.kore(.row))
                    .foregroundStyle(Color(token: Tokens.text))
                    .focused($focused)
                    .submitLabel(.done)
                    .onChange(of: name) { if name.count > ask.limit { name = String(name.prefix(ask.limit)) } }
                    .onSubmit {
                        guard isNew, problem == nil else { return }
                        save()
                        dismiss()
                    }
                    .accessibilityIdentifier("ask-name")
                    .padding(.horizontal, Tokens.space5)
                    .frame(minHeight: askHeight)
                    .background(Capsule().fill(Color(token: Tokens.surface)))
                    .contentShape(Capsule())
                    .onTapGesture { focused = true }
                if let line = problem ?? ask.hint {
                    Text(line)
                        .font(.kore(.secondary))
                        .foregroundStyle(Color(token: problem == nil ? Tokens.textSecondary : Tokens.destructive))
                        .accessibilityIdentifier("ask-hint")
                        .padding(.horizontal, Tokens.space5)
                }
            }
            .padding(.top, Tokens.space2)
        }
        .onAppear { focused = true }
    }

    private func save() { answer { ask.save(typed) } }
}

private struct TrashSheet: View {
    let ask: TrashAsk
    let answer: (@escaping () -> Void) -> Void
    @Environment(KoreCloudSync.self) private var cloud: KoreCloudSync?

    var body: some View {
        ConfirmForm(title: ask.title, words: words, ok: "Move to Trash") { answer(ask.confirm) }
    }

    /// Recently deleted is Kore Cloud's page: without it, the files wait in the vault.
    private var words: String {
        if let words = ask.words { return words }
        let synced = cloud?.connected == true || VersionsDemo.on
        let folder = "the vault’s trash folder"
        guard ask.isFolder else {
            return "“\(ask.name)” goes to \(synced && !ask.onlyHere ? "Recently deleted" : folder). You can bring it back from there."
        }
        return synced ? "“\(ask.name)” and its notes go to Recently deleted, private ones to \(folder). You can bring them back from there."
            : "“\(ask.name)” and its notes go to \(folder). You can bring them back from there."
    }
}

/// A question before something goes: what happens in a few words, the red
/// button, and Cancel under it, in a sheet as tall as they are.
struct ConfirmForm: View {
    let title: String
    let words: String
    let ok: String
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 260

    var body: some View {
        PageScroll {
            VStack(spacing: Tokens.space3) {
                Text(title)
                    .font(.kore(.headline))
                    .foregroundStyle(Color(token: Tokens.text))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(words)
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, Tokens.space2)
                choice(ok, ink: Tokens.destructive, fill: Tokens.destructiveSoft) {
                    confirm()
                    dismiss()
                }
                choice("Cancel", ink: Tokens.text, fill: Tokens.surfaceHover) { dismiss() }
            }
            .padding(.horizontal, KoreLayout.cardContent)
            .padding(.top, Tokens.space6)
            .padding(.bottom, Tokens.space4)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDragIndicator(.visible)
        .koreFittedDetent(height)
    }

    private func choice(_ title: String, ink: UIColor, fill: UIColor, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.kore(.row, .medium))
                .foregroundStyle(Color(token: ink))
                .frame(maxWidth: .infinity, minHeight: askHeight)
                .background(Capsule().fill(Color(token: fill)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }
}

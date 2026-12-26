import SwiftUI

/// A new vault: its name, where it is kept, and the button that makes it.
/// First run and the New vault sheet show the same form.
struct NewVaultForm: View {
    /// A vault is being made: what is around the form waits.
    @Binding var busy: Bool
    var created: () -> Void = {}
    @Environment(VaultSession.self) private var session
    @State private var typed: String?
    @State private var picked: VaultEntry.Storage?
    @State private var error: String?
    /// Kore Cloud and iCloud Drive never carry the same vault.
    @State private var cloudOn = KoreCloudSync.isOn

    private var choosesStorage: Bool { session.storage.offersICloud && !cloudOn }
    private var kind: VaultEntry.Storage { choosesStorage ? picked ?? .icloud : .device }
    private var existing: [VaultEntry] { kind == .icloud ? session.storage.icloud : session.storage.device }
    /// iCloud Drive is picked and has not answered yet: whether the name is
    /// free there, and whether it is there at all.
    private var waits: Bool { kind == .icloud && session.storage.resolving }
    /// The usual first name fills only an empty place: next to other vaults
    /// it would likely collide.
    private var name: String { typed ?? (existing.isEmpty ? "Notes" : "") }
    private var clean: String? { VaultLibrary.clean(name) }
    private var taken: Bool { clean.map { VaultLibrary.isTaken($0, in: existing) } ?? false }
    private var canCreate: Bool { clean != nil && !taken && !waits && !busy }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space4) {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                VaultTextField(label: "Name", text: Binding(get: { name }, set: { typed = $0; error = nil }),
                               prompt: "New name", invalid: taken, disabled: busy, submit: create)
                if taken {
                    Text(kind == .icloud ? "That name already exists in iCloud Drive." : "That name already exists on this iPhone.")
                        .font(.kore(.secondary))
                        .foregroundStyle(Color(token: Tokens.destructive))
                }
            }
            if choosesStorage {
                VStack(alignment: .leading, spacing: Tokens.space2) {
                    Text("Keep it in")
                        .font(.kore(.secondary, .medium))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                    KoreSegmented(options: [
                        .init(value: .icloud, title: "iCloud Drive", label: "iCloud Drive"),
                        .init(value: .device, title: "This iPhone", label: "This iPhone"),
                    ], selection: Binding(get: { kind }, set: { picked = $0; error = nil }), fullWidth: true)
                    .disabled(busy)
                    promise
                }
            } else {
                promise
            }
            if let error { VaultNotice(tone: .error, error) }
            VaultPrimaryButton(title: busy ? "Setting up…" : "Create vault", busy: busy, disabled: clean == nil || taken || waits, action: create)
        }
    }

    private var promise: some View {
        Text(cloudOn ? "Kore Cloud syncs this vault, so it doesn’t use iCloud Drive." : waits ? "Checking iCloud Drive…" : kind.promise)
            .font(.kore(.secondary))
            .foregroundStyle(Color(token: Tokens.textSecondary))
    }

    private func create() {
        guard canCreate, let clean else { return }
        busy = true
        error = nil
        Task {
            do {
                try await session.create(name: clean, storage: kind)
                created()
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

extension VaultEntry.Storage {
    /// Where the notes of a vault kept here go.
    var promise: String {
        self == .icloud ? "Syncs with Kore on your other devices." : "These notes stay on this iPhone."
    }
}

/// New vault, over the page that asks for one. It closes when the vault is
/// open; a failure keeps it up with the reason.
struct NewVaultSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false

    var body: some View {
        NavigationStack {
            PageScroll {
                NewVaultForm(busy: $busy) { dismiss() }
                    .padding(Tokens.space5)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
            .navigationTitle("New vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                        .disabled(busy)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(busy)
    }
}

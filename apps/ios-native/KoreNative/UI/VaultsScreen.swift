import SwiftUI

/// The vault switcher (mobile/screens/graphs.tsx): iCloud Drive vaults first,
/// because they sync across devices, then the ones on this iPhone and the
/// folders opened from Files, each a row with a check on the open one. A tap
/// switches; the whole app is rebuilt on the new vault. New vault opens a sheet. The lists are read again every
/// time the screen opens: another device may have added a vault.
struct VaultsScreen: View {
    @Environment(VaultSession.self) private var session
    @State private var pending: String?
    @State private var error: String?
    @State private var asksNew = false
    @State private var picking = false
    /// With Kore Cloud on, iCloud vaults are listed but closed (VaultSession refuses them too).
    @State private var cloudOn = KoreCloudSync.isOn

    private var storage: VaultSession.Storage { session.storage }
    private var busy: Bool { pending != nil }

    /// The harness's folder is not in either list: show it as the open one.
    private var openElsewhere: VaultEntry? {
        session.entry.flatMap { $0.storage == .folder ? $0 : nil }
    }

    private var icloudFooter: String? {
        guard !storage.resolving else { return nil }
        return cloudOn ? "Kore Cloud is on, so your notes stay on this iPhone and sync through Kore Cloud. iCloud Drive comes back if you disconnect Kore Cloud." : VaultEntry.Storage.icloud.promise
    }

    var body: some View {
        KorePage {
            if storage.offersICloud, storage.resolving || !storage.icloud.isEmpty {
                KoreSection(label: "iCloud Drive", footer: icloudFooter) {
                    if storage.resolving {
                        KoreRow(leading: AnyView(ProgressView()), title: "Looking for your notes…", tint: Tokens.textSecondary)
                            .padding(.horizontal, Tokens.rowPadding)
                    } else {
                        ForEach(storage.icloud) { row($0, closed: cloudOn) }
                    }
                }
            }

            if openElsewhere != nil || !storage.device.isEmpty {
                KoreSection(label: "This iPhone", footer: cloudOn ? nil : VaultEntry.Storage.device.promise) {
                    if let openElsewhere { row(openElsewhere) }
                    ForEach(storage.device) { row($0) }
                }
            }

            if !storage.picked.isEmpty {
                KoreSection(label: "Files") {
                    ForEach(storage.picked) { row($0) }
                }
            }

            KoreSection(footer: cloudOn ? "Any folder in Files works as a vault, as it is. With Kore Cloud on, a folder in iCloud Drive can’t be used." : "Any folder in Files works as a vault, as it is.") {
                KoreButtonRow(row: KoreRow(glyph: "Plus", title: "New vault")) { asksNew = true }
                    .disabled(busy)
                    .accessibilityIdentifier("new-vault")
                KoreButtonRow(row: KoreRow(glyph: "FolderOpen", title: "Open a folder")) { picking = true }
                    .disabled(busy)
                    .accessibilityIdentifier("open-folder-vault")
            }

            if let error {
                VaultNotice(tone: .error, error)
            }
        }
        .koreCollectionTitle("Vaults")
        .task { await session.refreshStorage() }
        .sheet(isPresented: $asksNew) { NewVaultSheet() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            guard case let .success(url) = result else { return }
            error = nil
            Task {
                do { try await session.openFolder(url) } catch { self.error = error.localizedDescription }
            }
        }
        .accessibilityIdentifier("vaults")
    }

    private func row(_ vault: VaultEntry, closed: Bool = false) -> some View {
        let selected = session.entry?.id == vault.id
        let switching = pending == vault.id
        return KoreButtonRow(row: KoreRow(
            glyph: "Folder", title: vault.name,
            accessory: selected && !switching ? .check : .none,
            tint: closed ? Tokens.textMuted : Tokens.text,
            glyphTint: closed ? Tokens.textMuted : Tokens.textSecondary,
            trailingView: switching ? AnyView(ProgressView()) : nil
        )) {
            guard !busy, !selected else { return }
            pending = vault.id
            error = nil
            Task {
                do { try await session.switchTo(vault) } catch { self.error = error.localizedDescription }
                pending = nil
            }
        }
        .disabled((busy && pending != vault.id) || (closed && !selected))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

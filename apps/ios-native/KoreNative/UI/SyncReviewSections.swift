import SwiftUI

/// What sync left for the person on Settings > Sync (Tauri's
/// backup-section.tsx): notes with both versions marked, notes renamed
/// differently on two devices (one `id`, two files), and what Kore Cloud
/// refused. Each row opens its note.
struct SyncReviewSections: View {
    /// Kore Cloud carries the vault: its refusals are listed too.
    let kore: Bool
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(VaultStore.self) private var store
    @Environment(\.closeSettings) private var closeSettings

    var body: some View {
        if !store.conflicts.isEmpty || !store.duplicateIDs.isEmpty {
            KoreSection(label: "Needs review", footer: store.duplicateIDs.isEmpty
                        ? "Edited on two devices at once. Open a note to choose what to keep."
                        : "Edited on two devices at once, or renamed differently on two devices and now two files. Open a note to choose what to keep.") {
                ForEach(store.conflicts) { note in
                    row(note.path, glyph: "AlertTriangle", title: note.title, subtitle: note.path)
                        .accessibilityIdentifier("conflict-\(note.path)")
                }
                ForEach(store.duplicateIDs.flatMap { fork in fork.paths.map { (copies: fork.paths.count, path: $0) } }, id: \.path) { copy in
                    row(copy.path, glyph: "Copy", subtitle: "One of \(copy.copies) copies renamed on two devices · \(copy.path)")
                        .accessibilityIdentifier("fork-\(copy.path)")
                }
            }
        }
        if kore, !cloud.notUploaded.isEmpty {
            KoreSection(label: "Not uploaded", footer: "Kore Cloud didn’t take these. They stay on this iPhone, and each sync sends them again.") {
                ForEach(cloud.notUploaded.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }, id: \.key) { entry in
                    row(entry.key, glyph: "CloudOff", subtitle: CloudRefusal.words(entry.value))
                        .accessibilityIdentifier("not-uploaded-\(entry.key)")
                }
            }
        }
    }

    /// A note opens; an attachment has nowhere to open, so its row only tells.
    private func row(_ path: String, glyph: String, title: String? = nil, subtitle: String) -> some View {
        let note = path.hasSuffix(".md")
        let name = title ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return KoreButtonRow(row: KoreRow(glyph: glyph, title: name, subtitle: subtitle, accessory: note ? .chevron : .none, glyphTint: Tokens.warning)) {
            guard note else { return }
            IntentInbox.shared.openPath = path
            closeSettings()
        }
    }
}

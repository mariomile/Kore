import SwiftUI

/// The suggested-contact card (suggested-contact-card.tsx): above a note
/// whose title is exactly an Apple Contact's name, with the contact's first
/// email and phone. Add writes them into the note as plain bullets; Ignore
/// records the name in `ignoredContacts`. Either way the note itself then
/// hides the card, so it never comes back. Nothing goes back to Contacts.
struct SuggestedContactCard: View {
    let contact: ContactSuggestions.Match
    let path: String
    /// Rewrites the note through its open editor, so nothing typed is lost.
    let rewrite: ((String) -> String) -> Void
    /// The card is settled: hide it now, before the note's next read.
    let settled: () -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        let details = [contact.emails.first, contact.phones.first].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: MacTokens.space3) {
            KoreIcon(name: "User", size: 16).foregroundStyle(MacTokens.textMuted)
            VStack(alignment: .leading, spacing: 1) {
                Text(contact.fullName).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text).lineLimit(1)
                Text(details).font(MacTokens.font(MacTokens.text2xs)).foregroundStyle(MacTokens.textMuted).lineLimit(1)
            }
            Spacer(minLength: MacTokens.space2)
            SettingsButton(title: "Ignore", kind: .link) { settle { ContactSuggestions.ignoring(contact, in: $0) } }
                .accessibilityIdentifier("contact.ignore")
            SettingsButton(title: "Add", kind: .primary) { settle { ContactSuggestions.adding(contact, to: $0) } }
                .accessibilityIdentifier("contact.add")
        }
        .padding(.horizontal, MacTokens.space3)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggested contact")
        .accessibilityIdentifier("contact.card")
    }

    /// One write through the editor; the card hides at once. A note renamed
    /// since the card showed is left alone (note-contact.ts
    /// sourceIfStillMatching): its new title gets a card of its own.
    private func settle(_ change: @escaping (String) -> String) {
        settled()
        let layout = NoteLayout.load(root: store.vault.root)
        rewrite { text in
            ContactSuggestions.namesEqual(IndexedNote(path: path, source: text, layout: layout).title, contact.fullName) ? change(text) : text
        }
    }
}

extension View {
    /// Looks up the note's suggested contact off the main thread, again after
    /// each save (typing an email hides the card by itself); nil `title`
    /// (a daily or weekly note) never suggests one.
    func suggestedContact(_ contact: Binding<ContactSuggestions.Match?>, path: String, title: String?, store: VaultStore) -> some View {
        task(id: "\(path)#\(title ?? "")#\(store.revision)") {
            guard let title, ContactSuggestions.enabled else { contact.wrappedValue = nil; return }
            let vault = store.vault
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let found = await Task.detached(priority: .utility) {
                (try? vault.read(path)).flatMap { ContactSuggestions.suggestion(for: $0, title: title) }
            }.value
            guard !Task.isCancelled else { return }
            contact.wrappedValue = found
        }
    }
}

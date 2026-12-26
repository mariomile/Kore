import Contacts
import Foundation

/// Apple Contacts in the `[[` suggestions, as Tauri's link menu offers them
/// (editor/wiki-autocomplete-entries.ts, contacts/markdown.ts): a contact
/// whose name matches the query and has no note yet becomes a person note
/// with their email and phone as bullets. Off until turned on in Settings,
/// Connected apps (Tauri's `contactsEnabled` starts false too).
enum ContactSuggestions {
    static let key = "kore.contacts.enabled"

    struct Match: Equatable, Sendable {
        let fullName: String
        let emails: [String]
        let phones: [String]
    }

    static var enabled: Bool { UserDefaults.standard.bool(forKey: key) }

    static var readable: Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        #if os(iOS)
        return status == .authorized || status == .limited
        #else
        // macOS has no limited contacts access.
        return status == .authorized
        #endif
    }

    /// Up to `limit` contacts whose name matches `query`, when the switch is
    /// on and access was given. Never asks for access here: Settings does.
    static func matches(_ query: String, limit: Int = 3) -> [Match] {
        let name = query.trimmingCharacters(in: .whitespaces)
        guard enabled, readable, name.count >= 2 else { return [] }
        let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactEmailAddressesKey as CNKeyDescriptor, CNContactPhoneNumbersKey as CNKeyDescriptor]
        let found = (try? CNContactStore().unifiedContacts(matching: CNContact.predicateForContacts(matchingName: name), keysToFetch: keys)) ?? []
        return found.prefix(limit).compactMap { contact in
            guard let full = CNContactFormatter.string(from: contact, style: .fullName)?.trimmingCharacters(in: .whitespaces), !full.isEmpty else { return nil }
            return Match(fullName: full, emails: contact.emailAddresses.map { $0.value as String }, phones: contact.phoneNumbers.map { $0.value.stringValue })
        }
    }

    // MARK: Suggested contact (suggested-contact-card.tsx, contacts/match.ts)

    /// A name for exact comparison: diacritics folded, spaces collapsed, any case.
    static func normalized(_ name: String) -> String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The `ignoredContacts` rule: "Ada Lovelace" also covers "ada lovelace".
    static func namesEqual(_ a: String, _ b: String) -> Bool {
        let left = normalized(a)
        return !left.isEmpty && left == normalized(b)
    }

    /// The contact whose full name is exactly `title`, the most detailed one
    /// of several; the system's name search is word-prefix, so "Ada" alone
    /// never matches "Ada Lovelace". Reads Contacts: off the main thread.
    static func exact(_ title: String) -> Match? {
        let wanted = normalized(title)
        guard enabled, readable, !wanted.isEmpty else { return nil }
        return matches(title, limit: 20)
            .filter { normalized($0.fullName) == wanted }
            .max { $0.emails.count + $0.phones.count < $1.emails.count + $1.phones.count }
    }

    /// A body that already carries an email or an `Email:`/`Phone:` bullet
    /// gets no card: Add wrote them, or the user did.
    static func hasDetails(_ body: String) -> Bool {
        body.range(of: #"[^\s@]+@[^\s@]+\.[^\s@]+"#, options: .regularExpression) != nil
            || body.range(of: #"(?im)^[ \t]*[-+*][ \t]+(?:email|phone):"#, options: .regularExpression) != nil
    }

    /// The card a note gets: a contact named exactly like it, with something
    /// to add, that the note did not ignore. Nil for everything else.
    static func suggestion(for text: String, title: String) -> Match? {
        let (_, body) = NoteText.splitFrontmatter(text)
        guard !hasDetails(String(body)), let match = exact(title), !details(match).isEmpty else { return nil }
        let ignored = NoteText.frontmatterValues(text).first { $0.key == "ignoredContacts" }?.value.items ?? []
        return ignored.contains { namesEqual($0, match.fullName) } ? nil : match
    }

    /// Add: the details as their own block at the end of the note.
    static func adding(_ match: Match, to text: String) -> String {
        let (_, body) = NoteText.splitFrontmatter(text)
        let block = details(match, existingBody: String(body))
        guard !block.isEmpty, !hasDetails(String(body)) else { return text }
        let base = String(text.reversed().drop { $0.isWhitespace }.reversed())
        return (base.isEmpty ? "" : base + "\n\n") + block + "\n"
    }

    /// Ignore: the contact's name joins the note's `ignoredContacts` list.
    static func ignoring(_ match: Match, in text: String) -> String {
        let ignored = NoteText.frontmatterValues(text).first { $0.key == "ignoredContacts" }?.value.items ?? []
        guard !ignored.contains(where: { namesEqual($0, match.fullName) }) else { return text }
        return NoteText.settingProperty(text, key: "ignoredContacts", value: .list(ignored + [match.fullName]))
    }

    /// Tauri's `contactDetailsMarkdown`: `- Type: #person` (unless the body
    /// already has a `Type:` bullet), then every email and phone, deduped
    /// without regard to case. Nothing when there is neither.
    static func details(_ match: Match, existingBody: String = "") -> String {
        let emails = unique(match.emails.map { $0.lowercased() })
        let phones = unique(match.phones)
        guard !emails.isEmpty || !phones.isEmpty else { return "" }
        let typed = existingBody.range(of: #"(?im)^[ \t]*[-+*][ \t]+type:"#, options: .regularExpression) != nil
        return ((typed ? [] : ["- Type: #person"]) + emails.map { "- Email: \($0)" } + phones.map { "- Phone: \($0)" }).joined(separator: "\n")
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.compactMap { value in
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { return nil }
            return trimmed
        }
    }
}

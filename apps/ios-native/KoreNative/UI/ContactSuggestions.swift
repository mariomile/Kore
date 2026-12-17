import Contacts
import Foundation

/// Apple Contacts in the `[[` suggestions, as Tauri's link menu offers them
/// (editor/wiki-autocomplete-entries.ts, contacts/markdown.ts): a contact
/// whose name matches the query and has no note yet becomes a person note
/// with their email and phone as bullets. Off until turned on in Settings,
/// Connected apps (Tauri's `contactsEnabled` starts false too).
enum ContactSuggestions {
    static let key = "kore.contacts.enabled"

    struct Match: Equatable {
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

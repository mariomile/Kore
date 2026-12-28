import Contacts
import Foundation

/// The contacts themselves, read from Apple Contacts.
extension ContactSuggestions {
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
}

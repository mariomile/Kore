import Foundation
import Security

/// Who macOS takes this app for. With a team in its signature, every update
/// is the same app. Without one (ad hoc, as the tests and local builds are)
/// each compile is an app of its own, known only by its code's hash.
enum CodeSignature: Equatable {
    case team
    case build(String)

    /// The running app's, read once.
    static let own = CodeSignature(signingInformation: readOwn())

    /// Without a hash macOS did not say enough. That reads as a team, so the
    /// installed app never loses sight of its own secrets.
    init(signingInformation info: [String: Any]?) {
        guard let info, info[kSecCodeInfoTeamIdentifier as String] == nil,
              let hash = info[kSecCodeInfoUnique as String] as? Data else {
            self = .team
            return
        }
        self = .build(hash.map { String(format: "%02x", $0) }.joined())
    }

    private static func readOwn() -> [String: Any]? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var onDisk: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &onDisk) == errSecSuccess, let onDisk else { return nil }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(onDisk, flags, &info) == errSecSuccess else { return nil }
        return info as? [String: Any]
    }
}

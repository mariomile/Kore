import Foundation

/// Kore's categorical colours for select options (core OPTION_COLORS,
/// select-colors.ts): the type's definition can paint an option
/// (`colors: { Done: green }`); any other option hashes its text into the
/// vivid colours, so "reading" is the same hue in every view and device.
enum OptionColor: String, CaseIterable, Sendable {
    case gray, brown, red, orange, amber, green, teal, blue, violet, pink

    private static let hashed: [OptionColor] = [.red, .orange, .amber, .green, .teal, .blue, .violet, .pink]

    /// djb2 over the UTF-16 text with JavaScript's int32 wrap, as Kore does.
    static func hashed(_ option: String) -> OptionColor {
        var hash: Int32 = 5381
        for unit in option.utf16 {
            hash = Int32(truncatingIfNeeded: Int64(hash) * 33) ^ Int32(unit)
        }
        return hashed[Int(abs(Int64(hash)) % Int64(hashed.count))]
    }

    /// The colour `option` shows with: the definition's pick, else the hash.
    static func of(_ option: String, colors: [String: String] = [:]) -> OptionColor {
        colors[option].flatMap(OptionColor.init(rawValue:)) ?? hashed(option)
    }
}

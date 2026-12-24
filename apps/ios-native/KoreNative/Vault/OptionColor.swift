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

    /// A colour for each of a field's options: the definition's pick, else
    /// the option's own hue, or the next free one when an option before it
    /// has it already. Two options look alike only past eight of them.
    static func palette(_ options: [String], colors: [String: String]) -> [String: OptionColor] {
        var palette: [String: OptionColor] = [:]
        for option in options { palette[option] = colors[option].flatMap(OptionColor.init(rawValue:)) }
        var taken = Set(palette.values)
        for option in options where palette[option] == nil {
            let own = hashed(option), start = hashed.firstIndex(of: own) ?? 0
            let free = (0..<hashed.count).map { hashed[(start + $0) % hashed.count] }.first { !taken.contains($0) }
            palette[option] = free ?? own
            taken.insert(free ?? own)
        }
        return palette
    }
}

extension SchemaProperty {
    /// The colours the field's options show with, the picked ones and the
    /// rest: what every badge, dot and lane of the field is drawn from
    /// (`colors` alone is what the definition stores).
    var shownColors: [String: String] {
        OptionColor.palette(options, colors: colors).mapValues(\.rawValue)
    }
}

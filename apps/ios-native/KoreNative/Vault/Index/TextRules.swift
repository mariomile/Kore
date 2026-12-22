import Foundation

/// The small text rules a note is read with, kept equal to JavaScript's so a
/// key made on the iPhone is the key made on the Mac
/// (packages/core/src/markdown/keys.ts, plain-text.ts).
enum TextRules {
    /// The form two names are compared in: NFC, trimmed, lowercased (`foldKey`).
    static func fold(_ name: String) -> String { lowercase(trim(name.precomposedStringWithCanonicalMapping)) }

    /// Full lowercasing, a word's last sigma included (`ΟΔΟΣ` is `οδος`),
    /// which Swift's own leaves out.
    static func lowercase(_ text: String) -> String {
        guard text.unicodeScalars.contains("Σ") else { return text.lowercased() }
        let scalars = Array(text.unicodeScalars)
        func isCased(_ rest: some Sequence<Unicode.Scalar>) -> Bool {
            rest.first { !$0.properties.isCaseIgnorable }?.properties.isCased ?? false
        }
        return scalars.enumerated().map { i, scalar in
            guard scalar == "Σ" else { return scalar.properties.lowercaseMapping }
            return isCased(scalars[..<i].reversed()) && !isCased(scalars[(i + 1)...]) ? "ς" : "σ"
        }.joined()
    }

    /// A path as links compare it: NFC, ASCII letters lowercased (`foldGraphPath`).
    static func foldPath(_ path: String) -> String {
        String(String.UnicodeScalarView(path.precomposedStringWithCanonicalMapping.unicodeScalars.map {
            ("A"..."Z").contains($0) ? Unicode.Scalar($0.value + 32)! : $0
        }))
    }

    static func isWhite(_ scalar: Unicode.Scalar) -> Bool { Unit.isWhite(Int(scalar.value)) }

    static func trim(_ text: String) -> String {
        let scalars = text.unicodeScalars
        guard let first = scalars.firstIndex(where: { !isWhite($0) }), let last = scalars.lastIndex(where: { !isWhite($0) }) else { return "" }
        return String(scalars[first...last])
    }

    /// Runs of white space as one space, none at the ends.
    static func collapse(_ units: [UInt16]) -> [UInt16] {
        var result: [UInt16] = []
        result.reserveCapacity(units.count)
        var pending = false
        for unit in units {
            if Unit.isWhite(Int(unit)) {
                pending = !result.isEmpty
            } else {
                if pending { result.append(32) }
                pending = false
                result.append(unit)
            }
        }
        return result
    }

    /// Splits as JavaScript does: on the scalar, whatever combines with it.
    static func split(_ text: String, _ separator: Unicode.Scalar) -> [String] {
        text.unicodeScalars.split(separator: separator, omittingEmptySubsequences: false).map { String($0) }
    }

    static func contains(_ text: String, _ scalar: Unicode.Scalar) -> Bool { text.unicodeScalars.contains(scalar) }

    /// The last part of a path without `.md` (`noteFileStem`).
    static func stem(_ path: String) -> String { withoutExtension(split(path, "/").last ?? path) }

    static func withoutExtension(_ name: String) -> String {
        let units = name.unicodeScalars
        guard units.count >= 3, String(units.suffix(3)).lowercased() == ".md" else { return name }
        return String(units.dropLast(3))
    }

    /// The text of `units`; half of a surrogate pair reads as `\u{FFFD}`.
    /// Written as UTF-8 here because Swift's own decoder of UTF-16 takes most
    /// of the time a long note's words need.
    static func string(_ units: some Collection<UInt16>) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(units.count + units.count / 8)
        var lead: UInt32?
        func append(_ scalar: UInt32) {
            if scalar < 0x80 { return bytes.append(UInt8(scalar)) }
            if scalar < 0x800 {
                bytes.append(UInt8(0xC0 | scalar >> 6))
            } else {
                if scalar < 0x10000 {
                    bytes.append(UInt8(0xE0 | scalar >> 12))
                } else {
                    bytes.append(UInt8(0xF0 | scalar >> 18))
                    bytes.append(UInt8(0x80 | scalar >> 12 & 0x3F))
                }
                bytes.append(UInt8(0x80 | scalar >> 6 & 0x3F))
            }
            bytes.append(UInt8(0x80 | scalar & 0x3F))
        }
        for unit in units {
            if let half = lead {
                lead = nil
                if UTF16.isTrailSurrogate(unit) {
                    append(0x10000 + (half - 0xD800) << 10 + UInt32(unit) - 0xDC00)
                    continue
                }
                append(0xFFFD)
            }
            if UTF16.isLeadSurrogate(unit) { lead = UInt32(unit) } else { append(UTF16.isTrailSurrogate(unit) ? 0xFFFD : UInt32(unit)) }
        }
        if lead != nil { append(0xFFFD) }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// `\*` as `*` (`unescapeMarkdownText`).
    static func unescape(_ text: String) -> String {
        guard text.utf8.contains(92) else { return text }
        return string(unescape(Array(text.utf16)[...]))
    }

    static func unescape(_ units: ArraySlice<UInt16>) -> [UInt16] {
        var result: [UInt16] = []
        var i = units.startIndex
        while i < units.endIndex {
            if units[i] == 92, i + 1 < units.endIndex, units[i + 1] < 127, Unit.isPunctuation(Int(units[i + 1])) { i += 1 }
            result.append(units[i])
            i += 1
        }
        return result
    }

    /// `#` after the start or white space, a letter, then letters, digits,
    /// `/`, `_` or `-` (`TAG_RE`). `from` is the `#`.
    static func tags(in text: ArraySlice<UInt16>) -> [(name: String, from: Int, to: Int)] {
        var found: [(String, Int, Int)] = []
        var i = text.startIndex
        while i < text.endIndex {
            guard text[i] == 35, i == text.startIndex || Unit.isWhite(Int(text[i - 1])),
                  let first = scalar(text, i + 1), first.value.properties.generalCategory.isLetter else {
                i += 1
                continue
            }
            var end = i + 1 + first.width
            while let next = scalar(text, end), isTagScalar(next.value) { end += next.width }
            found.append((string(text[(i + 1)..<end]), i, end))
            i = end
        }
        return found
    }

    private static func isTagScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == "/" || scalar == "_" || scalar == "-" { return true }
        let category = scalar.properties.generalCategory
        return category.isLetter || category.isNumber
    }

    /// Can `name` be a tag (`isTagName`)?
    static func isTagName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, first.properties.generalCategory.isLetter else { return false }
        return name.unicodeScalars.allSatisfy(isTagScalar)
    }

    private static func scalar(_ text: ArraySlice<UInt16>, _ i: Int) -> (value: Unicode.Scalar, width: Int)? {
        guard i < text.endIndex else { return nil }
        if let scalar = Unicode.Scalar(UInt32(text[i])) { return (scalar, 1) }
        guard i + 1 < text.endIndex, UTF16.isLeadSurrogate(text[i]), UTF16.isTrailSurrogate(text[i + 1]) else { return nil }
        return (UTF16.decode(UTF16.EncodedScalar([text[i], text[i + 1]])), 2)
    }
}

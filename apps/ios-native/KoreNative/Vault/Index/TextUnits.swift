import Foundation

/// JavaScript's character classes, on UTF-16 units.
enum Unit {
    @inline(__always) static func isSpace(_ c: Int) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }

    /// `\s`.
    static func isWhite(_ c: Int) -> Bool {
        if c < 128 { return c == 32 || (c >= 9 && c <= 13) }
        return c == 0xA0 || c == 0x1680 || (c >= 0x2000 && c <= 0x200A) || c == 0x2028 || c == 0x2029
            || c == 0x202F || c == 0x205F || c == 0x3000 || c == 0xFEFF
    }

    @inline(__always) static func isDigit(_ c: Int) -> Bool { c >= 48 && c <= 57 }
    @inline(__always) static func isAsciiLetter(_ c: Int) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) }
    /// `\w`.
    @inline(__always) static func isWord(_ c: Int) -> Bool { isDigit(c) || isAsciiLetter(c) || c == 95 }

    /// `\p{L}` of one unit; half of a surrogate pair is no letter.
    static func isLetter(_ c: Int) -> Bool {
        if c < 128 { return isAsciiLetter(c) }
        return scalar(c)?.properties.generalCategory.isLetter ?? false
    }

    /// `\p{L}` or `\p{N}` of one unit.
    static func isLetterOrNumber(_ c: Int) -> Bool {
        if c < 128 { return isAsciiLetter(c) || isDigit(c) }
        guard let category = scalar(c)?.properties.generalCategory else { return false }
        return category.isLetter || category.isNumber
    }

    /// `\p{S}` or `\p{P}`.
    static func isPunctuation(_ c: Int) -> Bool {
        if c < 0 { return false }
        if c < 128 { return c > 32 && c < 127 && !isAsciiLetter(c) && !isDigit(c) }
        guard let category = scalar(c)?.properties.generalCategory else { return false }
        switch category {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
             .finalPunctuation, .otherPunctuation, .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
            return true
        default: return false
        }
    }

    private static func scalar(_ c: Int) -> Unicode.Scalar? { c < 0 ? nil : Unicode.Scalar(UInt32(c)) }
}

extension Unicode.GeneralCategory {
    var isLetter: Bool {
        switch self {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }

    var isNumber: Bool { self == .decimalNumber || self == .letterNumber || self == .otherNumber }
}

/// A compiled pattern written for JavaScript, tested at one place of a text.
struct UnitPattern: @unchecked Sendable {
    /// JavaScript's `\s`, for a pattern that needs it exactly.
    static let space = #"[ \t\n\x0B\f\r   -     　﻿]"#
    static let notSpace = #"[^ \t\n\x0B\f\r   -     　﻿"#

    private let regex: NSRegularExpression

    init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
        // Patterns are literals of this module.
        // swiftlint:disable:next force_try
        regex = try! NSRegularExpression(pattern: pattern, options: options)
    }

    /// Length of the match that starts at `index`, or nil. No pattern here
    /// matches nothing, and "not found" is not `NSNotFound` everywhere: Linux
    /// says {0, 0}, which read as a match sends the inline parser round forever.
    /// Nothing from `end` on is read, for a pattern that stays in one line.
    func length(in text: NSString, at index: Int, before end: Int? = nil) -> Int? {
        let range = NSRange(location: index, length: (end ?? text.length) - index)
        let found = regex.rangeOfFirstMatch(in: text as String, options: .anchored, range: range)
        return found.location == index && found.length > 0 ? found.length : nil
    }

    func matches(_ text: NSString) -> Bool {
        regex.rangeOfFirstMatch(in: text as String, range: NSRange(location: 0, length: text.length)).length > 0
    }

    func all(_ text: NSString) -> [NSTextCheckingResult] {
        regex.matches(in: text as String, range: NSRange(location: 0, length: text.length))
    }

    func first(_ text: NSString) -> NSTextCheckingResult? {
        regex.firstMatch(in: text as String, range: NSRange(location: 0, length: text.length))
    }
}

extension NSString {
    convenience init(units: some Sequence<UInt16>) {
        let units = Array(units)
        self.init(characters: units, length: units.count)
    }
}

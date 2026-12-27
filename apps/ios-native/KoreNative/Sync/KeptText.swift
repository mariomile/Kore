import Foundation

/// What turns one text into another: the bytes both begin and end with, and
/// the ones between. A line added to a long note is a few bytes, not the note
/// twice.
struct TextSplice: Equatable, Sendable {
    let head: Int
    let tail: Int
    let middle: [UInt8]

    init(head: Int, tail: Int, middle: [UInt8]) {
        (self.head, self.tail, self.middle) = (head, tail, middle)
    }

    init(from old: String, to new: String) {
        var old = old, new = new
        self = old.withUTF8 { old in
            new.withUTF8 { new in
                let (head, tail) = Self.shared(old, new)
                return TextSplice(head: head, tail: tail, middle: Array(new[head..<(new.count - tail)]))
            }
        }
    }

    /// Nil when `old` is not the text it was made from.
    func applied(to old: String) -> String? {
        var old = old
        return old.withUTF8 { old in
            guard head >= 0, tail >= 0, head + tail <= old.count else { return nil }
            return String(decoding: [UInt8](unsafeUninitializedCapacity: head + middle.count + tail) { whole, count in
                count = head + middle.count + tail
                guard let to = whole.baseAddress else { return }
                if let from = old.baseAddress {
                    memcpy(to, from, head)
                    memcpy(to + head + middle.count, from + old.count - tail, tail)
                }
                middle.withUnsafeBufferPointer { if let from = $0.baseAddress { memcpy(to + head, from, $0.count) } }
            }, as: UTF8.self)
        }
    }

    /// How many bytes two texts begin with alike, and how many of the rest
    /// they end with alike.
    static func shared(_ old: UnsafeBufferPointer<UInt8>, _ new: UnsafeBufferPointer<UInt8>) -> (head: Int, tail: Int) {
        guard let one = old.baseAddress, let other = new.baseAddress else { return (0, 0) }
        let most = min(old.count, new.count), step = 4096
        var head = 0
        while head + step <= most, memcmp(one + head, other + head, step) == 0 { head += step }
        while head < most, one[head] == other[head] { head += 1 }
        let left = most - head, oneEnd = one + old.count, otherEnd = other + new.count
        var tail = 0
        while tail + step <= left, memcmp(oneEnd - tail - step, otherEnd - tail - step, step) == 0 { tail += step }
        while tail < left, oneEnd[-tail - 1] == otherEnd[-tail - 1] { tail += 1 }
        return (head, tail)
    }
}

/// A note's text as it was once, kept by what sets it apart from another one
/// where that is less: an agent that adds a line to a long note a hundred
/// times a week leaves a dozen texts of it here, not two hundred.
final class KeptText: Equatable, Sendable {
    private enum Form: Sendable {
        case whole(String)
        case spliced(KeptText, TextSplice)
    }

    private let form: Form
    /// Tells it from every other text without reading either.
    private let digest: Int
    private let size: Int
    /// The texts between it and a whole one, never more than `depthLimit`:
    /// each is a copy more to read it.
    private let depth: Int
    private static let depthLimit = 8

    /// `text`, against `other` where that is worth it.
    init(_ text: String, like other: KeptText? = nil) {
        var bytes = text
        (digest, size) = bytes.withUTF8 { bytes in
            var hasher = Hasher()
            hasher.combine(bytes: UnsafeRawBufferPointer(bytes))
            return (hasher.finalize(), bytes.count)
        }
        if let other, other.depth < Self.depthLimit {
            let splice = TextSplice(from: other.string, to: text)
            if splice.middle.count < size / 2 {
                (form, depth) = (.spliced(other, splice), other.depth + 1)
                return
            }
        }
        (form, depth) = (.whole(text), 0)
    }

    var string: String {
        switch form {
        case .whole(let text): text
        // The text it was made from is this one's own: it always fits.
        case .spliced(let other, let splice): splice.applied(to: other.string) ?? ""
        }
    }

    /// The bytes it holds itself, without the text it is kept against.
    var ownSize: Int {
        switch form {
        case .whole: size
        case .spliced(_, let splice): splice.middle.count
        }
    }

    static func == (one: KeptText, other: KeptText) -> Bool {
        one === other || (one.digest == other.digest && one.size == other.size)
    }

    /// `text` as it is kept: `other` itself when they are the same.
    static func keeping(_ text: KeptText, like other: KeptText) -> KeptText {
        text == other ? other : KeptText(text.string, like: other)
    }
}

extension KeptText: Hashable {
    func hash(into hasher: inout Hasher) { hasher.combine(digest) }
}

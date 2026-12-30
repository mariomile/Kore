import Foundation

/// What the microphone made out so far, word by word. The recognizer changes
/// its mind about the last words as more come: a word is sure once two later
/// results left it as it was, and never while it is the last.
struct SpokenWords: Equatable {
    struct Word: Identifiable, Equatable {
        let id: Int
        let text: String
        var isSure: Bool
    }

    private(set) var words: [Word] = []
    /// As the recognizer wrote it.
    private(set) var text = ""
    /// For how many results in a row each word has stood as it is.
    private var kept: [Int] = []

    /// The recognizer's next result, all of it from the start. The same text again says nothing new.
    mutating func hear(_ text: String) {
        guard text != self.text else { return }
        self.text = text
        let heard = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let same = zip(words, heard).prefix { $0.text == $1 }.count
        kept = heard.indices.map { $0 < same ? kept[$0] + 1 : 0 }
        words = heard.enumerated().map { index, word in Word(id: index, text: word, isSure: kept[index] >= 2 && index < heard.count - 1) }
    }

    /// Nothing more is coming: the next word still in doubt is sure. False when none was.
    mutating func settleNext() -> Bool {
        guard let next = words.firstIndex(where: { !$0.isSure }) else { return false }
        words[next].isSure = true
        return true
    }

    /// The paragraph that goes at the end of `note`, with an empty line before
    /// it; nil when nothing was said.
    func paragraph(after note: String?) -> String? {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { return nil }
        let before = note ?? ""
        let isApart = before.allSatisfy(\.isWhitespace) || before.hasSuffix("\n\n")
        return (isApart ? "" : "\n") + said + "\n"
    }
}

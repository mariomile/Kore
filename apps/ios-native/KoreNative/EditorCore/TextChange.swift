import Foundation

/// The one stretch of whole lines that turns a text into another.
struct TextChange {
    let range: NSRange
    let string: String

    init(from old: String, to new: String) {
        let a = old as NSString, b = new as NSString
        let x = Array(old.utf16), y = Array(new.utf16)
        let most = min(x.count, y.count)
        var start = 0
        while start < most, x[start] == y[start] { start += 1 }
        // Back to where that line starts, in both texts alike.
        while start > 0, x[start - 1] != 10 { start -= 1 }
        var tail = 0
        while tail < most - start, x[x.count - 1 - tail] == y[y.count - 1 - tail] { tail += 1 }
        // And what stays after it starts a line, again in both.
        let startsLine = { (text: [UInt16], at: Int) in at == 0 || text[at - 1] == 10 }
        while tail > 0, !(startsLine(x, x.count - tail) && startsLine(y, y.count - tail)) { tail -= 1 }
        range = NSRange(location: start, length: a.length - tail - start)
        string = b.substring(with: NSRange(location: start, length: b.length - tail - start))
    }

    /// Where a place in the old text is in the new one.
    func moved(_ offset: Int) -> Int {
        let grown = (string as NSString).length - range.length
        return offset >= NSMaxRange(range) ? offset + grown : min(offset, NSMaxRange(range) + grown)
    }
}

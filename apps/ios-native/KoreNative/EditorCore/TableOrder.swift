import Foundation

/// The order of a column's cells: numbers by how much they are, dates by when,
/// open tasks before the ones done, and the rest as the system sorts words.
/// Empty cells come last both ways, and equal ones stay as they stood.
struct TableOrder {
    private enum Key { case number(Double), words(String) }
    private let keys: [Key?]

    init(_ cells: [String]) {
        let words = cells.map { EditorSyntax.cellWords($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        let written = words.filter { !$0.isEmpty }
        // One reading for the whole column, or a word among numbers would have no place.
        let reading = [Self.tasks, Self.numbers, Self.dates].lazy.compactMap { $0(written) }.first
        var read = (reading?.map(Key.number) ?? written.map(Key.words)).makeIterator()
        keys = words.map { $0.isEmpty ? nil : read.next() }
    }

    /// The cells' places, in order.
    func sorted(ascending: Bool) -> [Int] {
        let filled = keys.indices.filter { keys[$0] != nil }.sorted { left, right in
            let order = Self.compare(keys[left], keys[right])
            return order == .orderedSame ? left < right : order == (ascending ? .orderedAscending : .orderedDescending)
        }
        return filled + keys.indices.filter { keys[$0] == nil }
    }

    private static func compare(_ left: Key?, _ right: Key?) -> ComparisonResult {
        switch (left, right) {
        case let (.number(left), .number(right)): left < right ? .orderedAscending : left > right ? .orderedDescending : .orderedSame
        case let (.words(left), .words(right)): left.localizedStandardCompare(right)
        default: .orderedSame
        }
    }

    // MARK: Readings, each nil unless every cell can be read so

    private static func tasks(_ cells: [String]) -> [Double]? {
        all(cells) { cell in
            switch cell.prefix(3).lowercased() {
            case "[ ]": 0
            case "[x]": 1
            default: nil
            }
        }
    }

    private static let number = try! NSRegularExpression(pattern: #"^([^\d\s.,+−-]*)\s*([+−-]?)\s*([^\d\s.,+−-]*)\s*(\d[\d.,’' \u00A0\u202F]*)\s*(\D*)$"#)

    /// Numbers with their thousands, currency and unit: `€1,200.50`, `12 km`, `-3%`.
    private static func numbers(_ cells: [String]) -> [Double]? {
        let parts = all(cells) { cell -> (minus: Bool, digits: String, unit: String)? in
            let text = cell as NSString
            guard let match = number.firstMatch(in: cell, range: NSRange(location: 0, length: text.length)) else { return nil }
            let part = { (index: Int) in text.substring(with: match.range(at: index)).trimmingCharacters(in: .whitespaces) }
            return (["-", "−"].contains(part(2)), part(4).filter { $0.isNumber || $0 == "." || $0 == "," }, part(1) + part(3) + part(5))
        }
        // Kilos beside grams are words: their numbers alone would lie.
        guard let parts, Set(parts.map(\.unit).filter { !$0.isEmpty }).count <= 1 else { return nil }
        let point = decimalPoint(of: parts.map(\.digits))
        return all(parts) { part in
            let digits = part.digits.filter { $0.isNumber || $0 == point }.replacingOccurrences(of: ",", with: ".")
            return Double(digits).map { part.minus ? -$0 : $0 }
        }
    }

    /// What splits the decimals off in a column: the later of two marks, or one
    /// that does not stand before three digits every time. A lone comma before
    /// three digits is of the thousands.
    private static func decimalPoint(of cells: [String]) -> Character {
        for cell in cells {
            if let point = cell.lastIndex(of: "."), let comma = cell.lastIndex(of: ",") { return point > comma ? "." : "," }
        }
        for mark in [Character(","), "."] {
            let groups = cells.filter { $0.contains(mark) }.map { $0.split(separator: mark, omittingEmptySubsequences: false).dropFirst() }
            guard !groups.isEmpty else { continue }
            let isThousands = groups.allSatisfy { $0.allSatisfy { $0.count == 3 } } && (mark == "," || groups.contains { $0.count > 1 })
            return isThousands ? (mark == "," ? "." : ",") : mark
        }
        return "."
    }

    private static let time = try! NSRegularExpression(pattern: #"\b(\d{1,2}):(\d{2})(?::\d{2})?"#)
    /// The months' and the weekdays' first three letters, in English and as this device writes them.
    private static let names: (months: [String: Int], days: Set<String>) = {
        var months: [String: Int] = [:], days: Set<String> = []
        let start = { (name: String) in String(name.lowercased().prefix(3)) }
        for locale in [Locale.current, Locale(identifier: "en_US_POSIX")] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = locale
            for (month, name) in calendar.monthSymbols.enumerated() { months[start(name)] = month + 1 }
            days.formUnion(calendar.weekdaySymbols.map(start))
        }
        return (months, days)
    }()
    /// Whether this device writes the day before the month.
    private static let dayFirst = (DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: .current) ?? "d/M").hasPrefix("d")

    /// Days as people write them: `8 Jan`, `Jan 8, 2027`, `08/01/2027`,
    /// `2027-01-08 09:30`. One with no year is of this one.
    private static func dates(_ cells: [String]) -> [Double]? {
        let now = Calendar(identifier: .gregorian).component(.year, from: Date())
        return all(cells) { cell in
            let text = cell as NSString, clock = time.firstMatch(in: cell, range: NSRange(location: 0, length: text.length))
            let minutes = clock.flatMap { match in Double(text.substring(with: match.range(at: 1))).flatMap { hour in Double(text.substring(with: match.range(at: 2))).map { hour * 60 + $0 } } } ?? 0
            let written = clock.map { text.replacingCharacters(in: $0.range, with: " ") } ?? cell
            var month: Int?, numbers: [(value: Int, length: Int)] = []
            for part in written.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
                if let value = Int(part) { numbers.append((value, part.count)); continue }
                let name = String(part.lowercased().prefix(3))
                if month == nil, let found = names.months[name] { month = found } else if !names.days.contains(name) { return nil }
            }
            guard let read = date(numbers, month: month, thisYear: now), (1...12).contains(read.month), (0...31).contains(read.day) else { return nil }
            return Double((read.year * 12 + read.month) * 32 + read.day) * 1440 + minutes
        }
    }

    private static func date(_ numbers: [(value: Int, length: Int)], month: Int?, thisYear: Int) -> (year: Int, month: Int, day: Int)? {
        let year = { (number: (value: Int, length: Int)) in number.length == 2 ? 2000 + number.value : number.value }
        if let month {
            let rest = numbers.filter { $0.length < 4 }, long = numbers.first { $0.length == 4 }
            switch (rest.count, long) {
            case (1, _): return (long.map(year) ?? thisYear, month, rest[0].value)
            case (0, let long?): return (year(long), month, 0)
            default: return nil
            }
        }
        guard numbers.count == 3 else { return nil }
        if numbers[0].length == 4 { return (numbers[0].value, numbers[1].value, numbers[2].value) }
        // Past 12 it is the day, whichever way this device writes them.
        let isDayFirst = numbers[0].value > 12 || dayFirst && numbers[1].value <= 12
        return (year(numbers[2]), numbers[isDayFirst ? 1 : 0].value, numbers[isDayFirst ? 0 : 1].value)
    }

    private static func all<Cell, Value>(_ cells: [Cell], _ read: (Cell) -> Value?) -> [Value]? {
        var values: [Value] = []
        for cell in cells {
            guard let value = read(cell) else { return nil }
            values.append(value)
        }
        return values.isEmpty ? nil : values
    }
}

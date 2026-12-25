import Foundation

/// What a type's table and list show, worked out the same way on both apps:
/// the columns, the lines (group heads and notes), the words of a date and of
/// a sort, and which lines are on screen.

// MARK: Lines

/// One line of a type's table or list.
enum TypeLine: Identifiable {
    case group(BoardLane, folded: Bool)
    case note(TypeRow)

    var id: String {
        switch self {
        case .group(let lane, _): "group\u{0}" + lane.id
        case .note(let row): row.id
        }
    }
}

/// The notes under one group's head, none when it is folded.
struct TypeStretch: Identifiable {
    let lane: BoardLane?
    let folded: Bool
    var rows: [TypeRow] = []
    var id: String { lane?.id ?? "" }
}

enum TypeTableModel {
    /// The field the view groups its rows by, when the type still has it.
    static func groupField(_ lens: SavedView, _ properties: [SchemaProperty]) -> SchemaProperty? {
        lens.tableGroup.flatMap { key in TypeBoardLayout.tableGroupable(properties).first { $0.key == key } }
    }

    /// The fields that get a column: the shown ones, without the one that
    /// groups the rows, whose value every group's head already says.
    static func columns(_ properties: [SchemaProperty], hidden: Set<String>, lens: SavedView) -> [SchemaProperty] {
        let grouping = groupField(lens, properties)?.key
        return properties.filter { !hidden.contains($0.key) && $0.key != grouping }
    }

    /// The rows under their groups' heads, empty groups left out; a folded
    /// group keeps its head alone.
    static func lines(_ rows: [TypeRow], lens: SavedView, properties: [SchemaProperty], folded: Set<String> = []) -> [TypeLine] {
        guard let property = groupField(lens, properties) else { return rows.map(TypeLine.note) }
        return TypeBoardLayout.lanes(rows, by: property).filter { !$0.rows.isEmpty }.flatMap { lane -> [TypeLine] in
            let shut = folded.contains(lane.id)
            return [.group(lane, folded: shut)] + (shut ? [] : lane.rows.map(TypeLine.note))
        }
    }

    /// Those lines as stretches of notes, each under its group's head; one
    /// without a head when nothing groups them.
    static func stretches(_ lines: [TypeLine]) -> [TypeStretch] {
        lines.reduce(into: []) { stretches, line in
            switch line {
            case .group(let lane, let folded): stretches.append(TypeStretch(lane: lane, folded: folded))
            case .note(let row):
                if stretches.isEmpty { stretches.append(TypeStretch(lane: nil, folded: false)) }
                stretches[stretches.count - 1].rows.append(row)
            }
        }
    }

    /// Where a list row puts its fields: the first day beside the title, the
    /// first long text under it, the other filled ones on one line.
    static func listParts(_ row: TypeRow, _ columns: [SchemaProperty]) -> (day: SchemaProperty?, prose: SchemaProperty?, rest: [SchemaProperty]) {
        // The cover is drawn as a picture, never as its address.
        let filled = columns.filter { $0.key != "cover" }.filter { property in
            let cell = TypeLens.cell(row, property)
            return property.type == "checkbox" ? cell.checked : !cell.text.isEmpty
        }
        let day = filled.first { $0.type == "date" }
        let prose = filled.first { $0.type == "text" && TypeLens.cell(row, $0).text.count > proseLength }
        return (day, prose, filled.filter { $0.key != day?.key && $0.key != prose?.key })
    }

    /// A text longer than this reads as a sentence, not as a value.
    private static let proseLength = 48

    /// Whether a note is over: a ticked "done" box, or a status that says so.
    /// Its dates are then history, never late.
    static func finished(_ row: TypeRow, _ properties: [SchemaProperty]) -> Bool {
        properties.contains { property in
            switch property.type {
            case "checkbox": isDoneWord(property.name) && TypeLens.cell(row, property).checked
            case "status", "select": isDoneWord(TypeLens.cell(row, property).text)
            default: false
            }
        }
    }

    private static let doneWords: Set<String> = [
        "done", "complete", "completed", "finished", "closed", "shipped", "released", "cancelled", "canceled", "archived", "paid",
        "fatto", "completato", "completata", "finito", "finita", "chiuso", "chiusa", "annullato", "annullata", "archiviato", "archiviata", "pagato", "pagata",
    ]

    private static func isDoneWord(_ word: String) -> Bool { doneWords.contains(word.trimmingCharacters(in: .whitespaces).lowercased()) }

    /// Whether `property` holds a day by which something has to happen: only
    /// those can be late. A birthday or a kickoff in the past is not.
    static func isDeadline(_ property: SchemaProperty) -> Bool {
        property.type == "date" && [property.key, property.name].contains { name in
            // "dueDate", "due_date" and "Data di scadenza" all hold the word.
            name.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
                .lowercased().split { !$0.isLetter }.contains { deadlineWords.contains(String($0)) }
        }
    }

    private static let deadlineWords: Set<String> = ["due", "deadline", "expires", "expiry", "scadenza", "scade", "entro"]

    /// "\u{03A3} 12" under a column of numbers (Tauri's columnAggregate); nil when it holds none.
    static func total(_ rows: [TypeRow], _ property: SchemaProperty) -> String? {
        guard ["number", "rating"].contains(property.type) else { return nil }
        let numbers = rows.compactMap { row in row.values[property.key].flatMap { Double($0.text) } }
        guard !numbers.isEmpty else { return nil }
        let sum = numbers.reduce(0, +)
        return sum == sum.rounded() && abs(sum) < 9e15 ? "\u{03A3} \(Int(sum))" : "\u{03A3} \((sum * 100).rounded() / 100)"
    }
}

// MARK: Dates

/// How a day reads in a table: "Today", "Thu", "8 Jan", the year only when
/// the day is far enough to need it. Plain arithmetic, because a table says
/// hundreds of days before it opens and a date formatter is too slow for that.
enum DayWords {
    /// A stored value (`YYYY-MM-DD`, a time after it aside) in words, in
    /// English like the rest of the app; anything else reads as it is written.
    static func label(stored text: String, today: Date = Date()) -> String {
        guard let day = CivilDay(stored: text) else { return text }
        let today = CivilDay(today)
        let distance = day.number - today.number
        switch distance {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        // The first of January 1970 was a Thursday.
        case 2...6: return weekdays[((day.number + 4) % 7 + 7) % 7]
        default:
            let short = "\(day.day) \(months[day.month - 1])"
            return day.year == today.year || abs(distance) <= 180 ? short : "\(short) \(day.year)"
        }
    }

    static func isPast(stored text: String, today: Date = Date()) -> Bool {
        CivilDay(stored: text).map { $0.number < CivilDay(today).number } ?? false
    }

    private static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
}

/// A day of the calendar, with no hour and no time zone.
struct CivilDay: Equatable {
    let year: Int, month: Int, day: Int

    /// The day `text` starts with, `YYYY-MM-DD`; nil when that is no day.
    init?(stored text: String) {
        var numbers = [0, 0, 0], field = 0, read = 0
        for byte in text.utf8.prefix(10) {
            if read == 4 || read == 7 {
                guard byte == UInt8(ascii: "-") else { return nil }
                field += 1
            } else {
                guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return nil }
                numbers[field] = numbers[field] * 10 + Int(byte - UInt8(ascii: "0"))
            }
            read += 1
        }
        guard read == 10, numbers[0] > 0, (1...12).contains(numbers[1]), numbers[2] >= 1, numbers[2] <= Self.length(ofMonth: numbers[1], numbers[0]) else { return nil }
        (year, month, day) = (numbers[0], numbers[1], numbers[2])
    }

    /// The day `date` falls on here. A day a note holds is always written from
    /// this one: Foundation's ISO 8601 format alone names the day in Greenwich,
    /// which in Rome is yesterday until one in the morning.
    init(_ date: Date, in zone: TimeZone = .current) {
        let parts = Self.calendar(in: zone).dateComponents([.year, .month, .day], from: date)
        (year, month, day) = (parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }

    /// As notes hold it, `YYYY-MM-DD`.
    var stored: String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// When the day starts here: what a date picker or a formatter shows as this day.
    func start(in zone: TimeZone = .current) -> Date? {
        Self.calendar(in: zone).date(from: DateComponents(year: year, month: month, day: day))
    }

    /// Days since the first of January 1970. Years are counted from March, so
    /// a leap day is the last of its year.
    var number: Int {
        let year = month > 2 ? year : year - 1
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        return 365 * year + year / 4 - year / 100 + year / 400 + dayOfYear - 719_468
    }

    private static let gregorian = Calendar(identifier: .gregorian)

    private static func calendar(in zone: TimeZone) -> Calendar {
        var calendar = gregorian
        calendar.timeZone = zone
        return calendar
    }

    private static func length(ofMonth month: Int, _ year: Int) -> Int {
        switch month {
        case 2: year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }
}

// MARK: Words

extension TypeLens {
    /// A plain value in words: a day as people say it, a rating as stars, a
    /// file by its name, a link by its title.
    static func words(_ value: FrontmatterValue?, _ kind: String) -> String {
        guard let value else { return "" }
        switch kind {
        case "date", "created", "updated": return DayWords.label(stored: value.text)
        case "rating":
            guard case let .number(count) = value, count >= 1, count <= 5 else { return value.text }
            return stars(Int(count))
        case "files": return value.items.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        default: return value.items.map(linkLabel).joined(separator: ", ")
        }
    }

    /// What a row holds for a field; `updated` is when the note last changed,
    /// whatever its text says.
    static func value(_ row: TypeRow, _ property: SchemaProperty) -> FrontmatterValue? {
        property.type == "updated" ? .string(cell(row, property).text) : row.values[property.key]
    }

    static func stars(_ count: Int) -> String { String(repeating: "★", count: count) + String(repeating: "☆", count: 5 - count) }

    /// What each direction of a sort does, in the words of the field's kind.
    static func sortWords(_ kind: String) -> (ascending: String, descending: String) {
        switch kind {
        case "date", "created", "updated": ("Earliest first", "Latest first")
        case "number", "rating": ("Low to high", "High to low")
        case "select", "status": ("First to last", "Last to first")
        case "checkbox": ("Unticked first", "Ticked first")
        default: ("A to Z", "Z to A")
        }
    }

    /// The kind behind a sort's key, `$title` and `$updated` included.
    static func sortKind(_ key: String, properties: [SchemaProperty]) -> String {
        if key == ViewSort.updated { return "updated" }
        return properties.first { $0.key == key }?.type ?? "text"
    }
}

// MARK: Lines on screen

/// Where each line of a long table sits, so only the ones on screen are drawn.
struct LineWindow: Equatable {
    /// Each line's top; the last value is the whole height.
    let tops: [CGFloat]

    init(heights: [CGFloat]) {
        var tops: [CGFloat] = [0]
        tops.reserveCapacity(heights.count + 1)
        for height in heights { tops.append(tops[tops.count - 1] + height) }
        self.tops = tops
    }

    var count: Int { tops.count - 1 }
    var height: CGFloat { tops[count] }

    /// The lines that touch `from..<to`.
    func lines(from: CGFloat, to: CGFloat) -> Range<Int> {
        guard count > 0, to > from else { return 0..<0 }
        let first = max(0, partition { $0 <= from } - 1)
        let last = min(count, partition { $0 < to })
        return min(first, last)..<last
    }

    /// How many tops, from the start, satisfy `holds`.
    private func partition(_ holds: (CGFloat) -> Bool) -> Int {
        var low = 0, high = tops.count
        while low < high {
            let middle = (low + high) / 2
            if holds(tops[middle]) { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

import SwiftUI

/// One line of a note as a quoted snippet reads it (a backlink, a list
/// preview, a search hit): the words, with the task's metadata drawn as the
/// chips the editor and the task rows use instead of its raw syntax.
/// `[[2026-12-10]]` and a bare date read as a date chip (Today, Tomorrow,
/// Mon, Dec 14), `@16:30` as a time chip, `@repeat(weekly)` as a repeat
/// chip, a leading `!!` / `!` as the priority flag; links read as their
/// titles and the markup marks go.
enum MetaText {
    enum Piece: Equatable {
        case words(String)
        /// A `[[link]]`: accent ink, as in the editor.
        case link(String)
        /// A `#tag`: accent ink too, never underlined.
        case tag(String)
        case date(String)
        case time(String)
        case repeating(String)
        case priority(Int)
        case task(done: Bool)
    }

    // `[[date]] @time`, `[[link|alias]]`, `[text](url)`, a bare date, `@time`,
    // `@repeat(…)`, `#tag`, `^block-id`.
    private static let token = try! NSRegularExpression(pattern: [
        #"\[\[(\d{4}-\d{2}-\d{2})\]\](?:[ \t]+@(\d{1,2}:\d{2})(?!\d))?"#,
        #"!?\[\[([^\]|\n]+)(?:\|([^\]\n]+))?\]\]"#,
        #"!?\[([^\]\n]*)\]\([^)\n]*\)"#,
        #"(?<![\w./:@#\[-])(\d{4}-\d{2}-\d{2})(?![\w/:@\]-]|\.\w)"#,
        #"(?<![\w@])@(\d{1,2}:\d{2})(?!\d)"#,
        #"@repeat\(\s*[^()\s]+\s*\)"#,
        #"(?<![\w#/])#([\p{L}\p{N}_/-]+)"#,
        #"(?<!\S)\^[A-Za-z0-9-]+(?=\s*$)"#,
    ].joined(separator: "|"), options: .caseInsensitive)

    /// The pieces of `line`, its list or task marker read off the front.
    static func pieces(_ line: String) -> [Piece] {
        var rest = InlineEmbeds.reading(line).trimmingCharacters(in: .whitespaces)
        var out: [Piece] = []
        if let marker = rest.range(of: #"^[-*+] \#(TaskMarks.box) "#, options: .regularExpression) {
            out.append(.task(done: TaskMarks.closed(in: rest[marker])))
            rest.removeSubrange(marker)
        }
        if out.isEmpty {
            for prefix in ["- ", "* ", "+ ", "> ", "###### ", "##### ", "#### ", "### ", "## ", "# "] where rest.hasPrefix(prefix) {
                rest.removeFirst(prefix.count)
                break
            }
        }
        // An item that is a title (`- ## Plan`) reads as its words.
        if let marks = rest.range(of: "^#{1,6} ", options: .regularExpression) { rest.removeSubrange(marks) }
        if rest.hasPrefix("!! ") { out.append(.priority(2)); rest.removeFirst(3) }
        else if rest.hasPrefix("! ") { out.append(.priority(1)); rest.removeFirst(2) }

        let ns = rest as NSString
        var cursor = 0
        func words(_ upTo: Int) {
            guard upTo > cursor else { return }
            let raw = ns.substring(with: NSRange(location: cursor, length: upTo - cursor))
            let clean = raw.replacingOccurrences(of: #"\*\*|__|~~|`|==|(?<![\w*])\*(?!\s)|(?<!\s)\*(?![\w*])"#, with: "", options: .regularExpression)
            if !clean.isEmpty { out.append(.words(clean)) }
        }
        for m in token.matches(in: rest, range: NSRange(location: 0, length: ns.length)) {
            words(m.range.location)
            cursor = NSMaxRange(m.range)
            let whole = ns.substring(with: m.range)
            func group(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
            if let day = group(1) {
                out.append(.date(EditorSyntax.relativeDateLabel(day) ?? day))
                if let time = group(2) { out.append(.time(time)) }
            } else if let target = group(3) {
                // An embed (`![[picture.png]]`) reads as nothing; a heading
                // link as its heading, as the editor shows it.
                if !whole.hasPrefix("!") {
                    let shown = target.hasPrefix("#") ? String(target.dropFirst()) : String(target.split(separator: "#").first ?? Substring(target))
                    out.append(.link(group(4) ?? shown))
                }
            } else if m.range(at: 5).location != NSNotFound {
                let label = group(5) ?? ""
                if !whole.hasPrefix("!"), !label.isEmpty { out.append(.link(label)) }
            } else if let day = group(6) {
                out.append(.date(EditorSyntax.relativeDateLabel(day) ?? day))
            } else if let time = group(7) {
                out.append(.time(time))
            } else if whole.lowercased().hasPrefix("@repeat") {
                if let rule = TaskRepeats.parse(whole) { out.append(.repeating(TaskRepeats.label(rule))) } else { out.append(.words(whole)) }
            } else if let tag = group(8) {
                out.append(.tag("#" + tag))
            }
            // A `^block-id` reads as nothing.
        }
        words(ns.length)
        // The spaces the chips stood between collapse to one.
        return out.reduce(into: []) { result, piece in
            if case let .words(text) = piece {
                let squeezed = text.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
                if case let .words(previous)? = result.last {
                    result[result.count - 1] = .words(previous + squeezed)
                } else {
                    result.append(.words(squeezed))
                }
            } else {
                result.append(piece)
            }
        }
    }

    /// The line as one `Text`, chips marked for `ChipRenderer` to draw.
    static func text(_ line: String, size: CGFloat, color: Color) -> Text {
        var result = Text(verbatim: "")
        let parts = pieces(line)
        for (index, piece) in parts.enumerated() {
            var words = ""
            if case let .words(w) = piece { words = w }
            // Words beside a chip never touch its pill.
            if index == 0 { words = String(words.drop(while: { $0 == " " })) }
            let next: Text
            switch piece {
            case .words:
                next = Text(verbatim: words).foregroundStyle(color)
            case let .link(label):
                next = Text(verbatim: label).foregroundStyle(Color(token: Tokens.accent)).underline(color: Color(token: Tokens.linkUnderline))
            case let .tag(label):
                next = Text(verbatim: label).foregroundStyle(Color(token: Tokens.accent))
            case let .date(label):
                next = chip(icon: nil, label: label, tone: .accent, size: size)
            case let .time(label):
                next = chip(icon: "AlarmClock", label: label, tone: .accent, size: size)
            case let .repeating(label):
                next = chip(icon: "Refresh", label: label, tone: .neutral, size: size)
            case let .priority(level):
                next = chip(icon: "Flag", label: level == 2 ? "High" : "Medium", tone: level == 2 ? .high : .neutral, size: size)
            case let .task(done):
                next = icon(done ? "CheckCircle" : "Circle", size: size + 2)
                    .foregroundStyle(Color(token: done ? Tokens.accent : Tokens.textMuted))
            }
            let gap = needsGap(after: piece, before: index + 1 < parts.count ? parts[index + 1] : nil)
            result = Text("\(result)\(next)\(gap ? Text(verbatim: " ") : Text(verbatim: ""))")
        }
        return result
    }

    /// A chip next to words or another chip keeps a space between them.
    private static func needsGap(after piece: Piece, before next: Piece?) -> Bool {
        guard let next else { return false }
        let chipLike: (Piece) -> Bool = { p in
            switch p {
            case .date, .time, .repeating, .priority, .task: true
            default: false
            }
        }
        // Words that start with a space, or punctuation that closes on a chip, need none.
        if case let .words(w) = next, let first = w.first, first == " " || ".,;:!?)".contains(first) { return false }
        if case let .words(w) = piece, w.hasSuffix(" ") { return false }
        return chipLike(piece) || chipLike(next)
    }

    static func chip(icon name: String?, label: String, tone: ChipMark.Tone, size: CGFloat) -> Text {
        let ink = Color(token: tone.ink)
        let small = size - 2
        // A narrow no-break space: the pill's padding never wraps away from its words.
        let pad = Text(verbatim: "\u{202F}")
        let body: Text
        if let name {
            body = Text("\(pad)\(icon(name, size: small).foregroundStyle(ink))\u{202F}\(Text(verbatim: label).foregroundStyle(ink))\(pad)")
        } else {
            body = Text("\(pad)\(Text(verbatim: label).foregroundStyle(ink))\(pad)")
        }
        return body
            .font(.inter(small, .medium))
            .customAttribute(ChipMark(tone: tone))
    }

    private static func icon(_ name: String, size: CGFloat) -> Text {
        guard let image = UIImage.kore(name, size: size) else { return Text(verbatim: "") }
        return Text(Image(uiImage: image).renderingMode(.template)).baselineOffset(-size * 0.15)
    }
}

/// Marks a run of a `MetaText` as a chip.
struct ChipMark: TextAttribute {
    enum Tone: Hashable {
        case accent, neutral, high

        var ink: UIColor {
            switch self {
            case .accent: Tokens.accentSoftText
            case .neutral: Tokens.textSecondary
            case .high: Tokens.destructive
            }
        }

        var fill: UIColor {
            switch self {
            case .accent: Tokens.tagFill
            case .neutral, .high: Tokens.surfaceActive
            }
        }
    }

    let tone: Tone
}

/// Draws each chip run on its soft pill, then the text.
struct ChipRenderer: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            // A chip's runs (padding, icon, words) share one pill.
            var pill: (rect: CGRect, tone: ChipMark.Tone)?
            func flush() {
                guard let current = pill else { return }
                let rect = current.rect.insetBy(dx: 0, dy: -2)
                context.fill(Capsule().path(in: rect), with: .color(Color(token: current.tone.fill)))
                pill = nil
            }
            for run in line {
                if let mark = run[ChipMark.self] {
                    let bounds = run.typographicBounds.rect
                    if let current = pill, current.tone == mark.tone, abs(current.rect.maxX - bounds.minX) < 1 {
                        pill = (current.rect.union(bounds), mark.tone)
                    } else {
                        flush()
                        pill = (bounds, mark.tone)
                    }
                } else {
                    flush()
                }
            }
            flush()
            for run in line { context.draw(run) }
        }
    }
}

/// A snippet line with its chips: the words in `color`, `size` points.
struct MetaLine: View {
    let line: String
    var size: CGFloat = 14
    var color = Color(token: Tokens.textSecondary)

    var body: some View {
        MetaText.text(line, size: size, color: color)
            .font(.inter(size))
            .textRenderer(ChipRenderer())
    }
}

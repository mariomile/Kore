import AppKit

/// Everything a task's row draws at rest: equal looks at one width are drawn
/// alike.
struct TaskLook: Hashable {
    struct Due: Hashable {
        let words: String
        let isPast: Bool

        init(_ day: Date, done: Bool) {
            words = day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            isPast = !done && Calendar.current.startOfDay(for: day) < Calendar.current.startOfDay(for: Date())
        }
    }

    /// Who has it: an agent, or the user under their initial.
    struct Person: Hashable {
        let name: String
        let agent: String?
        let initial: String

        init(_ agent: String?) {
            name = TaskPerson.name(of: agent)
            self.agent = agent
            initial = agent == nil ? ChatSettings.name.prefix(1).uppercased() : ""
        }
    }

    let words: String
    let embeds: [InlineEmbed]
    let state: NoteMarks.TaskState
    let priority: Int
    let due: Due?
    let time: String?
    let person: Person?
    /// What was said last.
    let update: String?
    /// The note it is in, where the row has room for it.
    let origin: String?
    let room: TaskRow.Room
    let depth: Int
    /// Moves when the text size, the corners or the accent change.
    let inks: Int

    var done: Bool { state == .done }

    @MainActor private static let kept = DrawingsKept<TaskLook, TaskDrawing>()

    @MainActor func drawing(width: CGFloat) -> TaskDrawing {
        Self.kept.drawing(of: self, width: width) { TaskDrawing(self, width: width) }
    }
}

/// A task's row laid out for one width. Its box and its note are drawings of
/// their own, because each sinks or dims alone when it is pressed.
@MainActor struct TaskDrawing {
    /// Something VoiceOver names on the row.
    struct Part {
        enum Kind { case mark, words, embed, flag, detail, person, origin }
        let kind: Kind
        let label: String
        let rect: CGRect
    }

    static let markSide: CGFloat = 16
    private static let avatarSide: CGFloat = 20, chipHeight: CGFloat = 20, iconSide: CGFloat = 12
    private static let lineGap: CGFloat = 2, inset: CGFloat = 5
    /// The columns who has it and its note line up in, down a list.
    private static let personColumn: CGFloat = 104, originColumn: CGFloat = 136

    private(set) var ink = CardDrawing()
    private(set) var mark = CardDrawing()
    private(set) var origin = CardDrawing()
    /// The line through a done task's words, in the row; nil while it is open.
    private(set) var strike: CGPath?
    private(set) var parts: [Part] = []
    private(set) var height: CGFloat = 0

    func rect(of kind: Part.Kind) -> CGRect? { parts.first { $0.kind == kind }?.rect }

    init(_ look: TaskLook, width: CGFloat) {
        let left = CGFloat(look.depth) * MacTokens.space6, start = left + Self.markSide + MacTokens.space3
        let facts = Self.facts(look), person = look.person.map { Item.person($0, named: look.room != .narrow) }
        let origin = look.origin.map(Item.origin)
        let gap = MacTokens.space3, cap = MacTokens.scaledInter(MacTokens.textXs).capHeight / 2

        if look.room == .card {
            let room = max(1, width - start)
            let content = Content(look, width: room), rows = Self.flow(facts + [person, origin].compactMap(\.self), width: room)
            let baseline = max(Self.inset + content.baseline, Self.markSide / 2 + cap)
            var bottom = baseline - content.baseline + content.height
            let said = look.update.map { Self.said($0) }
            let saidTop = bottom + Self.lineGap
            if said != nil { bottom = saidTop + CardDrawing.lineHeight(MacTokens.text2xs) }
            let flowTop = bottom + Self.lineGap
            bottom = flowTop + (rows.last.map { $0.top + $0.height } ?? 0)
            let tall = bottom + Self.inset, top = max(0, (MacTokens.rowSingle - tall) / 2)
            height = max(MacTokens.rowSingle, tall)
            place(look.state, middle: top + baseline - cap, x: left)
            content.draw(in: &self, x: start, top: top + baseline - content.baseline)
            if let said { place(said, in: CGRect(x: start, y: top + saidTop, width: room, height: CardDrawing.lineHeight(MacTokens.text2xs))) }
            for row in rows {
                for (item, x) in row.items { item.draw(in: &self, x: start + x, top: top + flowTop + row.top + (row.height - item.height) / 2, width: min(item.width, room)) }
            }
            return
        }

        // From the right: its note, who has it, then the least space before them.
        let free = max(1, width - start)
        let originWidth = origin.map { look.person == nil ? min($0.width, (free / 2).rounded()) : Self.originColumn }
        let personWidth = person.map { look.room == .narrow ? $0.width : Self.personColumn }
        let taken = gap + MacTokens.space4 + [originWidth, personWidth].compactMap(\.self).reduce(0) { $0 + gap + $1 }
        let middle = max(1, free - taken)
        let beside = facts.reduce(0) { $0 + gap + $1.width }
        let content = Content(look, width: max(1, middle - beside))
        let above = max(content.baseline, facts.map(\.baseline).max() ?? 0)
        let below = max(content.height - content.baseline, facts.map { $0.height - $0.baseline }.max() ?? 0)
        let saidHeight = look.update == nil ? 0 : Self.lineGap + CardDrawing.lineHeight(MacTokens.text2xs)
        // Everything stands on the words' first line: the box and who has it
        // with their middles half a cap height above it.
        let small = MacTokens.scaledInter(MacTokens.text2xs).ascender
        let baseline = max(Self.inset + above, Self.markSide / 2 + cap, person.map { $0.height / 2 + cap } ?? 0, origin == nil ? 0 : small)
        let under = max(below + saidHeight + Self.inset, Self.markSide / 2 - cap, person.map { $0.height / 2 - cap } ?? 0)
        let top = max(0, (MacTokens.rowSingle - baseline - under) / 2), line = top + baseline
        height = max(MacTokens.rowSingle, ceil(baseline + under))

        place(look.state, middle: line - cap, x: left)
        content.draw(in: &self, x: start, top: line - content.baseline)
        var x = start + content.width
        for fact in facts {
            x += gap
            fact.draw(in: &self, x: x, top: line - fact.baseline, width: fact.width)
            x += fact.width
        }
        if let update = look.update {
            place(Self.said(update), in: CGRect(x: start, y: line + below + Self.lineGap, width: middle, height: CardDrawing.lineHeight(MacTokens.text2xs)))
        }
        var edge = width
        if let origin, let originWidth {
            edge -= originWidth
            origin.draw(in: &self, x: edge, top: line - small, width: min(origin.width, originWidth))
            edge -= gap
        }
        if let person, let personWidth {
            person.draw(in: &self, x: edge - personWidth, top: line - cap - person.height / 2, width: min(person.width, personWidth))
        }
    }

    // MARK: The box

    private mutating func place(_ state: NoteMarks.TaskState, middle: CGFloat, x: CGFloat) {
        let box = CGRect(x: 0, y: 0, width: Self.markSide, height: Self.markSide)
        switch state {
        case .todo: mark.place(ring: MacTokens.ns(.textSecondary), line: 1.25, in: box)
        // Its tick is a layer of its own, which draws itself (`TaskFaceView`).
        case .done: mark.place(tone: MacTokens.ns(.accentFill), in: box, radius: Self.markSide / 2)
        case .progress, .deferred, .cancelled, .waiting: mark.place(state: state, in: box)
        }
        let label = switch state {
        case .waiting: "Open to approve"
        case .done: "Reopen"
        default: "Complete"
        }
        parts.append(Part(kind: .mark, label: label, rect: box.offsetBy(dx: x, dy: middle - Self.markSide / 2)))
    }

    // MARK: Its words

    /// The words, then what the task embeds, a line each.
    @MainActor private struct Content {
        private let look: TaskLook
        private let words: NSAttributedString?
        private let wordsSize: CGSize
        private let lines: [(words: NSAttributedString, height: CGFloat, leads: Bool)]
        private let room: CGFloat
        let width: CGFloat, height: CGFloat, baseline: CGFloat

        init(_ look: TaskLook, width room: CGFloat) {
            self.look = look
            self.room = room
            words = look.words.isEmpty && !look.embeds.isEmpty ? nil : TaskDrawing.line(look.words, leads: true, done: look.done, wraps: true)
            wordsSize = words.map { CardDrawing.size(of: $0, width: room) } ?? .zero
            let leadless = words == nil, wordsTall = words == nil ? 0 : max(wordsSize.height, CardDrawing.lineHeight(MacTokens.textXs))
            lines = look.embeds.enumerated().map { index, embed in
                let leads = leadless && index == 0
                return (TaskDrawing.line(embed.label, leads: leads, done: look.done, wraps: false),
                        max(TaskDrawing.iconSide, CardDrawing.lineHeight(leads ? MacTokens.textXs : MacTokens.text2xs)), leads)
            }
            let lead = TaskDrawing.iconSide + MacTokens.space2
            width = min(room, max(wordsSize.width, lines.map { lead + CardDrawing.width(of: $0.words) }.max() ?? 0))
            height = wordsTall + lines.reduce(0) { $0 + $1.height } + TaskDrawing.lineGap * CGFloat(max(0, lines.count - (leadless ? 1 : 0)))
            baseline = MacTokens.scaledInter(MacTokens.textXs).ascender
        }

        func draw(in row: inout TaskDrawing, x: CGFloat, top: CGFloat) {
            var top = top
            if let words {
                let tall = max(wordsSize.height, CardDrawing.lineHeight(MacTokens.textXs))
                row.ink.place(words, in: CGRect(x: x, y: top, width: room, height: tall))
                if look.done { row.strike(CardDrawing.middles(of: words, width: room), from: CGPoint(x: x, y: top)) }
                row.parts.append(Part(kind: .words, label: look.words, rect: CGRect(x: x, y: top, width: max(wordsSize.width, 1), height: tall)))
                top += tall + TaskDrawing.lineGap
            }
            let side = TaskDrawing.iconSide, lead = side + MacTokens.space2
            for (embed, line) in zip(look.embeds, lines) {
                let icon = CGRect(x: x, y: top + (line.height - side) / 2, width: side, height: side)
                let ink = MacTokens.ns(look.done ? .textMuted : line.leads ? .text : .textSecondary)
                switch embed.kind {
                case .post: row.ink.place(logo: "BrandX", ink, in: icon.insetBy(dx: 1, dy: 1))
                case .video: row.ink.place(icon: "Play", ink, in: icon)
                case .picture: row.ink.place(icon: "Image", ink, in: icon)
                }
                row.ink.place(line.words, in: CGRect(x: x + lead, y: top, width: max(1, room - lead), height: line.height))
                if look.done, line.leads { row.strike(CardDrawing.middles(of: line.words, width: room - lead, lines: 1), from: CGPoint(x: x + lead, y: top)) }
                row.parts.append(Part(kind: .embed, label: embed.label, rect: CGRect(x: x, y: top, width: min(room, lead + CardDrawing.width(of: line.words)), height: line.height)))
                top += line.height + TaskDrawing.lineGap
            }
        }
    }

    /// Words in the ink of a task's own (`leads`) or of what is under them.
    private static func line(_ text: String, leads: Bool, done: Bool, wraps: Bool) -> NSAttributedString {
        CardDrawing.plain(text, leads ? MacTokens.textXs : MacTokens.text2xs, ink: done ? .textMuted : leads ? .text : .textSecondary, wraps: wraps)
    }

    private mutating func strike(_ lines: [(from: CGPoint, to: CGPoint)], from corner: CGPoint) {
        let path = CGMutablePath()
        for line in lines {
            path.move(to: CGPoint(x: corner.x + line.from.x, y: corner.y + line.from.y))
            path.addLine(to: CGPoint(x: corner.x + line.to.x, y: corner.y + line.to.y))
        }
        strike = path
    }

    private static func said(_ update: String) -> NSAttributedString { CardDrawing.plain(update, MacTokens.text2xs, ink: .textSecondary) }

    private mutating func place(_ said: NSAttributedString, in rect: CGRect) {
        ink.place(said, in: rect)
        parts.append(Part(kind: .detail, label: said.string, rect: rect))
    }

    // MARK: What stands beside them

    /// A flag, a day, a time, a face or a note's name: as wide as it wants to
    /// be, and where the words' line runs through it.
    @MainActor private struct Item {
        let width: CGFloat, height: CGFloat, baseline: CGFloat
        private let paint: @MainActor (inout TaskDrawing, CGRect) -> Void

        func draw(in row: inout TaskDrawing, x: CGFloat, top: CGFloat, width: CGFloat) {
            paint(&row, CGRect(x: x, y: top, width: width, height: height))
        }

        static func flag(_ priority: Int) -> Item {
            Item(width: iconSide, height: iconSide, baseline: iconSide) { row, rect in
                row.ink.place(icon: "Flag", priority >= 2 ? MacTokens.destructiveNS : MacTokens.warningNS, in: rect)
                row.parts.append(Part(kind: .flag, label: PriorityFlag.name(priority), rect: rect))
            }
        }

        static func due(_ due: TaskLook.Due) -> Item {
            let words = CardDrawing.plain(due.words, MacTokens.text2xs, ink: due.isPast ? MacTokens.destructiveNS : MacTokens.ns(.textSecondary))
            let wide = CardDrawing.width(of: words), tall = CardDrawing.lineHeight(MacTokens.text2xs), over = (chipHeight - tall) / 2
            return Item(width: wide + 2 * MacTokens.space2, height: chipHeight, baseline: over + MacTokens.scaledInter(MacTokens.text2xs).ascender) { row, rect in
                row.ink.place(tone: due.isPast ? MacTokens.destructiveWashNS : MacTokens.ns(.surfaceHover), in: rect, radius: chipHeight / 2)
                row.ink.place(words, in: CGRect(x: rect.minX + MacTokens.space2, y: rect.minY + over, width: wide, height: tall))
                row.parts.append(Part(kind: .detail, label: due.words, rect: rect))
            }
        }

        static func time(_ time: String) -> Item {
            let font = MacTokens.tabular(MacTokens.scaledInter(MacTokens.text2xs))
            let words = NSAttributedString(string: time, attributes: [.font: font, .foregroundColor: MacTokens.ns(.textSecondary), .paragraphStyle: CardDrawing.oneLine])
            return Item(width: CardDrawing.width(of: words), height: CardDrawing.lineHeight(MacTokens.text2xs), baseline: font.ascender) { row, rect in
                row.ink.place(words, in: rect)
                row.parts.append(Part(kind: .detail, label: time, rect: rect))
            }
        }

        static func person(_ person: TaskLook.Person, named: Bool) -> Item {
            let name = CardDrawing.plain(person.name, MacTokens.text2xs, ink: .textSecondary), tall = CardDrawing.lineHeight(MacTokens.text2xs)
            let lead = avatarSide + MacTokens.space2, high = max(avatarSide, named ? tall : 0)
            return Item(width: named ? lead + CardDrawing.width(of: name) : avatarSide, height: high, baseline: high) { row, rect in
                row.ink.place(faceOf: person, in: CGRect(x: rect.minX, y: rect.midY - avatarSide / 2, width: avatarSide, height: avatarSide))
                if named { row.ink.place(name, in: CGRect(x: rect.minX + lead, y: rect.midY - tall / 2, width: max(1, rect.width - lead), height: tall)) }
                row.parts.append(Part(kind: .person, label: person.name, rect: rect))
            }
        }

        static func origin(_ title: String) -> Item {
            let words = CardDrawing.plain(title, MacTokens.text2xs, ink: .textMuted), tall = CardDrawing.lineHeight(MacTokens.text2xs)
            let lead = iconSide + MacTokens.space1
            return Item(width: lead + CardDrawing.width(of: words), height: tall, baseline: MacTokens.scaledInter(MacTokens.text2xs).ascender) { row, rect in
                row.origin.place(icon: "Note", .textMuted, in: CGRect(x: 0, y: (tall - iconSide) / 2, width: iconSide, height: iconSide))
                row.origin.place(words, in: CGRect(x: lead, y: 0, width: max(1, rect.width - lead), height: tall))
                row.parts.append(Part(kind: .origin, label: title, rect: rect))
            }
        }
    }

    private static func facts(_ look: TaskLook) -> [Item] {
        [look.priority > 0 ? Item.flag(look.priority) : nil, look.due.map(Item.due), look.time.map(Item.time)].compactMap(\.self)
    }

    /// `items` on lines no wider than `width`, as `ChipFlow` breaks them; a
    /// board's card gives each line a chip's height.
    private static func flow(_ items: [Item], width: CGFloat) -> [(items: [(item: Item, x: CGFloat)], top: CGFloat, height: CGFloat)] {
        let gap = MacTokens.space2
        var rows: [(items: [(item: Item, x: CGFloat)], top: CGFloat, height: CGFloat)] = [], taken: CGFloat = 0
        for item in items {
            let wide = min(item.width, width)
            if let last = rows.last, taken + gap + wide <= width {
                rows[rows.count - 1] = (last.items + [(item, taken + gap)], last.top, max(last.height, item.height))
                taken += gap + wide
            } else {
                rows.append(([(item, 0)], rows.last.map { $0.top + $0.height + gap } ?? 0, max(chipHeight, item.height)))
                taken = wide
            }
        }
        return rows
    }
}

private extension CardDrawing {
    /// `TaskAvatar`: an agent's logo on its tile, or the user's initial on ink.
    mutating func place(faceOf person: TaskLook.Person, in rect: CGRect) {
        let side = rect.width
        func centred(_ size: CGFloat) -> CGRect { CGRect(x: rect.midX - size / 2, y: rect.midY - size / 2, width: size, height: size) }
        func letter(_ text: String, _ size: CGFloat, _ ink: MacTokens.Ink, in drawing: inout CardDrawing) {
            let words = Self.plain(text, size, .semibold, ink: ink), box = Self.size(of: words, width: side)
            drawing.place(words, in: CGRect(x: rect.midX - box.width / 2, y: rect.midY - box.height / 2, width: box.width, height: box.height))
        }
        guard let agent = person.agent else {
            place(tone: MacTokens.ns(.text), in: rect, radius: side / 2)
            if person.initial.isEmpty { place(icon: "User", .surface, in: centred(side * 0.6)) } else { letter(person.initial, side * 0.5, .surface, in: &self) }
            return
        }
        place(tone: MacTokens.ns(.surfaceApp), in: rect, radius: side / 2)
        place(ring: MacTokens.borderNS, line: 1, in: rect)
        let size = side * AgentAvatar.symbol
        if let mark = AgentLook.mark(agent.lowercased()) {
            place(logo: mark, MacTokens.ns(.text), in: centred(AgentLogo.side(of: mark, size)))
        } else {
            letter(agent.prefix(1).uppercased(), size * AgentSymbol.letter, .text, in: &self)
        }
    }
}

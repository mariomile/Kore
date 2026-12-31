import SwiftUI

/// The notes an answer used, as one sideways row of cards under its words, on
/// both apps: a card shows the note as All notes does, always at one size, and
/// opens it. Each comes in as the AI reads it; an answer that was stopped keeps
/// the notes read so far.
struct AnswerNoteCards: View {
    let answer: ChatMessage
    let streaming: Bool
    let open: (String) -> Void
    /// The answer is written in front of the person: its cards come in one by one.
    @State private var arriving: Bool
    /// The cards that have come in: the row recreates a card scrolled out of
    /// sight, and it must not come in again.
    @State private var arrived: Set<String> = []
    @State private var position = ScrollPosition(idType: String.self)
    /// The cards in view, whole.
    @State private var visible: [String] = []
    @FocusState private var focused: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let gap = CGFloat(KoreTokensGen.Space.s3)

    init(answer: ChatMessage, streaming: Bool, open: @escaping (String) -> Void) {
        self.answer = answer
        self.streaming = streaming
        self.open = open
        _arriving = State(initialValue: streaming)
    }

    var body: some View {
        let notes = AnswerNote.all(in: answer)
        if !notes.isEmpty { row(notes) }
    }

    private func row(_ notes: [AnswerNote]) -> some View {
        let place = CardRowPlace(notes.map(\.id), visible: visible)
        return ScrollView(.horizontal) {
            LazyHStack(spacing: Self.gap) {
                ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                    AnswerNoteCard(note: note, onDevice: answer.onDevice == true, wait: arriving ? Double(min(index, 4)) * 0.11 : nil,
                                   came: arrived.contains(note.id), arrive: { arrived.insert(note.id) }) { open(note.path) }
                        .focused($focused, equals: note.id)
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, CardStyle.answerLift)
        }
        // Hidden still shows with a mouse, and pushes the cards up.
        .scrollIndicators(.never)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition($position)
        // The cards line up with the words and slide out to the page's edge.
        .contentMargins(.horizontal, CardStyle.answerBleed, for: .scrollContent)
        // Not all of it: a card at rest can be a hair outside.
        .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.95) { visible = $0 }
        .modifier(CardRowControls(place: place, focused: focused != nil) { way in
            show(notes, at: place.first + way * place.fitting)
        })
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard let now = notes.firstIndex(where: { $0.id == focused }) else { return .ignored }
            let next = now + (press.key == .rightArrow ? 1 : -1)
            guard notes.indices.contains(next) else { return .handled }
            show(notes, at: next)
            focused = notes[next].id
            return .handled
        }
        .frame(height: CardStyle.answerCard.height + 2 * CardStyle.answerLift)
        .padding(.horizontal, -CardStyle.answerBleed)
        .padding(.vertical, -CardStyle.answerLift)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Notes used")
        .accessibilityIdentifier("chat.notes")
        // Once they are in, a card scrolled to later is simply there.
        .task(id: streaming) {
            guard arriving, !streaming, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            arriving = false
        }
    }

    private func show(_ notes: [AnswerNote], at index: Int) {
        let index = min(max(index, 0), notes.count - 1)
        withAnimation(.koreSmooth.reduced(reduceMotion)) { position.scrollTo(id: notes[index].id, anchor: .leading) }
    }
}

/// Where a row of cards is scrolled to, told in whole cards.
struct CardRowPlace: Equatable {
    /// The first card in view, and how many fit.
    var first = 0, fitting = 1
    /// Cards are hidden on that side.
    var before = false, after = false

    /// `visible`: the cards of `row` in view, in any order. None yet, or none
    /// whole in a very narrow row, says nothing of either side.
    init(_ row: [String], visible: [String]) {
        let shown = row.indices.filter { visible.contains(row[$0]) }
        guard let start = shown.first, let end = shown.last else { return }
        first = start
        fitting = shown.count
        before = start > 0
        after = end < row.count - 1
    }
}

private struct AnswerNoteCard: View {
    let note: AnswerNote
    /// The answer came from this device, where private notes stay.
    let onDevice: Bool
    /// Seconds before it comes in; nil where it was there all along.
    let wait: Double?
    /// It came in before, in a card the row has since let go of.
    let came: Bool
    /// Tells the row it came in.
    let arrive: () -> Void
    let open: () -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A note the vault's lists don't hold, looked up on the disk.
    @State private var found: NoteSummary?
    @State private var gone = false
    @State private var here: Bool
    @State private var written: Bool

    init(note: AnswerNote, onDevice: Bool, wait: Double?, came: Bool, arrive: @escaping () -> Void, open: @escaping () -> Void) {
        self.note = note
        self.onDevice = onDevice
        self.wait = wait
        self.came = came
        self.arrive = arrive
        self.open = open
        _here = State(initialValue: came)
        _written = State(initialValue: came)
    }

    var body: some View {
        let listed = store.note(at: note.path) ?? store.days.first { $0.path == note.path }
        content(listed ?? found)
            .frame(width: CardStyle.answerCard.width, height: CardStyle.answerCard.height)
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 12)
            .scaleEffect(shown || reduceMotion ? 1 : 0.97)
            .onAppear(perform: comeIn)
            .task(id: listed == nil ? store.notesVersion : -1) {
                guard listed == nil else { return gone = false }
                let vault = store.vault, path = note.path
                let now = await Task.detached(priority: .userInitiated) { vault.summary(of: path) }.value
                guard !Task.isCancelled else { return }
                (found, gone) = (now, now == nil)
            }
    }

    /// What it is called while there is no note to ask: a day by its date.
    private var name: String { store.dailyDate(of: note.path).map { DatePrefs.dayLabel($0) } ?? ActivityRuns.name(note.path, in: store) }

    private var shown: Bool { here || wait == nil }

    private func comeIn() {
        guard let wait, !here else { return }
        arrive()
        withAnimation(.koreArrive.reduced(reduceMotion).delay(wait)) { here = true }
        withAnimation(.easeInOut(duration: 0.9).delay(wait + 0.15)) { written = true }
    }

    @ViewBuilder private func content(_ summary: NoteSummary?) -> some View {
        if let summary {
            NoteLookReader(note: summary) { look in
                if note.isWithheld(onDevice: onDevice, isPrivate: look?.preview.isPrivate == true) {
                    quiet("Private, not read", icon: "Lock")
                } else {
                    card(title: store.pinnedRow(summary).title, look: look)
                }
            }
        } else if gone {
            quiet("No longer in your vault", icon: "Trash")
        } else {
            card(title: name, look: nil)
        }
    }

    private func card(title: String, look: NoteLook?) -> some View {
        let folder = NotePlace.crumbs(note.path).last
        return Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                if let picture = look?.picture {
                    CardPicture(file: picture.file).frame(height: CardStyle.answerPicture).mask(reveal)
                }
                VStack(alignment: .leading, spacing: 6) {
                    self.title(title, ink: CardStyle.text)
                    if let look, !look.preview.blocks.isEmpty {
                        CutToFit { CardBlocks(look: look) }.mask(reveal)
                    } else {
                        Spacer(minLength: 0)
                    }
                    if let folder {
                        HStack(spacing: 5) {
                            KoreIcon(name: "Folder", size: 13)
                            Text(folder).font(CardStyle.meta).lineLimit(1)
                        }
                        .foregroundStyle(CardStyle.textSecondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .frame(width: CardStyle.answerCard.width, height: CardStyle.answerCard.height, alignment: .top)
            .modifier(AnswerCardSurface(quiet: false))
        }
        .answerCardButton()
        .accessibilityLabel([title, folder].compactMap(\.self).joined(separator: ", "))
        .accessibilityIdentifier("chat.note")
    }

    /// A note there is nothing to show of: its name and why, not a button.
    private func quiet(_ why: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            title(name, ink: CardStyle.textSecondary)
            Text(why).font(CardStyle.answerWords).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            KoreIcon(name: icon, size: 13)
        }
        .foregroundStyle(CardStyle.textSecondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: CardStyle.answerCard.width, height: CardStyle.answerCard.height, alignment: .topLeading)
        .modifier(AnswerCardSurface(quiet: true))
        // The arrow keys pass through it to the cards after.
        .focusable()
        .answerCardButton()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat.note-quiet")
    }

    private func title(_ words: String, ink: Color) -> some View {
        Text(words).font(CardStyle.title).foregroundStyle(ink).lineLimit(2).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The card's words come in from the top, as they are read.
    private var reveal: some View {
        Rectangle().scaleEffect(y: written || wait == nil || reduceMotion ? 1 : 0, anchor: .top)
    }
}

/// Its content from the top in the room there is, fading out only when cut.
private struct CutToFit<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var natural: CGFloat = 0
    @State private var room: CGFloat = 0

    var body: some View {
        Color.clear
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
            .overlay(alignment: .top) {
                content
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { natural = $0 }
            }
            .clipped()
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, natural > room + 1 ? .clear : .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 24)
                }
            }
            // The card is one button: a link in its words is not another.
            .allowsHitTesting(false)
    }
}

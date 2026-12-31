import SwiftUI
import UIKit

/// Hold + and speak: the words come up at the end of today's note as they are
/// said, and are part of it once the finger lifts.
@MainActor @Observable
final class SpokenNote {
    static let shared = SpokenNote()

    enum Phase { case idle, listening, closing }

    private(set) var phase = Phase.idle
    private(set) var heard = SpokenWords()
    let dictation = Dictation()

    /// Today's note, while words go into it.
    @ObservationIgnored private(set) var path: String?
    @ObservationIgnored private weak var page: NoteTextView?
    @ObservationIgnored private var paragraph: UIHostingController<SpokenParagraph>?
    @ObservationIgnored private var store: VaultStore?
    @ObservationIgnored private var listening: Task<Void, Never>?
    /// + is held again while the last words are being written: it listens right after them.
    @ObservationIgnored private var next: (() -> Void)?

    /// The finger stayed on +. `showToday` brings today's note on screen.
    func begin(in store: VaultStore, showToday: @escaping () -> Void) {
        guard phase != .closing else { next = { [weak self] in self?.begin(in: store, showToday: showToday) }; return }
        guard phase == .idle, store.loaded else { return }
        let path = store.daily.path(for: .now)
        switch Dictation.access {
        case .refused: return refuse()
        case .unknown:
            // The question takes the finger off +: the next hold listens.
            Task { if await Dictation.askAccess() { IntentInbox.shared.tell("Hold + again and speak", icon: "Microphone") } else { refuse() } }
            return
        case .granted: break
        }
        // A private note's words go nowhere, not even to be written down.
        guard Dictation.staysOnDevice || !Self.isPrivate(path, in: store.vault) else {
            Haptics.notify(.warning)
            IntentInbox.shared.tell("Today\u{2019}s note is private, and this iPhone needs the network to understand your language", icon: "Lock")
            return
        }
        self.store = store
        self.path = path
        heard = SpokenWords()
        phase = .listening
        Haptics.impact(.medium)
        BarVisibility.shared.show()
        showToday()
        NotificationCenter.default.post(name: .koreSpeakIn, object: path)
        listening = Task { await listen() }
    }

    /// Whether what is said would go into a private note: one there, also when
    /// it can't be read, or one a private template is about to make.
    static func isPrivate(_ path: String, in vault: Vault) -> Bool {
        let file = vault.url(for: path)
        if FileManager.default.fileExists(atPath: file.path) { return NoteText.isPrivate(at: file) }
        return NoteText.isPrivate(NoteTemplates.seed(forPath: path, dailyDate: .now, vault: vault) ?? "")
    }

    /// The finger lifted, the app is left, or the recognizer had enough.
    func end() {
        next = nil
        guard phase == .listening else { return }
        phase = .closing
        listening?.cancel()
        Task { await close() }
    }

    private func refuse() {
        Haptics.notify(.warning)
        IntentInbox.shared.tell("Kore can\u{2019}t hear you. Allow the microphone and speech recognition.", icon: "Microphone", undo: {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }, button: "Settings")
    }

    private func listen() async {
        await dictation.start()
        while !Task.isCancelled, dictation.listening {
            heard.hear(dictation.text)
            try? await Task.sleep(for: .milliseconds(60))
        }
        if !Task.isCancelled { end() }
    }

    /// The last words settle one by one, then the paragraph is the note's.
    private func close() async {
        let time = UIApplication.shared.beginBackgroundTask(withName: "kore.spoken")
        defer { UIApplication.shared.endBackgroundTask(time) }
        // Let go before the microphone was open: there is nothing to wait for.
        await listening?.value
        heard.hear(await dictation.finish())
        while heard.settleNext() { try? await Task.sleep(for: .milliseconds(30)) }
        if let store, let path { await write(in: store, at: path) }
        leave()
    }

    private func write(in store: VaultStore, at path: String) async {
        let before = (try? store.vault.read(path)) ?? NoteTemplates.seed(forPath: path, dailyDate: .now, vault: store.vault)
        guard let paragraph = heard.paragraph(after: before) else {
            IntentInbox.shared.tell(dictation.denied ? "Speech recognition isn\u{2019}t available now. Try again in a moment." : "Nothing heard", icon: "Microphone")
            dictation.denied = false
            return
        }
        let said = paragraph.trimmingCharacters(in: .newlines)
        guard let moved = await store.moveBlock(paragraph, toDay: .now) else {
            Haptics.notify(.error)
            IntentInbox.shared.tell("Couldn\u{2019}t write in today\u{2019}s note", icon: "Info", undo: { UIPasteboard.general.string = said }, button: "Copy words")
            return
        }
        Haptics.notify(.success)
        IntentInbox.shared.tell("Added to today", icon: "Check", undo: { Task { _ = await store.takeBack(moved) } })
        // The words said leave as the written ones come.
        for _ in 0..<30 where page?.textStorage.string.contains(said) == false { try? await Task.sleep(for: .milliseconds(16)) }
    }

    // MARK: The paragraph on the page

    /// The note's editor is on screen, or was just made.
    func join(_ page: NoteTextView) {
        guard phase != .idle, self.page !== page else { return }
        self.page?.spoken = nil
        self.page = page
        let paragraph = UIHostingController(rootView: SpokenParagraph())
        paragraph.view.backgroundColor = .clear
        paragraph.view.isUserInteractionEnabled = false
        // Laid in the text, not on the screen: no safe area moves it.
        paragraph.safeAreaRegions = []
        self.paragraph = paragraph
        page.spokenHeight = MarkdownStyler.lineHeight
        page.spoken = paragraph.view
        DispatchQueue.main.async { page.revealSpoken() }
    }

    func grew(to height: CGFloat) {
        guard let page, abs(page.spokenHeight - height) > 0.5 else { return }
        page.spokenHeight = height
        DispatchQueue.main.async { page.revealSpoken() }
    }

    private func leave() {
        if let page {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = KoreTokensGen.Motion.fade
            page.layer.add(fade, forKey: "spoken")
            page.spoken = nil
        }
        page = nil
        paragraph = nil
        path = nil
        store = nil
        heard = SpokenWords()
        phase = .idle
        let next = next
        self.next = nil
        next?()
    }
}

extension NoteTextView {
    /// Scrolls until the paragraph being said ends over the tab bar.
    func revealSpoken() {
        guard let spoken else { return }
        layoutIfNeeded()
        let covered = safeAreaInsets.bottom + KoreTabBar.clearance + Tokens.space6
        let furthest = max(-adjustedContentInset.top, contentSize.height + adjustedContentInset.bottom - bounds.height)
        let wanted = min(spoken.frame.maxY + covered - bounds.height, furthest)
        guard wanted > contentOffset.y + 1 else { return }
        setContentOffset(CGPoint(x: contentOffset.x, y: wanted), animated: !UIAccessibility.isReduceMotionEnabled)
    }
}

extension Notification.Name {
    /// Words are about to be said into the note whose path is the object.
    static let koreSpeakIn = Notification.Name("koreSpeakIn")
}

// MARK: - The paragraph

/// The words as they are said, set as the note's own text: muted while the
/// recognizer may still change them.
private struct SpokenParagraph: View {
    private let spoken = SpokenNote.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        WordFlow(lineHeight: MarkdownStyler.lineHeight, gap: Self.space) {
            ForEach(spoken.heard.words) { word in
                Text(word.text)
                    .font(Font(Tokens.prose(Tokens.bodySize)))
                    .tracking(Tokens.trackingSnug * Tokens.bodySize)
                    .foregroundStyle(Color(token: word.isSure ? Tokens.text : Tokens.textMuted))
                    .contentTransition(.opacity)
                    .animation(.koreFade, value: word)
                    // Words fade where they are: a line that wraps is not a movement.
                    .geometryGroup()
                    .transition(.opacity.animation(.koreFade))
            }
            VoiceMark(level: CGFloat(spoken.dictation.level), isClosing: spoken.phase == .closing, isStill: reduceMotion)
        }
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            DispatchQueue.main.async { spoken.grew(to: height) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken.heard.text)
        .accessibilityIdentifier("spoken-paragraph")
    }

    /// Between two words, as the note's font draws a space.
    private static var space: CGFloat {
        let font = Tokens.prose(Tokens.bodySize)
        return (" " as NSString).size(withAttributes: [.font: font]).width + Tokens.trackingSnug * Tokens.bodySize
    }
}

/// Words from line to line at the note's line height, what is last after them.
private struct WordFlow: Layout {
    let lineHeight: CGFloat
    let gap: CGFloat

    private func places(_ subviews: Subviews, width: CGFloat) -> [CGPoint] {
        var at = CGPoint.zero
        return subviews.map { word in
            let size = word.sizeThatFits(.unspecified)
            if at.x > 0, at.x + size.width > width { at = CGPoint(x: 0, y: at.y + lineHeight) }
            defer { at.x += size.width + gap }
            return at
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        return CGSize(width: width, height: (places(subviews, width: width).last?.y ?? 0) + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (word, place) in zip(subviews, places(subviews, width: bounds.width)) {
            word.place(at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y + lineHeight / 2), anchor: .leading, proposal: .unspecified)
        }
    }
}

/// Where the caret would be: a round mark that swells with the voice.
private struct VoiceMark: View {
    let level: CGFloat
    let isClosing: Bool
    let isStill: Bool

    var body: some View {
        Circle()
            .fill(Color(token: Tokens.accent))
            .frame(width: Tokens.space2, height: Tokens.space2)
            .scaleEffect(isClosing ? 0.5 : isStill ? 1 : 1 + 0.8 * level)
            .opacity(isClosing ? 0 : 0.6 + 0.4 * level)
            .animation(.koreFade, value: level)
            .animation(.koreSnappy, value: isClosing)
            .frame(width: Tokens.space4, height: Tokens.space4)
            .geometryGroup()
    }
}

// MARK: - The + button

/// + as the bar shows it: a tap opens New, a hold listens until the finger lifts.
struct NewButton: View {
    let new: () -> Void
    let showToday: () -> Void
    private let spoken = SpokenNote.shared
    @State private var isPressed = false
    @Environment(VaultStore.self) private var store
    @Environment(\.scenePhase) private var scene

    var body: some View {
        let isListening = spoken.phase == .listening
        KoreIcon(name: isListening ? "Microphone" : "Plus", size: 26)
            .foregroundStyle(Color(token: Tokens.surface))
            .contentTransition(.opacity)
            .frame(width: 48, height: 48)
            .background(Circle().fill(Color(token: Tokens.text)))
            .contentShape(Circle())
            .scaleEffect(isListening ? 1.12 : isPressed ? 0.92 : 1)
            .animation(.koreSnappy, value: isListening)
            .animation(.koreSnappy, value: isPressed)
            .gesture(NewPress(pressed: { isPressed = $0 }, tap: new, hold: speak, letGo: spoken.end))
            // Left with the finger still down: what was said is kept.
            .onChange(of: scene) { if scene != .active { spoken.end() } }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("New")
            .accessibilityHint("Hold and speak to write in today\u{2019}s note")
            .accessibilityAction(.default, new)
            .accessibilityAction(named: isListening ? "Stop listening" : "Speak into today\u{2019}s note") { isListening ? spoken.end() : speak() }
    }

    private func speak() { spoken.begin(in: store, showToday: showToday) }
}

/// The touch on +, short or held, read by the bar's own kind of recognizer.
private struct NewPress: UIGestureRecognizerRepresentable {
    let pressed: (Bool) -> Void
    let tap: () -> Void
    let hold: () -> Void
    let letGo: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// The glass still answers the finger.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> TabPressRecognizer {
        let press = TabPressRecognizer()
        press.touched = pressed
        // A finger already on its way (a pinch that starts on the bar) isn't holding +.
        press.holdReach = 10
        press.delegate = context.coordinator
        return press
    }

    func handleUIGestureRecognizerAction(_ recognizer: TabPressRecognizer, context: Context) {
        switch recognizer.state {
        case .began: hold()
        case .ended where recognizer.held: letGo()
        // Slid off before it was a hold: nothing was asked.
        case .ended where recognizer.moved < KoreLayout.target: tap()
        case .cancelled: letGo()
        default: break
        }
    }
}

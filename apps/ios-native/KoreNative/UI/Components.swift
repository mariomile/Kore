import AppIntents
import SwiftUI
import UIKit

// Shared pieces, so every screen speaks the same language: Kore's tokens and
// icons on Apple's own materials and motion (Liquid Glass, springs).

extension View {
    /// A quick spring pop when `trigger` changes: the bounce SF Symbols get
    /// from `symbolEffect`, for Kore's own icons. Still under Reduce Motion.
    func pop<T: Equatable>(on trigger: T) -> some View {
        modifier(Pop(trigger: trigger))
    }

    /// A field for a key or a token, kept as it is typed. iOS takes a hidden
    /// field for a sign-in and asks "Save Password?" over the page that opens
    /// next; a code that works once is never offered for saving.
    func secretField() -> some View {
        textContentType(.oneTimeCode)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .background(SecretGuard())
    }
}

/// EXPERIMENT, never to be merged: which way of emptying a secure field stops "Save Password?".
enum SecretCure { static let mode = UserDefaults.standard.string(forKey: "secretCure") ?? "now" }

struct SecretGuard: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        override func loadView() { view = Probe() }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if SecretCure.mode == "disappear" { (view as? Probe)?.empty() }
        }
    }

    final class Probe: UIView {
        override func willMove(toWindow newWindow: UIWindow?) {
            if newWindow == nil, SecretCure.mode == "window" { empty() }
            super.willMove(toWindow: newWindow)
        }

        func empty() {
            var host = superview
            while let view = host {
                if let field = Self.secureField(in: view) {
                    NSLog("secretCure %@ emptied a field, in a window: %d", SecretCure.mode, field.window == nil ? 0 : 1)
                    field.text = nil
                    field.isSecureTextEntry = false
                    return
                }
                host = view.superview
            }
            NSLog("secretCure %@ found no field", SecretCure.mode)
        }

        private static func secureField(in view: UIView) -> UITextField? {
            if let field = view as? UITextField, field.isSecureTextEntry { return field }
            for child in view.subviews { if let found = secureField(in: child) { return found } }
            return nil
        }
    }
}

private struct Pop<T: Equatable>: ViewModifier {
    let trigger: T
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        // Squeezed by the press, a touch over, then still.
        content.keyframeAnimator(initialValue: 1.0, trigger: trigger) { view, scale in
            view.scaleEffect(reduceMotion ? 1 : scale)
        } keyframes: { _ in
            SpringKeyframe(0.84, duration: 0.08, spring: .snappy)
            SpringKeyframe(1.16, duration: 0.14, spring: .snappy)
            SpringKeyframe(1.0, duration: 0.3, spring: .bouncy)
        }
    }
}

/// A transient message on Liquid Glass at the bottom of the screen, with an
/// optional action (Undo). The way Apple's own apps confirm an action.
struct GlassToast: View {
    let text: String
    /// A Kore icon name (`KoreIcon`).
    var icon: String? = nil
    var action: (label: String, run: () -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tabBarClearance) private var tabBarClearance

    var body: some View {
        HStack(spacing: Tokens.space2) {
            if let icon {
                KoreIcon(name: icon, size: 18)
                    .foregroundStyle(Color(token: Tokens.accent))
                    .pop(on: text)
            }
            Text(text)
                .font(.inter(14, .medium))
                .foregroundStyle(Color(token: Tokens.text))
                .lineLimit(2)
            if let action {
                Button(action.label, action: action.run)
                    .font(.inter(14, .semibold))
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(.leading, Tokens.space4)
        .padding(.trailing, action == nil ? Tokens.space4 : Tokens.space2)
        .frame(minHeight: 48)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, Tokens.space4)
        .padding(.bottom, Tokens.space3 + tabBarClearance)
        // Rises a step into place: a full slide from the screen's edge would
        // pass under the floating tab bar.
        .transition(reduceMotion ? .opacity : .offset(y: Tokens.space6).combined(with: .opacity).combined(with: .scale(scale: 0.92, anchor: .bottom)))
    }
}

/// The note's conflict prompt (Tauri note-conflict-banner.tsx): the same
/// lines changed on another device. Yours stays saved until you pick.
struct ClashBanner: View {
    let chrome: NoteChromeModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ConflictCard(title: "The same lines changed somewhere else", message: "Yours is saved. Pick what to keep.") {
            choice("Keep mine", .mine)
            choice("Load theirs", .theirs)
            choice("Keep both", .both)
        }
        .transition(reduceMotion ? .opacity : .offset(y: Tokens.space6).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("note-clash")
    }

    private func choice(_ title: String, _ answer: ClashChoice) -> some View {
        KorePill(title: title, kind: .soft, fullWidth: true) { withAnimation(.koreSnappy) { chrome.resolveClash(answer) } }
    }
}

/// Two versions of the same words, and the answers side by side: the
/// floating card a note asks from.
struct ConflictCard<Choices: View>: View {
    let title: String
    let message: String
    var failed = false
    @ViewBuilder let choices: Choices
    @Environment(\.tabBarClearance) private var tabBarClearance

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.kore(.control, .semibold)).foregroundStyle(Color(token: Tokens.text))
                Text(message).font(.kore(.secondary)).foregroundStyle(Color(token: failed ? Tokens.destructive : Tokens.textSecondary))
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Tokens.space2) { choices }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Tokens.space4)
        .padding(.top, Tokens.space4)
        .padding(.bottom, Tokens.space3)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
        .padding(.horizontal, Tokens.space4)
        .padding(.bottom, Tokens.space3 + tabBarClearance)
    }
}

/// An empty screen: what is missing and what to do about it, around the
/// middle of the page.
struct EmptyState: View {
    let title: String
    /// A Kore icon name (`KoreIcon`).
    let icon: String
    var message: String? = nil
    /// A button under the message: the one thing to do about an empty screen.
    var action: (label: String, run: () -> Void)? = nil
    /// A quieter one under it: the other way out.
    var second: (label: String, run: () -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title)
                    .font(.kore(.headline))
                    .foregroundStyle(Color(token: Tokens.text))
            } icon: {
                KoreIcon(name: icon, size: 28)
                    .foregroundStyle(Color(token: Tokens.textSecondary))
            }
        } description: {
            if let message {
                Text(message)
                    .font(.kore(.control))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(maxWidth: 290)
            }
        } actions: {
            if let action {
                KorePill(title: action.label, kind: .soft, action: action.run)
            }
            if let second {
                Button(action: second.run) {
                    Text(second.label)
                        .font(.inter(15, .medium))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .padding(.horizontal, Tokens.space5)
                        .frame(height: 44)
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
            }
        }
        // Settles in rather than popping onto the screen.
        .opacity(shown ? 1 : 0)
        .offset(y: shown || reduceMotion ? 0 : Tokens.space2)
        .onAppear { withAnimation(.koreSmooth) { shown = true } }
    }
}

extension View {
    /// Asks where to move the note in `moving`, then moves it.
    func movesNote(_ moving: Binding<NoteSummary?>) -> some View { modifier(MovesNote(moving: moving)) }
}

private struct MovesNote: ViewModifier {
    @Binding var moving: NoteSummary?
    @Environment(VaultStore.self) private var store

    func body(content: Content) -> some View {
        content.sheet(item: $moving) { note in
            FolderPicker(current: note.folder) { folder in
                Task {
                    do { _ = try await store.move(note, toFolder: folder) } catch { Operations.shared.fail("Moving note", error.localizedDescription) }
                }
            }
            .environment(store)
        }
    }
}

/// A note (row or card) that opens the note, grows into it (zoom
/// transition) and, on a long press, shows the note itself with quick actions.
struct NoteRowButton<Content: View>: View {
    let note: NoteSummary
    let zoom: Namespace.ID
    let open: (NoteSummary) -> Void
    /// Rows (not cards) slide to show round Pin, Move to and Trash buttons, a
    /// day's only Pin: a daily note stays where the daily folder has it.
    var swipe = false
    @ViewBuilder var content: () -> Content
    @Environment(VaultStore.self) private var store
    @State private var moving: NoteSummary?
    @State private var trashing: TrashAsk?
    @State private var offset: CGFloat = 0
    @State private var revealed = false
    @State private var swipes = RowSwipe.shared

    private var isDay: Bool { store.dailyDate(of: note.path) != nil }
    private var actionsWidth: CGFloat { isDay ? 44 + Tokens.space3 : 3 * 44 + 2 * Tokens.space2 + Tokens.space3 }

    var body: some View {
        ZStack(alignment: .trailing) {
            if swipe && offset < 0 {
                HStack(spacing: Tokens.space2) {
                    roundAction(note.pinned ? "PinOff" : "Pin", label: note.pinned ? "Unpin" : "Pin", tint: Tokens.surfaceActive, ink: Tokens.text) {
                        Task { await store.setPinned(!note.pinned, note: note) }
                    }
                    if !isDay {
                        roundAction("FolderMove", label: "Move to…", tint: Tokens.surfaceActive, ink: Tokens.text) { moving = note }
                        roundAction("Trash", label: "Move to Trash", tint: Tokens.destructiveSoft, ink: Tokens.destructive) { trashing = .note(note, in: store) }
                    }
                }
                .padding(.trailing, Tokens.space2)
                .opacity(min(1, -offset / actionsWidth))
            }
            button
                .offset(x: offset)
        }
        .gesture(HorizontalPan(isEnabled: swipe, changed: dragChanged, ended: dragEnded))
        // One row open at a time: another row sliding open closes this one.
        .onChange(of: swipes.open) { _, open in if revealed, open != note.id { close() } }
        .movesNote($moving)
        .asksTrash($trashing)
    }

    @ViewBuilder private var tappable: some View {
        if swipe {
            // A Button inside a scroll view keeps the touch as a tap, so the
            // row's horizontal drag never starts: swipe rows take a tap
            // gesture, which yields to the drag once the finger moves.
            content()
                .contentShape(Rectangle())
                .onTapGesture(perform: tap)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: note.pinned ? "Unpin" : "Pin") {
                    Task { await store.setPinned(!note.pinned, note: note) }
                }
                .accessibilityActions {
                    if !isDay {
                        Button("Move to…") { moving = note }
                        Button("Move to Trash") { trashing = .note(note, in: store) }
                    }
                }
        } else {
            Button(action: tap) { content() }
                .buttonStyle(RowPressStyle())
        }
    }

    private func tap() {
        if revealed { close(); return }
        Perf.shared.begin("note_open")
        open(note)
    }

    private var button: some View {
        tappable
        .matchedTransitionSource(id: note.id, in: zoom)
        .appEntityIdentifier(EntityIdentifier(for: NoteEntity.self, identifier: note.path))
        .contextMenu {
            Button {
                Perf.shared.begin("note_open")
                open(note)
            } label: { MenuLabel("Open", icon: "ArrowRight") }
            PinMenuButton(pinned: note.pinned) { Task { await store.setPinned(!note.pinned, note: note) } }
            if !isDay { Button { moving = note } label: { MenuLabel("Move to…", icon: "FolderMove") } }
            Button { NoteShare.copyLink(note) } label: { MenuLabel("Copy link", icon: "Link") }
            SendCopyLink(note: note, vault: store.vault)
            if !isDay { TrashMenuButton { trashing = .note(note, in: store) } }
        } preview: {
            // The preview is hosted outside this view's environment: without
            // passing the store in, a long press crashed the app.
            NotePreview(note: note)
                .environment(store)
        }
    }

    private func dragChanged(_ dx: CGFloat) {
        let base = revealed ? -actionsWidth : 0
        offset = min(0, max(-actionsWidth - 24, base + dx))
    }

    private func dragEnded(_ dx: CGFloat, _ velocity: CGFloat) {
        let base = revealed ? -actionsWidth : 0
        let open = base + dx + velocity * 0.15 < -actionsWidth / 2
        withAnimation(.koreSnappy) {
            revealed = open
            offset = open ? -actionsWidth : 0
        }
        if open { swipes.open = note.id }
    }

    private func close() {
        withAnimation(.koreSnappy) { revealed = false; offset = 0 }
        if swipes.open == note.id { swipes.open = nil }
    }

    private func roundAction(_ icon: String, label: String, tint: UIColor, ink: UIColor, action: @escaping () -> Void) -> some View {
        Button {
            close()
            action()
        } label: {
            KoreIcon(name: icon, size: 20)
                .foregroundStyle(Color(token: ink))
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color(token: tint)))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
    }
}

/// The note row slid open to its round buttons, so opening another closes it.
@MainActor @Observable
final class RowSwipe {
    static let shared = RowSwipe()
    var open: String?
}

/// The note's text, handed to the share sheet.
struct SendCopyLink: View {
    let note: NoteSummary
    let vault: Vault

    var body: some View {
        let name = NoteShare.name(note)
        ShareLink(item: NoteWords(note: note, vault: vault), subject: Text(name), preview: SharePreview(name)) {
            MenuLabel("Send a copy…", icon: "Share")
        }
    }
}

/// The long-press preview: the note's first lines as a page, read from disk.
struct NotePreview: View {
    let note: NoteSummary
    @Environment(VaultStore.self) private var store

    var body: some View {
        let body = (try? store.vault.read(note.path)).map { String(NoteText.splitFrontmatter(String($0.prefix(1200))).1) } ?? note.preview
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Text(note.displayTitle)
                .font(.inter(22, .bold))
                .kerning(-0.02 * 22)
                .foregroundStyle(Color(token: Tokens.text))
            NoteLines(markdown: body, title: note.title, size: 15)
        }
        .padding(Tokens.space5)
        // Hugs a short note instead of a fixed card with an empty half.
        .frame(width: 340, alignment: .topLeading)
        .background(Color(token: Tokens.surface))
    }
}

/// A note's first lines as they read, under a title drawn elsewhere: the
/// long-press preview and a canvas's note card.
struct NoteLines: View {
    let markdown: String
    let title: String
    let size: CGFloat
    /// A list line keeps its bullet.
    var bullets = false
    var limit = 16

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space1) {
            ForEach(Array(Self.lines(markdown, title: title).prefix(limit).enumerated()), id: \.offset) { _, line in
                if line.heading {
                    Text(TaskText.plain(line.text))
                        .font(.inter(size, .semibold))
                        .foregroundStyle(Color(token: Tokens.text))
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if bullets, Self.isListItem(line.text) {
                            Text(verbatim: "•").font(.inter(size)).foregroundStyle(Color(token: Tokens.textMuted)).accessibilityHidden(true)
                        }
                        MetaLine(line: line.text, size: size)
                    }
                }
            }
        }
        .lineSpacing(4)
    }

    /// A bullet of its own; a task has its circle instead.
    private static func isListItem(_ line: String) -> Bool {
        line.range(of: #"^\s*[-*+] (?!\#(TaskMarks.box) )"#, options: .regularExpression) != nil
    }

    /// The lines under the title (it is already above), each as
    /// written: headings keep their weight, the rest draw their task
    /// metadata as chips.
    private static func lines(_ markdown: String, title: String) -> [(text: String, heading: Bool)] {
        // A table reads row by row, its cells apart.
        EditorSyntax.tablesAsWords(markdown.components(separatedBy: "\n"))
            .compactMap { s -> (text: String, heading: Bool)? in
                let bare = s.trimmingCharacters(in: .whitespaces)
                for prefix in ["### ", "## ", "# "] where s.hasPrefix(prefix) {
                    return (String(s.dropFirst(prefix.count)), true)
                }
                // A callout's head reads as its title, a picture as nothing.
                if let m = EditorSyntax.calloutHead.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) {
                    let title = (s as NSString).substring(with: m.range(at: 3))
                    return (title.isEmpty ? (s as NSString).substring(with: m.range(at: 1)).capitalized : title, true)
                }
                if bare.hasPrefix("![") && (bare.hasSuffix("]]") || bare.hasSuffix(")")) { return nil }
                return (s, false)
            }
            .drop(while: { $0.text.trimmingCharacters(in: .whitespaces).isEmpty || $0.text == title })
            .filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

extension View {
    /// Kore's list: inset rounded groups on the app surface, no separators,
    /// space between groups (Craft, not the system's grey table).
    func koreList() -> some View {
        listStyle(.insetGrouped)
            .listSectionSpacing(Tokens.space4)
            // Groups on the same screen margin as every other card.
            .contentMargins(.horizontal, Tokens.screenMargin, for: .scrollContent)
            // The last row scrolls clear of the floating tab bar.
            .contentMargins(.bottom, KoreTabBar.clearance, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .surfaceBackground()
    }
}

/// A pan that starts only when the finger moves sideways, so a row can slide
/// open while the list still scrolls: SwiftUI's DragGesture on a row in a
/// scroll view takes the vertical drags too, and the list stops scrolling.
struct HorizontalPan: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    let changed: (CGFloat) -> Void
    let ended: (_ translation: CGFloat, _ velocity: CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y) * 1.5
        }

        /// The list's own pan starts on every drag: let both run, and a
        /// sideways drag barely moves the list.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let dx = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .changed: changed(dx)
        case .ended, .cancelled: ended(dx, recognizer.velocity(in: recognizer.view).x)
        default: break
        }
    }
}

/// The page's top edge under the bar once it scrolls: the app surface
/// behind the bar, fading out just below it, so lines leave softly.
struct TopEdgeFade: View {
    let shown: Bool

    var body: some View {
        GeometryReader { proxy in
            let top = proxy.safeAreaInsets.top
            let fade = Tokens.space6
            let page = Color(token: Tokens.surfaceApp)
            LinearGradient(stops: [.init(color: page, location: 0),
                                   .init(color: page.opacity(0.92), location: top / (top + fade)),
                                   .init(color: page.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: top + fade)
                .offset(y: -top)
        }
        .opacity(shown ? 1 : 0)
        .animation(.easeOut(duration: 0.15), value: shown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The same at the end of a page that stops at a bar instead of running under
/// it: solid at the edge, so nothing is cut there.
struct ScrollEdgeFade: View {
    let edge: VerticalEdge
    var shown = true
    var height = Tokens.space8

    var body: some View {
        let page = Color(token: Tokens.surfaceApp)
        // It lets go slowly: a straight ramp shows half a line's letters with
        // their tops gone, which reads as a cut.
        LinearGradient(stops: [.init(color: page, location: 0),
                               .init(color: page.opacity(0.94), location: 0.3),
                               .init(color: page.opacity(0.7), location: 0.55),
                               .init(color: page.opacity(0.25), location: 0.8),
                               .init(color: page.opacity(0), location: 1)],
                       startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
            .frame(height: height)
            .opacity(shown ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: shown)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

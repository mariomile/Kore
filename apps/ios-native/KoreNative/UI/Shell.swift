import SwiftUI

/// The app's tabs, the same three the Kore iPhone app has.
enum AppTab: Hashable, CaseIterable {
    case daily, all, tasks

    /// Settings, Notes, "Open on folders": the second tab starts on the
    /// folder page, for people who think in folders.
    static let foldersKey = "list.openOnFolders"

    var title: String {
        switch self {
        case .daily: "Daily"
        case .all: "Notes"
        case .tasks: "Tasks"
        }
    }

    var icon: String {
        switch self {
        case .daily: "CalendarDays"
        case .all: "Notes"
        case .tasks: "CheckCircle"
        }
    }
}

extension EnvironmentValues {
    /// How far above the screen's bottom the floating tab bar reaches on the
    /// pages under it (0 on iPad, where it is a rail, or while typing).
    /// Things pinned to the bottom, like a toast, sit above it.
    @Entry var tabBarClearance: CGFloat = 0
    /// True once Kore knows that the keyboard is gone (`keyboardRoom`).
    @Entry var keyboardIsDown = false
}

/// Quick capture, as Kore's capture drawer: the widget, a link and the iPad's
/// New open it on a text field with the keyboard up. Type, pick where it goes (today's daily by default, a
/// task, or a new note titled by the line, in any folder), send. With nothing typed, Daily,
/// Task and Note open their screens and the mic records a memo.
struct CaptureSheet: View {
    enum Destination { case daily, task, note }

    let daily: () -> Void
    let tasks: () -> Void
    let note: () -> Void
    let open: (String) -> Void
    /// A task sent with text: Tasks opens it to edit, focused.
    var created: (TaskItem) -> Void = { _ in }
    @Environment(VaultStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var destination = Destination.daily
    @State private var recording = false
    @State private var error: String?
    @State private var folder = FolderChoice()
    @State private var choosingFolder = false
    @FocusState private var focused: Bool

    /// Kore's foldQuickCaptureText: one line, trimmed.
    static func fold(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"[\r\n]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var line: String { Self.fold(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            if recording {
                AudioMemoPanel(vault: store.vault) { dismiss() }
                    .padding(.horizontal, Tokens.space1)
                    .padding(.top, Tokens.space2)
            } else {
                TextField(placeholder, text: $text, axis: .vertical)
                    .lineLimit(2...4)
                    .font(.inter(17))
                    .foregroundStyle(Color(token: Tokens.text))
                    .focused($focused)
                    .submitLabel(.send)
                    .onChange(of: text) { _, new in
                        // Return sends, as Enter does in Kore.
                        if new.contains("\n") { text = new.replacingOccurrences(of: "\n", with: ""); send() }
                    }
                    .accessibilityIdentifier("capture-field")
                    .accessibilityLabel("Capture")
                if let error {
                    Text(error).font(.inter(13)).foregroundStyle(Color(token: Tokens.destructive))
                }
                HStack(spacing: 6) {
                    chip("Daily", icon: "NoteEdit", .daily)
                    chip("Task", icon: "CheckCircle", .task)
                    chip("Note", icon: "NotePlus", .note)
                    Spacer(minLength: 0)
                    Button { withAnimation(.koreSnappy) { recording = true } } label: {
                        KoreIcon(name: "Microphone", size: 20)
                            .foregroundStyle(Color(token: Tokens.text))
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Color(token: Tokens.surfaceHover)))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel("Record")
                    Button(action: send) {
                        KoreIcon(name: "ArrowRight", size: 20)
                            .foregroundStyle(Color(token: line.isEmpty ? Tokens.text : Tokens.surfaceApp))
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(line.isEmpty ? Color(token: Tokens.text).opacity(0.15) : Color(token: Tokens.text)))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel("Add")
                    .accessibilityIdentifier("capture-send")
                }
                if destination == .note {
                    KorePill(title: FolderTree.breadcrumb(folder.folder), icon: "Folder", menu: true) { choosingFolder = true }
                        .accessibilityLabel("Folder, \(FolderTree.breadcrumb(folder.folder))")
                        .accessibilityIdentifier("capture-folder")
                }
            }
        }
        .padding(.horizontal, Tokens.space4)
        .padding(.top, Tokens.space4)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            // The Add to Today control or the widget's + asked for a task.
            if IntentInbox.shared.captureTask {
                IntentInbox.shared.captureTask = false
                destination = .task
            }
            startRecordingIfAsked()
            if !recording { focused = true }
        }
        // Siri, the widget or a quick action asked while the sheet was already open.
        .onChange(of: IntentInbox.shared.record) { startRecordingIfAsked() }
        .sheet(isPresented: $choosingFolder) {
            NavigationStack(path: $folder.pages) {
                FolderPage(choice: folder, title: $text, done: { choosingFolder = false })
                    .folderPages(folder, title: $text, done: { choosingFolder = false })
            }
            .task { await folder.load(store.vault) }
        }
        .onChange(of: choosingFolder) { if !choosingFolder { folder.pages = []; focused = true } }
        .koreFittedDetent(recording ? 224 : destination == .note ? 150 + KoreLayout.target + Tokens.space2 : 150)
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .presentationCornerRadius(28)
    }

    private var placeholder: String {
        switch destination {
        case .daily: "Add to today\u{2019}s daily"
        case .task: "New task for today"
        case .note: "New note"
        }
    }

    private func startRecordingIfAsked() {
        guard IntentInbox.shared.record else { return }
        IntentInbox.shared.record = false
        withAnimation(.koreSnappy) { recording = true }
    }

    private func chip(_ title: String, icon: String, _ target: Destination) -> some View {
        let active = destination == target
        return Button {
            Haptics.selection()
            // Nothing typed: a shortcut to its screen. Text: where it goes.
            if line.isEmpty { openScreen(target) } else { destination = target }
        } label: {
            HStack(spacing: 6) {
                KoreIcon(name: icon, size: 16)
                Text(title).font(.kore(.control, active ? .medium : .regular))
            }
            .foregroundStyle(Color(token: Tokens.text))
            .padding(.horizontal, Tokens.space3)
            .frame(height: 36)
            // The one picked is lifted off the others' tone.
            .background {
                if active, scheme == .light {
                    Capsule().fill(Color(token: Tokens.surface)).shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                } else {
                    Capsule().fill(Color(token: active ? Tokens.surfaceActive : Tokens.surfaceHover))
                }
            }
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("capture-\(title.lowercased())")
    }

    private func openScreen(_ target: Destination) {
        dismiss()
        switch target {
        case .daily: daily()
        case .task: tasks()
        case .note: note()
        }
    }

    /// Tells this process at once (the Daily page reloads, Tasks recounts),
    /// then the widgets and Spotlight.
    private func wrote(_ path: String) {
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        noteChanged(path)
    }

    private func send() {
        let line = self.line
        guard !line.isEmpty else { openScreen(destination); return }
        do {
            if destination == .note {
                let path = try store.vault.createNote(named: line, in: folder.folder)
                RecentFolders().remember(folder.folder)
                wrote(path)
                Haptics.notify(.success)
                dismiss()
                open(path)
                return
            }
            let path = store.daily.path(for: .now)
            try store.vault.append((destination == .task ? "- [ ] " : "- ") + line, to: path)
            wrote(path)
            Haptics.notify(.success)
            text = ""
            dismiss()
            if destination == .task, let task = store.vault.tasks(in: path).last(where: { $0.text == line }) { created(task) }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// True while text is being edited: Kore hides its tab bar then, so the
/// format bar sits alone above the keys. Watching editing rather than the
/// keyboard's frame also covers a hardware keyboard, where only the format
/// bar rises and no keyboard notification is posted.
@Observable
final class KeyboardWatch {
    var visible = false
    private var tokens: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        let begin = [UITextView.textDidBeginEditingNotification, UITextField.textDidBeginEditingNotification]
        let end = [UITextView.textDidEndEditingNotification, UITextField.textDidEndEditingNotification]
        for name in begin {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.editing = true
                self?.visible = true
            })
        }
        // The bar comes back once the keyboard is fully down: brought back on
        // end of editing it rode the sliding keyboard and then dropped.
        for name in end {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.editing = false
                if !self.keyboardUp { self.visible = false }
            })
        }
        // A field that posts no editing notification (the search pill) still
        // raises the keyboard.
        tokens.append(center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in
            self?.keyboardUp = true
            self?.visible = true
        })
        // The keys can go while the writing goes on: the first press on a
        // hardware keyboard sends them away and leaves the format bar.
        tokens.append(center.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.keyboardUp = false
            self.visible = self.editing
        })
    }

    @ObservationIgnored private var keyboardUp = false
    @ObservationIgnored private var editing = false
}

/// Room for the keyboard only while Kore says it is up. SwiftUI keeps its own
/// count of that room, in the screen and again in each page of a stack, and
/// can keep it after the keyboard is gone: the tab bar, shown again by
/// `KeyboardWatch`, then stood in the middle of the screen over nothing.
private struct KeyboardRoom: ViewModifier {
    @Environment(\.keyboardIsDown) private var keyboardIsDown

    func body(content: Content) -> some View {
        content.ignoresSafeArea(keyboardIsDown ? .keyboard : [], edges: .bottom)
    }
}

extension View {
    /// The room this screen leaves for the keyboard follows `keyboard`, and so
    /// does that of every page inside it (`pageSurface`).
    func keyboardRoom(_ keyboard: KeyboardWatch) -> some View {
        modifier(KeyboardRoom()).modifier(KeyboardDown(keyboard: keyboard))
    }
}

private struct KeyboardDown: ViewModifier {
    let keyboard: KeyboardWatch

    func body(content: Content) -> some View { content.environment(\.keyboardIsDown, !keyboard.visible) }
}

/// Paints the window itself in the app surface. UIKit leaves it black, and
/// any frame where the pages don't cover the screen (the keyboard sliding
/// away, a sheet settling, a rotation) showed a black band on device.
struct WindowBackground: UIViewRepresentable {
    /// Bumped when the theme changes, so the window is painted again.
    var revision = 0

    func makeUIView(context: Context) -> UIView { Probe() }
    func updateUIView(_ view: UIView, context: Context) { (view as? Probe)?.paint() }

    private final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            paint()
        }

        func paint() {
            window?.backgroundColor = Tokens.surfaceApp
            window?.rootViewController?.view.backgroundColor = Tokens.surfaceApp
        }
    }
}

extension View {
    /// The app's surface behind a page of a stack, edge to edge. UIKit paints
    /// every page in the system background (pure black in dark mode), which
    /// shows wherever the SwiftUI page does not reach: beside the keyboard's
    /// round corners, and while it slides away. The page also gives the
    /// keyboard's room up with the screen (`keyboardRoom`).
    func pageSurface() -> some View {
        modifier(KeyboardRoom()).containerBackground(Color(token: Tokens.surfaceApp), for: .navigation)
    }

    /// The colour a page or sheet stands on, down behind the keyboard: only the
    /// content makes room for the keys. A plain `background` stops at their
    /// edge, and the system's black or white shows beside their round corners.
    func surfaceBackground(_ token: UIColor = Tokens.surfaceApp) -> some View {
        background(Color(token: token).ignoresSafeArea())
    }

    /// The same behind a full-screen cover, which has no page of a stack to
    /// paint: without it, black shows beside the keyboard's round corners.
    func coverSurface() -> some View {
        presentationBackground(Color(token: Tokens.surfaceApp))
    }
}

/// Gives a NavigationStack back the native swipe back: from the edge and,
/// on iOS 26 and later, from anywhere on the page. Our roots hide the
/// navigation bar, and with a hidden bar anywhere in the stack UIKit's own
/// gesture delegate refuses to start, so pushed pages had no swipe back on
/// device. This delegate allows it whenever there is a page to go back to,
/// and makes the page's own drags (the text view, the day pager) wait for it.
struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Host { Host() }
    func updateUIViewController(_ host: Host, context: Context) {}

    final class Host: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let nav = navigationController else { return }
            // As each page does (`pageSurface`), behind them all.
            nav.view.backgroundColor = Tokens.surfaceApp
            for gesture in [nav.interactivePopGestureRecognizer, nav.interactiveContentPopGestureRecognizer].compactMap({ $0 }) {
                gesture.isEnabled = true
                gesture.delegate = self
            }
            if nav.view.gestureRecognizers?.contains(where: { $0 is SidewaysDragGuard }) != true {
                nav.view.addGestureRecognizer(SidewaysDragGuard(target: nil, action: nil))
            }
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let nav = navigationController, nav.viewControllers.count > 1, nav.transitionCoordinator == nil else { return false }
            guard let pan = gesture as? UIPanGestureRecognizer, gesture !== nav.interactivePopGestureRecognizer else { return true }
            // The full-page swipe: only a rightward, mostly horizontal drag,
            // off anything that scrolls sideways.
            let v = pan.velocity(in: pan.view)
            return v.x > 0 && abs(v.x) > abs(v.y) * 1.5 && !pan.startsOnSidewaysScroller
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            // Both swipes win over the page's own drags. The full-page one
            // fails at once on a vertical or leftward drag, so scrolling
            // the text and paging the days start without a delay.
            // Taps are left alone, so a tap still places the caret at once.
            guard let nav = navigationController else { return false }
            // The bar's own gestures stay free: the back button's long press
            // (its history menu) must not wait on an edge swipe that a still
            // finger never ends.
            if let view = other.view, view.isDescendant(of: nav.navigationBar) { return false }
            if gesture === nav.interactivePopGestureRecognizer { return true }
            return gesture === nav.interactiveContentPopGestureRecognizer && other is UIPanGestureRecognizer
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            false
        }
    }
}

extension Notification.Name {
    /// Object: a vault path. That note's editor puts the caret at its end and
    /// the keyboard up (double tap on Daily).
    static let koreWriteAtEnd = Notification.Name("koreWriteAtEnd")
    /// The Tasks search takes focus (double tap on Tasks).
    static let koreFocusTaskSearch = Notification.Name("koreFocusTaskSearch")
}

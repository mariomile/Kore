import SwiftUI

/// The app's tabs, the same three the Kore iPhone app has.
enum AppTab: Hashable, CaseIterable {
    case daily, all, tasks

    /// Settings, Notes, "Open on folders": the second tab starts on the
    /// folder page, for people who think in folders.
    static let foldersKey = "list.openOnFolders"
    private static var foldersFirst: Bool { UserDefaults.standard.bool(forKey: foldersKey) }

    var title: String {
        switch self {
        case .daily: "Daily"
        case .all: Self.foldersFirst ? "Folders" : "All notes"
        case .tasks: "Tasks"
        }
    }

    var icon: String {
        switch self {
        case .daily: "NoteEdit"
        case .all: Self.foldersFirst ? "Folder" : "Notes"
        case .tasks: "CheckCircle"
        }
    }
}

/// A shortcut in a tab's long-press menu: a recent day, note or chat.
struct QuickItem: Identifiable {
    let id = UUID()
    let title: String
    let icon: String
    let action: () -> Void
}

extension EnvironmentValues {
    /// How far above the screen's bottom the floating tab bar reaches on the
    /// pages under it (0 on iPad, where it is a rail, or while typing).
    /// Things pinned to the bottom, like a toast, sit above it.
    @Entry var tabBarClearance: CGFloat = 0
}

/// Kore's iPhone tab bar (mobile/mobile-tab-bar.tsx) on Liquid Glass: a
/// capsule with Daily, All notes and Tasks, the selected one on a tone step
/// that slides; apart from it a second capsule with Chat and the solid New
/// button.
struct KoreTabBar: View {
    /// What a list leaves free at its end so its last row can scroll above
    /// the floating bar (the bar's inset does not reach the lists inside the
    /// tab stacks).
    static let clearance: CGFloat = 72

    @Binding var tab: AppTab
    let reselect: (AppTab) -> Void
    let chat: () -> Void
    let new: () -> Void
    /// What holding a tab offers (recent days, recent notes); empty for none.
    var quick: (AppTab) -> [QuickItem] = { _ in [] }
    /// Holding Chat: the latest chats.
    var recentChats: [QuickItem] = []
    /// On iPad (a regular width) the bar stands as a rail on the left.
    var vertical = false
    /// Where the chat zooms from: the Chat button.
    let chatZoom: Namespace.ID
    static let chatSource = "chat"

    /// Redraws the bar when "Open on folders" changes its second icon.
    @AppStorage(AppTab.foldersKey) private var foldersFirst = false
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let outer = vertical ? AnyLayout(VStackLayout(spacing: Tokens.space3)) : AnyLayout(HStackLayout(spacing: Tokens.space3))
        let group = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        let pair = vertical ? AnyLayout(VStackLayout(spacing: Tokens.space1)) : AnyLayout(HStackLayout(spacing: Tokens.space1))
        return GlassEffectContainer(spacing: Tokens.space4) {
            outer {
                group {
                    ForEach(AppTab.allCases, id: \.self) { item in
                        let items = quick(item)
                        if items.isEmpty {
                            Button { select(item) } label: { tabLabel(item) }
                                .buttonStyle(.plain)
                                .accessibilityLabel(item.title)
                                .accessibilityAddTraits(tab == item ? .isSelected : [])
                        } else {
                            // A tap opens the tab; holding it shows its shortcuts.
                            Menu {
                                quickButtons(items)
                            } label: {
                                tabLabel(item)
                            } primaryAction: {
                                select(item)
                            }
                            .menuStyle(.button)
                            .buttonStyle(.plain)
                            .accessibilityLabel(item.title)
                            .accessibilityHint("Hold for recent items")
                            .accessibilityAddTraits(tab == item ? .isSelected : [])
                        }
                    }
                }
                .padding(Tokens.space1)
                .glassEffect(.regular.interactive(), in: .capsule)
                // A held tab's Menu keeps the accessibility name it was made
                // with: remake the tabs when "Open on folders" renames one.
                .id(foldersFirst)

                Spacer(minLength: 0)

                pair {
                    Menu {
                        quickButtons(recentChats)
                    } label: {
                        KoreIcon(name: "Chat", size: 26)
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                            .frame(width: 48, height: 48)
                            .contentShape(Circle())
                            .matchedTransitionSource(id: Self.chatSource, in: chatZoom) { $0.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)) }
                    } primaryAction: {
                        chat()
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .accessibilityLabel("Chat")
                    .accessibilityHint(recentChats.isEmpty ? "" : "Hold for recent chats")
                    Button(action: new) {
                        KoreIcon(name: "Plus", size: 26)
                            .foregroundStyle(Color(token: Tokens.surface))
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(Color(token: Tokens.text)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel("New")
                }
                .padding(Tokens.space1)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
        }
        .padding(vertical ? .vertical : .horizontal, Tokens.space4)
        .padding(vertical ? .leading : .bottom, vertical ? Tokens.space3 : Tokens.space1)
        .sensoryFeedback(.selection, trigger: tab)
    }

    private func select(_ item: AppTab) {
        if tab == item { reselect(item) }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy) { tab = item }
    }

    private func tabLabel(_ item: AppTab) -> some View {
        KoreIcon(name: item.icon, size: 26)
            .foregroundStyle(Color(token: tab == item ? Tokens.text : Tokens.textSecondary))
            .frame(width: vertical ? 48 : 64, height: vertical ? 56 : 48)
            .background {
                if tab == item {
                    Capsule()
                        .fill(Color(token: Tokens.surfaceActive))
                        .matchedGeometryEffect(id: "tab", in: selection)
                }
            }
            .contentShape(Capsule())
    }

    @ViewBuilder private func quickButtons(_ items: [QuickItem]) -> some View {
        ForEach(items) { item in
            Button(action: item.action) { Label(item.title, image: item.icon) }
        }
    }
}

/// A round button that gives a little under the finger.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

/// What New offers, as Kore's capture drawer does: today's daily, a task
/// into it, or a new note.
struct CaptureSheet: View {
    let daily: () -> Void
    let note: () -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var task = ""
    @State private var writingTask = false
    @State private var dictation = Dictation()
    @State private var recording = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space4) {
            if recording {
                VStack(alignment: .leading, spacing: Tokens.space3) {
                    Text(dictation.denied ? "Allow the microphone and speech recognition for Kore Native in Settings." : dictation.text.isEmpty ? "Listening…" : dictation.text)
                        .font(.inter(17))
                        .foregroundStyle(Color(token: dictation.text.isEmpty ? Tokens.textMuted : Tokens.text))
                        .lineLimit(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack {
                        Button("Cancel") { dictation.stop(); dismiss() }
                            .font(.inter(15, .medium))
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                            .frame(minHeight: 44)
                        Spacer()
                        Button(action: saveMemo) {
                            HStack(spacing: Tokens.space2) {
                                Circle().fill(Color(token: Tokens.textOnAccent))
                                    .frame(width: 8, height: 8)
                                    .scaleEffect(1 + CGFloat(dictation.level))
                                    .animation(.easeOut(duration: 0.12), value: dictation.level)
                                Text("Add to today").font(.inter(15, .semibold))
                            }
                            .foregroundStyle(Color(token: Tokens.textOnAccent))
                            .padding(.horizontal, Tokens.space5)
                            .frame(height: 44)
                            .background(Capsule().fill(Color(token: Tokens.accentFill)))
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                .padding(Tokens.space4)
                .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
            } else if writingTask {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: "Circle", size: 22)
                        .foregroundStyle(Color(token: Tokens.textMuted))
                    TextField("Add a task to today", text: $task)
                        .font(.inter(17))
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(addTask)
                }
                .padding(.horizontal, Tokens.space4)
                .frame(minHeight: 52)
                .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
                .onAppear { focused = true }
            } else {
                HStack(spacing: Tokens.space3) {
                    tile("Daily", icon: "NoteEdit") { dismiss(); daily() }
                    tile("Task", icon: "CheckCircle") { withAnimation(.snappy) { writingTask = true } }
                    tile("Note", icon: "NotePlus") { dismiss(); note() }
                    tile("Voice", icon: "Microphone") {
                        withAnimation(.snappy) { recording = true }
                        Task { await dictation.start() }
                    }
                }
            }
        }
        .padding(.horizontal, Tokens.space4)
        .frame(maxHeight: .infinity)
        // The Add to Today control or the widget's + asked for the task field.
        .onAppear {
            if IntentInbox.shared.captureTask {
                IntentInbox.shared.captureTask = false
                writingTask = true
            }
        }
        .presentationDetents([.height(recording ? 200 : writingTask ? 112 : 128)])
        .onDisappear { dictation.stop() }
        .presentationBackground(Color(token: Tokens.surfaceApp))
        .presentationCornerRadius(28)
    }

    private func tile(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: Tokens.space2) {
                KoreIcon(name: icon, size: 26)
                    .foregroundStyle(Color(token: Tokens.text))
                Text(title)
                    .font(.inter(14, .medium))
                    .foregroundStyle(Color(token: Tokens.text))
            }
            .frame(maxWidth: .infinity, minHeight: 88)
            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
            .contentShape(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
    }

    /// A voice memo: the words go to today's note as a line of their own.
    private func saveMemo() {
        Task { await save(memo: dictation.finish()) }
    }

    private func save(memo: String) {
        let text = memo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { dismiss(); return }
        let path = store.daily.path(for: .now)
        let time = Date.now.formatted(date: .omitted, time: .shortened)
        if (try? store.vault.append("- \(time) \(text)", to: path)) != nil {
            wrote(path)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        dismiss()
    }

    /// Tells this process at once (the Daily page reloads, Tasks recounts),
    /// then the widgets and Spotlight. The cross-process ping alone left the
    /// new line unseen whenever it didn't come back to this app.
    private func wrote(_ path: String) {
        NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        noteChanged(path)
    }

    /// Appends `- [ ] text` to today's daily note, the file the Daily tab shows.
    private func addTask() {
        let text = task.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { dismiss(); return }
        let path = store.daily.path(for: .now)
        if (try? store.vault.append("- [ ] " + text, to: path)) != nil {
            wrote(path)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        dismiss()
    }
}

/// Settings: the vault this app reads and the prototype's timings.
struct SettingsSheet: View {
    @Environment(VaultStore.self) private var store
    @Environment(KoreCloudSync.self) private var cloud
    @Environment(\.dismiss) private var dismiss
    @State private var textSize = EditorPrefs.textSize
    @State private var autocorrect = EditorPrefs.autocorrect
    @State private var spellCheck = EditorPrefs.spellCheck
    @AppStorage(AppTab.foldersKey) private var openOnFolders = false

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    private var cloudStatus: String {
        switch cloud.status {
        case .synced, .off: "On"
        case .syncing: "Syncing"
        case .offline: "Offline"
        case .paused: "Paused"
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Vault", value: store.vault.root.lastPathComponent)
                    LabeledContent("Notes", value: "\(store.notes.count)")
                    LabeledContent("List from", value: store.source == .index ? "Kore index" : "Folder walk")
                } header: { SectionTitle(text: "Vault") }
                .listRowSeparator(.hidden)
                Section {
                    NavigationLink { CloudSettingsView() } label: {
                        Label { Text("Kore Cloud") } icon: { KoreIcon(name: "Cloud", size: 20).foregroundStyle(Color(token: Tokens.textSecondary)) }
                            .badge(Text(cloud.connected ? cloudStatus : "Off"))
                    }
                } header: { SectionTitle(text: "Sync") }
                .listRowSeparator(.hidden)
                Section {
                    VStack(alignment: .leading, spacing: Tokens.space3) {
                        Text("Text size")
                        Picker("Text size", selection: $textSize) {
                            ForEach(EditorPrefs.sizes, id: \.self) { size in
                                Text("Aa").font(.inter(size - 2, .medium)).tag(size)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        Text("The quick brown fox writes notes in Kore.")
                            .font(.inter(textSize))
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                            .animation(.snappy, value: textSize)
                    }
                    .padding(.vertical, Tokens.space2)
                    .onChange(of: textSize) { _, size in EditorPrefs.textSize = size }
                    Toggle("Autocorrect", isOn: $autocorrect)
                        .onChange(of: autocorrect) { _, on in EditorPrefs.autocorrect = on }
                        .frame(minHeight: 44)
                    Toggle("Check spelling", isOn: $spellCheck)
                        .onChange(of: spellCheck) { _, on in EditorPrefs.spellCheck = on }
                        .frame(minHeight: 44)
                } header: { SectionTitle(text: "Editor") } footer: {
                    Text("Notes you open next use these.").font(.inter(13))
                }
                .tint(Color(token: Tokens.accent))
                .listRowSeparator(.hidden)
                Section {
                    Toggle("Open on folders", isOn: $openOnFolders)
                        .frame(minHeight: 44)
                } header: { SectionTitle(text: "Notes") } footer: {
                    Text("The second tab shows your folders first. Every note is one tap away.").font(.inter(13))
                }
                .tint(Color(token: Tokens.accent))
                .listRowSeparator(.hidden)
                Section {
                    NavigationLink { ChatSettingsView() } label: {
                        Label { Text("AI") } icon: { KoreIcon(name: "Sparkles", size: 20).foregroundStyle(Color(token: Tokens.textSecondary)) }
                    }
                } header: { SectionTitle(text: "Chat") }
                .listRowSeparator(.hidden)
                Section {
                    LabeledContent("Version", value: Self.version)
                    NavigationLink("Timings") { PerfSheet(source: store.source, count: store.notes.count) }
                } header: { SectionTitle(text: "About Kore Native") } footer: {
                    Text("An experiment: a native iPhone Kore next to the main app.").font(.inter(13))
                }
                .listRowSeparator(.hidden)
            }
            .font(.inter(15))
            .koreList()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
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
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.visible = true })
        }
        // The bar comes back once the keyboard is fully down: brought back on
        // end of editing it rode the sliding keyboard and then dropped.
        for name in end {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, !self.keyboardUp else { return }
                self.visible = false
            })
        }
        tokens.append(center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in self?.keyboardUp = true })
        tokens.append(center.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { [weak self] _ in
            self?.keyboardUp = false
            self?.visible = false
        })
    }

    @ObservationIgnored private var keyboardUp = false
}

/// Paints the window itself in the app surface. UIKit leaves it black, and
/// any frame where the pages don't cover the screen (the keyboard sliding
/// away, a sheet settling, a rotation) showed a black band on device.
struct WindowBackground: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { Probe() }
    func updateUIView(_ view: UIView, context: Context) {}

    private final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            window?.backgroundColor = Tokens.surfaceApp
            window?.rootViewController?.view.backgroundColor = Tokens.surfaceApp
        }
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
            // UIKit paints the stack's own views in the system background
            // (pure black in dark mode); it shows wherever the SwiftUI page
            // does not reach yet, such as while the keyboard slides away.
            nav.view.backgroundColor = Tokens.surfaceApp
            for page in nav.viewControllers { page.view.backgroundColor = Tokens.surfaceApp }
            for gesture in [nav.interactivePopGestureRecognizer, nav.interactiveContentPopGestureRecognizer].compactMap({ $0 }) {
                gesture.isEnabled = true
                gesture.delegate = self
            }
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let nav = navigationController, nav.viewControllers.count > 1, nav.transitionCoordinator == nil else { return false }
            guard let pan = gesture as? UIPanGestureRecognizer, gesture !== nav.interactivePopGestureRecognizer else { return true }
            // The full-page swipe: only a rightward, mostly horizontal drag.
            let v = pan.velocity(in: pan.view)
            return v.x > 0 && abs(v.x) > abs(v.y) * 1.5
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            // Both swipes win over the page's own drags. The full-page one
            // fails at once on a vertical or leftward drag, so scrolling
            // the text and paging the days start without a delay.
            // Taps are left alone, so a tap still places the caret at once.
            guard let nav = navigationController else { return false }
            if gesture === nav.interactivePopGestureRecognizer { return true }
            return gesture === nav.interactiveContentPopGestureRecognizer && other is UIPanGestureRecognizer
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            false
        }
    }
}

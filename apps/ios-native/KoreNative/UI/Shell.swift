import SwiftUI

/// The app's tabs, the same three the Kore iPhone app has.
enum AppTab: Hashable, CaseIterable {
    case daily, all, tasks

    var title: String {
        switch self {
        case .daily: "Daily"
        case .all: "All notes"
        case .tasks: "Tasks"
        }
    }

    var icon: String {
        switch self {
        case .daily: "NoteEdit"
        case .all: "Notes"
        case .tasks: "CheckCircle"
        }
    }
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
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GlassEffectContainer(spacing: Tokens.space4) {
            HStack(spacing: Tokens.space3) {
                HStack(spacing: 0) {
                    ForEach(AppTab.allCases, id: \.self) { item in
                        Button {
                            if tab == item { reselect(item) }
                            withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy) { tab = item }
                        } label: {
                            KoreIcon(name: item.icon, size: 26)
                                .foregroundStyle(Color(token: tab == item ? Tokens.text : Tokens.textSecondary))
                                .frame(width: 64, height: 48)
                                .background {
                                    if tab == item {
                                        Capsule()
                                            .fill(Color(token: Tokens.surfaceActive))
                                            .matchedGeometryEffect(id: "tab", in: selection)
                                    }
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.title)
                        .accessibilityAddTraits(tab == item ? .isSelected : [])
                    }
                }
                .padding(Tokens.space1)
                .glassEffect(.regular.interactive(), in: .capsule)

                Spacer(minLength: 0)

                HStack(spacing: Tokens.space1) {
                    Button(action: chat) {
                        KoreIcon(name: "Chat", size: 26)
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                            .frame(width: 48, height: 48)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Chat")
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
        .padding(.horizontal, Tokens.space4)
        .padding(.bottom, Tokens.space1)
        .sensoryFeedback(.selection, trigger: tab)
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
            noteChanged(path)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        dismiss()
    }

    /// Appends `- [ ] text` to today's daily note, the file the Daily tab shows.
    private func addTask() {
        let text = task.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { dismiss(); return }
        let path = store.daily.path(for: .now)
        if (try? store.vault.append("- [ ] " + text, to: path)) != nil {
            noteChanged(path)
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
                    NavigationLink { ChatSettingsView() } label: {
                        Label { Text("AI") } icon: { KoreIcon(name: "Sparkles", size: 20).foregroundStyle(Color(token: Tokens.textSecondary)) }
                    }
                } header: { SectionTitle(text: "Chat") }
                .listRowSeparator(.hidden)
                Section {
                    NavigationLink("Timings") { PerfSheet(source: store.source, count: store.notes.count) }
                } header: { SectionTitle(text: "Prototype") }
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
        for name in end {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.visible = false })
        }
    }
}

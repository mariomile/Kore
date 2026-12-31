import SwiftUI

/// The audio memo's recording view, the capture sheet itself while it records:
/// the time, the level of the voice as a row of bars, Cancel and Save. Saving
/// files the recording in the vault and starts the transcription pass.
struct AudioMemoPanel: View {
    let vault: Vault
    /// Closes the sheet.
    let finished: () -> Void

    private static let bars: CGFloat = 74

    @State private var recorder = AudioMemoRecorder.shared
    @State private var failure: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            switch recorder.failure {
            case .notAllowed:
                problem("Allow the microphone for Kore in Settings to record a memo.", fix: "Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            case .notStarted:
                problem("The microphone didn’t start. A call or another app may be using it.", fix: "Try again") {
                    Task { await recorder.start(vault: vault) }
                }
            case nil:
                HStack(spacing: 10) {
                    Circle().fill(Color(token: Tokens.destructive)).frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(Self.clock(recorder.elapsed))
                        .font(.kore(.title))
                        .monospacedDigit()
                        .foregroundStyle(Color(token: Tokens.text))
                        .accessibilityIdentifier("audio-memo-clock")
                }
                .padding(.bottom, Tokens.space4)
                // What went wrong takes the bars' place: the sheet keeps its height.
                if let failure {
                    Text(failure).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.destructive))
                        .multilineTextAlignment(.center)
                        .frame(height: Self.bars)
                } else {
                    LevelWaveform(levels: recorder.levels)
                        .frame(height: Self.bars)
                        .accessibilityIdentifier("audio-memo-waveform")
                }
            }
            HStack(spacing: 10) {
                button("Cancel") {
                    recorder.cancel()
                    finished()
                }
                button("Save", primary: true, action: stop)
                    .disabled(!recorder.recording)
                    .opacity(recorder.recording ? 1 : 0.4)
                    .accessibilityIdentifier("audio-memo-stop")
            }
            .padding(.top, Tokens.space5)
        }
        .task { await recorder.start(vault: vault) }
        // Stopped from the Live Activity or by voice: the sheet has nothing left to show.
        .onChange(of: recorder.recording) { _, recording in
            if !recording { finished() }
        }
        // Whatever took the sheet away, only Cancel throws a recording out.
        .onDisappear { keep() }
    }

    private func button(_ title: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.kore(.headline, primary ? .medium : .regular))
                .foregroundStyle(Color(token: primary ? Tokens.textOnAccent : Tokens.text))
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(Capsule().fill(Color(token: primary ? Tokens.accentFill : Tokens.surfaceHover)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }

    @ViewBuilder
    private func problem(_ text: String, fix: String, action: @escaping () -> Void) -> some View {
        Text(text)
            .font(.inter(15))
            .foregroundStyle(Color(token: Tokens.textSecondary))
            .multilineTextAlignment(.center)
        Button(fix, action: action)
            .font(.inter(15, .semibold))
            .foregroundStyle(Color(token: Tokens.accent))
            .frame(minHeight: 44)
    }

    private func stop() {
        do {
            if try recorder.finish() { Haptics.notify(.success) }
            finished()
        } catch {
            failure = "Couldn’t save the recording: \(error.localizedDescription)"
        }
    }

    /// The sheet went with no button pressed: the memo is filed as Save files it.
    private func keep() {
        guard recorder.recording else { return recorder.cancel() }
        do { try recorder.finish() } catch { IntentInbox.shared.tell("Couldn\u{2019}t save the recording: \(error.localizedDescription)") }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The voice's level over the last moments as rounded bars.
struct LevelWaveform: View {
    let levels: [Float]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let count = max(levels.count, 1)
            let spacing: CGFloat = 3
            let width = max(2, (geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            HStack(alignment: .center, spacing: spacing) {
                ForEach(levels.indices, id: \.self) { i in
                    Capsule()
                        .fill(Color(token: Tokens.text))
                        .frame(width: width, height: max(4, geo.size.height * CGFloat(levels[i])))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: levels)
        }
        .accessibilityHidden(true)
    }
}

/// What the transcription pass has to say: a small glass capsule above the
/// tab bar while a memo is being transcribed, waits, or failed.
struct AudioMemoPill: View {
    @State private var memos = AudioMemos.shared

    private var line: (icon: String, text: String, tone: UIColor)? {
        switch memos.status {
        case .idle: nil
        case .transcribing(let count): ("Microphone", count > 1 ? "Transcribing \(count) memos…" : "Transcribing memo…", Tokens.textSecondary)
        case .waiting(let why): ("CloudOff", "Memo waiting: \(why)", Tokens.warning)
        case .failed(let why): ("AlertTriangle", "Memo not transcribed: \(why)", Tokens.destructive)
        }
    }

    var body: some View {
        ZStack {
            if let line {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: line.icon, size: 16).foregroundStyle(Color(token: line.tone))
                    Text(line.text)
                        .font(.inter(13, .medium))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(2)
                }
                .padding(.horizontal, Tokens.space3)
                .padding(.vertical, Tokens.space2)
                .frame(minHeight: 36)
                .glassEffect(.regular, in: .capsule)
                .padding(.horizontal, Tokens.space4)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("audio-memo-pill")
            }
        }
        .animation(.koreSnappy, value: memos.status)
    }
}

/// The first read of a big vault (Tauri #975's progress pill): what is
/// happening and how far, so a list still filling never reads as frozen.
/// The keyboard hides it; search then says the count under its message.
struct FirstReadPill: View {
    let progress: FirstReadProgress?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let progress {
                HStack(spacing: Tokens.space2) {
                    // Pulses while the read runs (Tauri's animate-pulse dot).
                    Circle().fill(Color(token: Tokens.accent)).frame(width: 6, height: 6)
                        .phaseAnimator([1.0, 0.35]) { dot, opacity in
                            dot.opacity(reduceMotion ? 1 : opacity)
                        } animation: { _ in .easeInOut(duration: 1) }
                    Text(progress.label)
                        .font(.inter(13, .medium))
                        .monospacedDigit()
                        .foregroundStyle(Color(token: Tokens.text))
                }
                .padding(.horizontal, Tokens.space3)
                .padding(.vertical, Tokens.space2)
                .frame(minHeight: 36)
                .glassEffect(.regular, in: .capsule)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("first-read-pill")
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .animation(.koreSnappy, value: progress == nil)
    }
}

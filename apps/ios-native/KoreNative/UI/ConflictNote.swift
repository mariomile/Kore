import SwiftUI

/// A note whose file carries git conflict markers, as Tauri's protected view
/// shows it (sync-conflict-notice.tsx, conflict-note-view.tsx): the file read
/// only, each block as two colour-coded sides, and what to keep. Resolving
/// splices the raw file: the editor would not round-trip the markers.
struct ConflictNoteView: View {
    let text: String
    let path: String
    /// Called with the file's new text once it is written.
    let resolved: (String) -> Void
    @Environment(VaultStore.self) private var store
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        let labels = ConflictMarkers.labels(text)
        let many = ConflictMarkers.blockCount(text) > 1
        let named = labels.map { $0.ours != "this device" } ?? false
        PageScroll {
            VStack(alignment: .leading, spacing: Tokens.space3) {
                notice(labels: named ? labels : nil, many: many)
                ForEach(Array(ConflictMarkers.parse(text).enumerated()), id: \.offset) { _, segment in
                    switch segment {
                    case .text(let words):
                        Text(words)
                            .font(.inter(15))
                            .foregroundStyle(Color(token: Tokens.text))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    case .conflict(let ours, let theirs):
                        VStack(spacing: Tokens.space1) {
                            side(ours, ours: true)
                            side(theirs, ours: false)
                        }
                    }
                }
            }
            .padding(Tokens.space4)
        }
        .background(Color(token: Tokens.surfaceApp))
        .accessibilityIdentifier("note-conflict")
    }

    private func notice(labels: (ours: String, theirs: String)?, many: Bool) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.space2) {
                KoreIcon(name: "Info", size: 18)
                    .foregroundStyle(Color(token: Tokens.accent))
                    .onFirstTextLine(capHeight: Tokens.inter(14, .semibold).capHeight)
                VStack(alignment: .leading, spacing: 2) {
                    Text("This note was edited on two devices at once.")
                        .font(.inter(14, .semibold))
                        .foregroundStyle(Color(token: Tokens.text))
                    Text("Both versions are highlighted below. Choose what to keep. Every version stays recoverable in the backup history.")
                        .font(.inter(14))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: Tokens.space2) {
                choice(labels.map { "Keep “\($0.ours)”" } ?? "Keep this device’s version", .ours)
                choice(many ? "Keep the other versions" : labels.map { "Keep “\($0.theirs)”" } ?? "Keep the other device’s", .theirs)
                choice(many ? "Keep all" : "Keep both", .both)
            }
            if let failure {
                Text("Couldn’t resolve: \(failure)")
                    .font(.inter(13))
                    .foregroundStyle(Color(token: Tokens.destructive))
            }
        }
        .padding(Tokens.space4)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
    }

    private func dot(_ ours: Bool) -> some View {
        Circle().fill(Color(token: ours ? Tokens.accent : Tokens.textMuted)).frame(width: 8, height: 8)
    }

    private func choice(_ title: String, _ keep: ConflictMarkers.Keep) -> some View {
        Button { resolve(keep) } label: {
            HStack(spacing: Tokens.space2) {
                if keep == .both {
                    HStack(spacing: -2) { dot(true); dot(false) }
                } else {
                    dot(keep == .ours)
                }
                Text(title)
                    .font(.inter(14, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, Tokens.space3)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(busy)
        .accessibilityIdentifier("conflict-keep-\(keep)")
    }

    private func side(_ side: ConflictMarkers.Side, ours: Bool) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space1) {
            HStack(spacing: Tokens.space2) {
                dot(ours)
                Text(side.label)
                    .font(.inter(13, .medium))
                    .foregroundStyle(Color(token: ours ? Tokens.accent : Tokens.textSecondary))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button("Keep") { resolve(ours ? .ours : .theirs) }
                    .font(.inter(13, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                    .padding(.horizontal, Tokens.space3)
                    .frame(minHeight: 32)
                    .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                    .frame(minHeight: 44)
                    .contentShape(Capsule())
                    .disabled(busy)
                    .accessibilityLabel("Keep “\(side.label)”")
            }
            if side.text.isEmpty {
                Text("Empty on this side")
                    .font(.inter(13))
                    .italic()
                    .foregroundStyle(Color(token: Tokens.textMuted))
            } else {
                Text(side.text)
                    .font(.inter(15))
                    .foregroundStyle(Color(token: Tokens.text))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, Tokens.space3)
        .padding(.vertical, Tokens.space2)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(ours ? Color(token: Tokens.accent).opacity(0.08) : Color(token: Tokens.surface)))
    }

    private func resolve(_ keep: ConflictMarkers.Keep) {
        guard !busy else { return }
        busy = true
        failure = nil
        let vault = store.vault, path = path, source = text
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                Result {
                    let fixed = ConflictMarkers.resolve(source, keep: keep)
                    _ = try vault.save(fixed, to: path, base: source)
                    return fixed
                }
            }.value
            busy = false
            switch outcome {
            case .success(let fixed): resolved(fixed)
            case .failure(let error): failure = error.localizedDescription
            }
        }
    }
}

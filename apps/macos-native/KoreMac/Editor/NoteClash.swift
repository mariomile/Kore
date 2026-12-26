import SwiftUI

/// The note's conflict prompt (Tauri's mergeOrPark banner, the iPhone's
/// ClashBanner): the same lines changed here and somewhere else. This side
/// is already saved; the person picks what stays.
@MainActor
@Observable
final class NoteClashes {
    static let shared = NoteClashes()
    /// Notes whose editor holds a clash waiting for an answer.
    private(set) var open: Set<String> = []

    func raise(_ path: String) { open.insert(path) }
    func settle(_ path: String) { open.remove(path) }
}

enum ClashAnswer { case mine, theirs, both }

struct ClashBanner: View {
    let answer: (ClashAnswer) -> Void

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            VStack(alignment: .leading, spacing: 1) {
                Text("The same lines changed somewhere else").font(MacTokens.headline).foregroundStyle(MacTokens.text)
                Text("Yours is saved. Pick what to keep.").font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: MacTokens.space2)
            choice("Keep mine", .mine)
            choice("Load theirs", .theirs)
            choice("Keep both", .both)
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.vertical, MacTokens.space3)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surfaceHover))
        .panelWidth(upTo: 720)
        .padding(MacTokens.space4)
        .transition(.offset(y: MacTokens.space6).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("note-clash")
    }

    private func choice(_ title: String, _ value: ClashAnswer) -> some View {
        SettingsButton(title: title) { withAnimation(MacTokens.snappy) { answer(value) } }
    }
}

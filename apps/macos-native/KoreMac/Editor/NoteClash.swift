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
        NoticeBar(icon: "Info", text: "The same lines changed somewhere else. Yours is saved; pick what to keep.") {
            NoticeButton(title: "Keep mine") { answer(.mine) }
            NoticeButton(title: "Load theirs") { answer(.theirs) }
            NoticeButton(title: "Keep both") { answer(.both) }
        }
        .accessibilityIdentifier("note-clash")
    }
}

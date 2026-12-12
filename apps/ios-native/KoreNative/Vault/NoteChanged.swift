import Foundation
#if os(iOS)
import WidgetKit
#endif

/// Tells the app (an open editor, the Tasks list) and the widgets that
/// `path` changed under them, from whichever process ran the intent.
func noteChanged(_ path: String) {
    VaultChangeSignal.post(path)
    #if os(iOS)
    WidgetCenter.shared.reloadAllTimelines()
    // Spotlight too: the app may not be running to index it.
    if let note = Vault.resolve().summary(of: path) {
        Task.detached(priority: .background) { await NoteSearchIndex.update(note) }
    }
    #endif
}

import CoreTransferable
import UIKit

/// What leaves Kore when a note is shared, from any menu: its text, never its
/// `id:` block, with its name as the subject (Mail).
enum NoteShare {
    static func name(_ note: NoteSummary) -> String {
        ((note.path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    static func text(_ note: NoteSummary, in vault: Vault) -> String {
        (try? vault.read(note.path)).map { String(NoteText.splitFrontmatter($0).1.drop(while: \.isWhitespace)) } ?? ""
    }

    @MainActor static func copyLink(_ note: NoteSummary) {
        UIPasteboard.general.string = "[[\(name(note))]]"
    }

    /// The share sheet, for a menu that has no `ShareLink`.
    @MainActor static func show(_ note: NoteSummary, in vault: Vault) {
        show([SharedWords(text: text(note, in: vault), subject: name(note))])
    }

    /// The share sheet over whatever is on screen.
    @MainActor static func show(_ items: [Any]) {
        var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        while let next = top?.presentedViewController { top = next }
        guard let top else { return }
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        // An iPad hangs the sheet from a place on the page.
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        sheet.popoverPresentationController?.permittedArrowDirections = []
        top.present(sheet, animated: true)
    }
}

/// The note's text, read only once the share sheet asks for it.
struct NoteWords: Transferable {
    let note: NoteSummary
    let vault: Vault

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { NoteShare.text($0.note, in: $0.vault) }
    }
}

private final class SharedWords: NSObject, UIActivityItemSource {
    private let text: String, subject: String

    init(text: String, subject: String) { (self.text, self.subject) = (text, subject) }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { text }
    func activityViewController(_ controller: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?) -> Any? { text }
    func activityViewController(_ controller: UIActivityViewController, subjectForActivityType type: UIActivity.ActivityType?) -> String { subject }
}

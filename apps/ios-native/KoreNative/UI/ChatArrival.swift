import Foundation

/// What Chat opens on.
enum ChatArrival {
    /// A new chat, nothing asked yet.
    case new
    /// One kept in the history.
    case conversation(UUID)
    /// A new chat with the note at this path attached.
    case note(String)
    /// The conversation a live page came from, with `words` left in the
    /// composer for the person to send.
    case page(LivePageEntry, words: String? = nil)
    /// A new chat with a request drafted, unsent.
    case draft(String)

    /// A live page is made by asking: the ask begun.
    static let newLivePage = draft("Make a live page that shows ")

    /// Asks the app to open Chat on this, from any screen.
    @MainActor func open() { NotificationCenter.default.post(name: Self.asked, object: self) }

    static let asked = Notification.Name("koreOpenChat")
}

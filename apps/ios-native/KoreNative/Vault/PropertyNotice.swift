import Foundation

/// What the page says after a change that went further than the value in
/// front of the person, with a way back when there is one.
struct PropertyNotice: Identifiable {
    let id = UUID()
    let text: String
    var icon = "Check"
    var undo: (() -> Void)?
    /// What the button beside the words says it does.
    var button = "Undo"
}

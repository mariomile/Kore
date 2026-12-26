import Foundation

/// The verbs a block selection offers, in one order for every place that
/// shows them: the action bar (its first four, then More), the More sheet
/// (the rest) and the block's hold menu (all of them). Delete always stands
/// apart, as Craft's (Mario 2026-12-21).
enum BlockVerb: Hashable {
    case turnInto, move, date, askAI
    case zoom, duplicate, copy, copyLink
    /// A saved X post's own: its words, without the card's Markdown.
    case copyText, editText
    case delete

    /// The action bar's own, before More.
    private static let common: [BlockVerb] = [.turnInto, .move, .date, .askAI]
    /// A saved post is one closed block: it turns into nothing else and
    /// carries no date, as on the Mac.
    static func bar(_ state: BlockSelectionModel.State) -> [BlockVerb] { state.isPost ? [.move, .askAI] : common }
    /// The rest, in the More sheet and below the bar's own in the hold menu.
    private static let rest: [BlockVerb] = [.zoom, .duplicate, .copy, .copyLink]
    static func more(_ state: BlockSelectionModel.State) -> [BlockVerb] { state.isPost ? [.zoom, .duplicate, .copy, .copyText, .editText] : rest }

    /// What a tap does: open one of the bar's sheets, or act on the selection.
    enum Effect {
        case sheet(BlockActionBar.Sheet)
        /// `closesFirst`: the menu goes before the action (it leaves the page
        /// or the selection), else after. `keepsSelection`: the block stays
        /// selected with its bar once the menu is gone.
        case act(closesFirst: Bool, keepsSelection: Bool, @MainActor (BlockSelector) -> Void)
    }

    func title(_ state: BlockSelectionModel.State) -> String {
        switch self {
        case .turnInto: "Turn into"
        case .move: "Move"
        case .date: "Date"
        case .askAI: "Ask AI"
        case .zoom: state.isPage ? "Open" : "Zoom"
        case .duplicate: "Duplicate"
        case .copy: "Copy"
        case .copyLink: "Copy link"
        case .copyText: "Copy text"
        case .editText: "Edit text"
        case .delete: "Delete"
        }
    }

    func icon(_ state: BlockSelectionModel.State) -> String {
        switch self {
        case .turnInto: "Replace"
        case .move: "FolderMove"
        case .date: "CalendarClock"
        case .askAI: "Sparkles"
        case .zoom: state.isPage ? "Note" : "Locate"
        case .duplicate: "Layers"
        case .copy: "Copy"
        case .copyLink: "Link"
        case .copyText: "Sym-document-text"
        case .editText: "Pencil"
        case .delete: "Trash"
        }
    }

    func enabled(_ state: BlockSelectionModel.State) -> Bool {
        switch self {
        case .date: !state.hasPage && state.kind != .callout
        // Zoom opens one block as its page; a link names one block.
        case .zoom, .copyLink: state.count == 1
        case .copyText, .editText: state.hasWords
        default: true
        }
    }

    @MainActor var effect: Effect {
        switch self {
        case .turnInto: .sheet(.turn)
        case .move: .sheet(.move)
        case .date: .sheet(.date)
        case .askAI: .act(closesFirst: true, keepsSelection: true) { $0.askAI() }
        case .zoom: .act(closesFirst: true, keepsSelection: true) { $0.zoom() }
        case .duplicate: .act(closesFirst: false, keepsSelection: false) { $0.duplicate() }
        case .copy: .act(closesFirst: false, keepsSelection: false) { $0.copyBlocks() }
        case .copyLink: .act(closesFirst: false, keepsSelection: false) { $0.copyLink() }
        case .copyText: .act(closesFirst: false, keepsSelection: false) { $0.copyWords() }
        case .editText: .act(closesFirst: true, keepsSelection: true) { $0.editWords() }
        case .delete: .act(closesFirst: true, keepsSelection: true) { $0.remove() }
        }
    }

    var danger: Bool { self == .delete }

    /// The UI tests' handle on the verbs they drive.
    var testID: String? {
        switch self {
        case .zoom: "block-zoom"
        case .delete: "block-delete"
        default: nil
        }
    }
}

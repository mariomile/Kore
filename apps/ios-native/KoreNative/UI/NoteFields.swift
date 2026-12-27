import Foundation
import Observation

/// Icon, cover and cover position from the frontmatter (`icon:`, `cover:`,
/// `cover_y:`), as core's `parseNoteAppearance`.
struct NoteAppearance: Equatable {
    var icon: String?
    var cover: String?
    var coverY: Double = 50

    init(values: [(key: String, value: FrontmatterValue)]) {
        func string(_ key: String) -> String? {
            guard let value = values.first(where: { $0.key == key })?.value else { return nil }
            let s = value.text.trimmingCharacters(in: .whitespaces)
            return s.isEmpty ? nil : s
        }
        icon = string("icon")
        cover = string("cover").map { raw in
            // `![[photo.png]]` and `[[photo.png]]` name the file.
            let unwrapped = raw.hasPrefix("!") ? String(raw.dropFirst()) : raw
            return unwrapped.hasPrefix("[[") && unwrapped.hasSuffix("]]") ? String(unwrapped.dropFirst(2).dropLast(2)) : unwrapped
        }
        if let y = string("cover_y").flatMap(Double.init), y.isFinite { coverY = min(100, max(0, y.rounded())) }
    }

    /// A glyph to draw as the icon: an emoji or a short word. The app's own
    /// `icon:name` symbols are not drawn on the phone.
    var glyph: String? {
        guard let icon, !icon.hasPrefix("icon:"), !icon.contains("/"), !icon.hasPrefix("http") else { return nil }
        return icon
    }
}

/// What the note menu and the header open over the page.
enum ChromeSheet: Identifiable, Equatable {
    /// The property list; a key pushes that field's editor at once.
    case properties(String?)
    /// A new property's name and kind.
    case addProperty
    case cover
    /// The vault's types, to add one to the note.
    case types

    var id: String {
        switch self {
        case .types: "types"
        case let .properties(key): "properties-\(key ?? "")"
        case .addProperty: "add-property"
        case .cover: "cover"
        }
    }
}

/// What the page says after a change that went further than the value in
/// front of the person, with a way back when there is one.
struct PropertyNotice: Identifiable {
    let id = UUID()
    let text: String
    var icon = "Check"
    var undo: (() -> Void)?
}

/// The conflict prompt's answers (Tauri's keepMine, loadTheirs, keepBoth).
enum ClashChoice { case mine, theirs, both }

/// An agent's block with its mark open, and what the bar's buttons do.
struct OpenInk {
    let block: AgentBlock
    let keep: () -> Void
    let undo: () -> Void
    /// Told the bar's top on screen each time it moves.
    let barTopMoved: (CGFloat) -> Void
}

/// What the page's header and footer show, kept current by the editor as the
/// text changes, and the way back to the editor for every change they make.
@Observable
final class NoteChromeModel {
    var path = ""
    /// The note's title, to find the lines that link to it.
    var title = ""
    /// The frontmatter block as the text starts with it (`---`, keys, `---`).
    var head = "" {
        didSet {
            guard head != oldValue else { return }
            values = NoteText.frontmatterValues(head)
            headTags = NoteFrontmatter(head).tags
            reloadSchemas()
        }
    }
    private var headTags: [String] = []
    /// The tags of the body's tag-only lines: the page hides those lines, so
    /// the header shows them.
    var lineTags: [String] = [] {
        didSet { if lineTags != oldValue { reloadSchemas() } }
    }
    private(set) var values: [(key: String, value: FrontmatterValue)] = []
    private(set) var schemas: [TagSchema] = []
    var backlinks: [Backlink]?
    /// A daily note's "On this day", with the day it is for (nil elsewhere).
    var onThisDay: OnThisDay?
    @ObservationIgnored var onThisDayDate = Date()
    /// The page has scrolled past the title: the bar shows it instead.
    var pastTitle = false
    /// How far the title has gone into the bar as the page scrolls, 0 (on
    /// the page) to 1 (in the bar), in tenths: the bar's title fades in with
    /// the finger, not at a threshold.
    var titleCollapse: CGFloat = 0
    /// The page is scrolled at all: its top edge fades under the bar.
    var scrolled = false
    /// The note has sections to jump between: its menu offers the outline.
    var hasOutline = false
    /// The section on screen, named under the title in the bar ("Outline"
    /// above the first one). Nil without sections and while typing.
    var section: String?
    /// The note's name, drawn above a leading `#` line that says something
    /// else (an Obsidian vault names notes by file, #872). Nil otherwise.
    var inlineName: String?
    /// The note shows as its own page (not a day in Daily).
    @ObservationIgnored var isPage = false
    /// Lays the page out again now: the header, the fields under the title
    /// or the footer changed height (a fold opened, a field added).
    @ObservationIgnored var relayout: () -> Void = {}
    /// Runs a change that opens or closes a section of the page (the
    /// properties, On this day): the page follows it in the same frame.
    @ObservationIgnored var fold: (_ place: FoldPlace, _ change: () -> Void) -> Void = { $1() }
    /// Opens the find bar over the note (Find in Note, from its menu).
    @ObservationIgnored var find: () -> Void = {}
    /// The same lines changed here and on another device: the prompt shows.
    var clash = false
    /// What the prompt's choice does, in the editor.
    @ObservationIgnored var resolveClash: (ClashChoice) -> Void = { _ in }
    /// The type, tags and fields sit under the note's own `#` title line
    /// rather than above the text.
    var fieldsBelowTitle = false
    /// The properties as the person last left them on this page; until then a
    /// typed note starts folded to its line of pills, a loose one open.
    var propertiesFolded: Bool?
    var propertiesOpen: Bool { !(propertiesFolded ?? !types.isEmpty) }
    var hasProperties: Bool { !isOutside && (!types.isEmpty || !fields.isEmpty) }
    /// The chevron in the text's own title line: whether the properties are
    /// folded, nil when there are none or the title is drawn above the text.
    var titleFold: Bool? { fieldsBelowTitle && week == nil && hasProperties ? !propertiesOpen : nil }
    /// The title carries the chevron, so the properties need none of their own.
    var foldsFromTitle: Bool { hasProperties && (titleFold != nil || inlineName != nil) }
    @ObservationIgnored var titleFoldChanged: () -> Void = {}
    /// What the last change to a property says over the page, with its Undo.
    var notice: PropertyNotice?
    /// The property that just joined the note's type: its row shows it.
    var landed: String?
    /// Writes what the open value editor holds, now. Its page leaves the screen
    /// only once its sheet has slid away: too late for the cell behind it.
    @ObservationIgnored var writeTyped: () -> Void = {}

    @ObservationIgnored var vault: Vault?
    /// The app's store, for the note's types and pins (nil on a bare editor).
    @ObservationIgnored var store: VaultStore?
    /// The vault's types as read from `tags/`: when set, the note's fields
    /// come from them rather than from the index.
    var fileTypes: [NoteType]? { didSet { if fileTypes != oldValue { reloadSchemas(force: true) } } }
    /// Opens the note's Add tag picker.
    @ObservationIgnored var addTag: () -> Void = {}
    /// The file is being renamed or moved, and the page closes when it is
    /// done: the offer to move it goes at the tap, back only if that fails.
    var relocating = false
    /// Moves the note to a folder (its type's home).
    @ObservationIgnored var moveTo: (String) -> Void = { _ in }
    /// Opens the jump list under the bar.
    @ObservationIgnored var openOutline: () -> Void = {}
    /// Opens a note on the stack the page is on.
    @ObservationIgnored var openNote: (NoteSummary) -> Void = { _ in }
    /// Opens a note listed at the foot of the page, on the line at a place in
    /// it when one is given.
    @ObservationIgnored var openSource: (NoteSummary, Int?) -> Void = { _, _ in }
    /// Applies a change to the editor's text (nil leaves it as it is); the
    /// editor saves it like any typing.
    @ObservationIgnored var edit: (@escaping (String) -> String?) -> Void = { _ in }
    /// As `edit`, for what Undo must never take back. Never called when no
    /// open editor can take the change.
    @ObservationIgnored var settle: (@escaping (String) -> String?) -> Void = { _ in }
    /// Waits until what the editor last had to save is in the file, also
    /// after its page closed.
    @ObservationIgnored var written: () async -> Void = {}
    /// The private link in the text as last saved, for the note menu.
    struct Link: Equatable {
        var gist: NoteGist.Record?
        var isPrivate = false
        /// The note changed since it was published.
        var stale = false
    }
    var link = Link()
    /// What the note's private link is busy with ("Sharing…"), one at a time.
    @MainActor var linkBusy: String? { store?.linkWork(on: path) }
    /// Which agent wrote each line, while the editor shows it (nil: off).
    @ObservationIgnored var lineWriters: LineWriters? { didSet { if lineWriters != oldValue { writersChanged() } } }
    @ObservationIgnored var writersChanged: () -> Void = {}
    /// The agent's block whose mark is open: the bar at the page's foot is about it.
    var openInk: OpenInk?
    /// The file is outside the vault: only the properties it has show, and
    /// the bar has its name.
    @ObservationIgnored var isOutside = false
    /// The file is locked: its properties are read, not changed.
    var readOnly = false
    /// Takes in what another app wrote in the file.
    @ObservationIgnored var checkDisk: () -> Void = {}
    /// The text on the page now, saved or not.
    @ObservationIgnored var shownText: () -> String? = { nil }
    /// Saves what is typed without waiting for the pause.
    @ObservationIgnored var saveNow: () -> Void = {}
    /// Grows when the open note takes in text another writer put in its file,
    /// never for its own saves.
    var outsideChanges = 0
    /// Opens a sheet over the page.
    @ObservationIgnored var present: (ChromeSheet) -> Void = { _ in }
    @ObservationIgnored private var loadedTags: [String]?

    /// The tags the note is a member of (core's listTagsOnNote), each once.
    var tags: [String] {
        var seen: Set<String> = []
        return (headTags + lineTags).filter { seen.insert(NoteType.fold($0)).inserted }
    }

    var fields: [NoteField] { NoteField.fields(values: values, schemas: schemas) }
    var appearance: NoteAppearance { NoteAppearance(values: values) }
    var isPrivate: Bool { NoteText.isPrivate(head) }
    /// The ISO week this note is the weekly note of.
    var week: IsoWeek? { isOutside ? nil : IsoWeek(path: path) }

    /// The icon of a tag's type, when its definition has one.
    func icon(of tag: String) -> String? {
        schemas.first { $0.tag == tag }?.icon.flatMap { $0.hasPrefix("icon:") ? nil : $0 }
    }

    func set(_ key: String, _ value: FrontmatterValue?) {
        edit { NoteText.settingProperty($0, key: key, value: value) }
    }

    /// Renames a loose property's key; false when the name is taken or empty.
    @discardableResult
    func rename(_ key: String, to name: String) -> Bool {
        let next = NoteField.key(for: name)
        guard !next.isEmpty, next != key, !NoteField.reserved.contains(next), !values.contains(where: { $0.key == next }) else { return next == key }
        edit { NoteText.renamingProperty($0, from: key, to: next) }
        return true
    }

    func removeTag(_ tag: String) {
        edit { NoteText.removingTag($0, tag: tag) }
        #if canImport(UIKit)
        Haptics.impact(.light)
        #endif
    }

    func togglePrivate() {
        let next: FrontmatterValue? = isPrivate ? nil : .bool(true)
        edit { NoteText.settingProperty($0, key: "private", value: next) }
    }

    /// The note's types, in the order its frontmatter lists them.
    var types: [NoteType] {
        guard let fileTypes else { return [] }
        return tags.map(NoteType.fold).compactMap { key in fileTypes.first { $0.key == key } }
    }

    /// Reads the schemas of the note's tags when the tags change.
    func reloadSchemas(force: Bool = false) {
        let tags = tags
        guard force || tags != loadedTags else { return }
        if fileTypes != nil {
            loadedTags = tags
            schemas = types.map { TagSchema(tag: $0.tag, icon: $0.icon, properties: $0.properties) }
            return
        }
        guard let vault else { return }
        loadedTags = tags
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { vault.tagSchemas(for: tags) }.value
            guard let self, self.loadedTags == tags else { return }
            self.schemas = found
        }
    }
}

/// One heading of a note, as its outline lists it.
struct OutlineEntry: Equatable {
    let level: Int
    let text: String
    /// Where its line starts in the note.
    let location: Int

    var name: String { text.isEmpty ? "Untitled heading" : text }
}

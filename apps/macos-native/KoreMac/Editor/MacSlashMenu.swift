import AppKit
import SwiftUI

/// The editor's slash menu on the Mac (Tauri's slash menu): typing `/` at a
/// line's start or after a space opens a card under the caret with the
/// blocks a note can hold, the vault's templates and its types. Typing
/// narrows it, ↑ ↓ move, Return or Tab picks, Esc leaves the slash as text.
/// The commands are the iPhone's (`SlashCommand`); this is the AppKit host.
@MainActor
final class MacSlashController {
    weak var textView: NSTextView?
    let vault: Vault
    /// The types a collection view can show (`/type`), from the page.
    var types: [SlashCommand] = []
    /// The note's title, for a template's `{{title}}`.
    var title: () -> String = { "" }
    /// A note `/page` made, so the vault's lists learn of it.
    var onCreated: (String) -> Void = { _ in }

    private var current: (range: NSRange, query: String)?
    private var closedAt: Int?
    private var templates: [NoteTemplates.Entry]?
    private var panel: NSPanel?
    private let model = SlashModel()
    private var running = false

    nonisolated init(vault: Vault) { self.vault = vault }

    // MARK: Following the caret

    func update() {
        guard !running, let view = textView else { return }
        let range = view.selectedRange()
        let found = range.length == 0 && view.window?.firstResponder === view
            ? SlashCommand.query(in: view.string as NSString, caret: range.location) : nil
        if let closedAt, found?.range.location != closedAt { self.closedAt = nil }
        guard let found, found.range.location != closedAt else { hide(); return }
        if !found.query.isEmpty, templates == nil { templates = NoteTemplates.list(in: vault) }
        let commands = (SlashCommand.allCases + (templates ?? []).map { .template($0.path, $0.title) } + types)
            .filter { $0.matches(found.query) }
        guard !commands.isEmpty else { hide(); return }
        if current?.query != found.query { model.selected = 0 }
        current = found
        model.commands = commands
        model.selected = min(model.selected, commands.count - 1)
        show(in: view)
    }

    func hide() {
        current = nil
        templates = nil
        guard let panel else { return }
        self.panel = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// The keys the open menu takes from the text view.
    func handle(_ selector: Selector) -> Bool {
        guard current != nil, panel != nil else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            model.selected = (model.selected + 1) % max(1, model.commands.count)
        case #selector(NSResponder.moveUp(_:)):
            model.selected = (model.selected - 1 + model.commands.count) % max(1, model.commands.count)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            if model.commands.indices.contains(model.selected) { run(model.commands[model.selected]) }
        case #selector(NSResponder.cancelOperation(_:)):
            closedAt = current?.range.location
            hide()
        default:
            return false
        }
        return true
    }

    // MARK: The card

    private func show(in view: NSTextView) {
        guard let current, let window = view.window else { return }
        let length = (view.string as NSString).length
        let slash = NSRange(location: min(current.range.location, max(0, length - 1)), length: length > 0 ? 1 : 0)
        let local = (view as? MacNoteTextView)?.glyphRect(for: slash)
        let caret = local.map { window.convertToScreen(view.convert($0, to: nil)) }
            ?? view.firstRect(forCharacterRange: NSRange(location: current.range.location, length: 0), actualRange: nil)
        let rows = CGFloat(min(model.commands.count, SlashList.maxRows))
        let size = CGSize(width: SlashList.width, height: rows * SlashList.rowHeight + 2 * SlashList.inset)
        let screen = window.screen?.visibleFrame ?? window.frame
        var origin = CGPoint(x: caret.minX - MacTokens.space3, y: caret.minY - MacTokens.space1 - size.height)
        // No room below the line: above it.
        if origin.y < max(screen.minY, window.frame.minY) + MacTokens.space2 { origin.y = caret.maxY + MacTokens.space1 }
        origin.x = min(origin.x, screen.maxX - size.width - MacTokens.space2)
        let frame = CGRect(origin: origin, size: size)
        if let panel {
            panel.setFrame(frame, display: true)
            return
        }
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        model.pick = { [weak self] command in self?.run(command) }
        let host = NSHostingView(rootView: SlashList(model: model))
        host.frame = CGRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        self.panel = panel
    }

    // MARK: Running a command

    private func run(_ command: SlashCommand) {
        guard let view = textView, let current else { return }
        hide()
        running = true
        defer { running = false }
        edit(current.range, "")
        let at = current.range.location
        view.setSelectedRange(NSRange(location: at, length: 0))
        switch command {
        case .heading1: setBlockPrefix("# ")
        case .heading2: setBlockPrefix("## ")
        case .heading3: setBlockPrefix("### ")
        case .todo: setBlockPrefix("- [ ] ")
        case .bullet: setBlockPrefix("- ")
        case .numbered: setBlockPrefix("\(nextNumber()). ")
        case .quote: setBlockPrefix("> ")
        case .code: insertBlock("```\n\n```", caret: 4)
        case .link: insert("[[]]", caretAfter: 2)
        case .date:
            let name = ((vault.todayPath() as NSString).lastPathComponent as NSString).deletingPathExtension
            insert("[[\(name)]] ", caretAfter: nil)
        case .now: insert(Self.clock.string(from: Date()) + " ", caretAfter: nil)
        case .image: pickImage()
        case .callout(let kind):
            let block = "> [!\(kind.uppercased())]\n> "
            insertBlock(block, caret: (block as NSString).length)
        case .divider: insertBlock("---\n", caret: 4, gap: true)
        case .table:
            insertBlock("| Column 1 | Column 2 |\n| --- | --- |\n|  |  |", caret: 2, gap: true)
            view.setSelectedRange(NSRange(location: view.selectedRange().location, length: 8))
        case .page: insertPage()
        case .embedLink: insertBlock(EmbedSyntax.urlFence, caret: 17, gap: true)
        case .embedHTML: insertBlock(EmbedSyntax.htmlFence, caret: 22, gap: true)
        case .template(let path, _): insertTemplate(path)
        case .collection(let tag, _):
            let block = CollectionFence(selection: .tag(tag)).block + "\n"
            insertBlock(block, caret: (block as NSString).length, gap: true)
        }
        view.scrollRangeToVisible(view.selectedRange())
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale.current
        f.timeStyle = .short
        return f
    }()

    private var text: NSString { (textView?.string ?? "") as NSString }
    private var caret: Int { textView?.selectedRange().location ?? 0 }

    /// One undoable typed edit.
    private func edit(_ range: NSRange, _ string: String) {
        guard let view = textView, let storage = view.textStorage,
              view.shouldChangeText(in: range, replacementString: string) else { return }
        storage.replaceCharacters(in: range, with: string)
        view.didChangeText()
    }

    private func select(_ location: Int) { textView?.setSelectedRange(NSRange(location: location, length: 0)) }

    /// The line holding the caret; an empty range at the end on the empty last line.
    private func caretLine() -> NSRange {
        let text = text, caret = caret
        if caret >= text.length, text.length == 0 || text.hasSuffix("\n") { return NSRange(location: text.length, length: 0) }
        return text.lineRange(for: NSRange(location: min(caret, max(0, text.length - 1)), length: 0))
    }

    /// Makes the caret's line a heading, list item or quote in place of the
    /// marker it had, keeping its indent and its text.
    private func setBlockPrefix(_ prefix: String) {
        let text = text, caret = caret, line = caretLine()
        let lineText = line.length > 0 ? text.substring(with: line) : ""
        let indent = String(lineText.prefix { $0 == " " || $0 == "\t" })
        let indentLength = (indent as NSString).length
        let rest = (lineText as NSString).substring(from: indentLength)
        var marker = 0
        if let m = rest.range(of: #"^(#{1,6} |[-*+] \[[ xX]\] |[-*+] |\d+\. |> ?)"#, options: .regularExpression) {
            marker = (String(rest[m]) as NSString).length
        }
        let old = NSRange(location: line.location + indentLength, length: marker)
        edit(old, prefix)
        let delta = (prefix as NSString).length - marker
        select(max(old.location + (prefix as NSString).length, caret + delta))
    }

    /// One more than the numbered item just above at the same indent, else 1.
    private func nextNumber() -> Int {
        let text = text, line = caretLine()
        guard line.location > 0 else { return 1 }
        let above = text.substring(with: text.lineRange(for: NSRange(location: line.location - 1, length: 0)))
        guard let m = above.range(of: #"^\s*\d+(?=\. )"#, options: .regularExpression) else { return 1 }
        return (Int(above[m].trimmingCharacters(in: .whitespaces)) ?? 0) + 1
    }

    /// A block with the caret `caret` characters into it: on this line when
    /// it is empty, else below it; `gap` keeps a blank line above.
    private func insertBlock(_ block: String, caret: Int, gap: Bool = false) {
        let text = text, line = caretLine()
        let content = line.length > 0 ? text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let end = line.length > 0 && text.substring(with: line).hasSuffix("\n") ? NSMaxRange(line) - 1 : NSMaxRange(line)
        if content.isEmpty {
            let above = line.location > 0 ? text.substring(with: text.lineRange(for: NSRange(location: line.location - 1, length: 0))) : ""
            let lead = gap && !above.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "\n" : ""
            edit(NSRange(location: line.location, length: end - line.location), lead + block)
            select(line.location + (lead as NSString).length + caret)
        } else {
            let lead = gap ? "\n\n" : "\n"
            edit(NSRange(location: end, length: 0), lead + block)
            select(end + (lead as NSString).length + caret)
        }
    }

    private func insert(_ string: String, caretAfter: Int?) {
        let at = caret
        edit(NSRange(location: at, length: 0), string)
        select(at + (caretAfter ?? (string as NSString).length))
    }

    /// `/page`: a new note linked from here, named by the words before the
    /// slash on this line (else "Untitled"); the words become the link.
    private func insertPage() {
        let text = text, caret = caret, line = caretLine()
        let before = text.substring(with: NSRange(location: line.location, length: caret - line.location))
        let marker = before.range(of: #"^\s*(#{1,6} |[-*+] \[[ xX]\] |[-*+] |\d+\. |> ?)?"#, options: .regularExpression)
            .map { (String(before[$0]) as NSString).length } ?? 0
        let words = (before as NSString).substring(from: marker).trimmingCharacters(in: .whitespaces)
        let title = words.isEmpty ? "Untitled" : words
        guard let path = try? vault.createLinkedNote(titled: title) else { NSSound.beep(); return }
        onCreated(path)
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let free = stem == Vault.slug(title) || stem == Vault.titleStem(title)
        let link = free ? "[[\(title)]]" : "[[\(stem)|\(title)]]"
        let replaced = NSRange(location: line.location + marker, length: caret - line.location - marker)
        edit(replaced, link)
        select(replaced.location + (link as NSString).length)
    }

    /// `/template`: its body at the caret, placeholders expanded, its
    /// properties merged into the note's.
    private func insertTemplate(_ path: String) {
        guard let source = try? vault.read(path) else { NSSound.beep(); return }
        let values = NoteTemplates.values(title: title(), root: vault.root)
        let result = NoteTemplates.inserting(source, into: text as String, at: caret, values: values)
        edit(NSRange(location: 0, length: text.length), result.text)
        select(min(result.caret, text.length))
    }

    /// `/image`: a picture from disk, copied into `attachments/` and embedded.
    private func pickImage() {
        let at = caret
        let open = NSOpenPanel()
        open.allowedContentTypes = [.image]
        open.allowsMultipleSelection = false
        guard open.runModal() == .OK, let url = open.url, let data = try? Data(contentsOf: url),
              let name = try? vault.saveAttachment(data, named: url.lastPathComponent) else { return }
        select(min(at, text.length))
        insert("![[\(name)]]", caretAfter: nil)
    }
}

/// What the card lists and which row is lit.
@Observable
final class SlashModel {
    var commands: [SlashCommand] = []
    var selected = 0
    var pick: (SlashCommand) -> Void = { _ in }
}

/// The card: a rounded surface of 32 pt rows, each its glyph, its name and
/// the Markdown it writes, muted on the right.
struct SlashList: View {
    let model: SlashModel
    static let width: CGFloat = 264
    static let rowHeight: CGFloat = 32
    static let inset: CGFloat = 6
    static let maxRows = 9

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(model.commands.enumerated()), id: \.offset) { i, command in
                        row(command, lit: i == model.selected)
                            .id(i)
                            .onTapGesture { model.pick(command) }
                            .onHover { if $0 { model.selected = i } }
                    }
                }
                .padding(Self.inset)
            }
            .scrollIndicators(.never)
            .onChange(of: model.selected) { _, i in proxy.scrollTo(i) }
        }
        .background(MacTokens.surface, in: RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.border))
        .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
    }

    private func row(_ command: SlashCommand, lit: Bool) -> some View {
        HStack(spacing: MacTokens.space3) {
            KoreIcon(name: Self.icon(command), size: 16)
                .foregroundStyle(lit ? MacTokens.accent : MacTokens.textSecondary)
            Text(Self.title(command))
                .font(MacTokens.font(MacTokens.textSm))
                .foregroundStyle(MacTokens.text)
                .lineLimit(1)
            Spacer(minLength: MacTokens.space2)
            Text(command.hint)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(MacTokens.textMuted)
                .lineLimit(1)
        }
        .padding(.horizontal, MacTokens.space2)
        .frame(height: Self.rowHeight)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(lit ? MacTokens.surfaceHover : .clear))
        .contentShape(Rectangle())
    }

    /// The Mac draws a callout with Tauri's glyph for its kind; a picture
    /// comes from disk, not Photos.
    static func icon(_ command: SlashCommand) -> String {
        if case .callout(let kind) = command { return MacBlock(kind: kind, first: true, last: true).icon }
        return command.icon
    }

    static func title(_ command: SlashCommand) -> String {
        if case .image = command { return "Image" }
        return command.title
    }
}

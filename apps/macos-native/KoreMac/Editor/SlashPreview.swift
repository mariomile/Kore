import AppKit
import SwiftUI

/// What the lit command makes, beside the slash menu's list: drawn as the
/// note draws it, over one line that says what it is for. It changes with the
/// light, on the same frame.
struct SlashPreview: View {
    let model: SlashModel
    static let width: CGFloat = 264
    private static let inset = MacTokens.space4

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            if let command = model.litCommand {
                drawing(of: command)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
                Text(command.about)
                    .font(MacTokens.meta)
                    .foregroundStyle(MacTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Self.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MacTokens.surfaceApp, in: RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
        .padding([.vertical, .trailing], TypedCard.inset)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func drawing(of command: SlashCommand) -> some View {
        switch command {
        case .view(let view): picture(of: view.id ?? "", in: view.type, name: view.name)
        case .newView(let type): picture(of: "", in: type, name: SavedView.newName)
        case .type(let type): picture(of: "", in: type, name: type.name)
        case .template(let path, _): SampleText(text: model.templates[path] ?? "", width: Self.width - TypedCard.inset - 2 * Self.inset)
        case .page: card(icon: "Note", title: "Project plan", line: "The first teams start in May")
        case .embedLink: card(icon: "Globe", title: "The first minute", line: "example.com")
        case .embedHTML: card(icon: "Layers", title: "Your HTML", line: "Runs inside the note")
        case .image:
            RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                .fill(MacTokens.surfaceActive)
                .overlay { KoreIcon(name: "Image", size: 28).foregroundStyle(MacTokens.textMuted) }
                .frame(height: 128)
        default: SampleText(text: command.sample, width: Self.width - TypedCard.inset - 2 * Self.inset)
        }
    }

    private func picture(of view: String, in type: SlashType, name: String) -> some View {
        let glance = model.glances[type.tag]?[view]
        return VStack(alignment: .leading, spacing: MacTokens.space2) {
            HStack(spacing: MacTokens.space2) {
                Text(name).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1)
                Spacer(minLength: 0)
                if let glance { Text("\(glance.count)").font(MacTokens.secondary).monospacedDigit().foregroundStyle(MacTokens.textMuted) }
            }
            ViewGlancePicture(glance: glance, look: .preview, height: 128)
        }
    }

    private func card(icon: String, title: String, line: String) -> some View {
        HStack(spacing: MacTokens.space3) {
            KoreIcon(name: icon, size: 18).foregroundStyle(MacTokens.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                Text(line).font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(MacTokens.space3)
        .background(MacTokens.surface, in: RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
        .decoration(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).strokeBorder(MacTokens.border))
    }
}

/// A few invented lines, or a template's, as a note shows them. One text view
/// for as long as the menu is open: moving the light only changes its words.
struct SampleText: NSViewRepresentable {
    let text: String
    let width: CGFloat

    final class Coordinator {
        let styler = MacMarkdownStyler()
        let layout = MacEditorLayout()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Page {
        let page = Page(), view = page.note, styler = context.coordinator.styler
        view.isEditable = false
        view.isSelectable = false
        view.isRichText = false
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        styler.titleFromFirstHeading = false
        styler.drawsCards = false
        styler.cardsPages = false
        // A template can hold links: a menu asks the web for nothing.
        styler.isPrivateExcerpt = true
        view.textStorage?.delegate = styler
        view.textLayoutManager?.delegate = context.coordinator.layout
        context.coordinator.layout.host = view
        return page
    }

    func updateNSView(_ page: Page, context: Context) {
        let view = page.note
        if let storage = view.textStorage { context.coordinator.styler.setColumnWidth(width, in: storage) }
        if view.string != text { view.string = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Page, context: Context) -> CGSize? {
        CGSize(width: width, height: proposal.height ?? 0)
    }

    /// The note's margins fall outside it: its words start at the corner,
    /// `width` wide, and it grows down from there.
    final class Page: NSView {
        let note = MacNoteTextView.make()

        init() {
            super.init(frame: .zero)
            clipsToBounds = true
            note.textContainer?.lineFragmentPadding = 0
            addSubview(note)
        }

        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }

        override func layout() {
            super.layout()
            let frame = bounds.insetBy(dx: -MacTokens.space8, dy: 0).offsetBy(dx: 0, dy: -MacTokens.space6)
            if note.frame.width != frame.width { note.setFrameSize(NSSize(width: frame.width, height: max(note.frame.height, frame.height))) }
            note.setFrameOrigin(frame.origin)
        }
    }
}

extension ViewGlancePicture.Look {
    /// On the preview's page tone, large enough to read.
    @MainActor static var preview: Self {
        Self(ground: MacTokens.surface, edge: MacTokens.border, text: MacTokens.textSecondary, mark: MacTokens.textSecondary,
             tile: MacTokens.surfaceActive, line: MacTokens.font(MacTokens.text2xs), dot: MacTokens.optionDot)
    }
}

extension SlashCommand {
    /// A few lines with what it writes in them, as a note would hold it.
    var sample: String {
        switch self {
        case .heading1: "# Project plan\nThe first teams start in May."
        case .heading2: "## Project plan\nThe first teams start in May."
        case .heading3: "### Project plan\nThe first teams start in May."
        case .quote: "> The good parts are the ones you use twice."
        case .code: "```swift\nlet teams = 10\nlaunch(teams)\n```"
        case .divider: "Morning\n\n---\n\nAfternoon"
        case .todo: "- [x] Send the brief\n- [ ] Call Ada\n- [ ] Read ten pages"
        case .bullet: "- One screen\n- One question\n- No tour"
        case .numbered: "1. Try it alone\n2. Ask ten teams\n3. Launch"
        case .table: "| Step | Owner |\n| --- | --- |\n| Beta | Ada |\n| Launch | Alan |"
        case .link: "See [[Project plan]] before you start."
        case .date: "[[\(NoteTemplates.isoDay(.now))]]"
        case .now: DatePrefs.time(.now)
        case .callout(let kind): "> [!\(kind.uppercased())]\n> Ship to ten teams first, then widen."
        case .page, .image, .embedLink, .embedHTML, .template, .view, .newView, .type: ""
        }
    }

    /// What it is for, in a line.
    var about: String {
        switch self {
        case .heading1, .heading2, .heading3: "A title for the part under it. The outline lists it."
        case .quote: "Someone else\u{2019}s words, set apart."
        case .code: "Kept as typed, coloured by its language."
        case .divider: "A line between two parts."
        case .todo: "A task to tick. It shows in Tasks too."
        case .bullet, .numbered: "Tab moves a line in, \u{21E7}Tab moves it out."
        case .table: "Point at it to add, move and sort rows and columns."
        case .link: "Type a name and Kore finds the note."
        case .page: "A new note inside this one."
        case .date: "Today, as a link to its note."
        case .now: "The time it is, in your format."
        case .image: "A picture from your Mac, kept in the vault."
        case .embedLink: "Paste an address to see the page in the note."
        case .embedHTML: "Your own HTML, live in the note."
        case .callout: "Stands out from the text around it."
        case .template: "Its text, written where you are."
        case .view(let view): "The \(view.type.name) notes this view shows, live in the note."
        case .newView(let type): "A new table of your \(type.name) notes."
        case .type: "Its views, to put in the note."
        }
    }
}

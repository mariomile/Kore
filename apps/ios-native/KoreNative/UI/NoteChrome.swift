import Observation
import SwiftUI
import UIKit

// The note page around the text, as on Kore's note page: where the note
// lives and its properties above the title, the notes that link to it below
// the last line. Both scroll with the text, inside the editor's own scroll view.

/// What the header shows, kept current by the editor as the text changes.
@Observable
final class NoteChromeModel {
    var properties: [NoteProperty] = []
    var backlinks: [Backlink]?
}

/// Folder path and property pills, above the title.
struct NoteHeader: View {
    let folder: String
    let model: NoteChromeModel
    let editProperties: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            if !folder.isEmpty {
                // Kore's breadcrumb: on one line, never wrapping.
                HStack(spacing: Tokens.space1) {
                    KoreIcon(name: "Folder", size: 14)
                    Text(folder.replacingOccurrences(of: "/", with: " / "))
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                .font(.inter(13, .medium))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .accessibilityLabel("In \(folder)")
            }
            if !model.properties.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Tokens.space2) {
                        ForEach(model.properties) { property in
                            Button(action: editProperties) { pill(property) }
                                .buttonStyle(.plain)
                                .accessibilityHint("Edit properties")
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
        .padding(.horizontal, Tokens.space5)
        .padding(.top, Tokens.space1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pill(_ property: NoteProperty) -> some View {
        HStack(spacing: Tokens.space1) {
            if property.key == "private" {
                KoreIcon(name: "Lock", size: 14).foregroundStyle(Color(token: Tokens.textSecondary))
                Text("Private").foregroundStyle(Color(token: Tokens.text))
            } else {
                Text(property.key).foregroundStyle(Color(token: Tokens.textMuted))
                if !property.value.isEmpty {
                    Text(property.value).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                }
            }
        }
        .font(.inter(13, .medium))
        .padding(.horizontal, Tokens.space3)
        .frame(minHeight: 32)
        .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
        .frame(minHeight: 44) // the touch target; the pill draws smaller
    }
}

/// "Linked from": the notes that link here, under the last line.
struct BacklinksFooter: View {
    let model: NoteChromeModel
    let open: (NoteSummary) -> Void

    var body: some View {
        if let links = model.backlinks, !links.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                HStack(spacing: Tokens.space1) {
                    KoreIcon(name: "WikiLink", size: 16)
                    Text(links.count == 1 ? "1 note links here" : "\(links.count) notes link here")
                }
                .font(.inter(13, .semibold))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .padding(.horizontal, Tokens.space2)
                ForEach(links) { link in
                    Button { open(link.note) } label: {
                        VStack(alignment: .leading, spacing: Tokens.space1) {
                            Text(link.note.displayTitle)
                                .font(.inter(15, .semibold))
                                .foregroundStyle(Color(token: Tokens.text))
                                .lineLimit(1)
                            if !link.context.isEmpty {
                                Text(link.context)
                                    .font(.inter(14))
                                    .foregroundStyle(Color(token: Tokens.textSecondary))
                                    .lineLimit(2)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(Tokens.space3)
                        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .padding(.horizontal, Tokens.space3)
            .padding(.top, Tokens.space6)
        }
    }
}

/// The editor's text view, with room for a header above the text and a
/// footer below it that scroll along with it.
final class NoteTextView: UITextView {
    var header: UIView? { didSet { oldValue?.removeFromSuperview(); header.map(addSubview) } }
    var footer: UIView? { didSet { oldValue?.removeFromSuperview(); footer.map(addSubview) } }
    /// The text's own insets, before room for the header and footer.
    var baseInsets = UIEdgeInsets.zero
    /// The pictures embeds draw (`MarkerFragment` asks for their pixels).
    var images: EditorImages?
    /// Called when the text's width changes (rotation, a resized window),
    /// so embedded pictures fit again.
    var onTextWidth: ((CGFloat) -> Void)?
    private var textWidth: CGFloat?
    /// Paste: true when the editor handled it (a picture, a link over a
    /// selection); otherwise the system pastes the text.
    var onPaste: (() -> Bool)?

    override func paste(_ sender: Any?) {
        if onPaste?() != true { super.paste(sender) }
    }

    /// A picture alone on the pasteboard can be pasted too.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), isEditable, UIPasteboard.general.hasImages { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let text = textContainer.size.width - 2 * textContainer.lineFragmentPadding
        if text > 0, text != textWidth {
            textWidth = text
            onTextWidth?(text)
        }
        var insets = baseInsets
        if let header {
            let height = header.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            header.frame = CGRect(x: 0, y: baseInsets.top, width: width, height: height)
            insets.top += height
        }
        if let footer {
            let height = footer.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            insets.bottom += height
            // Where the text ends now: the content less the room below it.
            let textEnd = max(contentSize.height - textContainerInset.bottom, insets.top)
            footer.frame = CGRect(x: 0, y: textEnd, width: width, height: height)
        }
        if textContainerInset != insets { textContainerInset = insets }
        placeOutline()
    }

    // MARK: Outline rail

    /// The headings' jump list at the right edge (three sections or more).
    var outline: OutlineRail? { didSet { oldValue?.removeFromSuperview(); outline.map(addSubview); headingTops = nil } }
    /// Where each heading's line starts down the page, worked out once per
    /// set of headings (on the first scroll that needs it).
    private var headingTops: [CGFloat]?

    func outlineChanged() {
        headingTops = nil
        setNeedsLayout()
    }

    /// Pinned at the middle of the visible page as it scrolls; away while
    /// the keyboard is up, so it never sits over the line being typed.
    private func placeOutline() {
        guard let outline else { return }
        outline.isHidden = outline.entries.count < 3 || isFirstResponder
        guard !outline.isHidden else { return }
        let visible = bounds.height - adjustedContentInset.top - adjustedContentInset.bottom
        let height = outline.height(within: visible * 0.6)
        outline.frame = CGRect(x: bounds.width - OutlineRail.width, y: contentOffset.y + adjustedContentInset.top + (visible - height) / 2, width: OutlineRail.width, height: height)
        bringSubviewToFront(outline)
        outline.highlight(currentSection())
    }

    /// The section on screen: the last heading above the top third of the page.
    func currentSection() -> Int? {
        guard let outline else { return nil }
        if headingTops == nil {
            headingTops = outline.entries.map { entry in
                position(from: beginningOfDocument, offset: entry.location).map { caretRect(for: $0).minY } ?? 0
            }
        }
        let line = contentOffset.y + adjustedContentInset.top + (bounds.height - adjustedContentInset.top) / 3
        return headingTops?.lastIndex { $0 <= line }
    }

    /// Scrolls so the heading at `location` sits near the top of the page.
    func reveal(_ location: Int) {
        guard let start = position(from: beginningOfDocument, offset: location) else { return }
        let top = caretRect(for: start).minY - adjustedContentInset.top - Tokens.space4
        let most = max(-adjustedContentInset.top, contentSize.height + adjustedContentInset.bottom - bounds.height)
        setContentOffset(CGPoint(x: contentOffset.x, y: min(max(-adjustedContentInset.top, top), most)), animated: true)
    }

    // MARK: Task ticks

    /// When each just-ticked task's paragraph (keyed by where it starts) was
    /// ticked; its `MarkerFragment` draws the box's spring and the strike's
    /// sweep from this, redrawn every frame for half a second. Optional, as
    /// every stored property here: `init(usingTextLayoutManager:)` leaves
    /// them zeroed, without running Swift's initial values.
    private var ticks: [Int: CFTimeInterval]?
    private var tickLink: CADisplayLink?

    func animateTick(at offset: Int) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        ticks = (ticks ?? [:]).merging([offset: CACurrentMediaTime()]) { $1 }
        guard tickLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(stepTicks))
        link.add(to: .main, forMode: .common)
        tickLink = link
    }

    /// Seconds since the paragraph starting at `location` was ticked, while it animates.
    func tickAge(at location: NSTextLocation) -> CFTimeInterval? {
        guard let ticks, let content = textLayoutManager?.textContentManager else { return nil }
        let offset = content.offset(from: content.documentRange.location, to: location)
        return ticks[offset].map { CACurrentMediaTime() - $0 }
    }

    @objc private func stepTicks() {
        guard let layout = textLayoutManager, let content = layout.textContentManager else { return }
        let now = CACurrentMediaTime()
        for (offset, start) in ticks ?? [:] {
            // The last frame draws the task at rest.
            if now - start > 0.5 { ticks?[offset] = nil }
            guard let from = content.location(content.documentRange.location, offsetBy: offset),
                  let to = content.location(from, offsetBy: 1) else { continue }
            layout.invalidateLayout(for: NSTextRange(location: from, end: to) ?? NSTextRange(location: from))
        }
        if ticks?.isEmpty != false {
            ticks = nil
            tickLink?.invalidate()
            tickLink = nil
        }
        layout.textViewportLayoutController.layoutViewport()
    }

    /// Taps on the header and footer belong to their buttons, not the text.
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g !== panGestureRecognizer {
            let point = g.location(in: self)
            if header?.frame.contains(point) == true || footer?.frame.contains(point) == true { return false }
        }
        return super.gestureRecognizerShouldBegin(g)
    }

    /// A card open over the text (the slash menu), which Esc closes.
    weak var overlay: UIView?

    // MARK: Esc

    /// Esc on a hardware keyboard; true when something (the slash menu) closed.
    var onEscape: (() -> Bool)?

    override var keyCommands: [UIKeyCommand]? {
        guard overlay != nil else { return super.keyCommands }
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escapePressed))
        escape.wantsPriorityOverSystemBehavior = true
        return (super.keyCommands ?? []) + [escape]
    }

    @objc private func escapePressed() { _ = onEscape?() }
}

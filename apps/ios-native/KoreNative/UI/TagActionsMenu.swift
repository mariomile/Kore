import UIKit

/// The Tana gesture (Tauri's tag-actions-menu): a tap on a `#tag` in a daily
/// note opens a small menu instead of going straight to the tag. "Open #tag"
/// keeps the old behaviour; "Turn this line into a #tag note" makes a note
/// from the line and leaves a link and the tag in its place.
final class TagActionsMenu: NSObject, UIEditMenuInteractionDelegate {
    private weak var view: UIView?
    private var interaction: UIEditMenuInteraction?
    private var shown: (tag: String, canConvert: Bool)?
    var open: (String) -> Void = { _ in }
    var convert: (String) -> Void = { _ in }

    init(view: UIView) {
        self.view = view
        super.init()
        let interaction = UIEditMenuInteraction(delegate: self)
        view.addInteraction(interaction)
        self.interaction = interaction
    }

    func show(tag: String, canConvert: Bool, at point: CGPoint) {
        shown = (tag, canConvert)
        interaction?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let shown else { return nil }
        let tag = shown.tag
        let open = UIAction(title: "Open #\(tag)") { [weak self] _ in self?.open(tag) }
        let convert = UIAction(title: "Turn this line into a #\(tag) note") { [weak self] _ in self?.convert(tag) }
        if !shown.canConvert { convert.attributes = .disabled }
        return UIMenu(children: [open, convert])
    }
}

/// Tauri's `convertTaggedLineToNote`: one daily line carrying `#tag` becomes
/// a note's title and the line that replaces it.
enum TagLineConversion {
    /// A leading list marker (bullet, ordered, or task box) to keep.
    private static let marker = try! NSRegularExpression(pattern: #"^(?:\s*(?:[-*+]|\d+[.)])\s+(?:\#(TaskMarks.box)\s+)?)?"#)
    private static let tagToken = try! NSRegularExpression(pattern: #"(?:^|\s)#(\p{L}[\p{L}\p{N}/_-]*)"#)
    private static let embeddedLink = try! NSRegularExpression(pattern: #"\[\[([^\[\]\n]*)\]\]"#)

    static func convert(line: String, tag: String) -> (title: String, replacement: String) {
        let ns = line as NSString
        let lead = marker.firstMatch(in: line, range: NSRange(location: 0, length: ns.length))?.range.length ?? 0
        let head = ns.substring(to: lead)
        var rest = ns.substring(from: lead)
        let wanted = TagMembership.fold(tag)
        // Every occurrence of this tag goes, folded the way tags match.
        for m in tagToken.matches(in: rest, range: NSRange(location: 0, length: (rest as NSString).length)).reversed() {
            guard TagMembership.fold((rest as NSString).substring(with: m.range(at: 1))) == wanted else { continue }
            rest = (rest as NSString).replacingCharacters(in: m.range, with: "")
        }
        let words = rest.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let title = words.isEmpty ? "Untitled" : target(forTitle: words)
        return (title, "\(head)[[\(title)]] #\(tag)")
    }

    /// Wiki links inside the title flatten to their text, so the title can
    /// itself be a link target. A title with none returns as it is.
    static func target(forTitle title: String) -> String {
        let ns = title as NSString
        var replaced = false
        var out = title
        for m in embeddedLink.matches(in: title, range: NSRange(location: 0, length: ns.length)).reversed() {
            let inner = ns.substring(with: m.range(at: 1))
            let pipe = inner.firstIndex(of: "|")
            let target = (pipe.map { String(inner[..<$0]) } ?? inner).trimmingCharacters(in: .whitespaces)
            if target.isEmpty { continue }
            replaced = true
            let alias = pipe.map { String(inner[inner.index(after: $0)...]).trimmingCharacters(in: .whitespaces) } ?? ""
            out = (out as NSString).replacingCharacters(in: m.range, with: alias.isEmpty ? target : alias)
        }
        guard replaced else { return title }
        let safe = DailyLinks.wikiLinkSafe(out)
        return safe.isEmpty ? title : safe
    }
}

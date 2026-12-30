import XCTest

/// The page on screen now as `LayoutFaults` reads it.
extension LayoutNode {
    init(_ item: XCUIElementSnapshot) {
        let words = [item.label, item.title, item.value as? String ?? "", item.placeholderValue ?? "", item.identifier].first { !$0.isEmpty } ?? ""
        kind = switch item.elementType {
        case .button, .menuButton, .popUpButton, .checkBox, .radioButton, .switch, .textField, .searchField, .secureTextField: .control
        case .staticText: .words
        case .scrollView, .table, .outline, .collectionView: .scroller
        default: .other
        }
        // A count, or a moment ("Today, 9:14am"), reads the same in every run.
        name = String(words.split(whereSeparator: \.isNewline).first ?? "")
            .replacingOccurrences(of: #"\w+, \d+:\d+\s?[ap]m|\d+"#, with: "#", options: .regularExpression)
        frame = item.frame
        // A scroll bar's own parts lie over the rows by design.
        children = item.children.filter { $0.elementType != .scrollBar }.map(LayoutNode.init)
    }
}

extension XCUIElementSnapshot {
    /// What lies over a page, the topmost first. The page behind one was
    /// looked at on its own, and still tells where its controls are. By
    /// identifier, or a group by its label.
    private static var surfaces: [String] { ["kore.dialog", "settings.card", "month.page", "Version history"] }

    /// The part of the window a person works in now: the open surface, else all of it.
    var front: XCUIElementSnapshot {
        Self.surfaces.lazy.compactMap { self.first($0) }.first ?? self
    }

    private func first(_ identifier: String) -> XCUIElementSnapshot? {
        if self.identifier == identifier || (elementType == .group && label == identifier) { return self }
        return children.lazy.compactMap { $0.first(identifier) }.first
    }
}

extension XCTestCase {
    /// Fails for each fault of `window` that `known` doesn't list, as
    /// `page | rule | name`. A list of known ones only gets shorter.
    @MainActor func expectWholeLayout(of window: XCUIElement, page: String, reach: LayoutReach = .none, known: Set<String> = []) {
        guard let tree = try? window.snapshot() else { return XCTFail("\(page): the page could not be read") }
        let found = LayoutFaults.find(in: LayoutNode(tree.front), window: tree.frame, reach: reach).map { "\(page) | \($0)" }
        for fault in found { print("[layout] \(fault)") }
        let new = found.filter { !known.contains($0) }
        guard !new.isEmpty else { return }
        let picture = XCTAttachment(screenshot: window.screenshot())
        picture.name = "layout-" + page.filter { $0.isLetter || $0.isNumber }
        picture.lifetime = .keepAlways
        add(picture)
        // On one line: CI's log keeps the first line of a failure.
        XCTFail(new.joined(separator: "; "))
    }
}

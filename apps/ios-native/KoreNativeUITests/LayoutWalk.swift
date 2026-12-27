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
        name = String(words.split(whereSeparator: \.isNewline).first ?? "").replacingOccurrences(of: #"\d+"#, with: "#", options: .regularExpression)
        frame = item.frame
        children = item.children.map(LayoutNode.init)
    }
}

extension XCTestCase {
    /// Fails for each fault of `window` that `known` doesn't list, as
    /// `page | rule | name`. A list of known ones only gets shorter.
    @MainActor func expectWholeLayout(of window: XCUIElement, page: String, known: Set<String> = []) {
        guard let tree = try? window.snapshot() else { return XCTFail("\(page): the page could not be read") }
        let found = LayoutFaults.find(in: LayoutNode(tree), window: tree.frame).map { "\(page) | \($0)" }
        for fault in found { print("[layout] \(fault)") }
        let new = found.filter { !known.contains($0) }
        guard !new.isEmpty else { return }
        let picture = XCTAttachment(screenshot: window.screenshot())
        picture.name = "layout-" + page.filter { $0.isLetter || $0.isNumber }
        picture.lifetime = .keepAlways
        add(picture)
        XCTFail(new.joined(separator: "\n"))
    }
}

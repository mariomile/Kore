import Foundation

extension NSAttributedString.Key {
    /// On syntax that does not show (`# `, `- [ ] `): `KoreLayoutManager`
    /// gives these characters no glyph. They stay in the text as they are.
    static let koreHidden = NSAttributedString.Key("app.kore.hidden")
}

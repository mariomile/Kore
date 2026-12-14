import Foundation

/// What Safari's preprocessing script (KoreShare/ExtensionClass.js) reads
/// from the page being shared, as Tauri's share extension does: the title,
/// the text the user selected, and the page's own description.
struct SharedPage: Equatable {
    var url: URL
    var title: String
    var selection: String
    var description: String

    /// Decodes the property list Safari hands the extension. Nil for
    /// anything that is not an http(s) page, so the share falls back to the
    /// plain URL or text attachment instead of failing.
    static func parse(_ item: Any?) -> SharedPage? {
        guard let dict = item as? NSDictionary,
              let results = dict[NSExtensionJavaScriptPreprocessingResultsKey] as? NSDictionary,
              let address = results["url"] as? String,
              let url = URL(string: address), url.scheme?.hasPrefix("http") == true
        else { return nil }
        func text(_ key: String) -> String {
            (results[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        return SharedPage(url: url, title: text("title"), selection: text("selection"), description: text("description"))
    }

    /// The words a "Text" share quotes: the selection, else the page's
    /// description (Tauri's `capturedWords` without the page fetch).
    var quotable: String? {
        [selection, description].first { !$0.isEmpty }
    }
}

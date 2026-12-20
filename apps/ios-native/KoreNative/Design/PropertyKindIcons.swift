/// Tauri's `PROPERTY_TYPE_ICONS`: one glyph per property kind, the same in
/// the Mac's and the iPhone's tables, headers and pickers.
enum PropertyKindIcons {
    static func of(_ kind: String) -> String {
        switch kind {
        case "number": "Hash"
        case "checkbox": "CheckCircle"
        case "date": "Calendar"
        case "created": "CalendarClock"
        case "updated", "reverse": "History"
        case "select": "SortVertical"
        case "multiselect": "List"
        case "url": "Link"
        case "relation": "WikiLink"
        case "relations": "Graph"
        case "person": "User"
        case "status": "Flag"
        case "files": "Paperclip"
        case "email": "Inbox"
        case "phone": "Phone"
        case "rating": "Star"
        default: "Pencil"
        }
    }
}

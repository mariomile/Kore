/// How a shared link is written. The share sheet names and picks them
/// (KoreShare/ShareChoices.swift).
enum ShareLook: String, Codable, CaseIterable {
    /// `[Title](url)`.
    case link
    /// An ` ```embed ` fence with `layout: compact`.
    case compact
    /// The bare URL on its own line: title, site and picture.
    case card
    /// The fence with `layout: large`.
    case large
    /// `![](url)`: the real post, the playable video.
    case embed
    /// The bare URL with the page's words quoted under it; a post's Markdown card.
    case text
}

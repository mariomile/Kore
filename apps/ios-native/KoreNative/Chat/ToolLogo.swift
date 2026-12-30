import Foundation

/// The real logo of a connector the AI uses, by its name. One Kore has no logo
/// for shows Kore's own icon, never its initials.
enum ToolLogo {
    /// A name holds the first key it can: "google calendar" before "google".
    private static let assets: [(name: String, asset: String)] = [
        ("linear", "MarkLinear"),
        ("notion", "MarkNotion"),
        ("github", "GithubMark"),
        ("figma", "MarkFigma"),
        ("slack", "MarkSlack"),
        ("gmail", "MarkGmail"),
        ("google calendar", "MarkGoogleCalendar"),
        ("google drive", "MarkGoogleDrive"),
        ("granola", "LogoGranola"),
        ("readwise", "LogoReadwise"),
    ]

    /// The image for a tool's code name; nil for Kore's own tools.
    static func asset(_ tool: String) -> String? {
        guard let name = ToolActivity.connector(tool)?.name.lowercased() else { return nil }
        // Whole words: "nonlinear" is no Linear.
        return assets.first { " \(name) ".contains(" \($0.name) ") }?.asset
    }
}

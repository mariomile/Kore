import Foundation

/// What a live page can be sent as: a file of the page as it stands, picked
/// each time. Whoever gets it needs neither Kore nor the notes.
enum LivePageFormat: String, CaseIterable, Sendable {
    case pdf, web, image

    /// Over the three in a menu.
    static let heading = "The whole page, as it is now"

    var title: String {
        switch self {
        case .pdf: "PDF"
        case .web: "Web page"
        case .image: "Image"
        }
    }

    var icon: String {
        switch self {
        case .pdf: "Note"
        case .web: "Globe"
        case .image: "Image"
        }
    }

    private var ending: String {
        switch self {
        case .pdf: "pdf"
        case .web: "html"
        case .image: "png"
        }
    }

    func fileName(of page: String) -> String { SentFile.name(page, ending: ending) }

    /// A page longer than this, in points, is no image: some eight screens,
    /// past which its words are too small to read in one.
    static let longestImage = 7_000.0

    /// What Kore writes under the page: where it comes from and when it was so.
    static func line(at moment: Date, hours: Locale.HourCycle = Locale.current.hourCycle, in zone: TimeZone = .current) -> String {
        var english = Locale.Components(identifier: "en_US")
        english.hourCycle = hours
        let style = Date.FormatStyle(date: .long, time: .shortened, locale: Locale(components: english), timeZone: zone)
        return "Snapshot from Kore, \(moment.formatted(style))"
    }
}

/// Whether a page can be sent now.
enum LivePageSharing: Equatable {
    /// It does not stand: closed, stopped, or with a problem of its own.
    case no
    /// Half of what it reads would tell a wrong story.
    case reading
    case ready(isTooLong: Bool)

    func takes(_ format: LivePageFormat) -> Bool { self == .ready(isTooLong: false) || (self == .ready(isTooLong: true) && format != .image) }
}

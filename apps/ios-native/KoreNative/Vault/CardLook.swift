import Foundation

/// The shape a file takes on its card, known from the file's header alone,
/// so a card has its final height before its picture is drawn.
enum CardLook: Hashable, Sendable {
    enum Reason: Hashable, Sendable { case locked, notDownloaded, unreadable, noPreview }

    /// A picture, edge to edge; `ratio` is width over height.
    case picture(ratio: CGFloat)
    /// A picture too small to fill a card, at the size it is sharp.
    case icon(CGSize)
    /// The first page of a PDF or a document; `ratio` is width over height.
    case page(ratio: CGFloat)
    case webPage
    case video
    case canvas
    case base
    /// Rows of cells in a text file.
    case table
    /// Nothing to draw, and why.
    case plain(Reason)

    /// The card is the picture alone, with no room for its name.
    var isPicture: Bool {
        switch self {
        case .picture, .icon: true
        default: false
        }
    }

    /// False for a file still in the cloud: it may arrive, so it is asked again.
    var isSettled: Bool { self != .plain(.notDownloaded) }

    /// A picture of this many pixels.
    init(pixels size: CGSize) {
        let side = max(size.width, size.height)
        guard side <= Self.smallSide else { self = .picture(ratio: size.width / size.height); return }
        // Two pixels a point, and never smaller than a thing you can recognise.
        let scale = max(side / 2, min(side, 40)) / side
        self = .icon(CGSize(width: size.width * scale, height: size.height * scale))
    }

    /// A picture whose longest side is this or less is an icon or an avatar.
    static let smallSide: CGFloat = 120
    private static let a4: CGFloat = 210 / 297

    private static let documents: Set<String> = [
        "doc", "docx", "epub", "ics", "json", "key", "log", "numbers", "odp", "ods", "odt", "pages",
        "ppt", "pptx", "rtf", "txt", "xls", "xlsx", "xml", "yaml", "yml",
    ]
    private static let tables: Set<String> = ["csv", "tsv"]
    private static let videos: Set<String> = ["3gp", "m4v", "mov", "mp4"]

    /// What the file's name promises, for the moment before `read` answers.
    init(named url: URL) {
        let ext = url.pathExtension.lowercased()
        switch VaultFile.Kind(extension: ext) {
        case .image: self = .picture(ratio: 1)
        case .pdf: self = .page(ratio: Self.a4)
        case .web: self = .webPage
        case .canvas: self = .canvas
        case .base: self = .base
        case .other:
            if Self.videos.contains(ext) { self = .video }
            else if Self.tables.contains(ext) { self = .table }
            else if Self.documents.contains(ext) { self = .page(ratio: Self.a4) }
            else { self = .plain(.noPreview) }
        }
    }

    /// An SVG's shape, from its `viewBox` or its width and height.
    static func svgRatio(_ text: String) -> CGFloat? {
        guard let tag = text.firstMatch(of: #/<svg[^>]*/#) else { return nil }
        func ratio(_ width: Double?, _ height: Double?) -> CGFloat? {
            guard let width, let height, width > 0, height > 0 else { return nil }
            return width / height
        }
        if let box = tag.output.firstMatch(of: #/viewBox\s*=\s*["']([^"']+)/#) {
            let numbers = box.1.split(whereSeparator: { " ,\n\t".contains($0) }).compactMap { Double($0) }
            if numbers.count == 4 { return ratio(numbers[2], numbers[3]) }
        }
        return ratio(tag.output.firstMatch(of: #/\swidth\s*=\s*["']([\d.]+)/#).flatMap { Double($0.1) },
                     tag.output.firstMatch(of: #/\sheight\s*=\s*["']([\d.]+)/#).flatMap { Double($0.1) })
    }
}

extension VaultFile {
    /// What a card calls this kind of file: "PDF", "Web page", "ZIP".
    var kindName: String {
        let ext = (path as NSString).pathExtension
        switch kind {
        case .pdf: return "PDF"
        case .image: return "Image"
        case .web: return "Web page"
        case .canvas: return "Canvas"
        case .base: return "Base"
        case .other: return VaultMedia.kind(path) == .video ? "Video" : ext.isEmpty ? "File" : ext.uppercased()
        }
    }
}

import SwiftUI

/// What of a board is in sight, and how near: its photos are read for that.
@MainActor @Observable
final class CanvasSight {
    /// Goes up when a photo on the board may have changed.
    var turn = 0
    /// Whole steps up to 3, past which the board's words get no sharper either.
    private(set) var nearness: CGFloat = 1
    /// In canvas coordinates, with half a screen around it.
    private(set) var seen = CGRect.null

    /// The board came to rest showing `area` of itself at `zoom`.
    func rest(on area: CGRect, zoom: CGFloat) {
        let next = min(max(zoom.rounded(.up), 1), 3)
        if next != nearness { nearness = next }
        seen = area.insetBy(dx: -area.width / 2, dy: -area.height / 2)
    }

    /// How many times larger than on the board a card is drawn.
    func nearness(of card: CGRect) -> CGFloat {
        nearness > 1 && seen.intersects(card) ? nearness : 1
    }
}

/// A photo on a canvas. Every card of a board is drawn at once, so each photo
/// is read off the main thread with only the pixels its card shows (at its own
/// size it takes 48 MB), and again with more once the board is zoomed on it.
struct CanvasPhoto<Fallback: View>: View {
    let url: URL
    let frame: CGRect
    let open: () -> Void
    /// What stands in for a file that holds no picture.
    @ViewBuilder let fallback: () -> Fallback

    @Environment(CanvasSight.self) private var sight
    @Environment(\.displayScale) private var displayScale
    @State private var photo = Photo.reading

    private enum Photo { case reading, missing, shown(UIImage) }
    private struct Reading: Equatable { let url: URL, turn: Int, room: CGSize }

    private var reading: Reading {
        let scale = displayScale * sight.nearness(of: frame)
        return Reading(url: url, turn: sight.turn, room: CGSize(width: frame.width * scale, height: frame.height * scale))
    }

    var body: some View {
        ZStack {
            switch photo {
            case .reading: Color.clear
            case .missing: fallback()
            case .shown(let image): Image(uiImage: image).resizable().scaledToFit().onTapGesture(perform: open)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .task(id: reading) {
            let reading = reading
            let image = await Task.detached(priority: .userInitiated) { EditorImages.decode(reading.url, fitting: reading.room) }.value
            guard !Task.isCancelled else { return }
            if let image { photo = .shown(image); return }
            // Half written by who saves it: the one shown stays.
            if case .shown = photo, FileManager.default.fileExists(atPath: reading.url.path) { return }
            photo = .missing
        }
    }
}

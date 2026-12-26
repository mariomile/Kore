import SwiftUI

/// Dragging a block onto a day (signature interaction 3, bench/spec/
/// signature-2026-12-09): lifting any block on Daily wakes the week strip,
/// the header names the day under the finger as it swells to catch it, and
/// letting go moves the block into that day's note. The editor's block drag (UIKit) and the strip
/// (SwiftUI) meet here: the strip reports where its days are, the drag
/// reports where the finger is.
@MainActor @Observable
final class DayDrop {
    static let shared = DayDrop()

    /// Daily is on screen: a lifted block may go to the strip.
    var enabled = false
    /// The day the page shows: a block dropped on it stays where it is.
    var source: Date?
    /// A block is lifted: the strip wakes up.
    private(set) var active = false
    /// The day under the finger.
    private(set) var hover: Date?
    /// Weeks the strip has moved on while a block is held over the month.
    private(set) var weekOffset = 0
    /// The last move, offered back on a glass Undo.
    var moved: Moved?

    /// Moves a block to a day's note; set by Daily, which has the vault.
    @ObservationIgnored var move: ((String, Date) async -> VaultStore.MovedBlock?)?
    /// Takes a moved block back out of its new note; false when it stays there.
    @ObservationIgnored var takeBack: ((VaultStore.MovedBlock) async -> Bool)?

    /// The strip's seven days and where they sit on screen (window points).
    @ObservationIgnored var days: [Date] = []
    @ObservationIgnored var cells: [Int: CGRect] = [:]
    /// The month title: holding a block over it moves the strip on a week.
    @ObservationIgnored var monthRect: CGRect = .zero
    @ObservationIgnored private var pager: Timer?

    struct Moved: Equatable {
        let id = UUID()
        let text: String
        let undo: () -> Void
        static func == (a: Moved, b: Moved) -> Bool { a.id == b.id }
    }

    func begin() {
        active = true
        hover = nil
        weekOffset = 0
    }

    func end() {
        active = false
        hover = nil
        weekOffset = 0
        stopPaging()
    }

    /// The finger at `point` (window): true when the day under it changed.
    @discardableResult
    func track(_ point: CGPoint) -> Bool {
        if monthRect.insetBy(dx: -Tokens.space2, dy: -Tokens.space2).contains(point) { startPaging() } else { stopPaging() }
        let day = cells.first { days.indices.contains($0.key) && $0.value.insetBy(dx: 0, dy: -Tokens.space3).contains(point) }
            .map { days[$0.key] }
        guard day != hover else { return false }
        hover = day
        return true
    }

    /// The bottom of the strip's days (window points): a carried block hangs
    /// below it, never over the days it aims at.
    var stripBottom: CGFloat { cells.values.map(\.maxY).max() ?? 0 }

    /// The window rect of the day under the finger, where the block lands.
    var hoverRect: CGRect? {
        guard let hover, let i = days.firstIndex(of: hover) else { return nil }
        return cells[i]
    }

    /// The strip moves on a week every beat while the finger rests on the month.
    private func startPaging() {
        guard pager == nil else { return }
        pager = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hover = nil
                withAnimation(.koreSmooth) { self.weekOffset += 1 }
                Haptics.selection()
            }
        }
    }

    private func stopPaging() {
        pager?.invalidate()
        pager = nil
    }
}

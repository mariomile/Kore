import UIKit

// Ticks and folds that turn.

extension NoteTextView {
    func animateTurn(at offset: Int) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        turns = (turns ?? [:]).merging([offset: CACurrentMediaTime()]) { $1 }
        guard turnLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(stepTurns))
        link.add(to: .main, forMode: .common)
        turnLink = link
    }

    /// Seconds since the paragraph starting at `location` was ticked or turned, while it animates.
    func turnAge(at location: NSTextLocation) -> CFTimeInterval? {
        guard let turns, let content = textLayoutManager?.textContentManager else { return nil }
        let offset = content.offset(from: content.documentRange.location, to: location)
        return turns[offset].map { CACurrentMediaTime() - $0 }
    }

    @objc func stepTurns() {
        guard let layout = textLayoutManager, let content = layout.textContentManager else { return }
        let now = CACurrentMediaTime()
        for (offset, start) in turns ?? [:] {
            // The last frame draws the task at rest.
            if now - start > TaskTick.duration { turns?[offset] = nil }
            guard let from = content.location(content.documentRange.location, offsetBy: offset),
                  let to = content.location(from, offsetBy: 1) else { continue }
            layout.invalidateLayout(for: NSTextRange(location: from, end: to) ?? NSTextRange(location: from))
        }
        if turns?.isEmpty != false {
            turns = nil
            turnLink?.invalidate()
            turnLink = nil
        }
        layout.textViewportLayoutController.layoutViewport()
    }
}

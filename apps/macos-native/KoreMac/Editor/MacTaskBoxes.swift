import AppKit

/// A task's drawn box beyond its click: the right-click menu of its five
/// states (Obsidian's marks, `NoteMarks`) and a checkbox for VoiceOver and
/// UI tests, since the text alone would read `- [/]`.
extension MacNoteTextView {
    /// What the text only draws, on screen, as elements VoiceOver and UI
    /// tests can name and press: `control` says what a line's fragment, whose
    /// line starts at the given offset, draws.
    func drawnControls(_ kept: DrawnElements, _ control: (NSTextLayoutFragment, Int) -> DrawnControl?) -> [NSAccessibilityElement] {
        guard let manager = textLayoutManager, let content = manager.textContentManager, let window, let storage = textStorage,
              let viewport = manager.textViewportLayoutController.viewportRange else { return [] }
        let text = storage.string as NSString
        var found: [NSAccessibilityElement] = []
        manager.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            guard fragment.rangeInElement.location.compare(viewport.endLocation) == .orderedAscending else { return false }
            let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            guard let drawn = control(fragment, start) else { return true }
            let rect = drawn.frame.offsetBy(dx: fragment.layoutFragmentFrame.minX + textContainerOrigin.x, dy: fragment.layoutFragmentFrame.minY + textContainerOrigin.y)
            let element = kept.next { DrawnControlElement() }
            let raw = text.substring(with: text.paragraphRange(for: NSRange(location: start, length: 0)))
            element.press = { [weak self] in
                guard let self, self.stillReads(raw, at: start) else { return NSSound.beep() }
                drawn.press()
            }
            element.setAccessibilityRole(drawn.role)
            element.setAccessibilityLabel(drawn.label)
            element.setAccessibilityValue(drawn.value)
            element.setAccessibilityIdentifier(drawn.identifier)
            element.setAccessibilityFrame(window.convertToScreen(convert(rect, to: nil)))
            element.setAccessibilityParent(self)
            found.append(element)
            return true
        }
        return found
    }

    /// Each task's drawn box on screen, a checkbox named by its words and
    /// valued by its state: the text view alone would read `- [/]`.
    func drawnTaskBoxes() -> [NSAccessibilityElement] {
        let text = string as NSString
        return drawnControls(boxElements) { fragment, start in
            guard let line = fragment as? MacMarkerFragment, let state = line.marker?.kind.task, let box = line.markerFrame else { return nil }
            let task = NoteLine.onPage(text.paragraphRange(for: NSRange(location: start, length: 0)), in: text)
            let words = task.item.map { text.substring(with: NSRange(location: NSMaxRange($0.marker), length: task.end - NSMaxRange($0.marker))) } ?? ""
            return DrawnControl(frame: box, role: .checkBox, label: "Task " + words, value: state.title) { [weak self] in self?.onToggleTask?(start) }
        }
    }

    /// Plays the box of the line at `start`, just clicked: it springs, and a tick draws itself.
    func turnBox(at start: Int) {
        boxTurn?.stop()
        boxTurn = MacTokens.reduceMotion ? nil : MacLineTurn(line: start, in: self, duration: TaskTick.duration) { $0.redrawBox(at: $1) }
    }

    private func redrawBox(at start: Int) {
        guard let manager = textLayoutManager, let place = manager.location(manager.documentRange.location, offsetBy: start),
              let fragment = manager.textLayoutFragment(for: place), let frame = (fragment as? MacMarkerFragment)?.markerFrame else { return }
        let page = fragment.layoutFragmentFrame.origin
        setNeedsDisplay(frame.offsetBy(dx: page.x + textContainerOrigin.x, dy: page.y + textContainerOrigin.y).insetBy(dx: -3, dy: -3))
    }

    /// The box's menu: the five states, the task's own ticked.
    func taskMenu(lineStart: Int) -> NSMenu? {
        guard onSetTask != nil, let storage = textStorage else { return nil }
        let text = storage.string as NSString
        let line = text.paragraphRange(for: NSRange(location: min(lineStart, text.length), length: 0))
        let raw = text.substring(with: line)
        guard let current = NoteLine.onPage(raw).item?.task else { return nil }
        let menu = NSMenu(title: "Task")
        // The box's states alone: no AutoFill or Writing Tools after them.
        menu.allowsContextMenuPlugIns = false
        menu.automaticallyInsertsWritingToolsItems = false
        for state in NoteMarks.TaskState.choices {
            let item = NSMenuItem(title: state.title, action: #selector(taskStateAction(_:)), keyEquivalent: "")
            item.target = self
            item.state = state == current ? .on : .off
            item.representedObject = TaskPick(line: line.location, raw: raw, state: state)
            menu.addItem(item)
        }
        return menu
    }

    /// Whether the line at `start` is still the one read before: a sync may
    /// have moved the lines while a menu was open or VoiceOver sat on a box.
    private func stillReads(_ line: String, at start: Int) -> Bool {
        let text = string as NSString
        return start < text.length && text.substring(with: text.paragraphRange(for: NSRange(location: start, length: 0))) == line
    }

    fileprivate final class TaskPick: NSObject {
        let line: Int, raw: String, state: NoteMarks.TaskState
        init(line: Int, raw: String, state: NoteMarks.TaskState) { self.line = line; self.raw = raw; self.state = state }
    }

    @objc private func taskStateAction(_ sender: NSMenuItem) {
        guard let pick = sender.representedObject as? TaskPick else { return }
        guard stillReads(pick.raw, at: pick.line) else { return NSSound.beep() }
        onSetTask?(pick.line, pick.state)
    }
}

/// Something a line draws that acts on a press: its place in the line's
/// fragment, and how VoiceOver names it.
struct DrawnControl {
    let frame: CGRect
    let role: NSAccessibility.Role
    let label: String
    var value: String?
    /// What UI tests find it by, when its name is not enough.
    var identifier: String?
    let press: @MainActor () -> Void
}

/// A drawn control VoiceOver can press.
class DrawnControlElement: NSAccessibilityElement {
    var press: (@MainActor () -> Void)?
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityPerformPress() -> Bool {
        guard let press else { return false }
        // Accessibility asks on the main thread.
        MainActor.assumeIsolated { press() }
        return true
    }
}

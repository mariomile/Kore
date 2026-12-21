import AppKit

/// A task's drawn box beyond its click: the right-click menu of its five
/// states (Obsidian's marks, `NoteMarks`) and a checkbox for VoiceOver and
/// UI tests, since the text alone would read `- [/]`.
extension MacNoteTextView {
    /// Each task's drawn box on screen, a checkbox named by its words and
    /// valued by its state, for VoiceOver and UI tests: it is drawn, so the
    /// text view alone would read `- [/]`.
    func drawnTaskBoxes() -> [NSAccessibilityElement] {
        guard let manager = textLayoutManager, let content = manager.textContentManager, let window, let storage = textStorage,
              let viewport = manager.textViewportLayoutController.viewportRange else { return [] }
        let text = storage.string as NSString
        var found: [NSAccessibilityElement] = []
        manager.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            guard fragment.rangeInElement.location.compare(viewport.endLocation) == .orderedAscending else { return false }
            guard let marker = fragment as? MacMarkerFragment, let state = marker.marker?.kind.task, let box = marker.markerFrame else { return true }
            let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            let line = MacMarkdownStyler.trimmingNewline(text.paragraphRange(for: NSRange(location: start, length: 0)), text)
            let words = ListItem.parse(text.substring(with: line)).map { String(text.substring(with: line).dropFirst($0.markerLength)) } ?? ""
            let rect = box.offsetBy(dx: fragment.layoutFragmentFrame.minX + textContainerOrigin.x, dy: fragment.layoutFragmentFrame.minY + textContainerOrigin.y)
            let element = NSAccessibilityElement()
            element.setAccessibilityRole(.checkBox)
            element.setAccessibilityLabel("Task " + words)
            element.setAccessibilityValue(state.title)
            element.setAccessibilityFrame(window.convertToScreen(convert(rect, to: nil)))
            element.setAccessibilityParent(self)
            found.append(element)
            return true
        }
        return found
    }

    /// The box's menu: the five states, the task's own ticked.
    func taskMenu(lineStart: Int) -> NSMenu? {
        guard onSetTask != nil, let storage = textStorage else { return nil }
        let text = storage.string as NSString
        let line = text.paragraphRange(for: NSRange(location: min(lineStart, text.length), length: 0))
        guard let current = ListItem.parse(text.substring(with: MacMarkdownStyler.trimmingNewline(line, text)))?.kind.task else { return nil }
        let menu = NSMenu(title: "Task")
        // The box's states alone: no AutoFill or Writing Tools after them.
        menu.allowsContextMenuPlugIns = false
        menu.automaticallyInsertsWritingToolsItems = false
        for state in NoteMarks.TaskState.allCases {
            let item = NSMenuItem(title: state.title, action: #selector(taskStateAction(_:)), keyEquivalent: "")
            item.target = self
            item.state = state == current ? .on : .off
            item.representedObject = TaskPick(line: lineStart, state: state)
            menu.addItem(item)
        }
        return menu
    }

    fileprivate final class TaskPick: NSObject {
        let line: Int, state: NoteMarks.TaskState
        init(line: Int, state: NoteMarks.TaskState) { self.line = line; self.state = state }
    }

    @objc private func taskStateAction(_ sender: NSMenuItem) {
        guard let pick = sender.representedObject as? TaskPick else { return }
        onSetTask?(pick.line, pick.state)
    }
}

import AppKit
import SwiftUI

/// Zoom into a block (Tauri's block-zoom-plugin, Plan 33 C1): the editor
/// shows only a heading's section, a list item with what is nested under
/// it, or a single line, with a breadcrumb back up. Which lines, and the
/// path above them, come from the shared `BlockZoomPath` (the iPhone's
/// zoom); the styler hides the rest. The Markdown is never touched.
extension EditorSession {
    /// The note's `# ` title line, the breadcrumb's first crumb.
    private func titleLine(_ text: NSString) -> NSRange? {
        guard styler.titleFromFirstHeading else { return nil }
        return MacMarkdownStyler.titleLine(text)
    }

    /// The page's name for the breadcrumb's first crumb: a day's date as
    /// its title reads (`Sun, December 20th, 2026`), else the file's name.
    private var pageName: String {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return TaskDates.iso.date(from: stem).map { DatePrefs.dayLabel($0) } ?? stem
    }

    /// ⌘⇧. zooms into the caret's block; ⌘⇧, steps out one level.
    func zoom(in into: Bool) {
        guard let view = textView else { return }
        let text = view.string as NSString
        if into {
            let caret = view.selectedRange().location
            // The title heads the whole note: zooming into it shows the note.
            if let title = titleLine(text), NSLocationInRange(caret, title) || caret == NSMaxRange(title) - 1 { return }
            guard let range = BlockZoomPath.zoomRange(in: text, at: caret), range != styler.zoom else { return }
            zoom(into: range)
        } else {
            guard let zoomed = styler.zoom else { return }
            let path = BlockZoomPath.crumbs(in: text, above: zoomed.location, titleLine: titleLine(text))
            zoom(into: path.last?.range)
        }
    }

    /// Shows only `range` (nil: the whole note again), with its breadcrumb.
    /// `focus` puts the keyboard in the note; Find keeps it in its field.
    func zoom(into range: NSRange?, focus: Bool = true) {
        guard let view = textView, let storage = view.textStorage else { return }
        let clip = view.enclosingScrollView?.contentView
        if range != nil, styler.zoom == nil {
            beforeZoom = clip.map { BeforeZoom(place: view.readingPlace, scroll: $0.bounds.minY) }
        }
        let left = styler.zoom, back = range == nil ? beforeZoom : nil
        let line = back?.place.flatMap { view.offset(of: $0, writtenIn: left) }
        if range == nil { beforeZoom = nil }
        view.heldPlace = nil
        // The page changes under the eye: a short fade, never a slide of the text.
        if !MacTokens.reduceMotion, let layer = view.enclosingScrollView?.layer {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.15
            layer.add(fade, forKey: "zoom")
        }
        styler.setZoom(range, in: storage)
        // What is about to be shown can't wait for its slice: until it comes
        // the lines there are still hidden, and the page too short to go back.
        styler.styleTail(through: (range?.location ?? line ?? 0) + MacMarkdownStyler.firstChars)
        MainActor.assumeIsolated { find?.noteChanged() }
        view.zoomBar = range.map { breadcrumb(above: $0, in: storage.string as NSString) }
        let selection = view.selectedRange()
        if let range, !NSLocationInRange(selection.location, range) {
            let line = (storage.string as NSString).lineRange(for: NSRange(location: range.location, length: 0))
            view.setSelectedRange(NSRange(location: NSMaxRange(MacMarkdownStyler.trimmingNewline(line, storage.string as NSString)), length: 0))
        } else if selection.length == 0 || styler.pages.contains(where: { NSIntersectionRange($0.card, selection).length > 0 }) {
            // Stepping out of a page closes it: the caret stands past its card,
            // and words selected in it are let go, out of sight as they are.
            placeCaret(NSMaxRange(selection))
        }
        view.placeEmbedsSoon()
        if let place = back?.place, let line {
            view.goBack(to: place, at: line)
        } else if let clip, let scroll = range == nil ? back?.scroll : 0 {
            // First as tall as the text, or the scroll is cut short.
            view.sizeToFit()
            clip.setBoundsOrigin(NSPoint(x: 0, y: scroll))
            view.enclosingScrollView?.reflectScrolledClipView(clip)
        }
        if focus { view.window?.makeFirstResponder(view) }
        let when = range == nil ? "out" : "in"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak view] in view?.probeArrow(when) }
    }

    private func breadcrumb(above range: NSRange, in text: NSString) -> NSView {
        let crumbs = BlockZoomPath.crumbs(in: text, above: range.location, titleLine: titleLine(text))
        var labels = crumbs.map(\.label)
        // A note with no `# ` title (a day) is named by its page: the day, or the file.
        if titleLine(text) == nil, !labels.isEmpty { labels[0] = pageName }
        let bar = ColumnHost(rootView: ZoomBreadcrumb(labels: labels) { [weak self] index in
            // Edits inside the zoom move the sections after it: read the crumb afresh.
            guard let self, let view = self.textView, let zoomed = self.styler.zoom else { return }
            let now = view.string as NSString
            let fresh = BlockZoomPath.crumbs(in: now, above: zoomed.location, titleLine: self.titleLine(now))
            self.zoom(into: index < fresh.count ? fresh[index].range : nil)
        })
        bar.sizingOptions = [.intrinsicContentSize]
        bar.onResize = { [weak self] in self?.textView?.layoutColumn() }
        return bar
    }

    /// Where a selection may go while zoomed: inside the block, its last
    /// line's end included (select-all selects the zoomed text only).
    func clampToZoom(_ range: NSRange) -> NSRange {
        guard let zoom = styler.zoom, let view = textView else { return range }
        let text = view.string as NSString
        let last = NSMaxRange(zoom) > zoom.location && NSMaxRange(zoom) <= text.length && text.character(at: NSMaxRange(zoom) - 1) == 10 ? NSMaxRange(zoom) - 1 : NSMaxRange(zoom)
        let start = min(max(range.location, zoom.location), last)
        let end = min(max(NSMaxRange(range), start), last)
        return NSRange(location: start, length: end - start)
    }

    /// An edit may change only the zoomed lines: a Backspace at its first
    /// character would join it to the hidden line above.
    func editStaysInZoom(_ range: NSRange) -> Bool {
        guard let zoom = styler.zoom else { return true }
        return range.location >= zoom.location && NSMaxRange(range) <= NSMaxRange(zoom)
    }

    /// Runs a change of the whole text with the zoom set aside, then zooms
    /// back into the same block when its first line is still there.
    func keepingZoom(_ change: () -> Void) {
        guard let zoom = styler.zoom, let view = textView, let storage = view.textStorage else { return change() }
        let text = storage.string as NSString
        let root = text.substring(with: text.lineRange(for: NSRange(location: zoom.location, length: 0)))
        styler.setZoom(nil, in: storage)
        change()
        let now = storage.string as NSString
        let found = now.range(of: root)
        if found.location != NSNotFound, let range = BlockZoomPath.zoomRange(in: now, at: found.location) {
            styler.setZoom(range, in: storage)
            view.zoomBar = breadcrumb(above: range, in: now)
        } else {
            view.zoomBar = nil
            beforeZoom = nil
        }
    }
}

/// Where a note was before a zoom: the line being read, or near its top, where
/// none is held, how far it was scrolled.
struct BeforeZoom {
    let place: ReadingPlace?
    let scroll: CGFloat
}

/// The way back up from a zoom (block-zoom.css `.kore-zoom-breadcrumb`): the
/// note, then the sections and items above the block, on one line. When the
/// path does not fit, the middle crumbs fold into "…", which opens them.
struct ZoomBreadcrumb: View {
    let labels: [String]
    let jump: (Int) -> Void
    @State private var expanded = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(Array(labels.indices))
            if labels.count >= 4 && !expanded {
                row([0, -1] + Array(labels.indices.suffix(2)))
            }
        }
        .padding(.leading, -MacTokens.space2)
        .padding(.bottom, MacTokens.space1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// `-1` stands for the folded middle.
    private func row(_ shown: [Int]) -> some View {
        HStack(spacing: 2) {
            ForEach(Array(shown.enumerated()), id: \.offset) { position, index in
                if position > 0 {
                    Text("\u{203A}").font(MacTokens.font(MacTokens.textXs)).foregroundStyle(MacTokens.textMuted).accessibilityHidden(true)
                }
                if index < 0 {
                    ZoomCrumb(label: "…", help: labels.dropFirst().dropLast(2).joined(separator: " \u{203A} ")) { expanded = true }
                } else {
                    ZoomCrumb(label: labels[index], help: labels[index]) { jump(index) }
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct ZoomCrumb: View {
    let label: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(MacTokens.font(MacTokens.textXs))
                .foregroundStyle(hovering ? MacTokens.text : MacTokens.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, MacTokens.space2)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous)
                    .fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
                .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous))
        }
        .buttonStyle(.korePlain)
        .help(help)
        .onPointer { hovering = $0 }
        .accessibilityIdentifier("zoom.crumb")
    }
}

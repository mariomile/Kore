import SwiftUI

/// The note's headings as dashes along the pane's right edge, centred on
/// it (Tauri's note-outline rail, Notion style): one dash per heading,
/// shorter the deeper it sits, the section being read darker. Pointing at
/// them opens the card of every heading beside them, the current one in
/// bold; a click scrolls the note to one. Read off the main thread, so a
/// long note opens at once. A note without sections keeps its margin clean.
struct NoteOutline: View {
    let path: String
    let text: String
    let title: String?
    let handle: EditorHandle
    @State private var headings: [NoteHeading] = []
    @State private var open = false
    /// The section being read: the last heading above the view's top third.
    @State private var current = 0

    var body: some View {
        Group {
            if !headings.isEmpty {
                ZStack(alignment: .trailing) {
                    dashList.opacity(open ? 0 : 1)
                    if open {
                        card.transition(MacTokens.reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 4)))
                    }
                }
                .onPointer { hovering in withAnimation(MacTokens.snappy) { open = hovering } }
            }
        }
        .task(id: text) {
            // Typing changes the text each key: read it once the keys pause.
            if !headings.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            let text = text, title = title
            let found = await Task.detached(priority: .userInitiated) {
                NoteHeading.all(in: text).filter { !($0.level == 1 && $0.text == title) }
            }.value
            guard !Task.isCancelled, found != headings else { return }
            shallowest = found.lazy.map(\.level).min() ?? 1
            headings = found
        }
        .onChange(of: headings) { follow() }
        // A kept page leaves the window and comes back with the same headings.
        .onAppear { follow() }
        .onDisappear { handle.session?.textView?.onReadingOffset = nil }
        .onChange(of: path) { open = false }
    }

    /// Only a rail with two or more sections needs a TextKit position while
    /// scrolling. Two panes on the same note follow their own editor.
    private func follow() {
        let sections = headings, selection = $current
        guard sections.count > 1 else {
            handle.session?.textView?.onReadingOffset = nil
            current = 0
            return
        }
        handle.session?.textView?.onReadingOffset = { offset in
            let now = NoteHeading.reading(sections, at: offset)
            if now != selection.wrappedValue { selection.wrappedValue = now }
        }
    }

    @State private var shallowest = 1
    private func depth(_ heading: NoteHeading) -> Int { min(heading.level - shallowest, 3) }

    private var dashList: some View {
        VStack(alignment: .trailing, spacing: 7) {
            // As many dashes as fit the rail's height; the card lists them all.
            ForEach(Array(headings.prefix(Self.dashesThatFit).enumerated()), id: \.element.location) { index, heading in
                Capsule()
                    .fill(index == current ? MacTokens.textMuted : MacTokens.borderStrong)
                    .frame(width: 20 - CGFloat(depth(heading)) * 4, height: 2)
            }
        }
        .padding(.vertical, MacTokens.space3)
        .padding(.horizontal, MacTokens.space2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Note outline, \(headings.count) headings")
        .accessibilityAddTraits(.isButton)
    }

    /// Tauri's 60vh: the rail and its card never run off a short window.
    private static var maxHeight: CGFloat { max(160, (NSScreen.main?.visibleFrame.height ?? 900) * 0.6) }
    /// A dash and its gap are 9 points: the rail stays inside that height.
    private static var dashesThatFit: Int { max(1, Int((maxHeight - 2 * MacTokens.space3) / 9)) }

    private var card: some View {
        ScrollViewReader { proxy in
            PageScroll {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(headings.enumerated()), id: \.element.location) { index, heading in
                        OutlineRow(heading: heading, depth: depth(heading), current: index == current) {
                            NotificationCenter.default.post(name: .koreRevealOffset, object: path, userInfo: ["offset": heading.location])
                            withAnimation(MacTokens.snappy) { open = false }
                        }
                        .id(heading.location)
                    }
                }
                .padding(MacTokens.space1 + 2)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .onAppear { if headings.indices.contains(current) { proxy.scrollTo(headings[current].location, anchor: .center) } }
        }
        .panelWidth(224)
        .frame(maxHeight: Self.maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).fill(MacTokens.surface))
        .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous).strokeBorder(MacTokens.border).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
    }
}

private struct OutlineRow: View {
    let heading: NoteHeading
    let depth: Int
    let current: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(heading.name)
                .font(MacTokens.font(MacTokens.textXs, current ? .semibold : .regular))
                .foregroundStyle(current ? MacTokens.text : MacTokens.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, MacTokens.space2 + CGFloat(depth) * MacTokens.space3)
                .padding(.trailing, MacTokens.space2)
                .frame(minHeight: MacTokens.rowSingle)
                .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                    .fill(hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

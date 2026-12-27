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
    @State private var headings: [Heading] = []
    @State private var open = false
    /// The section being read: the last heading above the view's top third.
    @State private var current = 0

    var body: some View {
        Group {
            if !headings.isEmpty {
                ZStack(alignment: .trailing) {
                    dashList.opacity(open ? 0 : 1)
                    if open {
                        card.transition(.opacity.combined(with: .offset(x: 4)))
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
                Self.headings(text).filter { !($0.level == 1 && $0.title == title) }
            }.value
            guard !Task.isCancelled, found != headings else { return }
            shallowest = found.lazy.map(\.level).min() ?? 1
            headings = found
        }
        .onReceive(NotificationCenter.default.publisher(for: .koreReadingOffset)) { note in
            // By value: a bridged path is a new object each time it is posted.
            guard note.object as? String == path, let offset = note.userInfo?["offset"] as? Int else { return }
            let now = Self.current(in: headings, reading: offset)
            if now != current { current = now }
        }
        .onChange(of: path) { open = false }
    }

    @State private var shallowest = 1
    private func depth(_ heading: Heading) -> Int { min(heading.level - shallowest, 3) }

    private var dashList: some View {
        VStack(alignment: .trailing, spacing: 7) {
            // As many dashes as fit the rail's height; the card lists them all.
            ForEach(Array(headings.prefix(Self.dashesThatFit).enumerated()), id: \.element.offset) { index, heading in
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
                    ForEach(Array(headings.enumerated()), id: \.element.offset) { index, heading in
                        OutlineRow(heading: heading, depth: depth(heading), current: index == current) {
                            NotificationCenter.default.post(name: .koreRevealOffset, object: path, userInfo: ["offset": heading.offset])
                            withAnimation(MacTokens.snappy) { open = false }
                        }
                        .id(heading.offset)
                    }
                }
                .padding(MacTokens.space1 + 2)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .onAppear { if headings.indices.contains(current) { proxy.scrollTo(headings[current].offset, anchor: .center) } }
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
    let heading: NoteOutline.Heading
    let depth: Int
    let current: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(heading.title.isEmpty ? "Untitled heading" : heading.title)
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

extension NoteOutline {
    struct Heading: Hashable, Sendable {
        let level: Int
        let title: String
        /// Where its line starts, in UTF-16 (the editor's units).
        let offset: Int
    }

    /// The note's headings, fences skipped.
    nonisolated static func headings(_ text: String) -> [Heading] {
        var inFence = false
        var out: [Heading] = []
        var offset = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            defer { offset += line.utf16.count + 1 }
            if line.hasPrefix("```") { inFence.toggle(); continue }
            guard !inFence, line.hasPrefix("#"), let level = MacMarkdownStyler.headingLevel(String(line)) else { continue }
            // As a reader sees it: no `[[ ]]`, link syntax, marks or block id.
            let words = String(line.dropFirst(level + 1)).replacingOccurrences(of: #"\s+\^[A-Za-z0-9-]+\s*$"#, with: "", options: .regularExpression)
            out.append(Heading(level: level, title: EmbedSyntax.plain(words), offset: offset))
        }
        return out
    }

    /// The section being read at `reading` (a character offset at the view's
    /// top third): the last heading at or above it, the first otherwise.
    nonisolated static func current(in headings: [Heading], reading: Int) -> Int {
        var low = 0, high = headings.count - 1, found = 0
        while low <= high {
            let middle = (low + high) / 2
            if headings[middle].offset <= reading { found = middle; low = middle + 1 } else { high = middle - 1 }
        }
        return found
    }
}

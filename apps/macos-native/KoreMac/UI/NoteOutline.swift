import SwiftUI

/// The open note's headings as dashes in the page's right margin (Tauri's
/// note-outline rail, Notion style): one dash per heading, shorter the
/// deeper it sits. Pointing at them opens a card of the headings beside
/// them; a click scrolls the note to one. Read off the main thread, so a
/// long note opens at once. Nothing shows under two headings.
struct NoteOutline: View {
    let path: String
    let text: String
    let title: String?
    @State private var headings: [Heading] = []
    @State private var open = false
    /// A long book's hundreds of headings: the first dashes, every heading in the card.
    private static let dashes = 24

    var body: some View {
        Group {
            if headings.count >= 2 {
                HStack(alignment: .top, spacing: MacTokens.space2) {
                    if open {
                        card.transition(.opacity.combined(with: .offset(x: 4)))
                    }
                    dashList
                }
                .onHover { hovering in withAnimation(MacTokens.snappy) { open = hovering } }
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
            if found != headings { headings = found }
        }
        .onChange(of: path) { open = false }
    }

    private var shallowest: Int { headings.map(\.level).min() ?? 1 }

    private var dashList: some View {
        VStack(alignment: .trailing, spacing: 7) {
            ForEach(headings.prefix(Self.dashes), id: \.offset) { heading in
                Capsule()
                    .fill(open ? MacTokens.textSecondary : MacTokens.textMuted.opacity(0.7))
                    .frame(width: max(6, 16 - CGFloat(min(heading.level - shallowest, 3)) * 4), height: 2)
            }
        }
        .padding(.vertical, MacTokens.space2)
        .padding(.horizontal, MacTokens.space1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Outline, \(headings.count) headings")
    }

    private var card: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(headings, id: \.offset) { heading in
                    OutlineRow(heading: heading, depth: min(heading.level - shallowest, 3), top: heading.level == shallowest) {
                        NotificationCenter.default.post(name: .koreRevealOffset, object: path, userInfo: ["offset": heading.offset])
                    }
                }
            }
            .padding(MacTokens.space1)
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 240)
        .frame(maxHeight: 360)
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).fill(MacTokens.surface))
        .overlay(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous).strokeBorder(MacTokens.border).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
    }
}

private struct OutlineRow: View {
    let heading: NoteOutline.Heading
    let depth: Int
    let top: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(heading.title.isEmpty ? "Untitled heading" : heading.title)
                .font(MacTokens.font(MacTokens.textXs, top ? .medium : .regular))
                .foregroundStyle(top ? MacTokens.text : MacTokens.textSecondary)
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
        .onHover { hovering = $0 }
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
            out.append(Heading(level: level, title: String(line.dropFirst(level + 1)), offset: offset))
        }
        return out
    }
}

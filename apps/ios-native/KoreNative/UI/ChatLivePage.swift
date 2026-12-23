import SwiftUI

// A live page in the iPhone's chat (mock pagine-chat-azioni-2026-12-22): its
// card, the line of a correction with its Undo, and the page being asked about.

/// The page a reply made: its name, what it says now and its first rows
/// small. A tap opens it.
struct ChatPageCard: View {
    let path: String
    let open: (String) -> Void
    @Environment(VaultStore.self) private var store
    @State private var card: LivePageCard?

    private var entry: LivePageEntry { card?.entry ?? store.pages.pinned(path) }

    var body: some View {
        Button { open(path) } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: entry.symbol, size: 18).foregroundStyle(Color(token: Tokens.textSecondary))
                    Text(entry.name).font(.kore(.control, .semibold)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                    Spacer(minLength: Tokens.space2)
                    if card?.isGone != true { KoreIcon(name: "ChevronRight", size: 16).foregroundStyle(Color(token: Tokens.textMuted)) }
                }
                // Its line is kept while it is read, so the chat never jumps.
                Text(card?.says ?? " ").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(1)
                if let rows = card?.rows, !rows.isEmpty {
                    VStack(spacing: Tokens.space1) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in ChatPageRow(row: row) }
                    }
                    .padding(.top, 10)
                }
            }
            .padding(.horizontal, Tokens.cardPadding)
            .padding(.vertical, Tokens.space3)
            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(card?.isGone == true)
        .reading($card, of: path, in: store)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([entry.name, card?.says].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("chat-page")
    }
}

/// One row of the page: what there was over time as small bars, and the
/// silence they end with as an accent line.
private struct ChatPageRow: View {
    let row: LivePageSummary.Row
    @ScaledMetric(relativeTo: .footnote) private var titleWidth: CGFloat = 104

    var body: some View {
        HStack(alignment: .bottom, spacing: Tokens.space3) {
            Text(row.title).foregroundStyle(Color(token: Tokens.text))
                .frame(width: row.bars == nil ? nil : titleWidth, alignment: .leading)
            if let bars = row.bars, !bars.isEmpty {
                chart(bars).frame(height: 16).padding(.bottom, 3)
            } else {
                Spacer(minLength: 0)
                if let detail = row.detail { Text(detail).foregroundStyle(Color(token: Tokens.textSecondary)) }
            }
        }
        .font(.kore(.meta))
        .lineLimit(1)
        .frame(minHeight: 20)
    }

    private func chart(_ bars: [Double]) -> some View {
        let tallest = CGFloat(bars.max() ?? 0), quiet = bars.reversed().prefix(while: { $0 == 0 }).count
        return Canvas { space, size in
            let gap: CGFloat = 1.5, line: CGFloat = 2.5, step = (size.width + gap) / CGFloat(bars.count)
            func fill(_ x: CGFloat, _ width: CGFloat, _ height: CGFloat, _ ink: Color) {
                let box = CGRect(x: x, y: size.height - height, width: width, height: height)
                space.fill(Path(roundedRect: box, cornerRadius: min(gap, height / 2)), with: .color(ink))
            }
            for (index, bar) in bars.dropLast(quiet).enumerated() {
                fill(CGFloat(index) * step, max(1, step - gap), tallest > 0 ? max(1, CGFloat(bar) / tallest * size.height) : 1, Color(token: Tokens.textMuted).opacity(0.6))
            }
            let start = CGFloat(bars.count - quiet) * step
            if quiet > 0 { fill(start, size.width - start, line, Color(token: Tokens.accent)) }
        }
    }
}

/// Where the card will be, while the model writes the page.
struct ChatPageCardComing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            Text("Making the live page").font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.textSecondary))
            VStack(alignment: .leading, spacing: 9) {
                ForEach([0.46, 0.88, 0.74], id: \.self) { share in
                    Capsule().fill(Color(token: Tokens.surfaceActive)).frame(height: 10)
                        .scaleEffect(x: share, anchor: .leading)
                }
            }
            .phaseAnimator(reduceMotion ? [1] : [1, 0.45]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.8) }
        }
        .padding(.horizontal, Tokens.cardPadding)
        .padding(.vertical, Tokens.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat-page-coming")
    }
}

/// "Changed Quiet projects", with Undo while it is the last one standing.
struct ChatPageStep: View {
    let line: ToolActivity
    let undo: (() -> Void)?

    var body: some View {
        HStack(spacing: Tokens.space2) {
            KoreIcon(name: line.icon, size: 14).foregroundStyle(Color(token: Tokens.textMuted))
            words.font(.kore(.secondary)).lineLimit(1)
            Spacer(minLength: Tokens.space2)
            if line.undone == true {
                Text("Undone").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted))
            } else if let undo {
                Button(action: undo) {
                    HStack(spacing: 5) {
                        KoreIcon(name: "Undo", size: 16)
                        Text("Undo").font(.kore(.secondary, .medium))
                    }
                    .foregroundStyle(Color(token: Tokens.accent))
                    .frame(minHeight: KoreLayout.target)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .padding(.vertical, -Tokens.space2)
                .accessibilityIdentifier("chat-page-undo")
            }
        }
        .foregroundStyle(Color(token: Tokens.textSecondary))
        .frame(minHeight: 28)
    }

    private var words: Text {
        guard let name = line.changedPage else { return Text(line.summary) }
        return Text("Changed \(Text(name).fontWeight(.medium).foregroundStyle(Color(token: Tokens.text)))")
    }
}

/// The page "Ask to change it" came from, over the field.
struct ChatPageChip: View {
    let page: LivePageEntry

    var body: some View {
        HStack(spacing: 7) {
            KoreIcon(name: page.symbol, size: 16).foregroundStyle(Color(token: Tokens.textSecondary))
            Text(page.name).font(.kore(.secondary, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
        }
        .padding(.leading, 10)
        .padding(.trailing, Tokens.space3)
        .frame(minHeight: 32)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat-page-chip")
    }
}

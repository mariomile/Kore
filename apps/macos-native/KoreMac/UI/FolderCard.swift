import SwiftUI

/// A subfolder as a folder (Tauri's all-notes/folder-card.tsx): a back panel
/// with its tab, the folder's newest notes peeking out of it as a deck of
/// sheets (the newest in front with its title and first lines), and the
/// pocket in front with what the folder holds, its name and when it last
/// changed. A click opens the subfolder; hovering lifts the deck.
struct FolderCard: View {
    let folder: String
    /// Every note in the folder and below it.
    let notes: [NoteSummary]
    let subfolders: Int
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    static let height: CGFloat = 184
    /// The deck by depth, front first (SHEET_BY_DEPTH): narrower, fainter,
    /// lower, lifting less on hover.
    private static let inset: [CGFloat] = [0, 14, 28]
    private static let fade: [Double] = [1, 0.85, 0.6]
    private static let drop: [CGFloat] = [14, 7, 0]
    private static let lift: [CGFloat] = [10, 8, 6]

    private var newest: [NoteSummary] { Array(notes.sorted { $0.modified > $1.modified }.prefix(3)) }

    private var countLabel: String {
        let n = notes.count
        let notesLabel = n == 1 ? "1 note" : "\(n) notes"
        return subfolders == 0 ? notesLabel : "\(subfolders) \(subfolders == 1 ? "folder" : "folders") · \(notesLabel)"
    }

    var body: some View {
        let sheets = newest
        Button { session.go(.folder(folder)) } label: {
            ZStack(alignment: .top) {
                back
                // The deck: the newest in front, the ones behind narrower and fainter.
                ZStack(alignment: .top) {
                    ForEach(Array(sheets.enumerated().reversed()), id: \.element.path) { depth, note in
                        Sheet(note: depth == 0 ? note : nil)
                            .padding(.horizontal, Self.inset[depth])
                            .opacity(Self.fade[depth])
                            .offset(y: Self.drop[depth] - (hovering ? Self.lift[depth] : 0))
                    }
                }
                .padding(.horizontal, MacTokens.space4)
                .padding(.top, 28)
                pocket
            }
            .frame(height: Self.height)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(KorePress(scale: 0.985))
        .onHover { hovering = $0 }
        .animation(MacTokens.snappy, value: hovering)
        .accessibilityLabel("\((folder as NSString).lastPathComponent), \(countLabel)")
        .contextMenu {
            Button("Open in New Tab") { session.newTab(.folder(folder)) }
            Button("Open to the Right") { session.openToTheRight(.folder(folder)) }
        }
    }

    /// The back panel and its tab, the curve where the tab meets it.
    private var back: some View {
        FolderBackShape()
            .fill(MacTokens.folderBack)
    }

    private var pocket: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(countLabel)
                .font(MacTokens.font(MacTokens.text2xs))
                .monospacedDigit()
                .foregroundStyle(MacTokens.textMuted)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text((folder as NSString).lastPathComponent)
                    .font(MacTokens.font(MacTokens.textSm, .semibold))
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let last = newest.first?.modified {
                    Text(RelativeDay.recency(last))
                        .font(MacTokens.font(MacTokens.text2xs))
                        .monospacedDigit()
                        .foregroundStyle(MacTokens.textSecondary)
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, MacTokens.space4)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: 70, alignment: .bottomLeading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            shape.fill(MacTokens.folderFront)
                .shadow(color: .black.opacity(0.18), radius: 9, y: -6)
                // The pocket's lit top edge.
                .overlay(shape.strokeBorder(LinearGradient(colors: [MacTokens.surface.opacity(0.9), .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.12)), lineWidth: 1).allowsHitTesting(false))
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    /// One sheet of the deck; only the front one carries its note.
    private struct Sheet: View {
        let note: NoteSummary?

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                if let note {
                    Text(note.displayTitle)
                        .font(MacTokens.font(MacTokens.text2xs, .semibold))
                        .foregroundStyle(MacTokens.text)
                        .lineLimit(1)
                    if !note.preview.isEmpty {
                        Text(note.preview)
                            .font(MacTokens.font(MacTokens.text2xs))
                            .foregroundStyle(MacTokens.textSecondary)
                            .lineLimit(2)
                    }
                }
            }
            .padding(.horizontal, MacTokens.space3)
            .padding(.top, 10)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: 88, alignment: .top)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(MacTokens.folderPaper)
                .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1))
        }
    }
}

/// The folder's back: a rounded panel 14 pt down, its tab over the left
/// two fifths, joined to the panel by a concave curve.
private struct FolderBackShape: Shape {
    func path(in rect: CGRect) -> Path {
        let top: CGFloat = 14, tabTop: CGFloat = 2, r: CGFloat = 16, tabR: CGFloat = 11
        let tabEnd = rect.minX + rect.width * 0.4
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY - r))
        p.addLine(to: CGPoint(x: rect.minX, y: tabTop + tabR))
        p.addQuadCurve(to: CGPoint(x: rect.minX + tabR, y: tabTop), control: CGPoint(x: rect.minX, y: tabTop))
        p.addLine(to: CGPoint(x: tabEnd - 12, y: tabTop))
        // The tab's edge runs down into the panel in one soft S.
        p.addCurve(to: CGPoint(x: tabEnd + 10, y: top), control1: CGPoint(x: tabEnd - 2, y: tabTop), control2: CGPoint(x: tabEnd, y: top))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: top))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: top + r), control: CGPoint(x: rect.maxX, y: top))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

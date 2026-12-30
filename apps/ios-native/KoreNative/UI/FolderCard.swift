import SwiftUI

/// A subfolder as a folder (Tauri #938, folder-card.tsx, the phone's compact
/// card): a back panel with its tab, the folder's newest notes peeking out as
/// a deck of sheets (the newest in front, its picture or its title and first
/// line), and the pocket in front with what it holds and its name.
struct FolderCard: View {
    let folder: FolderPeek
    let open: () -> Void

    /// The deck by depth, front first: inset from the sides, top, opacity.
    private static let sheets: [(inset: CGFloat, top: CGFloat, opacity: Double)] = [(0, 14, 1), (0.07, 7, 0.85), (0.14, 0, 0.6)]

    var body: some View {
        Button(action: open) {
            ZStack(alignment: .top) {
                back
                deck
                pocket
            }
            .frame(height: 148)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\((folder.path as NSString).lastPathComponent), \(folder.countLabel)")
        .accessibilityAddTraits(.isButton)
    }

    /// The folder's back panel and its tab.
    private var back: some View {
        GeometryReader { geo in
            let fill = Color(token: Tokens.folderBack)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(fill)
                    .padding(.top, 14)
                UnevenRoundedRectangle(topLeadingRadius: 11, topTrailingRadius: 11, style: .continuous)
                    .fill(fill)
                    .frame(width: geo.size.width * 0.4, height: 24)
                    .offset(y: 2)
            }
        }
    }

    private var deck: some View {
        GeometryReader { geo in
            let sheets = Array(folder.newest.prefix(Self.sheets.count).enumerated()).reversed()
            ZStack(alignment: .top) {
                ForEach(Array(sheets), id: \.element.path) { depth, note in
                    let look = Self.sheets[depth]
                    Group {
                        if depth == 0 { face(note) } else { Color.clear }
                    }
                    .frame(width: geo.size.width * (1 - 2 * look.inset), height: 76, alignment: .topLeading)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(token: Tokens.folderPaper)).shadow(color: .black.opacity(0.06), radius: 1.5, y: 1))
                    .opacity(look.opacity)
                    .offset(y: look.top)
                }
            }
            .frame(width: geo.size.width)
        }
        .padding(.horizontal, 14)
        .padding(.top, 26)
        .accessibilityHidden(true)
    }

    /// The newest note: its picture over the whole sheet, else its first words.
    private func face(_ note: NoteSummary) -> some View {
        NoteLookReader(note: note) { look in
            if let picture = look?.picture {
                CardPicture(file: picture.file)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.displayTitle)
                        .font(.inter(12, .semibold))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                    if !note.preview.isEmpty {
                        Text(note.preview)
                            .font(.inter(12))
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    /// The pocket in front: what the folder holds, then its name.
    private var pocket: some View {
        VStack(alignment: .leading, spacing: 2) {
            Spacer(minLength: 0)
            Text(folder.countLabel)
                .font(.inter(12))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .monospacedDigit()
                .lineLimit(1)
            Text((folder.path as NSString).lastPathComponent)
                .font(.inter(14, .semibold))
                .foregroundStyle(Color(token: Tokens.text))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .frame(height: 58)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(token: Tokens.folderFront))
                .decoration(alignment: .top) {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color(token: Tokens.folderPocketEdge), lineWidth: 1)
                        .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.08)))
                }
                .shadow(color: .black.opacity(0.2), radius: 9, y: -4)
        )
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

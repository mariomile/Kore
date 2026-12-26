import SwiftUI

/// A file in the grid, by what is in it. A picture's name is in the menu a
/// long press opens.
struct FileCard: View {
    let file: VaultFile
    let open: () -> Void

    var body: some View {
        let day = file.modified.koreShort
        FileLookReader(file: file) { card, look in
            Button(action: open) {
                FileCardContent(file: file, card: card, look: look, day: day).modifier(CardSurface())
            }
            .buttonStyle(RowPressStyle())
            .contextMenu {
                Section("\(file.name)\n\(day)") {
                    Button(action: open) { MenuLabel("Open", icon: "ArrowRight") }
                    ShareLink(item: card.url) { MenuLabel("Send a copy…", icon: "Share") }
                }
            }
            .accessibilityLabel("\(file.kindName), \(file.title), \(day)")
            .accessibilityIdentifier("file.card")
        }
    }
}

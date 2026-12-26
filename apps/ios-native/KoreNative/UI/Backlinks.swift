import SwiftUI

/// "Linked from": every note that links to this one, with the sentence that
/// links it. The heart of a knowledge base: you find what a note means by
/// where it is mentioned. A sheet on glass, half height, pull for more.
struct BacklinksSheet: View {
    let note: NoteSummary
    let links: [Backlink]
    let open: (NoteSummary) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(links) { link in
                        Button {
                            dismiss()
                            open(link.note)
                        } label: {
                            VStack(alignment: .leading, spacing: Tokens.space1) {
                                Text(link.note.displayTitle)
                                    .font(.inter(16, .semibold))
                                    .foregroundStyle(Color(token: Tokens.text))
                                    .lineLimit(1)
                                if let quote = link.quotes.first {
                                    Text(quote.text)
                                        .font(.kore(.control))
                                        .foregroundStyle(Color(token: Tokens.textSecondary))
                                        .lineLimit(3)
                                }
                                Text(link.note.modified.formatted(.relative(presentation: .named)))
                                    .font(.inter(12, .medium))
                                    .foregroundStyle(Color(token: Tokens.textMuted))
                            }
                            .frame(maxWidth: .infinity, minHeight: Tokens.rowMinHeight, alignment: .leading)
                            .padding(.horizontal, Tokens.rowPadding)
                            .padding(.vertical, Tokens.space3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                        .listRowInsets(EdgeInsets(top: 0, leading: Tokens.cardInset, bottom: 0, trailing: Tokens.cardInset))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color(token: Tokens.surface))
                    }
                } header: {
                    SectionTitle(text: links.count == 1 ? "1 note links here" : "\(links.count) notes link here")
                }
            }
            .koreList()
            .overlay {
                if links.isEmpty {
                    EmptyState(title: "No links yet", icon: "Link", message: "Write [[\(note.title)]] in another note and it shows up here.")
                }
            }
            .navigationTitle("Linked from")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

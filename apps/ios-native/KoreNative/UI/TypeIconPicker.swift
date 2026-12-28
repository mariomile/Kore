import SwiftUI

/// A type's icon (Tauri's icon-picker-panel.tsx): the app's symbols with a
/// search, and Remove icon while one is set, an old emoji included. Values
/// are the `icon:` spelling, `icon:<name>`.
struct TypeIconPicker: View {
    let current: String?
    /// The logo the type carries by itself: picking it stores no icon.
    let logo: String?
    let pick: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    /// The symbols a search keeps: names holding the words, all when empty.
    static func symbols(matching query: String) -> [(name: String, hint: String)] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return TagSymbols.all.filter { needle.isEmpty || $0.name.contains(needle) }
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Tokens.space1), count: 6)

    var body: some View {
        NavigationStack {
            PageScroll {
                VStack(alignment: .leading, spacing: Tokens.space4) {
                    SearchPill(placeholder: "Search icons", text: $query)
                    if current != nil {
                        KoreCard {
                            KoreButtonRow(row: KoreRow(title: "Remove icon", tint: Tokens.destructive), role: .destructive) { choose(nil) }
                                .accessibilityIdentifier("type-icon-remove")
                        }
                    }
                    let shown = Self.symbols(matching: query)
                    LazyVGrid(columns: columns, spacing: Tokens.space1) {
                        ForEach(shown, id: \.name) { symbol in
                            let stored = "icon:" + symbol.name
                            cell(selected: stored == current ?? logo, label: symbol.name) { choose(stored == logo ? nil : stored) } content: {
                                KoreIcon(name: "Sym-" + symbol.name, size: 22)
                                    .foregroundStyle(Color(token: Tokens.textSecondary))
                            }
                        }
                    }
                    if shown.isEmpty {
                        Text("No icon matches.").font(.inter(14)).foregroundStyle(Color(token: Tokens.textMuted))
                    }
                }
                .padding(.horizontal, Tokens.space4)
                .padding(.bottom, Tokens.space6)
            }
            .scrollDismissesKeyboard(.interactively)
            .surfaceBackground()
            .navigationTitle("Icon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Close", image: "Close") }
                }
            }
        }
        .presentationDetents([.large])
        .accessibilityIdentifier("type-icon-picker")
    }

    private func choose(_ icon: String?) {
        Haptics.selection()
        pick(icon)
        dismiss()
    }

    private func cell<Content: View>(selected: Bool, label: String, action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) {
            content()
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(selected ? Color(token: Tokens.surfaceActive) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

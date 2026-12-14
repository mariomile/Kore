import SwiftUI

/// A type's icon (Tauri's icon-picker-panel.tsx): the app's symbols with a
/// search, a grid of suggested emoji, a field for any emoji, and Remove icon
/// while one is set. Values are the `icon:` spelling: an emoji, or `icon:<name>`.
struct TypeIconPicker: View {
    let current: String?
    let pick: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var typed = ""

    /// A short curated set; any other emoji comes through the field below.
    static let suggested = ["📁", "📚", "📖", "📝", "📌", "📅", "🗓️", "✅", "🎯", "🚀", "💡", "🔥", "⭐", "❤️", "🧠", "👤", "👥", "🏢",
                            "🤝", "💬", "📞", "✉️", "💰", "💳", "🛒", "🧾", "🔧", "⚙️", "🧪", "🔬", "🎨", "🎵", "🎬", "📷", "🌍", "✈️",
                            "🏠", "🍽️", "🏃", "🌱"]

    /// The symbols a search keeps: names holding the words, all when empty.
    static func symbols(matching query: String) -> [(name: String, hint: String)] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return TagSymbols.all.filter { needle.isEmpty || $0.name.contains(needle) }
    }

    /// The first emoji of what was typed, else nil: letters never become an
    /// icon mid-keystroke.
    static func firstEmoji(in text: String) -> String? {
        guard let first = text.trimmingCharacters(in: .whitespaces).first,
              let scalar = first.unicodeScalars.first, scalar.value > 0xFF, scalar.properties.isEmoji else { return nil }
        return String(first)
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Tokens.space1), count: 6)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.space4) {
                    SearchPill(placeholder: "Search icons", text: $query)
                    let shown = Self.symbols(matching: query)
                    LazyVGrid(columns: columns, spacing: Tokens.space1) {
                        ForEach(shown, id: \.name) { symbol in
                            let stored = "icon:" + symbol.name
                            cell(selected: stored == current, label: symbol.name) { choose(stored) } content: {
                                KoreIcon(name: "Sym-" + symbol.name, size: 22)
                                    .foregroundStyle(Color(token: Tokens.textSecondary))
                            }
                        }
                    }
                    if shown.isEmpty {
                        Text("No icon matches.").font(.inter(14)).foregroundStyle(Color(token: Tokens.textMuted))
                    }
                    SectionTitle(text: "Emoji")
                    LazyVGrid(columns: columns, spacing: Tokens.space1) {
                        ForEach(Self.suggested, id: \.self) { emoji in
                            cell(selected: emoji == current, label: emoji) { choose(emoji) } content: {
                                Text(emoji).font(.system(size: 24))
                            }
                        }
                    }
                    TextField("Or type any emoji", text: $typed)
                        .font(.inter(16))
                        .padding(.horizontal, Tokens.space4)
                        .frame(height: 48)
                        .background(Capsule().fill(Color(token: Tokens.surface)))
                        .accessibilityLabel("Any emoji")
                        .onChange(of: typed) { _, text in
                            if let emoji = Self.firstEmoji(in: text) { choose(emoji) }
                        }
                }
                .padding(.horizontal, Tokens.space4)
                .padding(.bottom, Tokens.space6)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(token: Tokens.surfaceApp))
            .navigationTitle("Icon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } }
                if current != nil {
                    ToolbarItem(placement: .topBarTrailing) { Button("Remove icon", role: .destructive) { choose(nil) } }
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

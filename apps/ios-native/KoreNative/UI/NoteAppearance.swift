import PhotosUI
import SwiftUI

/// The note's cover, drawn above everything else: the image cropped to a
/// band at `position` (`cover_y:`, 0 the top edge, 100 the bottom).
struct NoteCoverView: View {
    let source: String
    let position: Double
    let vault: Vault?
    @State private var image: UIImage?

    private static let height: CGFloat = 160

    var body: some View {
        Color(token: Tokens.surfaceHover)
            .frame(height: Self.height)
            .frame(maxWidth: .infinity)
            .overlay {
                GeometryReader { box in
                    if let image {
                        let scale = max(box.size.width / image.size.width, Self.height / image.size.height)
                        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: size.width, height: size.height)
                            .offset(x: (box.size.width - size.width) / 2, y: -(size.height - Self.height) * position / 100)
                            .transition(.opacity)
                    }
                }
            }
            .clipped()
            .animation(.smooth, value: image == nil)
            .accessibilityHidden(true)
            .task(id: source) { image = await Self.load(source, vault: vault) }
    }

    private static func load(_ source: String, vault: Vault?) async -> UIImage? {
        if source.lowercased().hasPrefix("http"), let url = URL(string: source) {
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
            return UIImage(data: data)
        }
        guard let file = vault?.coverFile(source) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            // Covers are photos: decode them at the size the screen draws.
            UIImage(contentsOfFile: file.path)?.preparingThumbnail(of: CGSize(width: 1200, height: 1200 * UIScreen.main.bounds.height / UIScreen.main.bounds.width))
        }.value
    }
}

extension Vault {
    /// The file a `cover:` names: a vault path, or a file name in the
    /// attachments folders, as wiki embeds resolve.
    func coverFile(_ value: String) -> URL? {
        let fm = FileManager.default
        for candidate in [value, "attachments/" + value, "assets/" + value] where fm.fileExists(atPath: url(for: candidate).path) {
            return url(for: candidate)
        }
        let name = (value as NSString).lastPathComponent
        for folder in ["attachments", "assets"] where fm.fileExists(atPath: url(for: folder + "/" + name).path) {
            return url(for: folder + "/" + name)
        }
        return nil
    }
}

/// Add, change or remove the note's icon or cover, from the note menu, as
/// Kore's note appearance drawer (mobile/note-appearance-drawer.tsx).
struct NoteAppearanceSheet: View {
    enum Part { case icon, cover }

    let part: Part
    let model: NoteChromeModel
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var link = ""
    @State private var photo: PhotosPickerItem?
    @State private var failed = false

    /// A short, familiar set; any other emoji comes through the field below.
    private static let suggested = ["📁", "📚", "📖", "📝", "📌", "📅", "🗓️", "✅", "🎯", "🚀", "💡", "🔥", "⭐", "❤️", "🧠", "👤", "👥", "🏢", "🤝", "💬", "📞", "✉️", "💰", "💳", "🛒", "🧾", "🔧", "⚙️", "🧪", "🔬", "🎨", "🎵", "🎬", "📷", "🌍", "✈️", "🏠", "🍽️", "🏃", "🌱"]

    var body: some View {
        let appearance = model.appearance
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.space4) {
                    if part == .icon { iconPicker } else { coverPicker(appearance) }
                    if (part == .icon ? appearance.icon : appearance.cover) != nil {
                        Button(role: .destructive) { remove() } label: {
                            HStack(spacing: Tokens.space2) {
                                KoreIcon(name: "Trash", size: 20)
                                Text(part == .icon ? "Remove icon" : "Remove cover").font(.inter(16, .medium))
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(Color(token: Tokens.destructive))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(Tokens.space4)
            }
            .background(Color(token: Tokens.surfaceApp))
            .navigationTitle(part == .icon ? "Icon" : "Cover")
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

    // MARK: Icon

    private var iconPicker: some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Tokens.space1), count: 8), spacing: Tokens.space1) {
                ForEach(Self.suggested, id: \.self) { glyph in
                    Button { setIcon(glyph) } label: {
                        Text(glyph)
                            .font(.system(size: 26))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: model.appearance.icon == glyph ? Tokens.accentSoft : .clear)))
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel(glyph)
                }
            }
            field("Or type any emoji", text: $typed) {
                // The first character of what was typed: an icon is one glyph.
                if let first = typed.trimmingCharacters(in: .whitespaces).first { setIcon(String(first)) }
            }
        }
    }

    private func setIcon(_ glyph: String) {
        model.set("icon", .string(glyph))
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }

    // MARK: Cover

    private func coverPicker(_ appearance: NoteAppearance) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            PhotosPicker(selection: $photo, matching: .images) {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: "Image", size: 20).foregroundStyle(Color(token: Tokens.textSecondary))
                    Text("Choose a photo").font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Tokens.space3)
                .frame(minHeight: 48)
                .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task { await save(item) }
            }
            field("Or paste an image link", text: $link) {
                let url = link.trimmingCharacters(in: .whitespaces)
                guard url.lowercased().hasPrefix("http") else { failed = true; return }
                setCover(url)
            }
            if failed {
                Text("That did not work. Try another image.")
                    .font(.inter(13))
                    .foregroundStyle(Color(token: Tokens.destructive))
            }
            if appearance.cover != nil {
                VStack(alignment: .leading, spacing: Tokens.space1) {
                    Text("Position").font(.inter(13, .semibold)).foregroundStyle(Color(token: Tokens.textMuted))
                    Slider(value: Binding(get: { appearance.coverY }, set: { model.set("cover_y", .number($0.rounded())) }), in: 0...100)
                        .tint(Color(token: Tokens.accent))
                        .frame(minHeight: 44)
                        .accessibilityLabel("Cover position")
                }
            }
        }
    }

    private func field(_ prompt: String, text: Binding<String>, submit: @escaping () -> Void) -> some View {
        TextField(prompt, text: text)
            .font(.inter(16))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .onSubmit(submit)
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: 48)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
    }

    private func setCover(_ value: String) {
        // A new cover drops the old one's position, as Kore does.
        model.set("cover", .string(value))
        model.set("cover_y", nil)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }

    private func save(_ item: PhotosPickerItem) async {
        defer { photo = nil }
        guard let vault = model.vault, let data = try? await item.loadTransferable(type: Data.self),
              let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.85) else { failed = true; return }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HHmmss"
        guard let name = try? vault.saveAttachment(jpeg, named: "Cover \(format.string(from: Date())).jpg") else { failed = true; return }
        setCover("attachments/" + name)
    }

    private func remove() {
        if part == .icon {
            model.set("icon", nil)
        } else {
            model.set("cover", nil)
            model.set("cover_y", nil)
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }
}

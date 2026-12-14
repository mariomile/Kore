import SwiftUI

/// The kind of a file in a chat, as Kore's attachment thumb: the paperclip
/// over PDF, CSV, MD.
private struct FileBadge: View {
    let mediaType: String

    var body: some View {
        VStack(spacing: 2) {
            KoreIcon(name: "Paperclip", size: 14)
            Text(ChatFile.kindLabel(mediaType)).font(.inter(10, .semibold))
        }
        .foregroundStyle(Color(token: Tokens.textMuted))
        .frame(width: 36, height: 36)
        .background(RoundedRectangle(cornerRadius: Tokens.radiusMd, style: .continuous).fill(Color(token: Tokens.surfaceHover)))
        .accessibilityHidden(true)
    }
}

/// A file waiting in the composer: its kind, its name, and a remove button
/// with a 44 pt hit target, in the shape of the attached-note chip.
struct ComposerFileChip: View {
    let file: ChatFile
    let remove: () -> Void

    var body: some View {
        HStack(spacing: Tokens.space2) {
            FileBadge(mediaType: file.mediaType)
            Text(file.name)
                .font(.inter(13, .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 160, alignment: .leading)
            Button(action: remove) {
                KoreIcon(name: "Close", size: 14).frame(width: 44, height: 44).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(file.name)")
        }
        .foregroundStyle(Color(token: Tokens.text))
        .padding(.leading, Tokens.space2)
        .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
        .accessibilityElement(children: .contain)
    }
}

/// A file sent with a message, above its bubble. A tap opens it in Quick Look.
struct SentFileChip: View {
    let ref: ChatFileRef

    var body: some View {
        Button {
            if let url = ChatFiles.previewURL(ref) { FilePreview.show(url) }
        } label: {
            HStack(spacing: Tokens.space2) {
                FileBadge(mediaType: ref.mediaType)
                VStack(alignment: .leading, spacing: 0) {
                    Text(ref.name)
                        .font(.inter(14, .medium))
                        .foregroundStyle(Color(token: Tokens.text))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(ChatFile.kindLabel(ref.mediaType))
                        .font(.inter(12))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                }
            }
            .padding(Tokens.space2)
            .padding(.trailing, Tokens.space2)
            .frame(maxWidth: 260, minHeight: 44, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surface)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("\(ref.name), \(ChatFile.kindLabel(ref.mediaType)) file. Open")
    }
}

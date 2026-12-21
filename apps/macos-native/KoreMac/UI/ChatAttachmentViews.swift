import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Photos and files in the Mac chat, as Tauri's chat-context-menu.tsx
/// "Upload files" and its attachment chips: picked or dropped files wait in
/// the composer and ride the next message; a sent message shows them above
/// its words.
enum MacChatAttachments {
    /// The most files one pick or drop adds (the iPhone importer's cap).
    static let perPick = 5

    /// Reads the files into the composer: photos as scaled JPEGs, the rest
    /// as files the engines inline or send. A file the chat can't carry is
    /// named in a notice and skipped.
    @MainActor
    static func add(_ urls: [URL], to chat: ChatController, session: MacSession) async {
        for url in urls.prefix(perPick) {
            if ChatFile.isImage(url) {
                if let photo = await ChatImage.make(file: url) {
                    chat.attachedImages.append(photo)
                } else {
                    session.notify("Kore couldn't read \(url.lastPathComponent).", failed: true)
                }
            } else {
                do { chat.attachedFiles.append(try await ChatFile.make(file: url)) }
                catch { session.notify(error.localizedDescription, failed: true) }
            }
        }
    }
}

/// The row of waiting photos and files above the composer's text field.
struct MacComposerAttachments: View {
    let chat: ChatController

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: MacTokens.space2) {
                ForEach(chat.attachedImages) { photo in
                    MacPhotoThumb(data: photo.jpeg, size: 56) {
                        chat.attachedImages.removeAll { $0.id == photo.id }
                    }
                }
                ForEach(chat.attachedFiles) { file in
                    MacFileChip(name: file.name, kind: file.kindLabel) {
                        chat.attachedFiles.removeAll { $0.id == file.id }
                    }
                }
            }
            .padding(.horizontal, MacTokens.space1)
            .padding(.top, MacTokens.space1)
        }
        .accessibilityIdentifier("chat.attachments")
    }
}

/// A sent message's photos and files, right-aligned above its words.
struct MacSentAttachments: View {
    let message: ChatMessage

    var body: some View {
        let photos = message.images ?? []
        let files = message.files ?? []
        if !photos.isEmpty || !files.isEmpty {
            VStack(alignment: .trailing, spacing: MacTokens.space2) {
                if !photos.isEmpty {
                    HStack(spacing: MacTokens.space2) {
                        ForEach(photos, id: \.self) { name in
                            MacPhotoThumb(data: ChatImages.data(name), size: 120, remove: nil)
                        }
                    }
                }
                ForEach(files, id: \.file) { file in
                    MacFileChip(name: file.name, kind: ChatFile.kindLabel(file.mediaType), remove: nil)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

/// A rounded photo, with a round remove button while it waits in the composer.
private struct MacPhotoThumb: View {
    let data: Data?
    let size: CGFloat
    let remove: (() -> Void)?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let data, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    // A photo no longer on this device keeps its place.
                    KoreIcon(name: "Image", size: 18).foregroundStyle(MacTokens.textMuted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(MacTokens.surfaceHover)
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: MacTokens.radiusXl, style: .continuous))
            if let remove { MacRemoveButton(action: remove).padding(MacTokens.space1) }
        }
        .accessibilityLabel("Photo")
    }
}

/// A file as a pill: its kind, its name, and a remove button while waiting.
private struct MacFileChip: View {
    let name: String
    let kind: String
    let remove: (() -> Void)?

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            Text(kind)
                .font(MacTokens.font(10, .semibold))
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(MacTokens.surfaceActive))
            Text(name)
                .font(MacTokens.font(MacTokens.textXs))
                .foregroundStyle(MacTokens.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 180, alignment: .leading)
            if let remove { MacRemoveButton(action: remove) }
        }
        .padding(.leading, MacTokens.space2)
        .padding(.trailing, remove == nil ? MacTokens.space3 : MacTokens.space1)
        .frame(height: 32)
        .background(Capsule().fill(MacTokens.surfaceHover))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(kind) \(name)")
    }
}

private struct MacRemoveButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            KoreIcon(name: "Close", size: 10)
                .foregroundStyle(MacTokens.textSecondary)
                .frame(width: 20, height: 20)
                .background(Circle().fill(MacTokens.surface))
                .contentShape(Circle())
        }
        .buttonStyle(.korePlain)
        .iconHelp("Remove")
    }
}

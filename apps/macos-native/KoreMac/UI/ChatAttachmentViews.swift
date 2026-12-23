import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Photos and files in the Mac chat, as Tauri's chat-context-menu.tsx
/// "Upload files" and its attachment chips: picked, dropped or pasted files
/// wait in the composer and ride the next message; a sent message shows them above
/// its words.
enum MacChatAttachments {
    /// Reads the files into the composer: photos as scaled JPEGs, the rest
    /// as files the engines inline or send. A file the chat can't carry is
    /// named in a notice and skipped, and so is a private note.
    @MainActor
    static func add(_ urls: [URL], to chat: ChatController, session: MacSession) async {
        for url in urls {
            if ChatFile.isImage(url) {
                if let photo = await ChatImage.make(file: url) {
                    chat.attachedImages.append(photo)
                } else {
                    session.notify("Kore couldn't read \(url.lastPathComponent).", failed: true)
                }
            } else {
                do {
                    let file = try await ChatFile.make(file: url)
                    if file.mediaType == "text/markdown", NoteText.isPrivate(ChatFile.decode(file.data)) {
                        session.notify("\(file.name) is private: it never leaves this Mac.", failed: true)
                    } else {
                        chat.attachedFiles.append(file)
                    }
                } catch {
                    session.notify(error.localizedDescription, failed: true)
                }
            }
        }
    }

    /// What ⌘V attaches (Tauri's attachableFilesFrom): files copied in
    /// Finder, or a copied picture that carries no words. Nil leaves the
    /// paste to the text field.
    static func pasted(_ board: NSPasteboard) -> Pasted? {
        let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter { ChatFile.isImage($0) || ChatFile.mediaType(forName: $0.lastPathComponent) != nil }
        if !files.isEmpty { return .files(files) }
        guard board.string(forType: .string) == nil, let picture = board.data(forType: .png) ?? board.data(forType: .tiff) else { return nil }
        return .picture(picture)
    }

    enum Pasted { case files([URL]), picture(Data) }
}

/// ⌘V in the composer: the field's own paste only knows words, so files and
/// pictures are taken before it while the composer has the focus.
struct PasteAttachments: ViewModifier {
    let active: Bool
    let attach: (MacChatAttachments.Pasted) -> Void
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onChange(of: active, initial: true) { _, on in on ? watch() : stop() }
            .onDisappear(perform: stop)
    }

    private func watch() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "v",
                  let pasted = MacChatAttachments.pasted(.general) else { return event }
            attach(pasted)
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// The row of waiting photos and files above the composer's text field.
struct MacComposerAttachments: View {
    let chat: ChatController

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: MacTokens.space2) {
                ForEach(chat.attachedImages) { photo in
                    MacPhotoThumb(name: photo.id.uuidString, size: 56, load: { photo.jpeg }) {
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
                            MacPhotoThumb(name: name, size: 120, load: { ChatImages.data(name) }, remove: nil)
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
/// Read and decoded once, off the main thread: a sent photo is a file.
private struct MacPhotoThumb: View {
    let name: String
    let size: CGFloat
    let load: @Sendable () -> Data?
    let remove: (() -> Void)?
    @State private var image: CGImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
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
        .task(id: name) {
            let load = load, pixels = Int(size * 2)
            image = await Task.detached(priority: .userInitiated) { load().flatMap { Self.thumbnail($0, pixels: pixels) } }.value
        }
    }

    /// Small enough for the tile, its short side still covering it.
    private nonisolated static func thumbnail(_ data: Data, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels * 2,
        ] as CFDictionary)
    }
}

/// A file as a pill: its kind, its name, and a remove button while waiting.
struct MacFileChip: View {
    let name: String
    let kind: String
    var hovering = false
    let remove: (() -> Void)?

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            Text(kind)
                .font(MacTokens.font(10, .semibold))
                .foregroundStyle(MacTokens.textSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(MacTokens.surfaceActive))
            WidthCap(width: 180) {
                Text(name)
                    .font(MacTokens.font(MacTokens.textXs))
                    .foregroundStyle(MacTokens.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let remove { MacRemoveButton(action: remove) }
        }
        .padding(.leading, MacTokens.space2)
        .padding(.trailing, remove == nil ? MacTokens.space3 : MacTokens.space1)
        .frame(height: 32)
        .background(Capsule().fill(hovering ? MacTokens.surfaceActive : MacTokens.surfaceHover))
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

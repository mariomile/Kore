import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A live page open in a pane, as the menus outside of it know it: its •••
/// and File > Share.
@MainActor final class OpenLivePage {
    private(set) weak var seat: LivePageSeat?
    /// Its •••, where the share sheet opens.
    let corner = MenuAnchor.Spot()
    private var isMaking = false
    private var sheet: LivePageShareSheet?

    init(_ seat: LivePageSeat) { self.seat = seat }

    /// The page as it stands now, as a file for the system's share sheet.
    func share(_ format: LivePageFormat, in session: MacSession) {
        guard !isMaking, let seat else { return }
        isMaking = true
        Task {
            defer { isMaking = false }
            do {
                let file = try await seat.file(format, light: .mac(isDark: false), dark: .mac(isDark: true))
                guard seat.isSeen else { SentFile.remove(file); return }
                sheet = LivePageShareSheet(file)
                sheet?.show(from: corner)
            } catch {
                guard seat.isSeen else { return }
                session.notify("Couldn’t share the page", failed: true, again: { [weak self, weak session] in
                    if let session { self?.share(format, in: session) }
                })
            }
        }
    }

    /// The three it can be sent as; one it is too long for says so.
    static func menu(_ sharing: LivePageSharing, pick: @escaping (LivePageFormat) -> Void) -> NSMenu {
        let menu = NSMenu([])
        menu.addItem(.sectionHeader(title: LivePageFormat.heading))
        for format in LivePageFormat.allCases {
            let item = BlockMenuItem(format.title, icon: format.icon) { pick(format) }
            if let refusal = sharing.refusal(of: format) {
                item.isEnabled = false
                item.badge = NSMenuItemBadge(string: refusal.hint)
            }
            menu.addItem(item)
        }
        return menu
    }
}

/// The system's share sheet for one file, with a way to keep it on this Mac.
@MainActor private final class LivePageShareSheet: NSObject, NSSharingServicePickerDelegate {
    private let file: URL
    private let picker: NSSharingServicePicker

    init(_ file: URL) {
        self.file = file
        picker = NSSharingServicePicker(items: [file])
        super.init()
        picker.delegate = self
    }

    /// Under the page's •••, or in the middle of the window where a page has
    /// none in sight.
    func show(from corner: MenuAnchor.Spot) {
        if let view = corner.view, view.window != nil {
            picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        } else if let page = (NSApp.keyWindow ?? NSApp.mainWindow)?.contentView {
            picker.show(relativeTo: CGRect(x: page.bounds.midX, y: page.bounds.midY, width: 1, height: 1), of: page, preferredEdge: .minY)
        } else {
            SentFile.remove(file)
        }
    }

    func sharingServicePicker(_ picker: NSSharingServicePicker, sharingServicesForItems items: [Any], proposedSharingServices proposed: [NSSharingService]) -> [NSSharingService] {
        proposed + [service("Copy", icon: "Copy", Self.copyFile), service("Save…", icon: "Folder", Self.saveFile)]
    }

    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if service == nil { SentFile.remove(file) }
    }

    private func service(_ title: String, icon: String, _ run: @escaping @MainActor (URL) -> Void) -> NSSharingService {
        NSSharingService(title: title, image: NSImage.kore(icon, size: 16, color: .labelColor) ?? NSImage(), alternateImage: nil) { [file] in run(file) }
    }

    /// The file for the Finder and for mail, and what is in it for the rest,
    /// which stays when the file is gone.
    private static func copyFile(_ file: URL) {
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: file) }.value
            let item = NSPasteboardItem()
            item.setString(file.absoluteString, forType: .fileURL)
            if let data, let type = UTType(filenameExtension: file.pathExtension) { item.setData(data, forType: .init(type.identifier)) }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([item])
        }
    }

    private static func saveFile(_ file: URL) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.lastPathComponent
        panel.allowedContentTypes = UTType(filenameExtension: file.pathExtension).map { [$0] } ?? []
        guard panel.runModal() == .OK, let url = panel.url else { SentFile.remove(file); return }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { try Data(contentsOf: file).write(to: url, options: .atomic) }.value
                SentFile.remove(file)
            } catch { FileActions.fail(error, doing: "save the page") }
        }
    }
}

/// File > Share, for the page in front when it is a live one.
struct LivePageShareCommands: View {
    let session: MacSession

    var body: some View {
        if let page = session.livePage, let sharing = page.seat?.sharing, sharing != .no {
            Menu("Share") {
                Section(LivePageFormat.heading) {
                    ForEach(LivePageFormat.allCases, id: \.self) { format in
                        let refusal = sharing.refusal(of: format)
                        Button(format.title) { page.share(format, in: session) }
                            .badge(refusal.map { Text($0.hint) })
                            .disabled(refusal != nil)
                    }
                }
            }
        }
    }
}

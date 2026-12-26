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
            item.isEnabled = sharing.takes(format)
            if !item.isEnabled { item.badge = NSMenuItemBadge(string: "too long") }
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

    func show(from corner: MenuAnchor.Spot) {
        guard let view = corner.view, view.window != nil else { return }
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    func sharingServicePicker(_ picker: NSSharingServicePicker, sharingServicesForItems items: [Any], proposedSharingServices proposed: [NSSharingService]) -> [NSSharingService] {
        proposed + [service("Copy", icon: "Copy") { $0.copy() }, service("Save…", icon: "Folder") { $0.save() }]
    }

    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if service == nil { SentFile.remove(file) }
    }

    private func service(_ title: String, icon: String, _ run: @escaping @MainActor (LivePageShareSheet) -> Void) -> NSSharingService {
        NSSharingService(title: title, image: NSImage.kore(icon, size: 16, color: .labelColor) ?? NSImage(), alternateImage: nil) { [weak self] in if let self { run(self) } }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([file as NSURL])
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = file.lastPathComponent
        panel.allowedContentTypes = UTType(filenameExtension: file.pathExtension).map { [$0] } ?? []
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Data(contentsOf: file).write(to: url, options: .atomic) } catch { FileActions.fail(error, doing: "save the page") }
    }
}

/// File > Share, for the page in front when it is a live one.
struct LivePageShareCommands: View {
    let session: MacSession

    var body: some View {
        if let page = session.livePage, let sharing = page.seat?.sharing, sharing != .no {
            Menu("Share") {
                ForEach(LivePageFormat.allCases, id: \.self) { format in
                    Button(format.title) { page.share(format, in: session) }.disabled(!sharing.takes(format))
                }
            }
        }
    }
}

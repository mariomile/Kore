import AppKit
import SwiftUI

/// The line over a file outside the vault: its name, where it is, "Add to
/// vault" and its •••. In a split it is the pane's title line too.
struct OutsideHeader: View {
    let watch: OutsideWatch
    /// A vault file with no page of its own (a `.txt`): there is nothing to add.
    let vaultPath: String?
    /// Nothing to show or add: the file went before this page opened it.
    let lost: Bool
    @Binding var reading: WebReading
    /// Copies the file into this folder of the vault.
    let add: (String) -> Void
    @Environment(\.pageVisibility) private var visibility
    @Environment(\.paneID) private var pane
    @AppStorage(MacLook.key) private var look = MacLook.standard

    private var file: OutsideFile { watch.file }
    private var route: MacRoute { .outside(file.url.path) }

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            Text(file.name).font(MacTokens.headline)
                // On Flat only the pane with the focus wears its name in full ink.
                .foregroundStyle(look == .flat && visibility.split && !visibility.focused ? MacTokens.textSecondary : MacTokens.text)
                .lineLimit(1).truncationMode(.middle)
                .layoutPriority(1)
            OutsidePlace(file: file, vaultPath: vaultPath, state: watch.state, short: visibility.split)
            Spacer(minLength: 0)
            if file.kind == .web, watch.state != .gone {
                SegmentedPicker(WebReading.allCases, selected: Binding(get: { reading.rawValue }, set: { reading = WebReading(rawValue: $0) ?? .page })) {
                    $0.rawValue.capitalized
                }
            }
            if !lost {
                if vaultPath == nil { AddToVaultButton(add: add) }
                OutsideMenuButton(file: file, gone: watch.state == .gone)
            }
            if visibility.split, let pane { SplitPaneCorner(pane: pane, route: route) }
        }
        .clearsWindowControls(ofPane: visibility.split)
        .padding(.leading, visibility.split ? MacTokens.space3 : NotesTable.inset)
        // A lone pane's split button sits in the page's own corner.
        .padding(.trailing, visibility.split ? MacTokens.space3 : PaneCorner.room(for: route))
        .frame(height: visibility.split ? MacTokens.titleBar : PaneCorner.bar(of: route))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("outside.header")
    }
}

extension OutsideFile.Kind {
    /// What the file's tab shows beside its name.
    var icon: String {
        switch self {
        case .note: "Note"
        case .canvas: "BoardView"
        case .pdf: "Book"
        case .web: "Globe"
        case .image: "Image"
        }
    }
}

/// "Downloads · Not in your vault", and what differs from it: a locked file,
/// one that went, one the vault has.
private struct OutsidePlace: View {
    let file: OutsideFile
    let vaultPath: String?
    let state: OutsideWatch.State
    let short: Bool

    var body: some View {
        HStack(spacing: 6) {
            KoreIcon(name: vaultPath == nil ? "Monitor" : "Folder", size: 14)
            Text(words).lineLimit(1).truncationMode(.tail)
        }
        .font(MacTokens.secondary)
        .foregroundStyle(MacTokens.textSecondary)
        .help(tip)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("outside.place")
    }

    private var words: String {
        if let vaultPath { return FolderTree.breadcrumb((vaultPath as NSString).deletingLastPathComponent) }
        let status = state == .readOnly ? "Read only" : "Not in your vault"
        if state == .gone { return short ? "File moved or deleted" : "File moved or deleted \u{00B7} \(status)" }
        return short ? status : "\(folder) \u{00B7} \(status)"
    }

    private var tip: String {
        switch state {
        case .writable: "Changes save to this file in \(folder)"
        case .readOnly: "This file in \(folder) can\u{2019}t be changed. Add it to your vault to edit a copy."
        case .gone: "Add it to your vault to keep what you see here."
        }
    }

    /// The folder as Finder names it.
    private var folder: String { FileManager.default.displayName(atPath: file.folder.path) }
}

private struct AddToVaultButton: View {
    let add: (String) -> Void
    @Environment(VaultStore.self) private var store
    @State private var picking = false
    @State private var hovering = false

    var body: some View {
        Button { picking.toggle() } label: {
            HStack(spacing: 6) {
                KoreIcon(name: "Plus", size: 14)
                Text("Add to vault").font(MacTokens.font(MacTokens.textXs, .medium))
            }
            .foregroundStyle(MacTokens.textOnAccent)
            .padding(.horizontal, MacTokens.space3)
            .frame(height: 28)
            .background(Capsule().fill(MacTokens.accentFill)
                .brightness(picking ? -0.05 : hovering ? 0.05 : 0).toneFade(hovering))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .fixedSize()
        .onPointer { hovering = $0 }
        .accessibilityIdentifier("outside.add")
        .popover(isPresented: $picking, arrowEdge: .bottom) {
            VaultFolderPicker(vault: store.vault, label: "Add to vault", pick: add) { picking = false }
        }
    }
}

/// The file's •••: what Finder and its own app do with it.
private struct OutsideMenuButton: View {
    let file: OutsideFile
    let gone: Bool
    @State private var open = false

    var body: some View {
        StripButton(icon: "MoreHorizontal", size: 14, muted: true, help: "More") { open.toggle() }
            .popover(isPresented: $open, arrowEdge: .bottom) { OutsideMenu(file: file, gone: gone) { open = false } }
    }
}

private struct OutsideMenu: View {
    let file: OutsideFile
    let gone: Bool
    let dismiss: () -> Void
    @Environment(MacSession.self) private var session

    var body: some View {
        VStack(spacing: 0) {
            Group {
                MenuRow(icon: "FolderOpen", title: "Show in Finder") {
                    run { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                }
                MenuRow(icon: "ExternalLink", title: "Open in \(app.name)") { run(openInApp) }
            }
            .disabled(gone)
            MenuRow(icon: "Copy", title: "Copy path") {
                run {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(file.url.path, forType: .string)
                    session.notify("Path copied")
                }
            }
        }
        .menuCard(width: 212)
    }

    private func run(_ action: () -> Void) { dismiss(); action() }

    /// The Mac's own app for the file: Kore may be the one a double click opens.
    private var app: (name: String, url: URL?) {
        func bundled(_ id: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }
        return switch file.kind {
        case .pdf, .image: ("Preview", bundled("com.apple.Preview"))
        case .web: ("browser", URL(string: "https://").flatMap(NSWorkspace.shared.urlForApplication(toOpen:)))
        case .note, .canvas: ("TextEdit", bundled("com.apple.TextEdit"))
        }
    }

    private func openInApp() {
        guard let url = app.url else { session.notify("Couldn\u{2019}t open \(app.name)", failed: true); return }
        NSWorkspace.shared.open([file.url], withApplicationAt: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

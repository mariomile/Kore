import SwiftUI
import UIKit

// The share sheet's folder page: where a note of its own goes, at any depth
// of the vault. Rows, labels and colors are the sheet's own (`ShareView.swift`).

/// Where a new note goes: its title, then any folder of the vault. The
/// folders it went in last come first; the rest are browsed a level at a
/// time from the top, or found by name at any depth.
struct FolderPage: View {
    @EnvironmentObject var state: ShareState
    @State private var query = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                TitleField(done: { state.route.removeAll() })
                if query.isEmpty {
                    let recent = state.recentFolders
                    if !recent.isEmpty {
                        SectionLabel("Recent")
                        FolderGroup(paths: recent, detail: .breadcrumb)
                    }
                    SectionLabel("All folders")
                    FolderGroup(paths: [""] + state.targets.subfolders(of: "").map(\.path), detail: .contents)
                } else {
                    let found = state.targets.searchFolders(query)
                    if found.isEmpty {
                        Footnote("No folder matches \u{201C}\(query)\u{201D}.")
                            .padding(.vertical, 20)
                    } else {
                        SectionLabel("Folders")
                        FolderGroup(paths: found.map(\.path), detail: .breadcrumb)
                    }
                }
                Footnote("Today gets a link to the new note.")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(KoreColor.app.ignoresSafeArea())
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search folders")
        .navigationTitle("Folder")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { DoneItem { state.route.removeAll() } }
        .onAppear {
            if case .new = state.destination {} else { state.chooseNewNote() }
        }
    }
}

/// One level of the tree: the folder itself, then what is in it.
struct FolderLevel: View {
    @EnvironmentObject var state: ShareState
    let path: String
    @State private var query = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if query.isEmpty {
                    SectionLabel(ShareTargets.breadcrumb(path))
                    FolderGroup(
                        paths: [path] + state.targets.subfolders(of: path).map(\.path),
                        detail: .contents,
                        itself: path
                    )
                } else {
                    let found = state.targets.searchFolders(query).filter { $0.path.hasPrefix("\(path)/") }
                    if found.isEmpty {
                        Footnote("No folder in \(ShareTargets.folderName(path)) matches \u{201C}\(query)\u{201D}.")
                            .padding(.vertical, 20)
                    } else {
                        SectionLabel("Folders")
                        FolderGroup(paths: found.map(\.path), detail: .breadcrumb)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(KoreColor.app.ignoresSafeArea())
        .searchable(
            text: $query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Search in \(ShareTargets.folderName(path))"
        )
        .navigationTitle(ShareTargets.folderName(path))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { DoneItem { state.route.removeAll() } }
    }
}

/// A rounded group of folder rows. Tapping a row picks the folder; a folder
/// with folders inside has a round button at its end that opens its level.
private struct FolderGroup: View {
    enum Detail { case breadcrumb, contents }

    @EnvironmentObject var state: ShareState
    let paths: [String]
    let detail: Detail
    /// The level's own folder, drawn as "Save in <name>".
    var itself: String? = nil

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(paths, id: \.self) { path in
                let opens = path != itself && state.targets.subfolderCount(of: path) > 0 && !path.isEmpty
                Button {
                    state.choose(folder: path)
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    ChoiceRow(
                        icon: "folder",
                        title: title(path),
                        detail: detailLine(path),
                        selected: isChosen(path),
                        trailingInset: opens ? 40 : 0
                    )
                }
                .buttonStyle(.plain)
                .overlay(alignment: .trailing) {
                    if opens {
                        NavigationLink(value: ShareRoute.folder(path)) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(KoreColor.secondary)
                                .frame(width: 36, height: 36)
                                .background(Circle().fill(KoreColor.active))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScale())
                        .padding(.trailing, 4)
                        .accessibilityLabel("Open \(title(path))")
                    }
                }
            }
        }
        .padding(4)
        .background(KoreColor.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func isChosen(_ path: String) -> Bool {
        if case let .new(_, folder) = state.destination { return folder == path }
        return false
    }

    private func title(_ path: String) -> String {
        if path == itself { return "Save in \(ShareTargets.folderName(path))" }
        return path.isEmpty ? "Vault" : ShareTargets.folderName(path)
    }

    private func detailLine(_ path: String) -> String {
        if path == itself { return "The folder itself" }
        if path.isEmpty { return "The vault\u{2019}s top folder" }
        let count = state.targets.noteCount(in: path)
        let notes = count == 0 ? "No notes yet" : Self.count(count, "note")
        switch detail {
        case .breadcrumb:
            // A top-level folder's breadcrumb is its own name, already the title.
            guard path.contains("/") else { return notes }
            return "\(ShareTargets.breadcrumb(path)) \u{00B7} \(notes)"
        case .contents:
            let folders = state.targets.subfolderCount(of: path)
            return folders > 0 ? "\(Self.count(folders, "folder")) \u{00B7} \(notes)" : notes
        }
    }

    private static let numbers: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter
    }()

    static func count(_ value: Int, _ noun: String) -> String {
        let number = numbers.string(from: NSNumber(value: value)) ?? "\(value)"
        return value == 1 ? "1 \(noun)" : "\(number) \(noun)s"
    }
}

/// The new note's title, named after the page until changed.
private struct TitleField: View {
    @EnvironmentObject var state: ShareState
    let done: () -> Void

    var body: some View {
        TextField("Title", text: binding)
            .font(.title3.weight(.semibold))
            .submitLabel(.done)
            .onSubmit(done)
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .background(KoreColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var binding: Binding<String> {
        Binding(
            get: {
                if case let .new(title, _) = state.destination { return title }
                return state.pageTitle
            },
            set: { title in
                if case let .new(_, folder) = state.destination {
                    state.destination = .new(title: title, folder: folder)
                }
            }
        )
    }
}

/// Done, at every depth of the folder pages: back to the sheet in one tap.
private struct DoneItem: ToolbarContent {
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button("Done", action: action).font(.body.weight(.semibold))
        }
    }
}

/// Small centered print under a group.
struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundColor(KoreColor.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
    }
}

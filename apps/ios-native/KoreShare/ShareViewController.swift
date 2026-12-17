import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WidgetKit

/// The share sheet's "Kore Native": a link, some text, photos or files go
/// into the vault the app reads (the App Group), where the user picks: today's
/// daily note, a note from the vault, or a new note in any folder. As the Kore iPhone app
/// files them, links go under the daily's `## [[Links]]` section and text,
/// photos and files at the end; files are stored in `attachments/`. A line
/// typed in the sheet rides along. One tap saves; the sheet closes itself.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        model.context = extensionContext
        view.backgroundColor = .clear
        let host = UIHostingController(rootView: ShareCard(model: model))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        host.didMove(toParent: self)
        Task { await model.load() }
    }
}

@MainActor
@Observable
final class ShareModel {
    enum Content {
        case link(URL, title: String)
        case text(String)
        case files([SharedFile])
    }

    enum Status: Equatable { case loading, ready, saving, saved, failed(String) }

    var content: Content?
    /// What Safari's script read from the page (selection, description).
    var page: SharedPage?
    var thought = ""
    var status = Status.loading
    /// Files shared beyond `SharedFile.maxFiles`.
    var filesLeftOut = 0

    /// How a shared link is written: the last look picked for its kind and place.
    var look = ShareLook.card

    // Where it goes.
    var destination = ShareDestination.daily
    var picking = false
    var query = ""
    var newTitle = ""
    let folder = FolderChoice()
    private(set) var notes: [NoteSummary] = []
    @ObservationIgnored weak var context: NSExtensionContext?

    nonisolated static let linksHeading = "## [[Links]]"

    /// Text always lands in today's note; a link or files let the user pick.
    var choosesDestination: Bool {
        switch content {
        case .link, .files: true
        default: false
        }
    }

    /// What kind of link was shared, nil for anything else.
    var kind: ShareLook.Kind? {
        if case .link(let url, _) = content { return .of(url) }
        return nil
    }

    /// Today's daily files a link under its Links section.
    var landsUnderLinks: Bool {
        if case .link = content { return true }
        return false
    }

    /// The vault's notes matching the search, most recent first; the latest
    /// few when it is empty.
    var matches: [NoteSummary] {
        let words = query.trimmingCharacters(in: .whitespaces)
        let found = words.isEmpty ? notes : notes.filter { $0.matches(words) }
        return Array(found.prefix(6))
    }

    func choose(_ next: ShareDestination) {
        destination = next
        picking = false
        recallLook()
    }

    private func recallLook() {
        guard let kind else { return }
        look = ShareLook.remembered(for: kind, quoting: page?.quotable != nil, inFolder: destination == .new)
    }

    /// A new note's first name: the page's title or the first file's name.
    private var suggestedTitle: String {
        switch content {
        case .link(_, let title): return title
        case .files(let files): return files.first.map { ($0.name as NSString).deletingPathExtension } ?? ""
        default: return ""
        }
    }

    // MARK: Reading what was shared

    func load() async {
        let vault = Vault.resolve()
        let list = Task.detached(priority: .userInitiated) { vault.listNotes() }
        // Today needs no folders: Save waits for them only when a folder is the place.
        Task { [folder] in
            await folder.load(vault)
            folder.folder = RecentFolders().last(in: folder.tree)
        }
        let items = context?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        // Safari names the page in the item's title or content text.
        let pageTitle = items.lazy.compactMap { ($0.attributedTitle ?? $0.attributedContentText)?.string }
            .map(Self.oneLine).first { !$0.isEmpty }

        // Safari's script hands over the page's title, selection and description.
        page = await Self.sharedPage(providers)

        // Photos and files, unless the share is really a web page that
        // carries a preview image: a link is what the user meant then.
        let isWebPage = providers.contains { $0.hasItemConformingToTypeIdentifier(UTType.url.identifier) && !$0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        let fileProviders = isWebPage ? [] : providers.filter(SharedFile.isFile)
        var files: [SharedFile] = []
        for provider in fileProviders.prefix(SharedFile.maxFiles) {
            if let file = await SharedFile.load(provider), file.bytes <= SharedFile.maxBytes { files.append(file) }
        }
        filesLeftOut = max(0, fileProviders.count - SharedFile.maxFiles)
        if !files.isEmpty {
            content = .files(files)
        } else if let page {
            content = .link(page.url, title: page.title.isEmpty ? pageTitle ?? page.url.host() ?? page.url.absoluteString : Self.oneLine(page.title))
        } else if let url = await Self.firstURL(providers) {
            content = .link(url, title: pageTitle ?? url.host() ?? url.absoluteString)
        } else if let text = await Self.firstText(providers) {
            // A bare link shared as text (many apps do) is still a link.
            if let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.hasPrefix("http") == true {
                content = .link(url, title: pageTitle ?? url.host() ?? url.absoluteString)
            } else {
                content = .text(text)
            }
        }
        if case .link(let url, let title) = content { content = .link(url, title: SourceNote.title(title, of: url)) }
        newTitle = suggestedTitle
        notes = await list.value
        destination = choosesDestination ? ShareDestination.remembered(in: notes) : .daily
        recallLook()
        if content != nil {
            status = .ready
        } else {
            status = .failed(fileProviders.isEmpty ? "Kore can't save this kind of item." : "Kore can't save files over 100 MB.")
        }
    }

    private static func sharedPage(_ providers: [NSItemProvider]) async -> SharedPage? {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
            let item: NSSecureCoding? = await withCheckedContinuation { done in
                provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier, options: nil) { item, _ in done.resume(returning: item) }
            }
            if let page = SharedPage.parse(item) { return page }
        }
        return nil
    }

    private static func firstURL(_ providers: [NSItemProvider]) async -> URL? {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = await object(URL.self, from: provider), !url.isFileURL { return url }
        }
        return nil
    }

    private static func firstText(_ providers: [NSItemProvider]) async -> String? {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.text.identifier) {
            // Apps share text as a string, styled text, or only its UTF-8 bytes.
            var text = await object(String.self, from: provider)
            if text == nil, provider.canLoadObject(ofClass: NSAttributedString.self) {
                text = await withCheckedContinuation { done in
                    _ = provider.loadObject(ofClass: NSAttributedString.self) { object, _ in
                        done.resume(returning: (object as? NSAttributedString)?.string)
                    }
                }
            }
            if text == nil, let data = await data(provider, UTType.plainText.identifier) {
                text = String(data: data, encoding: .utf8)
            }
            if let text,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        }
        return nil
    }

    private static func object<T: _ObjectiveCBridgeable>(_ type: T.Type, from provider: NSItemProvider) async -> T?
    where T._ObjectiveCType: NSItemProviderReading {
        await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: type) { object, _ in done.resume(returning: object) }
        }
    }

    /// A title on one line: Safari's titles can carry line breaks, which
    /// would break the `- [Title](url)` bullet.
    nonisolated private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func data(_ provider: NSItemProvider, _ type: String) async -> Data? {
        await withCheckedContinuation { done in
            _ = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in done.resume(returning: data) }
        }
    }

    // MARK: Saving

    func save() {
        guard status == .ready, let content else { return }
        status = .saving
        let thought = thought.trimmingCharacters(in: .whitespacesAndNewlines)
        let destination = destination
        let look = look
        let quote = page?.quotable
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let selection = page?.selection ?? ""
        let folder = folder.folder
        let vault = Vault.resolve()
        Task.detached(priority: .userInitiated) {
            let outcome: Status
            do {
                let changed: [String]
                if destination == .new {
                    changed = try Self.writeNew(content, look: look, thought: thought, selection: selection, title: title.isEmpty ? "Untitled" : title, folder: folder, in: vault)
                } else {
                    changed = try Self.write(content, look: look, thought: thought, quote: quote, to: destination, in: vault)
                }
                for path in changed { VaultChangeSignal.post(path) }
                WidgetCenter.shared.reloadAllTimelines()
                outcome = .saved
            } catch {
                outcome = .failed("Couldn't save. \(error.localizedDescription)")
            }
            await MainActor.run { self.finish(outcome) }
        }
    }

    private func finish(_ outcome: Status) {
        status = outcome
        guard outcome == .saved else { return }
        if choosesDestination { destination.remember() }
        if destination == .new { RecentFolders().rememberLast(folder.folder) }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.close() }
    }

    func close() {
        SharedFile.discardAll()
        context?.completeRequest(returningItems: [], completionHandler: nil)
    }

    /// The note's text, empty when there is none yet. One that is there and
    /// cannot be read stops the save: it would be written over.
    nonisolated private static func current(_ url: URL) throws -> String {
        FileManager.default.fileExists(atPath: url.path) ? try String(contentsOf: url, encoding: .utf8) : ""
    }

    /// Writes the share into today's note or the one picked; returns the paths it changed.
    nonisolated private static func write(_ content: Content, look: ShareLook, thought: String, quote: String?, to destination: ShareDestination, in vault: Vault) throws -> [String] {
        let path = if case .note(let picked, _) = destination { picked } else { vault.todayPath() }
        let url = vault.url(for: path)
        var text = try current(url)
        switch content {
        case .link(let link, let title):
            let label = title.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
            // A ")" in the address (Wikipedia's "Foo_(bar)") would end the link early.
            let line = look.markdown(address: SourceNote.destination(link.absoluteString), label: label, thought: thought, quote: quote)
            text = destination == .daily ? Vault.appending(line, underHeading: linksHeading, in: text) : append(line, to: text)
        case .text(let words):
            let lines = words.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines)
            let note = thought.isEmpty ? "" : " · " + thought
            text = append((["- " + lines[0] + note] + lines.dropFirst().map { "  " + $0 }).joined(separator: "\n"), to: text)
        case .files(let files):
            text = append(try embeds(files, thought: thought, in: vault), to: text)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return [path]
    }

    /// Writes the share as a note of its own in `folder`, and its link in
    /// today's note. A link's content is read later by the app: nothing here
    /// waits on the network.
    nonisolated private static func writeNew(_ content: Content, look: ShareLook, thought: String, selection: String, title: String, folder: String, in vault: Vault) throws -> [String] {
        let path: String
        switch content {
        case .link(let url, _):
            let note = SourceNote(url: url, title: title, look: look, selection: selection, thought: thought)
            path = try vault.createNote(titled: title, in: folder, text: note.markdown())
            // Without it the note keeps the link alone, as for a page that cannot be read.
            if note.hasContent { try? PendingSourceNotes.shared?.add(.init(note: note, path: path)) }
        case .files(let files):
            path = try vault.createNote(titled: title, in: folder, text: "# \(title)\n\n" + embeds(files, thought: thought, in: vault) + "\n")
        case .text:
            preconditionFailure("Text is saved in today's note, never as a note of its own")
        }
        let today = vault.todayPath()
        let url = vault.url(for: today)
        let daily = try current(url)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Vault.appending("- " + SourceNote.wikiLink(to: path, title: title), underHeading: linksHeading, in: daily).write(to: url, atomically: true, encoding: .utf8)
        return [path, today]
    }

    /// Copies the files into the vault; returns the lines that show them.
    nonisolated private static func embeds(_ files: [SharedFile], thought: String, in vault: Vault) throws -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HHmmss"
        let stamp = format.string(from: .now)
        let photos = files.filter(\.isImage).count
        var photo = 0
        var lines: [String] = []
        for file in files {
            let data = try Data(contentsOf: file.url, options: .mappedIfSafe)
            if file.isImage {
                photo += 1
                let name = try vault.saveAttachment(data, named: "Photo \(stamp)\(photos > 1 ? "-\(photo)" : "").\(file.ext)")
                lines.append("![[\(name)]]")
            } else {
                lines.append("- [[\(try vault.saveAttachment(data, named: file.name))]]" + (thought.isEmpty ? "" : " · " + thought))
            }
        }
        if !thought.isEmpty, photos > 0 { lines.insert(thought, at: 0) }
        return lines.joined(separator: "\n")
    }

    nonisolated private static func append(_ block: String, to text: String) -> String {
        var out = text
        while out.hasSuffix("\n\n") { out.removeLast() }
        if !out.isEmpty && !out.hasSuffix("\n") { out += "\n" }
        return out + block + "\n"
    }
}

/// The sheet: what is being saved, a line to add, where it goes, Save.
struct ShareCard: View {
    let model: ShareModel
    @FocusState private var typing: Bool

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: Bindable(model.folder).pages) {
            card
                .toolbar(.hidden, for: .navigationBar)
                .folderPages(model.folder, title: $model.newTitle, footnote: "Today gets a link to the new note.") { model.folder.pages = [] }
        }
        .tint(Color(token: Tokens.accent))
    }

    private var canSave: Bool { model.status == .ready && (model.destination != .new || model.folder.loaded) }

    private var card: some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            ZStack {
                Text("Save to Kore")
                    .font(.kore(.headline))
                    .foregroundStyle(Color(token: Tokens.text))
                KoreIconButton(icon: "Close", label: "Cancel") { model.close() }
                    .disabled(model.status == .saving)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("share-cancel")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.space3) {
                    preview
                    if case .link(let url, _) = model.content, model.status != .loading { ShareHow(model: model, url: url) }
                    TextField("Add a thought", text: Binding(get: { model.thought }, set: { model.thought = $0 }), axis: .vertical)
                        .font(.kore(.row))
                        .lineLimit(1...4)
                        .focused($typing)
                        .padding(.horizontal, Tokens.space4)
                        .padding(.vertical, Tokens.space3)
                        .frame(minHeight: 48)
                        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
                        .disabled(model.status != .ready)
                        .accessibilityIdentifier("share-thought")
                    if model.choosesDestination, model.status != .loading { ShareWhere(model: model) }
                    Text(footnote)
                        .font(.kore(.secondary))
                        .foregroundStyle(Color(token: Tokens.textMuted))
                        .padding(.horizontal, Tokens.space2)
                }
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            saveButton
        }
        .padding(Tokens.space4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
    }

    private var saveButton: some View {
        Button { model.save() } label: {
            Group {
                switch model.status {
                case .saving: ProgressView().tint(Color(token: Tokens.textOnAccent))
                case .saved: KoreIcon(name: "Check", size: 20)
                default: Text(saveTitle).font(.kore(.row, .semibold)).lineLimit(1)
                }
            }
            .foregroundStyle(Color(token: Tokens.textOnAccent))
            .padding(.horizontal, Tokens.space4)
            .frame(maxWidth: .infinity, minHeight: KoreLayout.rowDouble)
            .background(Capsule().fill(Color(token: Tokens.accentFill)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(canSave || model.status == .saving || model.status == .saved ? 1 : 0.4)
        .disabled(!canSave)
        .animation(.snappy, value: model.status)
        .accessibilityLabel(model.status == .saved ? "Saved" : saveTitle)
        .accessibilityIdentifier("share-save")
    }

    private var saveTitle: String {
        switch model.destination {
        case .daily: "Save to Today"
        case .note(_, let title): "Save to \(title)"
        case .new: "Save to \(FolderTree.name(of: model.folder.folder))"
        }
    }

    @ViewBuilder private var preview: some View {
        switch model.content {
        case .link(let url, let title):
            row(icon: "Link", title: title, detail: url.host() ?? url.absoluteString)
        case .text(let words):
            row(icon: "Note", title: words, detail: nil)
        case .files(let files):
            FilesPreview(files: files, leftOut: model.filesLeftOut)
        case nil:
            if case .failed(let why) = model.status {
                row(icon: "Info", title: why, detail: nil)
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }.frame(minHeight: 64)
            }
        }
    }

    private func row(icon: String, title: String, detail: String?) -> some View {
        HStack(alignment: .top, spacing: Tokens.space3) {
            KoreIcon(name: icon, size: 22).foregroundStyle(Color(token: Tokens.textSecondary))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(3)
                if let detail { Text(detail).font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .padding(Tokens.space4)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
    }

    private var footnote: String {
        if case .failed(let why) = model.status, model.content != nil { return why }
        if model.status == .saved { return "Saved." }
        let place: String
        switch model.destination {
        case .daily: place = "today's note"
        case .note(_, let title): place = title
        case .new: place = "a new note"
        }
        switch model.content {
        case .link where model.destination == .new: return keepsHint
        case .link where model.destination == .daily: return "The link goes under Links in today's note."
        case .link: return "The link goes at the end of \(place)."
        case .files(let files):
            let attachments = files.allSatisfy(\.isImage) ? "The photos go" : "The files go"
            return "\(attachments) into attachments, linked from \(place)."
        default: return "It goes at the end of today's note."
        }
    }

    /// What a note of its own keeps.
    private var keepsHint: String {
        let what = switch model.kind {
        case .video: "The full transcript"
        case .post: "The post"
        default: "The full text"
        }
        return "\(what) goes in the note, with link, author and date as properties."
    }
}

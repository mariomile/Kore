import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WidgetKit

/// The share sheet's "Kore Native": a link, some text or photos go into
/// today's daily note in the vault the app reads (the App Group), the way
/// the Kore iPhone app files them: links under the daily's `## [[Links]]`
/// section, text and photos at the end of the day. A line typed in the
/// sheet rides along. One tap saves; the sheet closes itself.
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
        case photos([Data])
    }

    enum Status: Equatable { case loading, ready, saving, saved, failed(String) }

    var content: Content?
    var thought = ""
    var status = Status.loading
    @ObservationIgnored weak var context: NSExtensionContext?

    static let linksHeading = "## [[Links]]"
    private static let maxPhotos = 5

    // MARK: Reading what was shared

    func load() async {
        let items = context?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        // Safari names the page in the item's title or content text.
        let pageTitle = items.lazy.compactMap { ($0.attributedTitle ?? $0.attributedContentText)?.string }
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        var photos: [Data] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            if photos.count == Self.maxPhotos { break }
            if let data = await Self.data(provider, UTType.image.identifier) { photos.append(data) }
        }
        if !photos.isEmpty {
            content = .photos(photos)
        } else if let url = await Self.firstURL(providers) {
            if url.isFileURL {
                // A shared file (a PDF): it goes into the vault's attachments.
                content = .link(url, title: url.lastPathComponent)
            } else {
                content = .link(url, title: pageTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? url.host() ?? url.absoluteString)
            }
        } else if let text = await Self.firstText(providers) {
            // A bare link shared as text (many apps do) is still a link.
            if let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.hasPrefix("http") == true {
                content = .link(url, title: pageTitle ?? url.host() ?? text)
            } else {
                content = .text(text)
            }
        }
        status = content == nil ? .failed("Kore can't save this kind of item.") : .ready
    }

    private static func firstURL(_ providers: [NSItemProvider]) async -> URL? {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL { return url }
        }
        return nil
    }

    private static func firstText(_ providers: [NSItemProvider]) async -> String? {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        }
        return nil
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
        let vault = Vault.resolve()
        Task.detached(priority: .userInitiated) {
            let outcome: Status
            do {
                let path = try Self.write(content, thought: thought, in: vault)
                VaultChangeSignal.post(path)
                WidgetCenter.shared.reloadAllTimelines()
                outcome = .saved
            } catch {
                outcome = .failed("Couldn't save to today's note. \(error.localizedDescription)")
            }
            await MainActor.run { self.finish(outcome) }
        }
    }

    private func finish(_ outcome: Status) {
        status = outcome
        guard outcome == .saved else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.close() }
    }

    func close() {
        context?.completeRequest(returningItems: [], completionHandler: nil)
    }

    /// Writes the share into today's daily note; returns its path.
    nonisolated private static func write(_ content: Content, thought: String, in vault: Vault) throws -> String {
        let path = vault.todayPath()
        let url = vault.url(for: path)
        var text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let note = thought.isEmpty ? "" : " · " + thought
        switch content {
        case .link(let link, let title):
            let line: String
            let scoped = link.isFileURL && link.startAccessingSecurityScopedResource()
            defer { if scoped { link.stopAccessingSecurityScopedResource() } }
            if link.isFileURL, let data = try? Data(contentsOf: link) {
                let name = try vault.saveAttachment(data, named: link.lastPathComponent)
                line = "- [[\(name)]]" + note
            } else {
                let label = title.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
                line = "- [\(label)](\(link.absoluteString))" + note
            }
            text = Vault.appending(line, underHeading: linksHeading, in: text)
        case .text(let words):
            let lines = words.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines)
            let block = (["- " + lines[0] + note] + lines.dropFirst().map { "  " + $0 }).joined(separator: "\n")
            text = append(block, to: text)
        case .photos(let photos):
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyy-MM-dd HHmmss"
            let stamp = format.string(from: .now)
            var embeds: [String] = []
            for (i, data) in photos.enumerated() {
                let ext = Self.isPNG(data) ? "png" : "jpg"
                let name = try vault.saveAttachment(data, named: "Photo \(stamp)\(photos.count > 1 ? "-\(i + 1)" : "").\(ext)")
                embeds.append("![[\(name)]]")
            }
            if !thought.isEmpty { embeds.insert(thought, at: 0) }
            text = append(embeds.joined(separator: "\n"), to: text)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return path
    }

    nonisolated private static func append(_ block: String, to text: String) -> String {
        var out = text
        while out.hasSuffix("\n\n") { out.removeLast() }
        if !out.isEmpty && !out.hasSuffix("\n") { out += "\n" }
        return out + block + "\n"
    }

    nonisolated private static func isPNG(_ data: Data) -> Bool {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47])
    }
}

/// The sheet: what is being saved, a line to add, Save.
struct ShareCard: View {
    let model: ShareModel
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space4) {
            HStack {
                Button("Cancel") { model.close() }
                    .font(.inter(16))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .frame(minHeight: 44)
                Spacer()
                Text("Add to Today")
                    .font(.inter(17, .semibold))
                    .foregroundStyle(Color(token: Tokens.text))
                Spacer()
                saveButton
            }
            preview
            TextField("Add a thought", text: Binding(get: { model.thought }, set: { model.thought = $0 }), axis: .vertical)
                .font(.inter(16))
                .lineLimit(1...4)
                .focused($typing)
                .padding(.horizontal, Tokens.space4)
                .padding(.vertical, Tokens.space3)
                .frame(minHeight: 48)
                .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
                .disabled(model.status != .ready)
            Text(footnote)
                .font(.inter(13))
                .foregroundStyle(Color(token: Tokens.textMuted))
            Spacer(minLength: 0)
        }
        .padding(Tokens.space4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
        .tint(Color(token: Tokens.accent))
    }

    private var saveButton: some View {
        Button { model.save() } label: {
            Group {
                switch model.status {
                case .saving: ProgressView().tint(Color(token: Tokens.textOnAccent))
                case .saved: KoreIcon(name: "Check", size: 20)
                default: Text("Save").font(.inter(16, .semibold))
                }
            }
            .foregroundStyle(Color(token: Tokens.textOnAccent))
            .padding(.horizontal, Tokens.space4)
            .frame(minWidth: 72, minHeight: 40)
            .background(Capsule().fill(Color(token: Tokens.accentFill)))
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(model.status == .ready || model.status == .saving || model.status == .saved ? 1 : 0.4)
        .disabled(model.status != .ready)
        .animation(.snappy, value: model.status)
        .accessibilityLabel(model.status == .saved ? "Saved" : "Save")
    }

    @ViewBuilder private var preview: some View {
        switch model.content {
        case .link(let url, let title):
            row(icon: url.isFileURL ? "Paperclip" : "Link", title: title, detail: url.isFileURL ? "File" : url.host() ?? url.absoluteString)
        case .text(let words):
            row(icon: "Note", title: words, detail: nil)
        case .photos(let photos):
            ScrollView(.horizontal) {
                HStack(spacing: Tokens.space2) {
                    ForEach(Array(photos.enumerated()), id: \.offset) { _, data in
                        if let image = UIImage(data: data) {
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: 96, height: 96)
                                .clipShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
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
                Text(title).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(3)
                if let detail { Text(detail).font(.inter(13)).foregroundStyle(Color(token: Tokens.textMuted)).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .padding(Tokens.space4)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
    }

    private var footnote: String {
        if case .failed(let why) = model.status, model.content != nil { return why }
        if model.status == .saved { return "Saved to today's note." }
        switch model.content {
        case .link(let url, _):
            return url.isFileURL ? "The file goes into attachments, linked from today's note." : "The link goes under Links in today's note."
        case .photos:
            return "The photos go at the end of today's note."
        default:
            return "It goes at the end of today's note."
        }
    }
}

import Photos
import SwiftUI
import UIKit

/// The chat's + menu, as the reference app has it: the camera and the
/// latest photos in a strip on top (a tap adds one to the message), then
/// the other ways to give the chat something to read. Each piece is its own
/// Liquid Glass shape, born out of the composer's glass beside the + and
/// staggered upward with a spring, and folded back into it on close.
struct AddMenu: View {
    struct Actions {
        let camera: () -> Void
        let photos: () -> Void
        let files: () -> Void
        let note: () -> Void
        let today: () -> Void
        /// Nil on an empty chat: nothing to save yet.
        let save: (() -> Void)?
        let newChat: () -> Void
    }

    struct Item: Identifiable {
        let id: String
        let title: String
        let icon: String
        let action: () -> Void
    }

    let menu: AddMenuState
    let chat: ChatController
    let actions: Actions
    let glass: Namespace.ID
    @State private var library = RecentPhotos()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The pieces, top to bottom: the photo strip, then the actions.
    static func count(_ actions: Actions) -> Int { items(actions).count + 1 }

    private static func items(_ actions: Actions) -> [Item] {
        var list = [
            Item(id: "photos", title: "Photos", icon: "Image", action: actions.photos),
            Item(id: "files", title: "Files", icon: "Paperclip", action: actions.files),
            Item(id: "note", title: "Attach a note", icon: "Note", action: actions.note),
            Item(id: "today", title: "Attach today", icon: "CalendarDays", action: actions.today),
        ]
        if let save = actions.save { list.append(Item(id: "save", title: "Save chat as note", icon: "NotePlus", action: save)) }
        list.append(Item(id: "new", title: "New chat", icon: "Pencil", action: actions.newChat))
        return list
    }

    var body: some View {
        if menu.isMounted { pieces }
    }

    private var pieces: some View {
        let items = Self.items(actions), revealed = menu.revealed
        let total = items.count + 1
        return VStack(alignment: .leading, spacing: Tokens.space2) {
            if revealed >= total {
                strip
                    .glassEffect(.regular, in: .rect(cornerRadius: 26))
                    .glassEffectID("add.strip", in: glass)
                    .glassEffectTransition(reduceMotion ? .identity : .matchedGeometry)
                    .transition(.opacity)
                    .padding(.bottom, Tokens.space1)
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                // The last row sits nearest the +: it comes out first.
                if revealed >= items.count - index {
                    row(item)
                        .glassEffectID("add.\(item.id)", in: glass)
                        .glassEffectTransition(reduceMotion ? .identity : .matchedGeometry)
                        .transition(.opacity)
                }
            }
        }
        .task { await library.load() }
        .koreFeedback(.selection, trigger: chat.attachedImages.count)
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Tokens.space2) {
                tile {
                    VStack(spacing: Tokens.space1) {
                        KoreIcon(name: "Camera", size: 26)
                        Text("Camera").font(.inter(12, .medium))
                    }
                    .foregroundStyle(Color(token: Tokens.text))
                }
                .onTapGesture(perform: actions.camera)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Camera")
                switch library.access {
                case .unknown:
                    tile {
                        VStack(spacing: Tokens.space1) {
                            KoreIcon(name: "Image", size: 26)
                            Text("Recent").font(.inter(12, .medium))
                        }
                        .foregroundStyle(Color(token: Tokens.text))
                    }
                    .onTapGesture { Task { await library.ask() } }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel("Show recent photos")
                case .denied:
                    EmptyView()
                case .granted:
                    ForEach(library.assets, id: \.localIdentifier) { asset in
                        RecentPhotoTile(asset: asset, library: library) { image in
                            if let photo = await ChatImage.make(image) { chat.attachedImages.append(photo) }
                        }
                    }
                }
            }
            .padding(Tokens.space2)
        }
        .scrollIndicators(.hidden)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func tile(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(width: 88, height: 88)
            .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
            .contentShape(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
    }

    private func row(_ item: Item) -> some View {
        Button(action: item.action) {
            HStack(spacing: Tokens.space3) {
                KoreIcon(name: item.icon, size: 22).foregroundStyle(Color(token: Tokens.textSecondary))
                Text(item.title).font(.inter(16, .medium)).foregroundStyle(Color(token: Tokens.text))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Tokens.space4)
            .frame(width: 232, height: 48)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

/// The newest photos in the library, for the + sheet's strip. Asks for
/// access only when the user taps the strip, never on its own.
@MainActor
@Observable
final class RecentPhotos {
    enum Access { case unknown, granted, denied }

    private(set) var access: Access = .unknown
    private(set) var assets: [PHAsset] = []
    @ObservationIgnored let manager = PHCachingImageManager()

    func load() async {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized, .limited: fetch()
        case .notDetermined: access = .unknown
        default: access = .denied
        }
    }

    func ask() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        if status == .authorized || status == .limited { fetch() } else { access = .denied }
    }

    private func fetch() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 24
        let result = PHAsset.fetchAssets(with: .image, options: options)
        var found: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in found.append(asset) }
        assets = found
        access = .granted
    }

    /// A square thumbnail, delivered once at the requested size.
    func thumbnail(_ asset: PHAsset, side: CGFloat) async -> UIImage? {
        await withCheckedContinuation { done in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            manager.requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: options) { image, _ in
                done.resume(returning: image)
            }
        }
    }

    /// The photo at the size Claude reads (1568 px on the long edge).
    func full(_ asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { done in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            manager.requestImage(for: asset, targetSize: CGSize(width: 1568, height: 1568), contentMode: .aspectFit, options: options) { image, _ in
                done.resume(returning: image)
            }
        }
    }
}

/// One photo in the strip: tap adds it to the message, with a check that
/// says so.
private struct RecentPhotoTile: View {
    let asset: PHAsset
    let library: RecentPhotos
    let add: (UIImage) async -> Void
    @State private var image: UIImage?
    @State private var added = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        Button {
            guard !added else { return }
            added = true
            Task { @MainActor in if let full = await library.full(asset) { await add(full) } else { added = false } }
        } label: {
            ZStack(alignment: .topTrailing) {
                Color(token: Tokens.surface)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
                if added {
                    KoreIcon(name: "Check", size: 14)
                        .foregroundStyle(Color(token: Tokens.textOnAccent))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color(token: Tokens.accentFill)))
                        .padding(Tokens.space1)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: 88, height: 88)
            .clipShape(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .animation(.koreSnappy, value: added)
        .accessibilityLabel(added ? "Photo added" : "Add photo")
        .task { image = await library.thumbnail(asset, side: 88 * scale) }
    }
}

/// A sent or waiting photo, cropped square with Kore's rounding: from the
/// bytes in the composer, or from its file once sent.
struct PhotoThumb: View {
    var data: Data? = nil
    var name: String? = nil
    let size: CGFloat
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(token: Tokens.surface)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
        .accessibilityLabel("Photo")
        .task(id: name ?? "\(data?.hashValue ?? 0)") {
            let bytes = data, file = name
            image = await Task.detached(priority: .userInitiated) {
                (bytes ?? file.flatMap(ChatImages.data)).flatMap { UIImage(data: $0) }?.preparingForDisplay()
            }.value
        }
    }
}

/// The system camera, for a photo to send.
struct CameraPicker: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        // The simulator has no camera: fall back to the library there.
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.done(info[.originalImage] as? UIImage)
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.done(nil)
            parent.dismiss()
        }
    }
}

/// "Made with AI": every note the chat wrote or changed, newest first, as
/// cards with their opening lines. A tap opens the note.
struct MadeWithAIView: View {
    let open: (String) -> Void
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var items: [Item] = []

    struct Item: Identifiable, Sendable {
        let entry: AIWrites.Entry
        let note: NoteSummary
        var id: String { entry.path }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: Tokens.space3), GridItem(.flexible(), spacing: Tokens.space3)],
                          spacing: Tokens.space3) {
                    ForEach(items) { item in
                        Button { open(item.note.path) } label: { card(item.note, date: item.entry.date) }
                            .buttonStyle(PressScaleStyle())
                            .edgeFade()
                    }
                }
                .padding(Tokens.space4)
                if items.isEmpty {
                    VStack(spacing: Tokens.space3) {
                        KoreIcon(name: "Sparkles", size: 32).foregroundStyle(Color(token: Tokens.accent))
                        Text("Nothing yet").font(.inter(17, .semibold)).foregroundStyle(Color(token: Tokens.text))
                        Text("Notes the chat writes or changes for you collect here.")
                            .font(.inter(15))
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 120)
                    .padding(.horizontal, Tokens.space6)
                }
            }
            .background(Color(token: Tokens.surfaceApp))
            .navigationTitle("Made with AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", image: "Close") }
                        .accessibilityLabel("Close")
                }
            }
        }
        .task {
            let vault = store.vault
            let entries = AIWrites.entries
            items = await Task.detached(priority: .userInitiated) {
                entries.compactMap { entry in vault.summary(of: entry.path).map { Item(entry: entry, note: $0) } }
            }.value
        }
    }

    private func card(_ note: NoteSummary, date: Date) -> some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Text(note.displayTitle)
                .font(.inter(15, .semibold))
                .foregroundStyle(Color(token: Tokens.text))
                .lineLimit(2)
            MetaLine(line: note.preview, size: 13)
                .lineLimit(5)
            Spacer(minLength: 0)
            HStack(spacing: Tokens.space1) {
                KoreIcon(name: "Sparkles", size: 12)
                Text(date.formatted(.relative(presentation: .named)))
            }
            .font(.inter(12))
            .foregroundStyle(Color(token: Tokens.textMuted))
        }
        .padding(Tokens.space3)
        .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous).fill(Color(token: Tokens.surface)))
        .contentShape(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
    }
}

/// The + menu, apart from the chat's page: opened, it draws itself, and not
/// the whole page once for each piece that comes out.
@MainActor @Observable final class AddMenuState {
    private(set) var isOpen = false
    /// Until it has folded away.
    private(set) var isMounted = false
    /// How many pieces are out, counted from the bottom (the composer).
    private(set) var revealed = 0

    /// The menu's pieces come out of the composer one after another, the
    /// nearest first, each on a spring.
    func open(pieces: Int) {
        isOpen = true
        isMounted = true
        if ReduceMotion.isOn {
            withAnimation(.koreFade) { revealed = pieces }
            return
        }
        Task {
            for step in 1...pieces {
                guard isOpen else { return }
                withAnimation(.koreBouncy) { revealed = step }
                try? await Task.sleep(for: .milliseconds(32))
            }
        }
    }

    /// Folds the menu back into the composer and runs `action` as it goes.
    func close(then action: (() -> Void)? = nil) {
        isOpen = false
        withAnimation(.koreSnappy) {
            revealed = 0
        } completion: {
            if !self.isOpen { self.isMounted = false }
        }
        action?()
    }
}

/// Behind the + menu: a tap anywhere else folds it away.
struct AddMenuScrim: View {
    let menu: AddMenuState

    var body: some View {
        ZStack {
            if menu.isOpen {
                Color(token: Tokens.scrim).opacity(0.12)
                    .ignoresSafeArea()
                    .onTapGesture { menu.close() }
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .animation(.koreFade, value: menu.isOpen)
        .koreFeedback(.impact(weight: .light), trigger: menu.isOpen)
    }
}

/// The +, turned to a close while its menu is out.
struct AddMenuButton: View {
    let menu: AddMenuState
    let open: () -> Void

    var body: some View {
        Button {
            if menu.isOpen { menu.close() } else { open() }
        } label: {
            KoreIcon(name: "Plus", size: 22)
                .foregroundStyle(Color(token: Tokens.text))
                .rotationEffect(.degrees(menu.isOpen ? 45 : 0))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .animation(.koreBouncy, value: menu.isOpen)
        .accessibilityLabel(menu.isOpen ? "Close add menu" : "Add")
    }
}

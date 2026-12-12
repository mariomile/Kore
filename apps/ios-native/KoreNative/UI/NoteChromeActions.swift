import SwiftUI

/// The sheets the note page opens over itself: properties, icon, cover. The
/// header and the note menu ask for them through the page's model.
struct NoteChromeSheets: ViewModifier {
    let model: NoteChromeModel
    let note: NoteSummary
    @State private var sheet: ChromeSheet?

    func body(content: Content) -> some View {
        content
            .onAppear { model.present = { sheet = $0 } }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case let .properties(focus): PropertiesSheet(model: model, focus: focus)
                case .addProperty:
                    AddPropertySheet(model: model) { key in
                        // The new field's editor, once this sheet is down.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.sheet = .properties(key) }
                    }
                case .outline: OutlineSheet(model: model)
                case .icon: NoteAppearanceSheet(part: .icon, model: model)
                case .cover: NoteAppearanceSheet(part: .cover, model: model)
                case .types: TypePickerSheet(model: model)
                }
            }
    }
}

/// Icon, cover and privacy, in the note menu as Kore's note actions
/// (mobile/note-actions-menu.tsx). A daily or weekly note is named by its
/// date and has no icon or cover.
enum NoteChromeMenuItems {
    struct Appearance: View {
        let model: NoteChromeModel
        let periodic: Bool

        var body: some View {
            if !periodic {
                let appearance = model.appearance
                Button { model.present(.icon) } label: {
                    Label(appearance.icon == nil ? "Add icon" : "Change icon", image: "Sparkles")
                }
                Button { model.present(.cover) } label: {
                    Label(appearance.cover == nil ? "Add cover" : "Change cover", image: "Image")
                }
            }
        }
    }

    struct Lock: View {
        let model: NoteChromeModel

        var body: some View {
            Button {
                Haptics.impact(.light)
                model.togglePrivate()
            } label: {
                Label(model.isPrivate ? "Unlock note" : "Lock note", image: "Lock")
            }
        }
    }
}

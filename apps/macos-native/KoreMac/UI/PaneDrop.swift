import AppKit
import SwiftUI
import UniformTypeIdentifiers

// A tab carried onto a pane: what the drag holds, where it lands and what the
// pane shows meanwhile.

extension UTType {
    /// A tab being dragged (Info.plist exports it). Its own type, so a note's
    /// text view or a board lane that takes plain text never takes a tab.
    static let koreTab = UTType(exportedAs: "app.kore.native.tab")
}

/// What a dragged tab pill or sidebar tab row carries: which tab it is.
struct TabDrag: Transferable {
    let tab: MacTab.ID

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(contentType: .koreTab) { Data($0.tab.uuidString.utf8) } importing: { data in
            guard let id = UUID(uuidString: String(decoding: data, as: UTF8.self)) else { throw CocoaError(.coderReadCorrupt) }
            return TabDrag(tab: id)
        }
    }
}

/// Where a dragged tab lands on a pane: its middle shows the page there, an
/// edge opens it beside (Tauri's PaneDropZone).
enum PaneZone: Equatable {
    case middle
    case side(PaneTree.Side)
}

/// Where a carried pane or tab would land: the target's half in the
/// accent's soft tint, a dropped tab's with a pill saying where it goes.
final class PanePreview: NSView {
    private let pill = NSHostingView(rootView: DropPill(text: "", icon: "SplitRight"))
    var label: (text: String, icon: String)? {
        didSet {
            if let label { pill.rootView = DropPill(text: label.text, icon: label.icon) }
            pill.isHidden = label == nil
            needsLayout = true
        }
    }

    static func label(for zone: PaneZone) -> (text: String, icon: String) {
        switch zone {
        case .middle: ("Open here", "SplitRight")
        case .side(.left): ("Open on the left", "SplitRight")
        case .side(.right): ("Open on the right", "SplitRight")
        case .side(.top): ("Open above", "SplitDown")
        case .side(.bottom): ("Open below", "SplitDown")
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        pill.sizingOptions = []
        pill.isHidden = true
        addSubview(pill)
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let size = pill.fittingSize
        pill.frame = NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                            width: size.width, height: size.height).integral
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateLayer() {
        guard let layer else { return }
        layer.backgroundColor = MacTokens.ns(.accentSoft).cgColor
        layer.borderColor = MacTokens.ns(.accent).withAlphaComponent(0.55).cgColor
        layer.borderWidth = 2
        layer.cornerRadius = MacTokens.radiusXl
        layer.cornerCurve = .continuous
    }
}

/// The accent pill in a drop preview: where the page will open.
private struct DropPill: View {
    let text: String
    let icon: String

    var body: some View {
        HStack(spacing: 6) {
            KoreIcon(name: icon, size: 14)
            Text(text).font(MacTokens.font(MacTokens.textXs, .medium))
        }
        .foregroundStyle(MacTokens.textOnAccent)
        .padding(.horizontal, MacTokens.space3)
        .frame(height: 28)
        .background(Capsule().fill(MacTokens.accentFill))
        .fixedSize()
    }
}

import AppKit
import SwiftUI

/// Liquid Glass, Kore's way (a mock for Mario's look, off by default): the
/// window's ground is the desktop seen through Kore's own sunken tone, the
/// floating controls (tabs, round buttons, the search pill, the palette)
/// are glass tinted with Kore's surface, and the page and rail stay solid
/// cards, so reading never sits on glass. Tokens, radii and Inter as ever.
enum MacGlass {
    static let key = "kore.mac.glass"
    static var on: Bool { UserDefaults.standard.bool(forKey: key) }
}

extension View {
    /// Glass in `shape` when the glass look is on; else the view as it is.
    func koreGlass<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = true) -> some View {
        modifier(KoreGlass(shape: shape, tint: tint, interactive: interactive))
    }
}

private struct KoreGlass<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color?
    let interactive: Bool
    @AppStorage(MacGlass.key) private var on = false

    func body(content: Content) -> some View {
        if on {
            content.glassEffect(glass, in: shape)
        } else {
            content
        }
    }

    private var glass: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        return interactive ? glass.interactive() : glass
    }
}

/// The window's ground: Kore's sunken tone, or with glass on, the desktop
/// blurred behind the window under that same tone.
struct WindowGround: View {
    @AppStorage(MacGlass.key) private var on = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if on {
            ZStack {
                BehindWindow()
                // The ground stays a step below the page card: in dark a
                // light veil would lift the sidebar above the page and leave
                // the card reading as a hole (Midnight's card is #0a0a0a).
                MacTokens.surfaceApp.opacity(scheme == .dark ? 0.86 : 0.42)
            }
        } else {
            MacTokens.surfaceApp
        }
    }
}

private struct BehindWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// A card floating on glass gets a soft lift; on the solid ground it needs none.
struct CardLift: ViewModifier {
    @AppStorage(MacGlass.key) private var on = false

    func body(content: Content) -> some View {
        content.shadow(color: .black.opacity(on ? 0.10 : 0), radius: on ? 14 : 0, y: on ? 3 : 0)
    }
}

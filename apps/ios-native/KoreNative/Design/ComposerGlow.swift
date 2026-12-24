import SwiftUI

/// The two tones of the composer's light.
struct GlowTones {
    let accent: Color
    let bright: Color
    var isSlate = false

    /// The accent's pair in the page's theme if it is a dark one, else in Dark:
    /// a light theme's ink is too deep to read as light.
    static func of(_ accent: KoreTokensGen.Accent, on theme: KoreTokensGen.Theme?) -> GlowTones {
        let palette = KoreTokensGen.palette(theme.flatMap { $0.isDark ? $0 : nil } ?? .dark, accent)
        return GlowTones(accent: Color(palette.accent), bright: Color(palette.accentHover), isSlate: accent == .slate)
    }

    /// Slate's halo on a light page: its own grey would read as a shadow.
    static let paleSlate = GlowTones(accent: Color(KoreRGBA(0.706, 0.769, 0.867, 1)), bright: Color(KoreRGBA(0.827, 0.875, 0.941, 1)))

    /// Round the turn: one bright side, and a quiet one that never goes out.
    func turn(quiet: Double) -> Gradient {
        let faint = accent.opacity(quiet)
        return Gradient(stops: [
            .init(color: bright, location: 0), .init(color: accent, location: 0.16),
            .init(color: faint, location: 0.38), .init(color: faint, location: 0.62),
            .init(color: accent, location: 0.84), .init(color: bright, location: 1),
        ])
    }
}

extension Appearance {
    /// The chat composer's light, in the accent the app wears. Here rather than
    /// in Appearance.swift, which the widgets and the share sheet compile too.
    static var glow: GlowTones {
        .of(KoreTokensGen.Accent(rawValue: accent.rawValue) ?? .indigo, on: KoreTokensGen.Theme(rawValue: theme.rawValue))
    }
}

extension Color {
    init(_ rgba: KoreRGBA) {
        self.init(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)
    }
}

extension View {
    /// The light that runs around the chat composer while an answer is on its
    /// way: a thin rim and a soft halo, all outside the composer's edge.
    func composerGlow(_ on: Bool, tones: GlowTones, radius: CGFloat) -> some View {
        overlay {
            ZStack {
                if on { ComposerGlow(tones: tones, radius: radius).transition(.opacity) }
            }
            .animation(ComposerGlowMotion.fade, value: on)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// How the light comes and goes, and the edge it covers with it.
enum ComposerGlowMotion {
    static let fade = Animation.easeInOut(duration: 0.45)
}

private struct ComposerGlow: View {
    let tones: GlowTones
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    /// How far out the halo reaches before it has faded.
    private static let reach: CGFloat = 40

    var body: some View {
        let pale = tones.isSlate && scheme == .light
        GeometryReader { geo in
            ZStack {
                light(pale ? .paleSlate : tones, quiet: 0.55, in: geo.size)
                    .mask { halo }
                    .opacity(scheme == .dark ? 0.7 : pale ? 0.5 : 0.6)
                light(tones, quiet: 0.62, in: geo.size)
                    .mask { Ring(radius: radius, width: 1.5).fill(style: FillStyle(eoFill: true)).padding(Self.reach) }
            }
            .frame(width: geo.size.width + Self.reach * 2, height: geo.size.height + Self.reach * 2)
            .offset(x: -Self.reach, y: -Self.reach)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 4.2).repeatForever(autoreverses: false)) { turning = true }
        }
    }

    /// A square of light turned, then pressed to the composer's proportions, so
    /// it doesn't jump along the long edges. Only the turn animates: no body is
    /// evaluated per frame.
    private func light(_ tones: GlowTones, quiet: Double, in size: CGSize) -> some View {
        let flat = size.height / max(size.width, 1)
        let side = hypot(size.width + Self.reach * 2, (size.height + Self.reach * 2) / max(flat, 0.01))
        return Color.clear.overlay {
            AngularGradient(gradient: tones.turn(quiet: quiet), center: .center)
                .frame(width: side, height: side)
                .rotationEffect(.degrees(turning ? 360 : 0))
                .scaleEffect(y: flat)
        }
    }

    /// The composer's shape a little larger and out of focus, less the composer.
    /// It stands still, so it is drawn once.
    private var halo: some View {
        RoundedRectangle(cornerRadius: radius + 4, style: .continuous)
            .padding(Self.reach - 4)
            .blur(radius: 12)
            .mask { Ring(radius: radius, width: Self.reach).fill(style: FillStyle(eoFill: true)).padding(Self.reach) }
            .drawingGroup()
    }
}

/// The band outside a rounded rectangle's edge, for an even-odd fill.
private struct Ring: Shape {
    let radius: CGFloat
    let width: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
        path.addPath(Path(roundedRect: rect.insetBy(dx: -width, dy: -width), cornerRadius: radius + width, style: .continuous))
        return path
    }
}

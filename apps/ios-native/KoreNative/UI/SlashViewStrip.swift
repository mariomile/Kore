import SwiftUI

/// What each view shows, by its type's tag then its id, once read.
@MainActor @Observable
final class SlashGlances {
    var byType: [String: [String: ViewGlance]] = [:]
}

/// A type's views in the slash menu: its name over cards that scroll
/// sideways, each with its first notes drawn small.
struct SlashViewStrip: View {
    static let height = headingHeight + cardHeight + Tokens.space2
    private static let headingHeight: CGFloat = 32
    private static let cardHeight = ViewGlancePicture.height + 36
    private static let cardWidth: CGFloat = 138

    let name: String
    let type: NoteType?
    let views: [SlashView]
    let glances: SlashGlances
    let pick: (SlashView) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Tokens.space2) {
                if let type { mark(type) }
                Text(name).font(.kore(.secondary, .medium)).foregroundStyle(Color(token: Tokens.textSecondary)).lineLimit(1)
            }
            .padding(.horizontal, Tokens.space3)
            .frame(height: Self.headingHeight)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Tokens.space2) {
                    ForEach(views, id: \.id, content: card)
                }
                .padding(.horizontal, Tokens.space1)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .padding(.bottom, Tokens.space2)
        }
    }

    @ViewBuilder private func mark(_ type: NoteType) -> some View {
        if let glyph = type.glyph {
            Text(glyph).font(.kore(.secondary))
        } else {
            KoreIcon(name: type.symbol ?? "Sym-widget", size: 16).foregroundStyle(Color(token: Tokens.textSecondary))
        }
    }

    private func card(_ view: SlashView) -> some View {
        let glance = glances.byType[view.type.tag]?[view.id ?? ""]
        return Button { pick(view) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ViewGlancePicture(glance: glance, look: .phone)
                HStack(spacing: 6) {
                    KoreIcon(name: view.layout.icon, size: 16).foregroundStyle(Color(token: Tokens.textSecondary))
                    Text(view.name).font(.kore(.control, .medium)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
                    Spacer(minLength: 0)
                    if let glance { Text("\(glance.count)").font(.kore(.secondary)).monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted)) }
                }
                .padding(.horizontal, Tokens.space1)
            }
            .frame(width: Self.cardWidth, height: Self.cardHeight, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(glance.map { "\(view.name), \(noteCountLabel($0.count))" } ?? view.name)
        .accessibilityIdentifier("slash.view")
    }
}

extension ViewGlancePicture.Look {
    @MainActor static var phone: Self {
        Self(ground: Color(token: Tokens.surfaceApp), edge: Color(token: Tokens.border), text: Color(token: Tokens.textSecondary), mark: Color(token: Tokens.textSecondary),
             tile: Color(token: Tokens.surfaceActive), line: .inter(8.5), dot: { Color(token: Tokens.optionDot($0)) })
    }
}

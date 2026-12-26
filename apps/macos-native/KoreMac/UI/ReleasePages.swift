import SwiftUI

/// A tour's pages side by side: the trackpad or the arrows turn one at a
/// time, and none turns by itself.
struct ReleasePages: View {
    let stops: [ReleaseTour.Stop]
    /// The page in front.
    @Binding var shown: String?

    /// The picture's height with room to spare, and in the shortest window.
    static let picture: CGFloat = 296, leastPicture: CGFloat = 96
    /// Date, title and three lines of text, at the interface's text size.
    static var caption: CGFloat { 132 * MacAppearance.uiScale }

    /// Pages slide; under Reduce Motion they change at once.
    static var turn: Animation? { MacTokens.reduceMotion ? nil : MacTokens.snappy }

    var body: some View {
        let front = shown ?? stops.first?.id
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: MacTokens.space3) {
                ForEach(stops) { stop in
                    ReleaseStopView(stop: stop, alone: stops.count == 1, shown: stop.id == front)
                        .containerRelativeFrame(.horizontal)
                        .accessibilityHidden(stop.id != front)
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.never)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
        .scrollPosition(id: $shown)
        .frame(minHeight: Self.leastPicture + Self.caption, maxHeight: Self.picture + Self.caption)
    }
}

private struct ReleaseStopView: View {
    let stop: ReleaseTour.Stop
    let alone: Bool
    let shown: Bool

    var body: some View {
        switch stop {
        case .page(let page): ReleaseHighlightPage(page: page)
        case .rest(let rest): ReleaseRestPage(rest: rest, title: alone ? "What changed" : "Everything else", shown: shown)
        }
    }
}

/// One new thing: its picture, then what it is.
private struct ReleaseHighlightPage: View {
    let page: ReleaseTour.Page

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReleasePicture(picture: page.picture, icon: page.highlight.icon)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                ReleaseHeading(caption: ReleaseTour.Rest.caption(page.version, page.date), title: page.highlight.title)
                Text(page.highlight.detail)
                    .font(MacTokens.font(MacTokens.textSm))
                    .foregroundStyle(MacTokens.textSecondary)
                    .lineSpacing(3)
            }
            .padding(.horizontal, 10)
            .padding(.top, MacTokens.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: ReleasePages.caption, alignment: .top)
            .accessibilityElement(children: .combine)
        }
    }
}

/// Every change without a page, by version and kind. ↑ and ↓ scroll it.
private struct ReleaseRestPage: View {
    let rest: [ReleaseTour.Rest]
    let title: String
    let shown: Bool
    @State private var position = ScrollPosition(edge: .top)
    @State private var offset = Offset()

    /// Where the list stands, for ↑ and ↓: not observed, so scrolling redraws nothing.
    private final class Offset { var y: CGFloat = 0 }

    private static let fade: CGFloat = 36

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            ReleaseHeading(caption: ReleaseTour.Rest.span(rest), title: title)
                .accessibilityElement(children: .combine)
                .padding(.horizontal, 10)
                .padding(.top, MacTokens.space2)
            PageScroll {
                VStack(alignment: .leading, spacing: MacTokens.space5) {
                    ForEach(rest) { ReleaseRestList(rest: $0, named: rest.count > 1) }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, Self.fade)
                // Short lines start under the title too.
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { offset.y = $1 }
            // The last lines fade: there is more below.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                }
            }
        }
        .background {
            if shown {
                arrow(.upArrow, by: -80)
                arrow(.downArrow, by: 80)
            }
        }
    }

    private func arrow(_ key: KeyEquivalent, by step: CGFloat) -> some View {
        Button("") { withAnimation(ReleasePages.turn) { position.scrollTo(y: max(0, offset.y + step)) } }
            .keyboardShortcut(key, modifiers: [])
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct ReleaseRestList: View {
    let rest: ReleaseTour.Rest
    /// Several versions share the page: each says which it is.
    let named: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            if named {
                Text(ReleaseTour.Rest.caption(rest.version, rest.date))
                    .font(MacTokens.font(MacTokens.textSm, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(MacTokens.text)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(rest.groups, id: \.kind) { group in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        KoreIcon(name: group.kind.icon, size: 14)
                        Text(group.kind.title).font(MacTokens.font(MacTokens.textXs, .medium))
                    }
                    .foregroundStyle(MacTokens.textMuted)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    ForEach(group.lines, id: \.self) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            if let title = line.title {
                                Text(title).font(MacTokens.font(MacTokens.textSm, .medium)).foregroundStyle(MacTokens.text)
                            }
                            Text(line.text)
                                .font(MacTokens.font(MacTokens.textSm))
                                .foregroundStyle(MacTokens.textSecondary)
                                .lineSpacing(3)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

private struct ReleaseHeading: View {
    let caption: String
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(caption)
                .font(MacTokens.font(MacTokens.textXs))
                .monospacedDigit()
                .foregroundStyle(MacTokens.textMuted)
            Text(title)
                .font(MacTokens.font(MacTokens.textXl, .semibold))
                .foregroundStyle(MacTokens.text)
                .accessibilityAddTraits(.isHeader)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }
}

/// A highlight's picture for the window's appearance, whole, on the stage it
/// was drawn on, so a shorter window only shows more stage around it. Until a
/// waiting version's picture arrives its icon stands there.
struct ReleasePicture: View {
    let picture: Changelog.Picture
    let icon: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let url = scheme == .dark ? picture.dark : picture.light
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else if phase.error != nil || !url.isFileURL {
                KoreIcon(name: icon, size: 40).foregroundStyle(MacTokens.textMuted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MacTokens.stage)
        .accessibilityHidden(true)
    }
}

/// Previous, a dot for each page, next. ← and → do the same.
struct ReleasePageBar: View {
    let stops: [ReleaseTour.Stop]
    @Binding var shown: String?

    /// From one dot to the next.
    private static let slot: CGFloat = 20

    private var index: Int { stops.firstIndex { $0.id == shown } ?? 0 }

    var body: some View {
        HStack(spacing: 0) {
            step(-1, icon: "ChevronLeft", key: .leftArrow, help: "Previous")
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                ForEach(Array(stops.enumerated()), id: \.element.id) { place, _ in
                    Button { turn(to: place) } label: {
                        Circle().fill(MacTokens.textMuted).frame(width: 7, height: 7)
                            .frame(width: Self.slot, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.korePlain)
                    .accessibilityLabel("Page \(place + 1) of \(stops.count)")
                    .accessibilityAddTraits(place == index ? .isSelected : [])
                }
            }
            // The page in front has a longer dot, which slides to the next.
            .overlay(alignment: .leading) {
                Capsule().fill(MacTokens.text).frame(width: 18, height: 7).frame(width: Self.slot)
                    .offset(x: CGFloat(index) * Self.slot)
                    .animation(ReleasePages.turn, value: index)
                    .allowsHitTesting(false)
            }
            Spacer(minLength: 0)
            step(1, icon: "ChevronRight", key: .rightArrow, help: "Next")
        }
        .padding(.horizontal, MacTokens.space1)
        .frame(height: 36)
    }

    private func turn(to place: Int) {
        withAnimation(ReleasePages.turn) { shown = stops[place].id }
    }

    private func step(_ way: Int, icon: String, key: KeyEquivalent, help: String) -> some View {
        let there = stops.indices.contains(index + way)
        return Button { turn(to: index + way) } label: {
            KoreIcon(name: icon, size: 16)
                .foregroundStyle(MacTokens.textSecondary)
                .frame(width: 32, height: 32)
                .background(Circle().fill(MacTokens.surfaceHover))
                .contentShape(Circle())
        }
        .buttonStyle(.korePlain)
        .keyboardShortcut(key, modifiers: [])
        .opacity(there ? 1 : 0.35)
        .disabled(!there)
        .iconHelp(help)
    }
}

import SwiftUI

/// A tour's pages side by side: a swipe turns one at a time, and none turns
/// by itself.
struct ReleasePages: View {
    let stops: [ReleaseTour.Stop]
    /// The page in front.
    @Binding var shown: String?
    /// The picture's shape (scripts/whats-new.py draws it so).
    private static let shape: CGFloat = 376 / 358

    var body: some View {
        let front = shown ?? stops.first?.id
        GeometryReader { geo in
            let width = max(0, geo.size.width - 2 * KoreLayout.margin)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Tokens.space3) {
                    ForEach(stops) { stop in
                        ReleaseStopView(stop: stop, alone: stops.count == 1, picture: width * Self.shape)
                            .frame(width: width, height: geo.size.height, alignment: .top)
                            .accessibilityHidden(stop.id != front)
                    }
                }
                .scrollTargetLayout()
            }
            .safeAreaPadding(.horizontal, KoreLayout.margin)
            .scrollIndicators(.never)
            .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
            .scrollPosition(id: $shown)
        }
    }
}

private struct ReleaseStopView: View {
    let stop: ReleaseTour.Stop
    let alone: Bool
    /// The picture's height with room to spare.
    let picture: CGFloat

    var body: some View {
        switch stop {
        case .page(let page): ReleaseHighlightPage(page: page, picture: picture)
        case .rest(let rest): ReleaseRestPage(rest: rest, title: alone ? "What changed" : "Everything else")
        }
    }
}

/// One new thing: its picture, then what it is.
private struct ReleaseHighlightPage: View {
    let page: ReleaseTour.Page
    let picture: CGFloat
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        if textSize.isAccessibilitySize {
            PageScroll { ReleaseHighlight(page: page, picture: picture) }
        } else {
            ReleaseHighlight(page: page, picture: picture)
        }
    }
}

/// The words take what they need; on a small phone the picture gives way.
private struct ReleaseHighlight: View {
    let page: ReleaseTour.Page
    let picture: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReleasePicture(picture: page.picture, icon: page.highlight.icon)
                .frame(minHeight: picture / 3, idealHeight: picture, maxHeight: picture)
                .clipShape(RoundedRectangle(cornerRadius: Tokens.radius2xl, style: .continuous))
            VStack(alignment: .leading, spacing: Tokens.space1) {
                ReleaseHeading(caption: ReleaseTour.Rest.caption(page.version, page.date), title: page.highlight.title)
                Text(page.highlight.detail)
                    .font(.kore(.body))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineSpacing(3)
            }
            .padding(.horizontal, Tokens.space1)
            .padding(.top, Tokens.space4)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }
}

/// Every change without a page, by version and kind.
private struct ReleaseRestPage: View {
    let rest: [ReleaseTour.Rest]
    let title: String

    private static let fade: CGFloat = 36

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space3) {
            ReleaseHeading(caption: ReleaseTour.Rest.span(rest), title: title)
                .accessibilityElement(children: .combine)
                .padding(.top, Tokens.space2)
            PageScroll {
                VStack(alignment: .leading, spacing: Tokens.space5) {
                    ForEach(rest) { release in
                        VStack(alignment: .leading, spacing: Tokens.space3) {
                            if rest.count > 1 {
                                Text(ReleaseTour.Rest.caption(release.version, release.date))
                                    .font(.kore(.row, .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(Color(token: Tokens.text))
                                    .accessibilityAddTraits(.isHeader)
                            }
                            ReleaseRestGroups(groups: release.groups)
                        }
                    }
                }
                .padding(.bottom, Self.fade)
                // Short lines start under the title too.
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            // The last lines fade: there is more below.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
                }
            }
        }
        .padding(.horizontal, Tokens.space1)
    }
}

/// A version's changes as text, under New, Faster and Fixed.
struct ReleaseRestGroups: View {
    let groups: [ReleaseTour.Rest.Group]

    var body: some View {
        ForEach(groups, id: \.kind) { group in
            VStack(alignment: .leading, spacing: Tokens.space2) {
                HStack(spacing: Tokens.space1) {
                    KoreIcon(name: group.kind.icon, size: 14)
                    Text(group.kind.title).font(.kore(.secondary, .medium))
                }
                .foregroundStyle(Color(token: Tokens.textMuted))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                ForEach(group.lines, id: \.self) { line in
                    VStack(alignment: .leading, spacing: 2) {
                        if let title = line.title {
                            Text(title).font(.kore(.row, .medium)).foregroundStyle(Color(token: Tokens.text))
                        }
                        Text(line.text)
                            .font(.kore(.row))
                            .foregroundStyle(Color(token: Tokens.textSecondary))
                            .lineSpacing(2)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

private struct ReleaseHeading: View {
    let caption: String
    let title: String
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(caption)
                .font(.kore(.control))
                .monospacedDigit()
                .foregroundStyle(Color(token: Tokens.textMuted))
            Text(title)
                .font(Font(UIFontMetrics(forTextStyle: .title2).scaledFont(for: Tokens.inter(24, .semibold))))
                .foregroundStyle(Color(token: Tokens.text))
                .accessibilityAddTraits(.isHeader)
        }
        .lineLimit(textSize.isAccessibilitySize ? nil : 1)
        .minimumScaleFactor(0.8)
    }
}

/// A highlight's picture for the phone's appearance, whole, on the stage it
/// was drawn on, so a lower one only shows more stage beside it.
private struct ReleasePicture: View {
    let picture: Changelog.Picture
    let icon: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        AsyncImage(url: scheme == .dark ? picture.dark : picture.light) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else if phase.error != nil {
                KoreIcon(name: icon, size: 40).foregroundStyle(Color(token: Tokens.textMuted))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(token: Tokens.stage))
        .accessibilityHidden(true)
    }
}

/// A dot for each page, and a longer one that slides to the page in front.
/// VoiceOver turns the pages here, both ways.
struct ReleaseDots: View {
    let stops: [ReleaseTour.Stop]
    @Binding var shown: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// From one dot to the next.
    private static let slot: CGFloat = 20

    var body: some View {
        let index = stops.firstIndex { $0.id == shown } ?? 0
        HStack(spacing: 0) {
            ForEach(stops) { _ in
                Circle().fill(Color(token: Tokens.textMuted)).frame(width: 7, height: 7).frame(width: Self.slot)
            }
        }
        .decoration(alignment: .leading) {
            Capsule().fill(Color(token: Tokens.text)).frame(width: 18, height: 7).frame(width: Self.slot)
                .offset(x: CGFloat(index) * Self.slot)
                .animation(reduceMotion ? nil : .koreSnappy, value: index)
        }
        .frame(maxWidth: .infinity, minHeight: 32)
        .accessibilityElement()
        .accessibilityLabel("Page \(index + 1) of \(stops.count)")
        .accessibilityAdjustableAction { direction in
            let next = direction == .increment ? index + 1 : index - 1
            if stops.indices.contains(next) { shown = stops[next].id }
        }
    }
}

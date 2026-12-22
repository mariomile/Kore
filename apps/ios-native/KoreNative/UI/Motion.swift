import SwiftUI

// Kore's motion pieces on Apple's own animation APIs (TextRenderer,
// scrollTransition, springs). Each one stands still under Reduce Motion.

// MARK: - Thinking glow

/// The light that runs around the chat composer while a reply is on its way
/// and no words have arrived: the accent glow's colours on an angular
/// gradient that turns slowly, a soft blurred halo under a thin line.
/// Under Reduce Motion it stays still.
struct ThinkingGlow: View {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        GeometryReader { geo in
            // A square wide enough to cover the composer and its halo at any angle; only
            // the turn animates, so no body is evaluated per frame.
            let side = hypot(geo.size.width + 2 * SoftRing.room, geo.size.height + 2 * SoftRing.room)
            let light = AngularGradient(colors: (Tokens.glow + [Tokens.glow[0]]).map { Color(token: $0) }, center: .center)
                .frame(width: side, height: side)
                .rotationEffect(.degrees(turning ? 360 : 0))
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                light.mask(SoftRing(shape: shape))
                light.mask(shape.strokeBorder(lineWidth: 2))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 3.2).repeatForever(autoreverses: false)) { turning = true }
        }
    }
}

/// The halo's ring, blurred once into a picture: only the light behind it
/// turns, so no frame pays for the blur.
private struct SoftRing: View {
    let shape: RoundedRectangle
    /// Room for the blur to run out in.
    static let room = Tokens.space6 + Tokens.space3

    var body: some View {
        shape.strokeBorder(lineWidth: 10)
            .padding(Self.room)
            .blur(radius: 12)
            .drawingGroup()
            .padding(-Self.room)
    }
}

// MARK: - Streaming words

/// When a run of a streaming reply arrived, in seconds (reference date).
private struct WordBirth: TextAttribute {
    let time: Double
}

/// Draws newly arrived words fading and sharpening into place, rising a
/// few points as they settle; everything else is drawn as is.
private struct ArrivingWordsRenderer: TextRenderer {
    var now: Double
    static let duration = 0.32

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for line in layout {
            for run in line {
                guard let birth = run[WordBirth.self] else { ctx.draw(run); continue }
                let p = min(1, max(0, (now - birth.time) / Self.duration))
                if p >= 1 { ctx.draw(run); continue }
                let eased = 1 - pow(1 - p, 3)
                var copy = ctx
                copy.opacity = eased
                copy.addFilter(.blur(radius: (1 - eased) * 5))
                copy.translateBy(x: 0, y: (1 - eased) * 3)
                copy.draw(run)
            }
        }
    }
}

/// A block of a reply. While its message streams, the words that arrive
/// fade and sharpen in one after another instead of jumping onto the page.
/// Only the young tail is animated: text older than a third of a second is
/// a plain `Text`, and a block that is not growing runs no timeline.
struct StreamingText: View {
    let text: AttributedString
    /// The message is streaming and Reduce Motion is off.
    let animate: Bool
    /// Characters before this offset are settled.
    @State private var settled = 0
    /// Where each young word ends, and when it shows.
    @State private var words: [(end: Int, time: Double)] = []

    private static let stagger = 0.035

    var body: some View {
        Group {
            if words.isEmpty {
                Text(text)
            } else {
                TimelineView(.animation) { context in
                    composed.textRenderer(ArrivingWordsRenderer(now: context.date.timeIntervalSinceReferenceDate))
                }
            }
        }
        .onAppear { settled = text.characters.count }
        .onChange(of: text.characters.count) { old, new in arrived(old: old, new: new) }
        // Once the last word has settled, back to a plain Text.
        .task(id: words.last?.time) {
            guard let last = words.last?.time else { return }
            let wait = last + ArrivingWordsRenderer.duration - Date.timeIntervalSinceReferenceDate + 0.05
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, words.last?.time == last else { return }
            settled = text.characters.count
            words = []
        }
    }

    private func arrived(old: Int, new: Int) {
        guard animate, new > old, new > settled else {
            // Shrank (a `**` closed and its marks vanished) or not streaming:
            // settle everything.
            settled = new
            words = []
            return
        }
        let now = Date.timeIntervalSinceReferenceDate
        let chars = Array(text.characters)
        var start = max(words.last?.end ?? settled, settled)
        // Words queue one after another, but never lag the stream by more
        // than a beat: a fast burst compresses.
        var time = max(now, min((words.last?.time ?? now) + Self.stagger, now + 0.12))
        while start < new {
            var end = start
            while end < new, chars[end].isWhitespace { end += 1 }
            while end < new, !chars[end].isWhitespace { end += 1 }
            words.append((end, time))
            time += Self.stagger
            start = end
        }
    }

    /// The settled text, then each young word tagged with its time.
    private var composed: Text {
        let chars = text.characters
        let count = chars.count
        func slice(_ a: Int, _ b: Int) -> AttributedString {
            AttributedString(text[chars.index(chars.startIndex, offsetBy: a)..<chars.index(chars.startIndex, offsetBy: b)])
        }
        var from = min(settled, count)
        var out = Text(slice(0, from))
        for word in words where word.end > from {
            let end = min(word.end, count)
            out = Text("\(out)\(Text(slice(from, end)).customAttribute(WordBirth(time: word.time)))")
            from = end
        }
        if from < count { out = Text("\(out)\(Text(slice(from, count)))") }
        return out
    }
}

// MARK: - Strikethrough sweep

/// A task's text, struck through by a line that sweeps left to right
/// across each line in turn as `progress` goes from 0 to 1.
struct StrikeSweep: TextRenderer, Animatable {
    var progress: Double
    let color: Color

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for line in layout { ctx.draw(line) }
        guard progress > 0 else { return }
        let lines = Array(layout)
        var remaining = lines.reduce(0) { $0 + $1.typographicBounds.width } * progress
        for line in lines where remaining > 0 {
            let bounds = line.typographicBounds
            let width = min(bounds.width, remaining)
            remaining -= width
            // Across the middle of the lower-case letters.
            let y = bounds.origin.y - bounds.ascent * 0.3
            ctx.fill(Path(CGRect(x: bounds.origin.x, y: y - 0.6, width: width, height: 1.2)), with: .color(color))
        }
    }
}

// MARK: - Lists

extension View {
    /// Rows and cards ease back as they reach the top or bottom edge of a
    /// scroll view: a touch smaller and lighter, in full at rest. Under
    /// Reduce Motion only the fade remains, lighter.
    func edgeFade() -> some View { modifier(EdgeFade()) }
}

private struct EdgeFade: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.scrollTransition(.interactive, axis: .vertical) { view, phase in
            view
                .scaleEffect(phase.isIdentity || reduceMotion ? 1 : 0.95)
                .opacity(phase.isIdentity ? 1 : reduceMotion ? 0.85 : 0.6)
        }
    }
}

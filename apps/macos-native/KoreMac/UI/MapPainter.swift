import AppKit
import SwiftUI

/// Draws the vault's map. The dots, the grounds and the links are kept as
/// paths in the map's own units and only moved with the camera, so a pan or a
/// flight costs no geometry; what is near the pointer is made as it is drawn.
@MainActor
final class MapPainter {
    private var grounds: [Ground: Path] = [:]
    private var strands: [Strand: [Path]] = [:]
    private var dots: (key: Dots, isLit: Set<Int>?, isFull: [Bool], paths: [DotSet: Path])?
    private var crossings: (key: Pair, paths: [Path])?
    private var map: UUID?

    private struct Ground: Hashable { let group: Int, pad: Double }
    private struct Strand: Hashable { let group: Int, isAll: Bool }
    private struct Pair: Hashable { let first: Int, second: Int }
    private struct Dots: Hashable { let palette: UUID, share: Double, smallest: Double, isPointed: Bool }
    private struct DotSet: Hashable { let slot: Int, isFull: Bool }

    func draw(_ scene: MapScene, palette: MapPalette, in context: GraphicsContext) {
        if map != scene.map.id {
            (map, grounds, strands, dots, crossings) = (scene.map.id, [:], [:], nil, nil)
        }
        let isDark = context.environment.colorScheme == .dark
        for line in scene.lines {
            let path = Path { path in
                path.move(to: line.start)
                path.addQuadCurve(to: line.end, control: line.bend)
            }
            context.stroke(path, with: .color(MacTokens.text.opacity(line.opacity)), style: StrokeStyle(lineWidth: line.width, lineCap: .round))
        }
        // Points of the map from here on: widths and sizes are over the scale.
        var world = context
        world.translateBy(x: scene.camera.origin.x, y: scene.camera.origin.y)
        world.scaleBy(x: scene.camera.scale, y: scene.camera.scale)
        if scene.map.isGrouped { drawGrounds(scene, in: world) }
        drawLinks(scene, isDark: isDark, in: world)
        drawDots(scene, palette: palette, in: world)
        for tag in scene.tags { draw(tag, in: context) }
        drawNames(scene, in: context)
    }

    // MARK: Grounds

    private func drawGrounds(_ scene: MapScene, in world: GraphicsContext) {
        let scale = scene.camera.scale, pad = Self.step(MapScene.pad(at: scale) / scale)
        let view = CGRect(origin: .zero, size: scene.state.size).insetBy(dx: -40, dy: -40)
        for group in scene.map.groups.indices where scene.boxes[group].intersects(view) {
            let key = Ground(group: group, pad: pad), path = grounds[key] ?? circles(scene.map.groups[group].members, on: scene.map) { $0 + pad }
            grounds[key] = path
            // Over the lines that end in it.
            world.fill(path, with: .color(MacTokens.surface))
            let tone = group == scene.pointedGroup ? MacTokens.surfaceActive : MacTokens.surfaceHover
            world.fill(path, with: .color(tone.opacity(scene.full[group] ? 1 : 0.45)))
        }
        // The sizes passed through on the way are not kept.
        if grounds.count > scene.map.groups.count * 4 { grounds = grounds.filter { $0.key.pad == pad } }
    }

    private func circles(_ notes: some Sequence<Int>, on map: VaultMap, radius: (Double) -> Double) -> Path {
        Path { path in
            for note in notes {
                let size = radius(map.radii[note])
                path.addEllipse(in: CGRect(x: map.arrangement.x[note] - size, y: map.arrangement.y[note] - size, width: 2 * size, height: 2 * size))
            }
        }
    }

    /// Sizes that follow the scale change in steps of 6%, too small to see,
    /// so a flight uses a path for more than one frame.
    private static func step(_ size: Double) -> Double { pow(1.06, (log(size) / log(1.06)).rounded()) }

    // MARK: Links

    private func drawLinks(_ scene: MapScene, isDark: Bool, in world: GraphicsContext) {
        let scale = scene.camera.scale, zoom = scene.zoom, map = scene.map
        let rest = scene.pointedNote != nil || scene.state.lit != nil ? 0.35 : 1
        let shown = map.groups.indices.filter { scene.full[$0] && scene.isOnScreen($0) }
        stroke(shown.flatMap { strand($0, isAll: false, on: map) }, opacity: (isDark ? 0.2 : 0.17) * rest * (zoom > 1.4 ? 1.7 : 1), width: min(1, 0.5 + scale * 0.3) / scale, in: world)
        if zoom > 1.7 {
            stroke(shown.flatMap { strand($0, isAll: true, on: map) }, opacity: (isDark ? 0.15 : 0.13) * min(1, zoom - 1.7) * rest, width: 0.75 / scale, in: world)
        }
        if let note = scene.pointedNote {
            for (isInside, opacity, width) in [(true, 0.7, 1.3), (false, 0.3, 1)] {
                let links = map.linked(with: note).filter { (map.group(of: $0) == map.group(of: note)) == isInside }.map { VaultLinks.Link(note, $0) }
                stroke(Self.lines(links, on: map), opacity: opacity, width: width / scale, in: world)
            }
        } else if case .pair(let first, let second) = scene.state.scope {
            let key = Pair(first: first, second: second)
            if crossings?.key != key { crossings = (key, Self.lines(map.crossings(first, second), on: map)) }
            stroke(crossings?.paths ?? [], opacity: isDark ? 0.4 : 0.3, width: 0.8 / scale, in: world)
        }
    }

    private func strand(_ group: Int, isAll: Bool, on map: VaultMap) -> [Path] {
        let key = Strand(group: group, isAll: isAll)
        if let paths = strands[key] { return paths }
        let paths = Self.lines(isAll ? map.geometry.inside[group] : map.geometry.strongest[group], on: map)
        strands[key] = paths
        return paths
    }

    /// A single path with thousands of crossings makes Core Graphics work out
    /// where they all meet: each path takes few enough.
    private static func lines(_ links: some Collection<VaultLinks.Link>, on map: VaultMap) -> [Path] {
        var paths: [Path] = []
        for (place, link) in links.enumerated() {
            if place % 128 == 0 { paths.append(Path()) }
            paths[paths.count - 1].move(to: map.point(of: link.first))
            paths[paths.count - 1].addLine(to: map.point(of: link.second))
        }
        return paths
    }

    /// The strength is given to all of them at once, so crossings weigh the same.
    private func stroke(_ paths: [Path], opacity: Double, width: Double, in world: GraphicsContext) {
        guard !paths.isEmpty else { return }
        var together = world
        together.opacity = opacity
        together.drawLayer { layer in
            for path in paths { layer.stroke(path, with: .color(MacTokens.text), lineWidth: width) }
        }
    }

    // MARK: Dots

    private func drawDots(_ scene: MapScene, palette: MapPalette, in world: GraphicsContext) {
        let paths = dotPaths(scene, palette: palette)
        for isFull in [false, true] {
            for (slot, entry) in palette.entries.enumerated() {
                guard let path = paths[DotSet(slot: slot, isFull: isFull)] else { continue }
                world.fill(path, with: .color(Color.graph(entry.color).opacity(isFull ? 1 : 0.2)))
            }
        }
        guard let note = scene.pointedNote else { return }
        let at = scene.map.point(of: note), scale = scene.camera.scale
        let circle = { (radius: Double) in Path(ellipseIn: CGRect(x: at.x - radius / scale, y: at.y - radius / scale, width: 2 * radius / scale, height: 2 * radius / scale)) }
        world.fill(circle(scene.dot(note) + 2), with: .color(.graph(palette.color(of: note))))
        world.stroke(circle(scene.dot(note) + 5), with: .color(MacTokens.text), lineWidth: 1.5 / scale)
    }

    private func dotPaths(_ scene: MapScene, palette: MapPalette) -> [DotSet: Path] {
        let share = MapScene.dotShare(at: scene.zoom)
        let key = Dots(palette: palette.id, share: share, smallest: Self.step(MapScene.smallestDot / scene.camera.scale), isPointed: scene.pointedNote != nil)
        if let dots, dots.key == key, dots.isFull == scene.full, dots.isLit == scene.state.lit { return dots.paths }
        let sets = Dictionary(grouping: scene.map.notes.indices) { DotSet(slot: palette.slots[$0], isFull: scene.isFull(note: $0)) }
        let paths = sets.mapValues { circles($0, on: scene.map) { max(key.smallest, $0 * share) } }
        dots = (key, scene.state.lit, scene.full, paths)
        return paths
    }

    // MARK: Names

    private func draw(_ tag: MapScene.Tag, in context: GraphicsContext) {
        let ground = Path(roundedRect: tag.box.insetBy(dx: tag.isExit ? -9 : -5, dy: 0), cornerRadius: tag.box.height / 2)
        context.fill(ground, with: .color(MacTokens.surface.opacity(tag.isExit ? 1 : 0.9)))
        if tag.isExit { context.fill(ground, with: .color(MacTokens.surfaceHover)) }
        var words = context
        words.opacity = tag.isFaded ? 0.4 : 1
        words.draw(Text(tag.name).font(Self.font(tag.isExit ? .exit : .group)).foregroundStyle(MacTokens.text), at: CGPoint(x: tag.box.minX, y: tag.box.midY), anchor: .leading)
        words.draw(Text(tag.detail).font(Self.font(.count)).foregroundStyle(MacTokens.textSecondary), at: CGPoint(x: tag.box.minX + tag.split, y: tag.box.midY), anchor: .leading)
    }

    private func drawNames(_ scene: MapScene, in context: GraphicsContext) {
        let ground = scene.map.isGrouped ? MacTokens.surfaceHover : MacTokens.surface
        for name in scene.names {
            let text = Text(name.text).font(Self.font(name.lettering)), at = CGPoint(x: name.box.midX, y: name.box.midY)
            // A halo lifts the name off the links under it.
            let halo = context.resolve(text.foregroundStyle(ground))
            for turn in 0..<8 {
                let angle = Double(turn) * .pi / 4
                context.draw(halo, at: CGPoint(x: at.x + 1.5 * cos(angle), y: at.y + 1.5 * sin(angle)))
            }
            context.draw(text.foregroundStyle(MacTokens.text), at: at)
        }
    }

    private static func style(_ lettering: MapScene.Lettering) -> (size: CGFloat, weight: MacTokens.Weight) {
        switch lettering {
        case .group, .pointed: (MacTokens.textXs, .semibold)
        case .count: (MacTokens.text2xs, .regular)
        case .exit, .note: (MacTokens.text2xs, .medium)
        }
    }

    private static func font(_ lettering: MapScene.Lettering) -> Font {
        let style = style(lettering)
        return MacTokens.font(style.size, style.weight)
    }

    /// How wide `text` is drawn, remembered: names are measured on every frame of a flight.
    static func width(_ text: String, _ lettering: MapScene.Lettering) -> Double {
        let style = style(lettering), font = MacTokens.scaledInter(style.size, style.weight)
        let key = Measured(text: text, lettering: lettering, size: font.pointSize)
        if let width = widths[key] { return width }
        let width = Double((text as NSString).size(withAttributes: [.font: font]).width)
        if widths.count > 4_000 { widths = [:] }
        widths[key] = width
        return width
    }

    private struct Measured: Hashable { let text: String, lettering: MapScene.Lettering, size: CGFloat }
    private static var widths: [Measured: Double] = [:]
}

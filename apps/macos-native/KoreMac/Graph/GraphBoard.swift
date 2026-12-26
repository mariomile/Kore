import Foundation
import Observation

/// The whole vault's map on a page: the part of it that is open, where the
/// camera is, what is pointed at and which notes are kept in full.
@MainActor
@Observable
final class GraphBoard {
    /// The page, and what the panel beside an open part leaves of it.
    struct Frame: Equatable {
        var size = CGSize.zero
        /// Free of the panel and of the controls at the bottom.
        var whole = CGSize.zero, open = CGSize.zero
    }

    private(set) var map: VaultMap?
    private(set) var palette: MapPalette?
    private(set) var scope = MapScope.whole
    /// What ties the two groups that are open.
    private(set) var crossing: VaultMap.Crossing?
    private(set) var spot: MapSpot?
    /// The notes in full while the others fade.
    private(set) var lit: Set<Int>?
    /// The lens someone picked; without one, what is open has its own.
    private var picked: MapLens?
    private var frame = Frame()
    /// Where the camera is, or where its flight ends.
    private(set) var camera = MapCamera()
    private(set) var flight: MapFlight?
    /// What just happened, for a moment.
    private(set) var notice: String?

    /// Views change at once, for who asked the system for less motion.
    @ObservationIgnored var isStill = false
    @ObservationIgnored private var part: GraphPart?
    /// Where the camera was put in each part that was left.
    @ObservationIgnored private var views: [GraphPart?: MapCamera] = [:]
    @ObservationIgnored private var lensNotes: Set<Int>?
    @ObservationIgnored private var drawn: MapScene?
    @ObservationIgnored private var landing: Task<Void, Never>?
    @ObservationIgnored private var hush: Task<Void, Never>?
    private let measure: (String, MapScene.Lettering) -> Double

    init(measure: @escaping (String, MapScene.Lettering) -> Double) { self.measure = measure }

    var isOpen: Bool { scope != .whole }
    var lens: MapLens? { picked ?? (scope == .unlinked ? .unlinked : nil) }
    var isFlying: Bool { flight != nil }

    // MARK: What it shows

    /// Takes a new map. The camera stays where it was put, unless it showed
    /// the whole of what is open.
    func take(_ map: VaultMap, palette: MapPalette) {
        guard map.id != self.map?.id else { return tint(palette) }
        let isFirst = self.map == nil, isFitted = isFirst || camera.isNear(target)
        self.map = map
        spot = nil
        open(part, on: map)
        tint(palette)
        if isFirst { stand(at: target) } else if isFitted { fly(to: target) }
    }

    func tint(_ palette: MapPalette) {
        // Colours that stand for something else start with nothing picked.
        if let former = self.palette, former.kind != palette.kind { picked = nil }
        self.palette = palette
        relight()
    }

    /// Goes to a part of the map, or to the whole of it: as it was left, or
    /// all of it when it was not open before.
    func show(_ part: GraphPart?) {
        guard part != self.part else { return }
        let left = self.part
        self.part = part
        guard let map else { return }
        views[left] = camera.isNear(target) ? nil : camera
        spot = nil
        open(part, on: map)
        if part == nil || part == .unlinked || left == .unlinked { picked = nil }
        relight()
        fly(to: views[part] ?? target)
    }

    /// The next time `part` opens, all of it shows.
    func forgetView(of part: GraphPart?) { views[part] = nil }

    private func open(_ part: GraphPart?, on map: VaultMap) {
        let next = MapScope(part, on: map)
        if next != scope { scope = next }
        crossing = if case .pair(let first, let second) = next { map.crossing(first, second) } else { nil }
    }

    func resize(_ frame: Frame) {
        guard frame != self.frame else { return }
        let isFitted = camera.isNear(target) || self.frame.size == .zero
        self.frame = frame
        if isFitted { stand(at: target) }
    }

    private var room: CGSize { isOpen ? frame.open : frame.whole }

    private var target: MapCamera {
        guard let map, room.width > 0 else { return camera }
        return MapCamera(fitting: map.geometry.box(of: scope.groups), in: room)
    }

    /// The scale that shows the whole map.
    private func fitted(_ map: VaultMap) -> Double { MapCamera(fitting: map.geometry.box(of: []), in: frame.whole).scale }

    // MARK: Camera

    func camera(at date: Date) -> MapCamera { flight?.camera(at: date, in: frame.size) ?? camera }

    /// What is on screen from `camera`; the same one until something changes.
    func scene(from camera: MapCamera) -> MapScene? {
        guard let map, frame.size.width > 0 else { return nil }
        let state = MapScene.State(scope: scope, crossing: crossing, spot: spot, lit: lit, size: frame.size, room: room, fitted: fitted(map), scopeFitted: target.scale)
        if let drawn, drawn.camera == camera, drawn.map.id == map.id, drawn.state == state { return drawn }
        drawn = MapScene(map, camera: camera, state: state, measure: measure)
        return drawn
    }

    private var scene: MapScene? { scene(from: camera(at: .now)) }

    private func fly(to end: MapCamera) {
        guard !isStill, frame.size != .zero, !camera(at: .now).isNear(end) else { return stand(at: end) }
        let flight = MapFlight(from: camera(at: .now), to: end, start: .now)
        self.flight = flight
        camera = end
        landing?.cancel()
        landing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(MapFlight.length))
            guard !Task.isCancelled else { return }
            self?.flight = nil
        }
    }

    private func stand(at camera: MapCamera) {
        landing?.cancel()
        flight = nil
        if camera != self.camera { self.camera = camera }
    }

    func pan(by step: CGSize) { stand(at: camera(at: .now).moved(by: step)) }

    /// Closer by `factor` about `point`, or about the middle of what is free.
    func zoom(by factor: Double, about point: CGPoint? = nil) {
        guard let map else { return }
        let middle = CGPoint(x: room.width / 2, y: room.height / 2)
        stand(at: camera(at: .now).zoomed(by: factor, about: point ?? middle, fitted: fitted(map)))
    }

    /// Shows all of what is open again. False when it already does.
    func refit() -> Bool {
        let isMoved = !camera(at: .now).isNear(target)
        clearLens()
        if isMoved { fly(to: target) }
        return isMoved
    }

    // MARK: Pointer and keys

    func spot(at point: CGPoint, anyNote: Bool) -> MapSpot? { scene?.spot(at: point, anyNote: anyNote) }

    /// Lights what the pointer or a key is on, or nothing.
    func light(_ spot: MapSpot?) {
        guard spot != self.spot else { return }
        self.spot = spot
        relight()
    }

    func step(toward way: CGSize) { if let next = scene?.next(toward: way) { light(next) } }

    /// Where a click on `spot` leads on the map; nil for a note, which has its own.
    func part(for spot: MapSpot) -> GraphPart? {
        guard let map else { return nil }
        return switch spot {
        case .note: nil
        case .group(let group): .group(map.hub(of: group))
        case .bond(let first, let second): .pair(map.hub(of: first), map.hub(of: second))
        }
    }

    /// Where each note on screen is, by path: a note's own map starts from there.
    func places() -> [String: CGPoint] {
        guard let map else { return [:] }
        let camera = camera(at: .now), view = CGRect(origin: .zero, size: frame.size)
        var places: [String: CGPoint] = [:]
        for note in map.notes.indices {
            let at = camera.screen(map.point(of: note))
            if view.contains(at) { places[map.notes[note].path] = at }
        }
        return places
    }

    /// What is lit, in words.
    var spoken: String {
        guard let map, let spot else { return "" }
        return switch spot {
        case .note(let note): "\(map.notes[note].title), \(MapScene.links(map.degrees[note]))"
        case .group(let group): "\(map.groups[group].name), \(map.groups[group].members.count.formatted()) notes"
        case .bond(let first, let second): "\(map.groups[first].name) and \(map.groups[second].name)"
        }
    }

    // MARK: Lens

    /// Keeps only the lens's notes in full, or all of them again.
    func toggle(_ lens: MapLens) {
        picked = self.lens == lens ? nil : lens
        relight()
    }

    func clearLens() {
        guard picked != nil else { return }
        picked = nil
        relight()
    }

    /// Lights the notes with `words` in their title.
    func light(words: String) {
        picked = .words(VaultMap.fold(words.trimmingCharacters(in: .whitespaces)))
        relight()
        let count = lensNotes?.count ?? 0
        say("\(count.formatted()) \(count == 1 ? "note" : "notes") lit")
    }

    private func relight() {
        guard let map, let palette else { return }
        lensNotes = lens.map { palette.lit(by: $0, on: map) }
        lit = if case .note(let note) = spot { Set(map.linked(with: note)).union([note]) } else { lensNotes }
    }

    private func say(_ words: String) {
        notice = words
        hush?.cancel()
        hush = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }
}

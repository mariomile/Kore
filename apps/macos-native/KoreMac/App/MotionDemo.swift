import AppKit
import AVFoundation
import SwiftUI

extension Notification.Name {
    /// The motion demo ticks the first open task on the Tasks page.
    static let koreDemoTick = Notification.Name("kore.mac.demoTick")
}

/// `-KoreMotionDemo`: walks the app's motion for a screen recording (CI
/// records it with `screencapture -v`): the nav disc and the tab pill
/// gliding, hovers fading, the palette settling with its selection gliding,
/// a task ticked. Never on in normal use.
@MainActor
enum MotionDemo {
    /// `-KoreMotionDemo <file.mov>` with `-KoreSnapshot`: after the shots, the
    /// demo plays in the same window while `screencapture -v` records it.
    static func runIfAsked(_ session: MacSession, window: NSWindow?) async {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-KoreMotionDemo"), i + 1 < args.count, let window else { return }
        setvbuf(stdout, nil, _IOLBF, 0)
        print("[kore-demo] start")
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        session.go(.today)
        try? await Task.sleep(for: .seconds(1))
        // `screencapture -v` writes nothing on the runner: the window is
        // shot over and over off the main thread, and the frames become a movie.
        let frames = FrameRecorder(window: window.windowNumber)
        frames.start()
        await play(session, window: window)
        print("[kore-demo] done")
        let count = await frames.finish(to: URL(fileURLWithPath: args[i + 1]))
        print("[kore-demo] movie \(count) frames")
    }

    private static func play(_ session: MacSession, window: NSWindow) async {
        let note = UserDefaults.standard.string(forKey: "KoreSnapshotNote")
        await pause(1)

        // The sidebar glides with the page; a second toggle mid-flight
        // turns the spring around. Then Settings fades in and out.
        if let note { session.go(.note(note)); await pause(1) }
        for _ in 0..<2 { session.showsSidebar.toggle(); await pause(0.9) }
        // Version history over the note, and back.
        for _ in 0..<2 { session.toggleHistory(); await pause(0.9) }
        session.showsSidebar = false; await pause(0.15); session.showsSidebar = true; await pause(0.9)
        // Many toggles at full speed: a card drawn out of place for a frame shows in one of them.
        for _ in 0..<10 { session.showsSidebar.toggle(); await pause(0.5) }
        // The same glides four times slower, for the recording's frame rate:
        // with the tab strip, then with the tabs in the sidebar.
        UserDefaults.standard.set(4, forKey: MacTokens.glidePaceKey)
        for _ in 0..<2 { session.showsSidebar.toggle(); await pause(1.6) }
        let tabsInSidebar = session.sidebarTabs
        session.sidebarTabs = true; await pause(0.6)
        for _ in 0..<2 { session.showsSidebar.toggle(); await pause(1.6) }
        session.sidebarTabs = tabsInSidebar
        UserDefaults.standard.removeObject(forKey: MacTokens.glidePaceKey)
        await pause(0.4)
        session.showsSettings = true; await pause(1.2)
        session.showsSettings = false; await pause(0.8)
        session.go(.today)
        await pause(0.6)

        if ProcessInfo.processInfo.arguments.contains("-KorePaneCheck") { return }

        // The sidebar's nav row: the selected disc glides button to button.
        for route in [MacRoute.allNotes, .tasks, .chat, .graph, .today] {
            session.go(route)
            await pause(1.1)
        }

        // Hover down the sidebar's rows: each tone fades in and out.
        let frame = window.frame
        for step in 0..<14 {
            move(to: CGPoint(x: frame.minX + 140, y: screenTop(window) + 150 + CGFloat(step) * 38))
            await pause(0.14)
        }
        move(to: CGPoint(x: frame.midX, y: screenTop(window) + 400))
        await pause(0.6)

        // Tabs: the front tab's pill glides to the tab brought forward.
        if let note { session.newTab(.note(note)) } else { session.newTab(.allNotes) }
        await pause(1.1)
        session.newTab(.tasks)
        await pause(1.1)
        for index in [0, 1, 2, 0, 2] {
            session.select(session.tabs[index].id)
            await pause(0.9)
        }
        session.close(session.tabs[2].id)
        await pause(0.9)
        session.close(session.tabs[1].id)
        await pause(1)

        // The palette settles in; typing filters; the selection glides.
        session.showsQuickOpen = true
        await pause(0.9)
        for character in "pro" {
            key(window, String(character))
            await pause(0.18)
        }
        await pause(0.8)
        for (code, character) in [(125, NSDownArrowFunctionKey), (125, NSDownArrowFunctionKey), (125, NSDownArrowFunctionKey), (126, NSUpArrowFunctionKey), (126, NSUpArrowFunctionKey)] {
            key(window, String(Character(UnicodeScalar(character)!)), code: UInt16(code))
            await pause(0.45)
        }
        await pause(0.5)
        session.showsQuickOpen = false
        await pause(1)

        // A task ticked: the disc fills, then the list closes up.
        session.go(.tasks)
        await pause(1.5)
        for _ in 0..<2 {
            NotificationCenter.default.post(name: .koreDemoTick, object: nil)
            await pause(2.2)
        }
        session.go(.today)
        await pause(1.5)
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    /// The window's top edge in the global, top-left based coordinates CGEvent uses.
    private static func screenTop(_ window: NSWindow) -> CGFloat {
        let height = NSScreen.screens.first?.frame.height ?? window.frame.maxY
        return height - window.frame.maxY
    }

    /// A real mouse move (hover tracking follows the cursor), where allowed.
    private static func move(to point: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    private static func key(_ window: NSWindow, _ characters: String, code: UInt16 = 0) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: code == 0 ? [] : [.numericPad, .function],
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                               characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { continue }
            window.sendEvent(event)
        }
    }
}


/// Shoots one window again and again on a background thread
/// (`screencapture -l`, which the runner allows), then writes the shots as
/// an H.264 movie at the moments they were taken.
private final class FrameRecorder: @unchecked Sendable {
    private let window: Int
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kore-frames-\(UUID().uuidString)")
    private var shots: [(URL, Double)] = []
    private var running = true
    private let lock = NSLock()
    private var thread: Thread?

    init(window: Int) { self.window = window }

    func start() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let t0 = CACurrentMediaTime()
        let thread = Thread { [self] in
            var n = 0
            while lock.withLock({ running }) {
                let url = folder.appendingPathComponent(String(format: "%05d.jpg", n))
                let at = CACurrentMediaTime() - t0
                let shot = Process()
                shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                shot.arguments = ["-x", "-o", "-t", "jpg", "-l", String(window), url.path]
                try? shot.run()
                shot.waitUntilExit()
                if FileManager.default.fileExists(atPath: url.path) { lock.withLock { shots.append((url, at)) } }
                n += 1
            }
        }
        thread.qualityOfService = .utility
        thread.start()
        self.thread = thread
    }

    /// Stops, writes the movie, returns its frame count.
    func finish(to url: URL) async -> Int {
        lock.withLock { running = false }
        try? await Task.sleep(for: .milliseconds(600))
        let taken = lock.withLock { shots }
        guard let first = taken.first.flatMap({ NSImage(contentsOf: $0.0) }) else { return 0 }
        let pixels = first.representations.first.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? first.size
        let size = CGSize(width: min(1280, pixels.width), height: (min(1280, pixels.width) * pixels.height / pixels.width).rounded())
        let width = Int(size.width) / 2 * 2, height = Int(size.height) / 2 * 2
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return 0 }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        var written = 0
        for (file, at) in taken {
            guard let image = NSImage(contentsOf: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let pool = adaptor.pixelBufferPool else { continue }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                       bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) {
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try? await Task.sleep(for: .milliseconds(5)) }
            if adaptor.append(buffer, withPresentationTime: CMTime(seconds: at, preferredTimescale: 600)) { written += 1 }
        }
        input.markAsFinished()
        await writer.finishWriting()
        try? FileManager.default.removeItem(at: folder)
        return written
    }
}

import AppKit
import WebKit

/// A window with a red web page over a green window: which colour is on screen?
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
window.backgroundColor = .green
window.level = .floating
let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
web.loadHTMLString("<body style='background:#f00'><h1>words</h1></body>", baseURL: nil)
window.contentView = web
window.makeKeyAndOrderFront(nil)
app.activate()

func centre(_ image: CGImage) -> String {
    guard let colour = NSBitmapImageRep(cgImage: image).colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB) else { return "none" }
    return String(format: "r%.2f g%.2f b%.2f a%.2f", colour.redComponent, colour.greenComponent, colour.blueComponent, colour.alphaComponent)
}

DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
    let shot = Process()
    shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    shot.arguments = ["-x", "-o", "-l\(window.windowNumber)", "/tmp/web.png"]
    try? shot.run()
    shot.waitUntilExit()
    if let data = NSImage(contentsOfFile: "/tmp/web.png"), let image = data.cgImage(forProposedRect: nil, context: nil, hints: nil) {
        print("PROBE on screen: \(centre(image))")
    } else { print("PROBE on screen: no picture") }
    web.takeSnapshot(with: nil) { picture, error in
        let image = picture?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        print("PROBE web view's own snapshot: \(image.map(centre) ?? String(describing: error))")
        exit(0)
    }
}
app.run()

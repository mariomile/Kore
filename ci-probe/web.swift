import AppKit
import SwiftUI
import WebKit

/// A red web page over a green window, set up as Kore's web cards one step at
/// a time (the arguments): which colour is on screen? Green = the page is blank.
let modes = Set(CommandLine.arguments.dropFirst())
func on(_ mode: String) -> Bool { modes.contains(mode) || modes.contains("all") }

final class Card: NSView {
    let web: WKWebView
    override init(frame: NSRect) {
        let config = WKWebViewConfiguration()
        if on("nonpersistent") { config.websiteDataStore = .nonPersistent() }
        web = WKWebView(frame: on("zero") ? .zero : NSRect(origin: .zero, size: frame.size), configuration: config)
        super.init(frame: frame)
        if on("clear") { web.setValue(false, forKey: "drawsBackground") }
        if on("corner") { web.wantsLayer = true; web.layer?.cornerRadius = 12; web.layer?.masksToBounds = true }
        addSubview(web)
        web.loadHTMLString("<body style='background:#f00'><h1>words</h1></body>", baseURL: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); web.frame = bounds }
}

struct Hosted: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context: Context) {}
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let size = NSRect(x: 0, y: 0, width: 400, height: 300)
let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
window.backgroundColor = .green
window.level = .floating
let card = Card(frame: size)
var content: NSView = card
if on("text") {
    let text = NSTextView(usingTextLayoutManager: true)
    text.frame = size
    text.drawsBackground = false
    text.string = "A note"
    text.addSubview(card)
    let scroll = NSScrollView(frame: size)
    scroll.drawsBackground = false
    scroll.documentView = text
    text.frame = size
    content = scroll
}
if on("hosting") { content = NSHostingView(rootView: Hosted(view: content).frame(width: 400, height: 300)) }
window.contentView = content
window.makeKeyAndOrderFront(nil)
app.activate()

func colour(_ image: CGImage?, _ x: CGFloat, _ y: CGFloat) -> String {
    guard let image, let colour = NSBitmapImageRep(cgImage: image).colorAt(x: Int(x * CGFloat(image.width)), y: Int(y * CGFloat(image.height)))?.usingColorSpace(.sRGB) else { return "none" }
    return String(format: "r%.2f g%.2f b%.2f", colour.redComponent, colour.greenComponent, colour.blueComponent)
}

func capture(_ arguments: [String]) -> CGImage? {
    try? FileManager.default.removeItem(atPath: "/tmp/web.png")
    let shot = Process()
    shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    shot.arguments = ["-x"] + arguments + ["/tmp/web.png"]
    try? shot.run()
    shot.waitUntilExit()
    return NSImage(contentsOfFile: "/tmp/web.png")?.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
    let screen = window.screen!.frame
    let own = capture(["-o", "-l\(window.windowNumber)"])
    let whole = capture(["-m"])
    print("PROBE \(modes.sorted()) window \(colour(own, 0.5, 0.6)) | screen \(colour(whole, window.frame.midX / screen.width, 1 - window.frame.midY / screen.height)) | card \(card.frame) web \(card.web.frame)")
    exit(0)
}
app.run()

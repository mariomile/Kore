// The hands of mac.sh: keys, clicks and the window number of one app.
//
//   drive <pid> trusted           fails unless it may press keys
//   drive <pid> window            the main window's number
//   drive <pid> place             the window at 1280 x 820 in the screen's middle
//   drive <pid> key <char> [cmd|opt+cmd]  one key
//   drive <pid> at <x> <y>        a click on a point of the screen
//   drive <pid> type <text>
//   drive <pid> click <label>     the first element whose name starts with it
//   drive <pid> drag <label> <label>  a slow drag from one element to under another
//   drive <pid> park              the pointer in a corner, off every row
//   drive <pid> tree              every named element
import AppKit

let args = CommandLine.arguments
let pid = pid_t(args[1])!
let app = AXUIElementCreateApplication(pid)

func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var out: AnyObject?
    return AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success ? out : nil
}

func words(_ element: AXUIElement) -> [String] {
    ["AXTitle", "AXDescription", "AXValue", "AXIdentifier"].compactMap { value(element, $0) as? String }.filter { !$0.isEmpty }
}

func walk(_ element: AXUIElement, depth: Int = 0, _ visit: (AXUIElement, Int) -> Bool) -> Bool {
    if visit(element, depth) { return true }
    guard depth < 60 else { return false }
    for child in value(element, "AXChildren") as? [AXUIElement] ?? [] where walk(child, depth: depth + 1, visit) { return true }
    return false
}

func frame(_ element: AXUIElement) -> CGRect {
    var point = CGPoint.zero, size = CGSize.zero
    if let at = value(element, "AXPosition") { AXValueGetValue(at as! AXValue, .cgPoint, &point) }
    if let box = value(element, "AXSize") { AXValueGetValue(box as! AXValue, .cgSize, &size) }
    return CGRect(origin: point, size: size)
}

func mouse(_ type: CGEventType, _ point: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(60_000)
}

func press(_ code: CGKeyCode, text: String? = nil, flags: CGEventFlags = []) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
        // Always set: a key posted without flags inherits the last ⌘.
        event?.flags = flags
        if let text { let units = Array(text.utf16); event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units) }
        event?.post(tap: .cghidEventTap)
        usleep(20_000)
    }
}

let window = (value(app, "AXWindows") as? [AXUIElement])?.first

/// The first element of the window whose name starts with `label`.
func named(_ label: String) -> AXUIElement {
    var hit: AXUIElement?
    _ = walk(window ?? app) { element, _ in
        guard words(element).contains(where: { $0.hasPrefix(label) }), frame(element).height > 0 else { return false }
        hit = element
        return true
    }
    guard let hit else { print("nothing named \(label)"); exit(1) }
    return hit
}

switch args[2] {
case "trusted":
    exit(AXIsProcessTrusted() ? 0 : 1)
case "window":
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    let mine = list.filter { $0["kCGWindowOwnerPID"] as? pid_t == pid && $0["kCGWindowLayer"] as? Int == 0 }
    let area = { (entry: [String: Any]) -> Double in
        let box = entry["kCGWindowBounds"] as? [String: Double] ?? [:]
        return (box["Width"] ?? 0) * (box["Height"] ?? 0)
    }
    guard let id = mine.max(by: { area($0) < area($1) })?["kCGWindowNumber"] as? Int else { exit(1) }
    print(id)
case "place":
    guard let window else { print("no window, trusted \(AXIsProcessTrusted())"); exit(1) }
    var point = CGPoint(x: 80, y: 50), size = CGSize(width: 1280, height: 820)
    AXUIElementSetAttributeValue(window, "AXPosition" as CFString, AXValueCreate(.cgPoint, &point)!)
    AXUIElementSetAttributeValue(window, "AXSize" as CFString, AXValueCreate(.cgSize, &size)!)
    print("window at \(frame(window)), \(NSScreen.main?.backingScaleFactor ?? 0)x")
case "bounds":
    guard let window else { exit(1) }
    let box = frame(window)
    print([box.minX, box.minY, box.width, box.height].map { String(Int($0)) }.joined(separator: ","))
case "key":
    let codes: [String: CGKeyCode] = ["return": 36, "escape": 53, "d": 2, "k": 40, "j": 38, "down": 125, "\\": 42]
    let held: [String: CGEventFlags] = ["cmd": .maskCommand, "opt+cmd": [.maskCommand, .maskAlternate]]
    press(codes[args[3]]!, flags: args.count > 4 ? held[args[4]]! : [])
case "type":
    for character in args[3] { press(0, text: String(character)) }
case "drag":
    let from = frame(named(args[3])), to = frame(named(args[4]))
    let start = CGPoint(x: from.minX + 40, y: from.midY), end = CGPoint(x: to.minX + 60, y: to.midY + 150)
    mouse(.mouseMoved, start); usleep(500_000)
    mouse(.leftMouseDown, start); usleep(250_000)
    for step in 1...100 {
        let part = Double(step) / 100, eased = part * part * (3 - 2 * part)
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged,
                mouseCursorPosition: CGPoint(x: start.x + (end.x - start.x) * eased, y: start.y + (end.y - start.y) * eased),
                mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(14_000)
    }
    usleep(400_000)
    mouse(.leftMouseUp, end)
case "click":
    let hit = named(args[3])
    // The left end: a wide row's middle can hold something else.
    let box = frame(hit), point = CGPoint(x: box.minX + min(24, box.width / 2), y: box.midY)
    print("click \(words(hit)) at \(point)")
    mouse(.mouseMoved, point); mouse(.leftMouseDown, point); mouse(.leftMouseUp, point)
case "at":
    let point = CGPoint(x: Double(args[3])!, y: Double(args[4])!)
    mouse(.mouseMoved, point); mouse(.leftMouseDown, point); mouse(.leftMouseUp, point)
case "park":
    mouse(.mouseMoved, CGPoint(x: 1436, y: 896))
default:
    _ = walk(window ?? app) { element, depth in
        let named = words(element)
        if !named.isEmpty { print(String(repeating: " ", count: depth) + (value(element, "AXRole") as? String ?? "?"), named.map { String($0.prefix(60)) }, frame(element)) }
        return false
    }
}

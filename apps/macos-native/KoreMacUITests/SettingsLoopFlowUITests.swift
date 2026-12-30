import XCTest

/// Trial only: opens Settings > AI in Kore in a small window again and again,
/// and prints what it was laid out with each time it comes out too wide.
final class SettingsLoopFlowUITests: KoreFlowTestCase {
    @MainActor func testTheAIPageAsItIs() { loop([]) }
    @MainActor func testTheAIPageShownAfterItsLayout() { loop(["-KoreSettingsScoped", "YES"]) }

    @MainActor private func loop(_ extra: [String]) {
        let trace = testVault.deletingLastPathComponent().appending(path: "settings-trace-\(extra.count).txt")
        executionTimeAllowance = 1500
        var opened = 0, wide = 0, healed = 0, sample = 0
        for turn in 0..<30 {
            let app = launch(["-KoreWindowSize", "760x520", "-kore.mac.settingsPage", "ai", "-KoreSettingsTrace", trace.path] + extra)
            for again in 0..<4 {
                try? FileManager.default.removeItem(at: trace)
                menu(app, "Settings…")
                usleep(1_500_000)
                let card = element(app, "settings.card").frame, button = app.buttons["Check again"].firstMatch.frame
                opened += 1
                let lines = (try? String(contentsOf: trace, encoding: .utf8)) ?? "no trace"
                let isWide = button.maxX > card.maxX - 30
                if isWide {
                    wide += 1
                    print("[e2e] loop WIDE turn \(turn) open \(again) card \(card) button \(button)")
                    shot(app, "settings-loop-\(extra.count)-\(turn)-\(again)")
                }
                if isWide || sample < 2 {
                    sample += isWide ? 0 : 1
                    for line in lines.split(separator: "\n").prefix(60) { print("[e2e] loop \(isWide ? "wide" : "fits") \(line)") }
                }
                app.typeKey(.escape, modifierFlags: [])
                usleep(700_000)
                if isWide {
                    menu(app, "Settings…")
                    usleep(1_500_000)
                    if app.buttons["Check again"].firstMatch.frame.maxX <= element(app, "settings.card").frame.maxX - 30 { healed += 1 }
                    app.typeKey(.escape, modifierFlags: [])
                    usleep(700_000)
                }
            }
            app.terminate()
        }
        print("[e2e] loop result \(extra) opened \(opened) wide \(wide) right after opening again \(healed)")
        XCTAssertEqual(wide, 0)
    }
}

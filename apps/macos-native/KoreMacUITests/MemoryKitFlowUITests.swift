import XCTest

/// The vault's own memory script (Tauri's agents-memory-kit-field.tsx,
/// memory-kit-update.tsx, and the Overview's Health): it waits until it is
/// allowed here, then checks the memory, and takes the newer kit Kore ships.
final class MemoryKitFlowUITests: KoreFlowTestCase {
    func testTheMemoryScriptWaitsUntilAllowedThenChecksAndUpdates() {
        let vault = flowRoot("KORE_UITEST_MEMORY_VAULT")
        let app = launch(vault: "KORE_UITEST_MEMORY_VAULT")

        func check() {
            menu(app, "Memory")
            let overview = named(app, "Overview")
            XCTAssertTrue(overview.waitForExistence(timeout: 15), "the vault has a memory")
            overview.click()
            let button = element(app, "memory.check")
            XCTAssertTrue(button.waitForExistence(timeout: 10), "Overview ends with its health")
            reveal(app, button)
            button.click()
        }
        check()
        XCTAssertTrue(holding(app, "is new on this Mac").waitForExistence(timeout: 30), "nothing of the vault's runs before it is allowed")
        shot(app, "memory-check-refused")

        allowMemoryScript(app)
        check()
        XCTAssertTrue(holding(app, "managed block markers missing").waitForExistence(timeout: 45), "then the kit says what is wrong")
        shot(app, "memory-check")

        let update = element(app, "memory.updateKit")
        XCTAssertTrue(update.waitForExistence(timeout: 10), "Kore ships a newer kit than the vault's")
        shot(app, "memory-update")
        update.click()
        XCTAssertTrue(update.waitForNonExistence(timeout: 75), "it is in")
        let contract = noteText("AGENTS.md", in: vault)
        XCTAssertFalse(contract.contains("cyber_brain: \"0.4\""), "the vault runs the new kit")
        XCTAssertTrue(contract.contains("Kitflow keeps this line."), "and keeps what its owner wrote")

        openSettings(app, page: "Connect Agents")
        named(app, "Advanced").click()
        let allowed = element(app, "memoryKit.allowed")
        XCTAssertTrue(allowed.waitForExistence(timeout: 15), "Kore wrote the new script, so it stays allowed")
        reveal(app, allowed)
        shot(app, "memory-kit-settings")
        element(app, "memoryKit.disallow").click()
        XCTAssertTrue(element(app, "memoryKit.allow").waitForExistence(timeout: 15), "the permission can be taken back")
        XCTAssertFalse(allowed.exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element(app, "memoryKit.allow").waitForNonExistence(timeout: 5), "Settings closes")
        check()
        XCTAssertTrue(holding(app, "is new on this Mac").waitForExistence(timeout: 30), "and the script waits for a yes again")
    }
}

extension KoreFlowTestCase {
    /// Settings, Connect Agents, Advanced: allows the vault's memory script
    /// as it is now, and closes Settings.
    func allowMemoryScript(_ app: XCUIApplication) {
        openSettings(app, page: "Connect Agents")
        named(app, "Advanced").click()
        let allow = element(app, "memoryKit.allow")
        XCTAssertTrue(allow.waitForExistence(timeout: 15), "the script waits for a yes")
        reveal(app, allow)
        allow.click()
        XCTAssertTrue(element(app, "memoryKit.allowed").waitForExistence(timeout: 15), "it may run")
        shot(app, "memory-kit-allowed")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element(app, "memoryKit.allowed").waitForNonExistence(timeout: 5), "Settings closes")
    }
}

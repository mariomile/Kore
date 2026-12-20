import XCTest

/// The sidebar's Folders shelf filter (sidebar-folders.tsx): the magnifier
/// opens a field that takes the keyboard at once, a query keeps only the
/// matching branches with their parents open, Esc clears it.
final class SidebarFlowUITests: KoreFlowTestCase {
    func testTheFoldersFilterKeepsMatchesAndEscClearsIt() {
        let app = launch()
        let projects = app.buttons["Projects"].firstMatch
        XCTAssertTrue(projects.waitForExistence(timeout: 30), "the sidebar lists the Projects folder")
        // The magnifier shows on hover, as on Tauri.
        app.buttons["Folders"].firstMatch.hover()
        let search = element(app, "shelf.search.Folders")
        XCTAssertTrue(search.waitForExistence(timeout: 5), "the Folders shelf has its search")
        search.click()
        let field = app.textFields["Filter folders"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the filter field opens")
        sleep(1)
        // Typed to the window, as a person would: fails if the field has no focus.
        app.typeText("episod")
        XCTAssertTrue(app.buttons["episodes"].firstMatch.waitForExistence(timeout: 5), "a match deep in the tree shows, its parents open")
        XCTAssertTrue(projects.waitForNonExistence(timeout: 5), "a folder that doesn't match goes")
        shot(app, "folder-filter")
        app.typeText("zzz")
        XCTAssertTrue(app.staticTexts["No folder matches"].firstMatch.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(projects.waitForExistence(timeout: 5), "Esc clears the filter and every folder is back")
    }

    /// Tags nest on `/` as Tauri's Tags shelf: `domain` holds product and
    /// growth, a click opens its page and its branch, product holds framework.
    func testTagsNestTheirSubTags() {
        let app = launch()
        let domain = element(app, "sidebar.tag.domain")
        XCTAssertTrue(domain.waitForExistence(timeout: 30), "the Tags shelf lists the parent tag")
        // The shelf sits under Folders: scroll the sidebar down to it.
        let folders = app.buttons["Projects"].firstMatch
        // Hittable is not enough: the vault footer covers the sidebar's last rows.
        let bottom = app.windows.firstMatch.frame.maxY - 90
        for _ in 0..<8 where !domain.isHittable || domain.frame.maxY > bottom { folders.scroll(byDeltaX: 0, deltaY: -150) }
        print("[e2e] tag row \(domain.frame) hittable \(domain.isHittable)")
        XCTAssertFalse(element(app, "sidebar.tag.domain/product").exists, "a sub-tag waits inside its parent")
        domain.click()
        let product = element(app, "sidebar.tag.domain/product")
        XCTAssertTrue(product.waitForExistence(timeout: 5), "the parent opens on a click")
        XCTAssertTrue(element(app, "sidebar.tag.domain/growth").exists, "a body tag nests too")
        for _ in 0..<6 where !product.isHittable || product.frame.maxY > bottom { folders.scroll(byDeltaX: 0, deltaY: -150) }
        product.click()
        XCTAssertTrue(element(app, "sidebar.tag.domain/product/framework").waitForExistence(timeout: 5), "a sub-tag's own sub-tags")
        shot(app, "tag-tree")
    }
}

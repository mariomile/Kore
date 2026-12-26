import XCTest
@testable import Kore_Native

/// A type's table as CSV and back, as Tauri's collection-export and
/// collection-import do it.
final class CollectionCSVTests: XCTestCase {
    private let status = SchemaProperty(name: "Status", key: "status", type: "select", options: ["Active", "Done"], target: nil)
    private let owner = SchemaProperty(name: "Owner", key: "owner", type: "relation", options: [], target: "person")
    private let done = SchemaProperty(name: "Done", key: "done", type: "checkbox", options: [], target: nil)
    private let tags = SchemaProperty(name: "Labels", key: "labels", type: "multiselect", options: [], target: nil)

    private func row(_ title: String, _ values: [String: FrontmatterValue]) -> TypeRow {
        TypeRow(note: NoteSummary(path: "Projects/\(title).md", title: title, preview: "", modified: Date(), folder: "Projects"), values: values)
    }

    func testExportIsTitleFieldsPathWithTheTablesReadings() {
        let text = CollectionCSV.text([
            row("Atlas", ["status": .string("Active"), "owner": .string("[[Ada Lovelace]]"), "done": .bool(false), "labels": .list(["a", "b"])]),
            row("Say \"hi\", now", [:]),
        ], properties: [status, owner, done, tags])
        XCTAssertEqual(text, "Title,Status,Owner,Done,Labels,Path\r\n"
            + "Atlas,Active,Ada Lovelace,false,\"a, b\",Projects/Atlas.md\r\n"
            + "\"Say \"\"hi\"\", now\",,,,,\"Projects/Say \"\"hi\"\", now.md\"\r\n")
    }

    func testImportMatchesColumnsByNameOrKeyAndTypesTheValues() {
        let csv = "Title;status;Owner;Done;Labels;Path\nGarden;Active;Grace Hopper;TRUE;x, y;ignored.md\n;;;;;\n\"Two\nlines\";Done;;false;;\n"
        let notes = CollectionCSV.notes(csv, properties: [status, owner, done, tags])
        XCTAssertEqual(notes, [
            .init(title: "Garden", values: ["status": .string("Active"), "owner": .string("[[Grace Hopper]]"), "done": .bool(true), "labels": .list(["x", "y"])]),
            .init(title: "Two\nlines", values: ["status": .string("Done"), "done": .bool(false)]),
        ])
    }

    func testAnExportReadsBackAsTheSameRows() {
        let rows = [row("Atlas", ["status": .string("Active"), "owner": .string("[[Ada Lovelace]]"), "done": .bool(true)])]
        let notes = CollectionCSV.notes(CollectionCSV.text(rows, properties: [status, owner, done]), properties: [status, owner, done])
        XCTAssertEqual(notes, [.init(title: "Atlas", values: rows[0].values)])
    }
}

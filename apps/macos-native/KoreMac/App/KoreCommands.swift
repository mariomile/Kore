import SwiftUI

/// The menu bar: every command with the Tauri app's shortcut.
struct KoreCommands: Commands {
    let session: MacSession

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Note") { session.newNote() }.keyboardShortcut("n")
            Button("Open Vault…") { session.chooseVault() }.keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandMenu("Go") {
            Button("Search…") { session.showsQuickOpen = true }.keyboardShortcut("k")
            Button("Quick Open…") { session.showsQuickOpen = true }.keyboardShortcut("o")
            Divider()
            Button("Today") { session.go(.today) }.keyboardShortcut("d")
            Button("All Notes") { session.go(.allNotes) }.keyboardShortcut("a", modifiers: [.command, .shift])
            Button("Tasks") { session.go(.tasks) }.keyboardShortcut("t", modifiers: [.command, .shift])
            Divider()
            Button("Back") { session.goBack() }.keyboardShortcut("[")
            Button("Forward") { session.goForward() }.keyboardShortcut("]")
            Divider()
            Button("Previous Day") { session.stepDay(-1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Next Day") { session.stepDay(1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
        CommandGroup(after: .sidebar) {
            Button("Show Details") { session.showsInspector.toggle() }.keyboardShortcut("i", modifiers: [.command, .option])
        }
    }
}

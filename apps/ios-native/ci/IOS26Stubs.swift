// CI only: GitHub's macOS runners carry the iOS 26 SDK, not 27. The compile
// check swaps the iOS 27 App Intents schema files (NoteEntities.swift,
// NoteIntents.swift, KoreShortcuts.swift) for these stand-ins so every
// other file still type-checks. Never part of the app.
import AppIntents
import CoreSpotlight

struct NoteEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Note"
    static let defaultQuery = NoteEntityQuery()
    let id: String
    var title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
    init(_ note: NoteSummary, content: String? = nil) {
        id = note.path
        title = note.displayTitle
    }
}

struct NoteEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [NoteEntity] { [] }
}

func noteChanged(_ path: String) {
    VaultChangeSignal.post(path)
}

import SwiftUI

/// iOS 27 on-screen awareness: a no-op on the iOS 26 SDK.
struct EntityIdentifier {
    init<E>(for type: E.Type, identifier: String) {}
}

extension View {
    func appEntityIdentifier(_ identifier: EntityIdentifier) -> some View { self }
}

/// iOS 27 shrinking bars: a no-op on the iOS 26 SDK.
enum ToolbarMinimizationStub { case onScrollDown }

extension View {
    func toolbarMinimizationBehavior(_ behavior: ToolbarMinimizationStub, for bars: ToolbarPlacement...) -> some View { self }
}

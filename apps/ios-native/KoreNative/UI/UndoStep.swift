import Foundation

extension UndoManager {
    /// Puts one change on the app's own Undo, and gives back what takes it
    /// off: for a change that has an Undo of its own too, and is taken back
    /// once, whichever is asked first.
    @MainActor func remember(_ name: String, _ undo: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        final class Step {}
        let step = Step()
        // Kept by its own action: the manager does not keep it.
        registerUndo(withTarget: step) { _ in withExtendedLifetime(step) { MainActor.assumeIsolated(undo) } }
        setActionName(name)
        return { [weak self] in self?.removeAllActions(withTarget: step) }
    }
}

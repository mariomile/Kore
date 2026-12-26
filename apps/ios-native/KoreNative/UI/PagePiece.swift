import SwiftUI
import UIKit

extension NoteEditor.Coordinator {
    /// A SwiftUI piece of the page around its text: the title and the
    /// properties, the day's header, the sections at the foot. `resized` runs
    /// when its content has a new height, for the page to be laid out again.
    ///
    /// Its content hangs from the top. While a section folds, the content has
    /// its new height before its view does: SwiftUI would centre it there, and
    /// carry everything in it, the title too, half that way and back.
    func pagePiece(_ content: some View, resized: @escaping () -> Void) -> UIView {
        let host = UIHostingController(rootView: content
            // Its own height, whatever room the view gives it: that is what is measured.
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { _ in resized() }
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            .repaintsWithAppearance().ignoresSafeArea(.keyboard))
        host.view.backgroundColor = .clear
        // Laid in the text, not the screen: the keyboard must not push it up.
        host.safeAreaRegions = []
        hosts.append(host)
        return host.view
    }
}

import SwiftUI

/// A list row that opens its own sheet. In a List a sheet hung on a Group or
/// a Section is copied onto every row inside (the copies fight and none
/// opens), and one hung on some other row stops opening once that row has
/// scrolled away under a pushed page. The row that was tapped is on screen,
/// so its sheet always opens.
struct SheetRow<Label: View, Sheet: View>: View {
    @ViewBuilder var label: () -> Label
    @ViewBuilder var sheet: () -> Sheet
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: { label() }
            .sheet(isPresented: $shown) { sheet() }
    }
}

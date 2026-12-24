import SwiftUI

/// "On this day" under a daily note, drawn as the backlinks are under a note:
/// each earlier year's day with its words, the notes made that day in other
/// years and those made today. Nothing when the vault has nothing for the day.
struct OnThisDayFooter: View {
    let model: NoteChromeModel
    private let folds = SessionFolds.shared

    var body: some View {
        if let day = model.onThisDay, !day.isEmpty, let store = model.store {
            let items = day.items(on: model.onThisDayDate, in: store), folded = folds.sources[model.path] ?? []
            FootSection(title: "On this day", count: items.count, isOpen: folds.onThisDay) {
                model.folds(.foot) { folds.onThisDay.toggle() }
            } rows: {
                ForEach(items) { item in
                    FootRow(item: item, isOpen: !folded.contains(item.id)) {
                        model.folds(.row) { folds.fold([item.id], on: model.path, !folded.contains(item.id)) }
                    } open: { _ in
                        model.openSource(item.note, nil)
                    } grow: { $0() }
                }
            }
        }
    }
}

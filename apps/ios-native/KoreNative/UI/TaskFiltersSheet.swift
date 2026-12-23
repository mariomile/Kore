import SwiftUI

/// The Tasks tab's filters: whose tasks show, Kore's five buckets (for the
/// All view), the bare checkboxes in notes and the completed history. Rows
/// toggle without closing.
struct TaskFiltersSheet: View {
    @Binding var filters: TaskFilters
    @Binding var person: TaskPerson
    /// Whose tasks there are; none until an agent has one.
    let people: [TaskPerson.Choice]
    let bucketFilters: Bool

    var body: some View {
        KoreSheet(title: "Task filters") {
            VStack(spacing: Tokens.space3) {
                if !people.isEmpty {
                    KoreCard { ForEach(people, id: \.person) { row($0) } }
                }
                if bucketFilters {
                    KoreCard {
                        row("Pinned notes", \.pinned)
                        row("Current", \.current)
                        row("Overdue", \.overdue)
                        row("Upcoming", \.upcoming)
                        row("Other notes", \.other)
                    }
                }
                KoreCard {
                    row("Checkboxes in notes", \.checkboxes)
                    row("Show archived", \.archived)
                }
            }
            .padding(.top, Tokens.space2)
        }
        .koreFeedback(.selection, trigger: filters)
        .koreFeedback(.selection, trigger: person)
    }

    private func row(_ choice: TaskPerson.Choice) -> some View {
        let on = choice.person == person
        return Button {
            withAnimation(.koreSnappy) { person = choice.person }
        } label: {
            KoreRow(leading: face(of: choice.person), title: choice.person.shownName, accessory: on ? .check : .none,
                    trailingView: AnyView(Text("\(choice.count)").font(.kore(.control)).monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted))))
                .padding(.horizontal, Tokens.rowPadding)
        }
        .buttonStyle(KorePressStyle())
        .accessibilityLabel("\(choice.person.shownName), \(choice.count)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func face(of person: TaskPerson) -> AnyView {
        switch person {
        case .everyone: AnyView(KoreGlyph(name: "User", tint: Tokens.textSecondary))
        case .agents: AnyView(KoreGlyph(name: "Bot", tint: Tokens.textSecondary))
        case .you: AnyView(TaskAvatar(agent: nil, size: 22))
        case .agent(let name): AnyView(TaskAvatar(agent: name, size: 22))
        }
    }

    private func row(_ title: String, _ key: WritableKeyPath<TaskFilters, Bool>) -> some View {
        let on = filters[keyPath: key]
        return Button {
            withAnimation(.koreSnappy) { filters[keyPath: key].toggle() }
        } label: {
            KoreRow(title: title, accessory: on ? .check : .none)
                .padding(.horizontal, Tokens.rowPadding)
        }
        .buttonStyle(KorePressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

import SwiftUI

private typealias Year = OnThisDay.Year

/// The section: a 44pt header that folds it, then the groups indented to
/// line up with the header's label.
struct OnThisDayFooter: View {
    let model: NoteChromeModel
    /// Closed at each launch, as Kore on the Mac: a toggle lasts the session.
    private let folds = SessionFolds.shared
    private var expanded: Bool {
        get { folds.onThisDay }
        nonmutating set { folds.onThisDay = newValue }
    }

    var body: some View {
        if let day = model.onThisDay, !day.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(.koreSnappy) { expanded.toggle() }
                } label: {
                    HStack(spacing: Tokens.space2) {
                        KoreIcon(name: "ChevronRight", size: 16)
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        Text("On this day").font(.inter(14, .medium))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")

                if expanded {
                    VStack(alignment: .leading, spacing: Tokens.space4) {
                        if !day.made.isEmpty {
                            group("Created this day", detail: nil) { rows(day.made) }
                        }
                        ForEach(day.years, id: \.year) { year in
                            group(year.year == thisYear - 1 ? "1 year ago" : "\(thisYear - year.year) years ago", detail: detail(year.year)) {
                                if let daily = year.daily { card(daily, text: year.excerpt) }
                                rows(year.made)
                            }
                        }
                    }
                    .padding(.top, Tokens.space1)
                    .padding(.leading, 24)
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, Tokens.space4)
            .padding(.top, Tokens.space6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var thisYear: Int { model.onThisDayYear }

    private static let detailFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE yyyy"
        return f
    }()

    /// "Wed 2025": the weekday that day fell on, and its year.
    private func detail(_ year: Int) -> String {
        var c = Calendar.current.dateComponents([.month, .day], from: model.onThisDayDate)
        c.year = year
        guard let date = Calendar.current.date(from: c) else { return String(year) }
        return Self.detailFormat.string(from: date)
    }

    private func group<Content: View>(_ label: String, detail: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                Spacer(minLength: Tokens.space2)
                if let detail { Text(detail).monospacedDigit() }
            }
            .font(.inter(12, .medium))
            .foregroundStyle(Color(token: Tokens.textMuted))
            .padding(.bottom, Tokens.space1)
            content()
        }
        .accessibilityElement(children: .contain)
    }

    private func card(_ note: NoteSummary, text: String) -> some View {
        Button { model.openSource(note) } label: {
            Text(text.isEmpty ? note.preview : text)
                .font(.inter(14))
                .lineSpacing(3)
                .foregroundStyle(Color(token: Tokens.textSecondary))
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, Tokens.space3)
                .background(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous).fill(Color(token: Tokens.surfaceHover).opacity(0.6)))
                .contentShape(RoundedRectangle(cornerRadius: Tokens.radiusXl, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .padding(.bottom, Tokens.space1)
        .accessibilityLabel(note.displayTitle)
    }

    private func rows(_ notes: [NoteSummary]) -> some View {
        ForEach(notes) { note in
            Button { model.openSource(note) } label: {
                HStack(spacing: Tokens.space2) {
                    KoreIcon(name: "Note", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                    Text(note.displayTitle)
                        .font(.inter(14))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// The note footers' folds for this session: closed at launch, and one
/// toggle moves every open page, as Kore's session flags do.
@Observable
final class SessionFolds {
    static let shared = SessionFolds()
    var backlinks = false
    var onThisDay = false
}

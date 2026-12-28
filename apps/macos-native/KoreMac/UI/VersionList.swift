import AppKit
import SwiftUI

/// Every version of a note by day, the note as it is now first, each with who
/// wrote it: beside the text on a wide page, under the date on a narrow one.
struct VersionList: View {
    let history: NoteHistory?
    let picked: HistoryItem.ID?
    @Binding var filter: String
    /// Kore Cloud is being asked again.
    let retrying: Bool
    let pick: (HistoryItem.ID) -> Void
    let retry: () -> Void

    fileprivate var kept: HistoryFilter { HistoryFilter(rawValue: filter) ?? .all }
    fileprivate var days: [(label: String, items: [HistoryItem])] { history?.days(kept) ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Versions")
                .font(MacTokens.headline)
                .foregroundStyle(MacTokens.text)
                .padding(.horizontal, MacTokens.space5)
                .padding(.vertical, MacTokens.space3)
            SegmentedPicker(HistoryFilter.allCases, selected: $filter, fills: true) { $0.rawValue }
                .padding(.horizontal, MacTokens.space3)
                .padding(.bottom, MacTokens.space1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(days, id: \.label) { day in
                        Text(day.label)
                            .font(MacTokens.meta)
                            .foregroundStyle(MacTokens.textSecondary)
                            .padding(.horizontal, MacTokens.space3)
                            .padding(.top, MacTokens.space3)
                            .padding(.bottom, MacTokens.space1)
                            .id(day.label)
                        ForEach(day.items) { item in
                            HistoryRow(item: item, selected: item.id == picked) { pick(item.id) }
                                .padding(.bottom, 2)
                                .id(item.id)
                        }
                    }
                    if history == nil {
                        Text("Loading versions…")
                            .font(MacTokens.row)
                            .foregroundStyle(MacTokens.textSecondary)
                            .padding(MacTokens.space3)
                    }
                    if let failure = history?.failure {
                        VStack(alignment: .leading, spacing: MacTokens.space3) {
                            Text(failure)
                                .font(MacTokens.row)
                                .foregroundStyle(MacTokens.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            SettingsButton(title: "Try again", kind: .soft, working: retrying, action: retry)
                        }
                        .padding(.horizontal, MacTokens.space3)
                        .padding(.vertical, MacTokens.space4)
                    }
                }
                .padding(.horizontal, MacTokens.space2)
                .padding(.bottom, MacTokens.space3)
            }
            .scrollIndicators(.never)
            if history?.items.contains(where: { $0.isFromCloud }) == true {
                Text("Kore Cloud keeps versions for 12 months.")
                    .font(MacTokens.meta)
                    .foregroundStyle(MacTokens.textSecondary)
                    .padding(.horizontal, MacTokens.space5)
                    .padding(.top, MacTokens.space2)
                    .padding(.bottom, MacTokens.space3)
            }
        }
        .panelWidth(292)
    }
}

/// The list opened from the date of a narrow page: ↑ and ↓ show each version
/// on the page behind it, Esc closes it.
struct VersionListPopover: View {
    let list: VersionList
    /// Picks a version and leaves the list open.
    let show: (HistoryItem.ID) -> Void
    let close: () -> Void

    var body: some View {
        ScrollViewReader { reader in
            list
                .frame(maxHeight: 420)
                .fixedSize(horizontal: false, vertical: true)
                // The popover's arrow is a safe area, which a list scrolls under.
                .clipped()
                .onChange(of: list.picked, initial: true) { _, id in
                    guard let id else { return }
                    // The day comes into view with its first version.
                    if let day = list.days.first(where: { $0.items.first?.id == id }) { reader.scrollTo(day.label) }
                    reader.scrollTo(id)
                }
        }
        .background(VersionKeys(step: step, close: close))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("versions.popover")
    }

    private func step(_ by: Int) {
        if let next = list.history?.next(to: list.picked, by: by, in: list.kept) { show(next) }
    }
}

/// Has the keyboard while the list is open: a popover gives it to nobody
/// when it holds no field.
private struct VersionKeys: NSViewRepresentable {
    let step: (Int) -> Void
    let close: () -> Void

    func makeNSView(context: Context) -> Keys { Keys() }

    func updateNSView(_ view: Keys, context: Context) {
        view.step = step
        view.close = close
    }

    final class Keys: NSView {
        var step: (Int) -> Void = { _ in }
        var close: () -> Void = {}

        override var acceptsFirstResponder: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // Once the popover is up: before, its window can't be the key one.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window === window else { return }
                window.makeKey()
                window.makeFirstResponder(self)
            }
        }

        override func keyDown(with event: NSEvent) {
            switch event.specialKey {
            case .upArrow: step(-1)
            case .downArrow: step(1)
            default: event.keyCode == 53 ? close() : super.keyDown(with: event)
            }
        }
    }
}

private struct HistoryRow: View {
    let item: HistoryItem
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                HistoryAvatar(who: item.who, agent: item.agent, icon: item.icon)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: MacTokens.space2) {
                        Text(item.title)
                            .font(MacTokens.font(MacTokens.textXs, .medium))
                            .foregroundStyle(MacTokens.text)
                        Spacer(minLength: 0)
                        if !item.isNow {
                            Text(NoteVersions.clock(item.date))
                                .font(MacTokens.meta)
                                .foregroundStyle(MacTokens.textSecondary)
                                .monospacedDigit()
                        }
                    }
                    Text(item.summary)
                        .font(MacTokens.meta)
                        .foregroundStyle(MacTokens.textSecondary)
                }
                .lineLimit(1)
            }
            .padding(.horizontal, MacTokens.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 52)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous)
                .fill(selected ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear).toneFade(hovering))
            .contentShape(RoundedRectangle(cornerRadius: MacTokens.radiusLg, style: .continuous))
        }
        .buttonStyle(KorePress(scale: 0.99))
        .onPointer { hovering = $0 }
        .accessibilityLabel(item.isNow ? "Now, \(item.summary)" : "\(item.moment), \(item.title), \(item.summary)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Who wrote a version: an agent's real logo, the device it was written on,
/// or a person's initial.
struct HistoryAvatar: View {
    let who: String
    let agent: Bool
    var icon: String? = nil
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            if agent {
                Circle().fill(MacTokens.surfaceHover)
                if let mark = MemoryFormat.agentMark(who.lowercased()) {
                    Image(mark).resizable().scaledToFit().frame(width: size * 0.55, height: size * 0.55)
                } else {
                    KoreIcon(name: "Bot", size: 14).foregroundStyle(MacTokens.textSecondary)
                }
            } else if let icon {
                Circle().fill(MacTokens.surfaceHover)
                KoreIcon(name: icon, size: 14).foregroundStyle(MacTokens.textSecondary)
            } else {
                Circle().fill(MacTokens.accentSoft)
                Text(who.prefix(1).uppercased())
                    .font(MacTokens.font(MacTokens.text2xs, .semibold))
                    .foregroundStyle(MacTokens.accentSoftText)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

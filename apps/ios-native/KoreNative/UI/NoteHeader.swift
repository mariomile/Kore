import SwiftUI

/// Cover and icon, folder path and the note's name above the text; its
/// type, tags and fields under the title (vault v2), as `part: .fields`
/// when the title is the text's own `#` line.
struct NoteHeader: View {
    enum Part { case top, fields }

    let folder: String
    let model: NoteChromeModel
    var part: Part = .top

    var body: some View {
        switch part {
        case .top: top
        case .fields:
            if model.fieldsBelowTitle, model.week == nil, hasFields {
                fields
                    .padding(.horizontal, Tokens.space4)
                    .padding(.top, Tokens.space2)
                    .padding(.bottom, Tokens.space3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private var top: some View {
        if let week = model.week {
            WeekHeader(week: week, model: model)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                let appearance = model.appearance
                if let cover = appearance.cover {
                    NoteCoverView(source: cover, position: appearance.coverY, vault: model.vault)
                        .padding(.bottom, Tokens.space3)
                }
                VStack(alignment: .leading, spacing: Tokens.space2) {
                    if let glyph = appearance.glyph, !model.fieldsBelowTitle {
                        Text(glyph)
                            .font(.system(size: 48))
                            .accessibilityHidden(true)
                    }
                    // The note's name, when the text has no title line of its
                    // own or one that says something else (#872).
                    if let name = model.inlineName {
                        HStack(spacing: 0) {
                            Text(name)
                                .font(Font(Tokens.prose(Tokens.subjectSize, .semibold)))
                                .foregroundStyle(Color(token: Tokens.text))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, Tokens.space1)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("note-inline-title")
                            if model.foldsFromTitle {
                                Button { model.toggleProperties() } label: {
                                    KoreIcon(name: "ChevronDown", size: 16)
                                        .rotationEffect(.degrees(model.propertiesOpen ? 0 : -90))
                                        .foregroundStyle(Color(token: Tokens.textMuted))
                                        .frame(width: 44, height: 44)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(PressScaleStyle())
                                .padding(.vertical, -Tokens.space1)
                                .accessibilityIdentifier("properties-title-fold")
                                .accessibilityLabel(model.propertiesOpen ? "Hide properties" : "Show properties")
                            }
                        }
                    }
                    if !model.fieldsBelowTitle { fields }
                }
                .padding(.horizontal, Tokens.space4)
            }
            .padding(.top, Tokens.space1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var hasFields: Bool { !model.isOutside || !model.head.isEmpty }

    @ViewBuilder private var fields: some View {
        if let store = model.store {
            TypedNoteHeader(model: model, folder: folder).environment(store)
        } else if hasFields {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                chips
                pills
            }
            .disabled(model.readOnly)
        }
    }

    /// The note's tags, a tap shows All notes filtered by that tag; the icon
    /// of a tag's type leads the chip, a long press removes it, and the last
    /// chip adds one (Kore's Tags row, `note-type-field.tsx`).
    @ViewBuilder private var chips: some View {
        let tags = model.tags
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Tokens.space2) {
                ForEach(tags, id: \.self) { tag in
                    Button {
                        NotificationCenter.default.post(name: .koreOpenTag, object: tag)
                    } label: {
                        HStack(spacing: Tokens.space1) {
                            Text(model.icon(of: tag) ?? "#")
                            Text(tag).lineLimit(1)
                        }
                        .font(.kore(.secondary, .medium))
                        .foregroundStyle(Color(token: Tokens.accentSoftText))
                        .padding(.horizontal, Tokens.space3)
                        .frame(minHeight: 32)
                        .background(Capsule().fill(Color(token: Tokens.accentSoft)))
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(PressScaleStyle())
                    .contextMenu {
                        Button(role: .destructive) { model.removeTag(tag) } label: { Label("Remove tag", image: "Close") }
                    }
                    .accessibilityLabel("Tag \(tag)")
                    .accessibilityHint("Shows the notes with this tag")
                    .accessibilityAction(named: "Remove tag") { model.removeTag(tag) }
                }
                Button { model.addTag() } label: {
                    HStack(spacing: Tokens.space1) {
                        KoreIcon(name: "Hash", size: 14)
                        if tags.isEmpty { Text("Add tag") }
                    }
                    .font(.kore(.secondary, .medium))
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .padding(.horizontal, Tokens.space3)
                    .frame(minWidth: 32, minHeight: 32)
                    .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
                    .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Add tag")
            }
        }
        .scrollClipDisabled()
    }

    /// The note's properties as rows, with the private mark above them.
    @ViewBuilder private var pills: some View {
        if model.isPrivate {
            HStack(spacing: Tokens.space1) {
                KoreIcon(name: "Lock", size: 14).foregroundStyle(Color(token: Tokens.textSecondary))
                Text("Private").foregroundStyle(Color(token: Tokens.text))
            }
            .font(.kore(.secondary, .medium))
            .padding(.horizontal, Tokens.space3)
            .frame(minHeight: 32)
            .background(Capsule().fill(Color(token: Tokens.surfaceHover)))
            .frame(minHeight: 44)
        }
        NoteFieldList(model: model, types: [])
    }
}

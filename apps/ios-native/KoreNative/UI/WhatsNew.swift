import SwiftUI

/// What this version adds, read from the bundled CHANGELOG.md (its
/// `## <version>` section): shown once after an update, and in Settings,
/// About Kore.
enum WhatsNew {
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    /// The `- ` lines of `version`'s section, empty when it has none.
    static func notes(for version: String = version, in changelog: String? = bundled) -> [String] {
        guard let changelog else { return [] }
        var lines: [String] = []
        var inSection = false
        for line in changelog.components(separatedBy: .newlines) {
            if line.hasPrefix("## ") {
                if inSection { break }
                inSection = line.dropFirst(3).trimmingCharacters(in: .whitespaces) == version
            } else if inSection, line.hasPrefix("- ") {
                lines.append(String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces))
            }
        }
        return lines
    }

    private static var bundled: String? {
        Bundle.main.url(forResource: "CHANGELOG", withExtension: "md").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    private static let seenKey = "whatsNew.seen"

    /// Once per version that has notes. Not for runs on a given vault
    /// (`-KoreVaultPath`: UI tests, benches), where a sheet would cover the
    /// screen under test.
    static var shouldShow: Bool {
        guard !ProcessInfo.processInfo.arguments.contains("-KoreVaultPath") else { return false }
        return UserDefaults.standard.string(forKey: seenKey) != version && !notes().isEmpty
    }

    static func markSeen() { UserDefaults.standard.set(version, forKey: seenKey) }
}

/// The notes for this version: a sheet after an update, a page under About.
struct WhatsNewView: View {
    /// In a sheet: a Continue button closes it.
    var inSheet = false
    @Environment(\.dismiss) private var dismiss
    private let notes = WhatsNew.notes()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.space5) {
                ZStack {
                    Circle().fill(Color(token: Tokens.accentSoft))
                    KoreIcon(name: "Sparkles", size: 26).foregroundStyle(Color(token: Tokens.accentSoftText))
                }
                .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: Tokens.space1) {
                    Text("What's new").font(.inter(28, .bold)).foregroundStyle(Color(token: Tokens.text))
                    Text("Kore Native \(WhatsNew.version)").font(.inter(15)).foregroundStyle(Color(token: Tokens.textMuted))
                }
                VStack(alignment: .leading, spacing: Tokens.space4) {
                    ForEach(notes, id: \.self) { note in
                        HStack(alignment: .firstTextBaseline, spacing: Tokens.space3) {
                            KoreIcon(name: "Check", size: 18).foregroundStyle(Color(token: Tokens.accent))
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                            Text(note).font(.inter(16)).foregroundStyle(Color(token: Tokens.text))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(Tokens.space5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Tokens.radiusLg).fill(Color(token: Tokens.surface)))
            }
            .padding(.horizontal, Tokens.space5)
            .padding(.top, inSheet ? Tokens.space8 : Tokens.space4)
            .padding(.bottom, Tokens.space6)
        }
        .background(Color(token: Tokens.surfaceApp).ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if inSheet {
                Button { dismiss() } label: {
                    Text("Continue").font(.inter(17, .semibold))
                        .foregroundStyle(Color(token: Tokens.textOnAccent))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Capsule().fill(Color(token: Tokens.accentFill)))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, Tokens.space5)
                .padding(.bottom, Tokens.space4)
            }
        }
        .navigationTitle(inSheet ? "" : "What's new")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { if inSheet { WhatsNew.markSeen() } }
    }
}

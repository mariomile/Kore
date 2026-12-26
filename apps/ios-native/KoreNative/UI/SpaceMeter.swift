import SwiftUI

/// How much of Kore Cloud the vault uses (settings-sync-overview,
/// `SyncStorageMeter`): the database split into notes, history and trash,
/// PDFs and images against their own cap, and the plan, amber near a cap.
struct SpaceMeter: View {
    let storage: CloudDevices.Storage
    let files: CloudDevices.Files?

    /// From here a bar turns amber (Tauri's NEAR_FULL).
    private static let nearFull = 0.8

    /// The parts, darkest first: one accent in three tones.
    private static let parts: [(label: String, tone: Double, bytes: (CloudDevices.Storage.Parts) -> Int)] = [
        ("Notes", 1, \.notes), ("History", 0.55, \.history), ("Trash", 0.25, \.trash),
    ]

    /// Cloudflare counts in binary units: its 500 MB cap is 500 x 1024^2.
    static func size(_ bytes: Int) -> String {
        let mb = 1024.0 * 1024, gb = mb * 1024
        if Double(bytes) >= gb { return "\((Double(bytes) / gb).formatted(.number.precision(.fractionLength(0...1)))) GB" }
        return "\(max(1, Int((Double(bytes) / mb).rounded()))) MB"
    }

    private static func share(_ used: Int, of limit: Int) -> Double { limit > 0 ? min(1, Double(used) / Double(limit)) : 0 }

    var body: some View {
        let full = Self.share(storage.usedBytes, of: storage.limitBytes) >= Self.nearFull
        let ink = Color(token: full ? Tokens.warning : Tokens.accentFill)
        VStack(alignment: .leading, spacing: Tokens.space2) {
            Meter(title: "Space used", used: storage.usedBytes, limit: storage.limitBytes, full: full,
                  segments: storage.parts.map { parts in Self.parts.map { (ink.opacity($0.tone), $0.bytes(parts)) }.filter { $0.1 > 0 } }
                      ?? [(ink, storage.usedBytes)])
            if let parts = storage.parts {
                HStack(spacing: Tokens.space3) {
                    ForEach(Self.parts, id: \.label) { part in
                        HStack(spacing: Tokens.space1) {
                            Circle().fill(ink.opacity(part.tone)).frame(width: 8, height: 8)
                            Text(part.label).foregroundStyle(Color(token: Tokens.textMuted))
                            Text(part.bytes(parts) > 0 ? Self.size(part.bytes(parts)) : "empty").monospacedDigit()
                                .foregroundStyle(Color(token: Tokens.text))
                        }
                    }
                }
                .font(.kore(.secondary))
            }
            if let files {
                let filesFull = Self.share(files.usedBytes, of: files.limitBytes) >= Self.nearFull
                Meter(title: "PDFs and images", used: files.usedBytes, limit: files.limitBytes, full: filesFull,
                      segments: files.usedBytes > 0 ? [(Color(token: filesFull ? Tokens.warning : Tokens.accentFill), files.usedBytes)] : [])
                    .padding(.top, Tokens.space1)
            }
            Text(note(full: full))
                .font(.kore(.secondary))
                .foregroundStyle(Color(token: Tokens.textMuted))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Tokens.rowPadding)
        .padding(.vertical, Tokens.space2)
    }

    /// The plan, R2 when it is off, and Cloudflare's daily pause (midnight UTC).
    private func note(full: Bool) -> String {
        let plan = storage.plan == "paid" ? "Workers Paid on your Cloudflare."
            : "\(full ? "Almost full." : "Free on your Cloudflare.") Upgrade to Workers Paid and the limit grows to 10 GB by itself."
        let r2 = files == nil ? " PDFs and images sync once R2 file storage is on in your Cloudflare." : ""
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let midnight = utc.nextDate(after: .now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) ?? .now
        return "\(plan)\(r2) A busy day can pause sync until \(DatePrefs.time(midnight)), nothing is lost or charged."
    }

    /// One bar: its title and "used of limit" over the parts, side by side.
    private struct Meter: View {
        let title: String
        let used: Int
        let limit: Int
        let full: Bool
        let segments: [(Color, Int)]

        var body: some View {
            VStack(alignment: .leading, spacing: Tokens.space2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.kore(.row)).foregroundStyle(Color(token: Tokens.text))
                    Spacer()
                    Text("\(used > 0 ? SpaceMeter.size(used) : "0 MB") of \(SpaceMeter.size(limit))")
                        .font(.kore(.secondary)).monospacedDigit()
                        .foregroundStyle(Color(token: full ? Tokens.warning : Tokens.textMuted))
                }
                GeometryReader { box in
                    HStack(spacing: 2) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                            Capsule().fill(segment.0)
                                .frame(width: box.size.width * max(Double(segment.1) / Double(max(limit, 1)), 0.015))
                        }
                    }
                }
                .frame(height: Tokens.space1 + 2)
                .background(Capsule().fill(Color(token: Tokens.surfaceActive)))
                .clipShape(Capsule())
                .accessibilityElement()
                .accessibilityLabel(title)
                .accessibilityValue("\(SpaceMeter.size(used)) of \(SpaceMeter.size(limit))")
            }
        }
    }
}

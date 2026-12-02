import SwiftUI

/// The prototype's own timings, live: median and p95 per measurement.
struct PerfSheet: View {
    let source: Vault.ListSource
    let count: Int
    @ObservedObject private var perf = Perf.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Notes", value: "\(count)")
                    LabeledContent("List from", value: source == .index ? "Kore index" : "Folder walk")
                    LabeledContent("Memory", value: String(format: "%.0f MB", Perf.footprintMB()))
                }
                Section("Timings (ms)") {
                    ForEach(perf.summary(), id: \.name) { row in
                        HStack {
                            Text(row.name).font(.inter(15, .medium))
                            Spacer()
                            Text(String(format: "%.1f · p95 %.1f · n %d", row.median, row.p95, row.count))
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(Color(token: Tokens.textSecondary))
                        }
                    }
                }
            }
            .font(.inter(15))
            .navigationTitle("Timings")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}

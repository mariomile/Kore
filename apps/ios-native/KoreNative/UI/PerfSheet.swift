import SwiftUI

/// The prototype's own timings, live: median and p95 per measurement, and
/// the speed log of the last 30 days to share.
struct PerfSheet: View {
    let count: Int
    private var perf = Perf.shared
    @State private var speedReady = false

    init(count: Int) {
        self.count = count
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Notes", value: "\(count)")
                LabeledContent("Memory", value: String(format: "%.0f MB", Perf.footprintMB()))
            }
            if let file = SpeedRecorder.shared.file {
                Section {
                    ShareLink(item: file) { Label("Share speed data", image: "Share") }
                        .disabled(!speedReady)
                } footer: {
                    Text("How long opening, typing, searching and saving took on this iPhone. Only numbers: no titles, no text, nothing you searched for. It stays here until you share it.")
                }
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
        .onAppear {
            SpeedRecorder.shared.flush()
            speedReady = SpeedRecorder.shared.file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        }
        .navigationTitle("Timings")
        .navigationBarTitleDisplayMode(.inline)
    }
}

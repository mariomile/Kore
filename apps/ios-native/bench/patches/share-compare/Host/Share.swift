import SwiftUI
import UIKit

/// One button per thing to share; both Kore sheets are opened from here.
struct SharePage: View {
    @State private var items: Shared?
    struct Shared: Identifiable { let id = UUID(); let items: [Any] }

    private func file(_ name: String, _ data: Data) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? data.write(to: url)
        return url
    }
    private var photo: UIImage {
        UIGraphicsImageRenderer(size: .init(width: 1200, height: 800)).image { c in
            UIColor.systemTeal.setFill(); c.fill(.init(x: 0, y: 0, width: 1200, height: 800))
            UIColor.systemOrange.setFill(); c.cgContext.fillEllipse(in: .init(x: 400, y: 200, width: 400, height: 400))
        }
    }
    private var pdf: Data {
        UIGraphicsPDFRenderer(bounds: .init(x: 0, y: 0, width: 595, height: 842)).pdfData { c in
            c.beginPage(); ("Quarterly report" as NSString).draw(at: .init(x: 60, y: 60), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 36)])
        }
    }
    var body: some View {
        VStack(spacing: 24) {
            Button("X post") { items = .init(items: [URL(string: "https://x.com/karpathy/status/1886192184808149383")!]) }
            Button("X words") { items = .init(items: ["Vibe coding https://x.com/karpathy/status/1886192184808149383"]) }
            Button("Web link") { items = .init(items: [URL(string: "https://www.swift.org/about/")!]) }
            Button("Plain text") { items = .init(items: ["Remember the milk and the bread"]) }
            Button("Photo") { items = .init(items: [file("Sunset.jpg", photo.jpegData(compressionQuality: 0.8)!)]) }
            Button("PDF") { items = .init(items: [file("Q3 Report.pdf", pdf)]) }
        }
        .font(.title2)
        .sheet(item: $items) { Sheet(items: $0.items) }
    }
    struct Sheet: UIViewControllerRepresentable {
        let items: [Any]
        func makeUIViewController(context: Context) -> UIActivityViewController { .init(activityItems: items, applicationActivities: nil) }
        func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
    }
}

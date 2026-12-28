import Foundation
import ImageIO
import PDFKit
import Vision

/// What the system reads in an attachment: a PDF's text, the words in a picture.
enum AttachmentReading {
    /// `size` is how big it is in its own terms: "3 pages", "400x300 pixels".
    struct Contents {
        var size: String?
        var text = ""
    }

    /// What a PDF or a picture holds; nothing for a file that is neither.
    static func contents(of url: URL) -> Contents {
        if url.pathExtension.lowercased() == "pdf" {
            guard let pdf = PDFDocument(url: url) else { return Contents() }
            return Contents(size: "\(pdf.pageCount) pages", text: pdf.string ?? "")
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return Contents() }
        return Contents(size: "\(image.width)x\(image.height) pixels", text: words(in: image))
    }

    /// The text PDFKit reads out of a PDF; nil for a scan or a broken file.
    static func pdfText(_ data: Data) -> String? {
        guard let text = PDFDocument(data: data)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func words(in image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return "" }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

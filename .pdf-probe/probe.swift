import CoreGraphics
import Foundation
import PDFKit

/// One case per process: a crash in one never hides the others.
func pdf(pages: Int) -> Data {
    let out = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 200, height: 100)
    let context = CGContext(consumer: CGDataConsumer(data: out)!, mediaBox: &box, nil)!
    for _ in 0..<pages { context.beginPDFPage(nil); context.endPDFPage() }
    context.closePDF()
    return out as Data
}
/// A well-formed file whose page tree is empty.
let noPages = Data("%PDF-1.4\n1 0 obj\n<</Type/Catalog/Pages 2 0 R>>\nendobj\n2 0 obj\n<</Type/Pages/Kids[]/Count 0>>\nendobj\nxref\n0 3\n0000000000 65535 f \n0000000009 00000 n \n0000000056 00000 n \ntrailer\n<</Size 3/Root 1 0 R>>\nstartxref\n106\n%%EOF\n".utf8)
let bytes: [String: Data] = [
    "empty": Data(), "one-nul": Data([0]), "newline": Data("\n".utf8), "junk": Data("not a pdf".utf8),
    "header": Data("%PDF-1.4\n".utf8), "half": pdf(pages: 1).prefix(200), "no-pages": noPages, "good": pdf(pages: 1),
]
let name = CommandLine.arguments[1], how = CommandLine.arguments[2]
let data = bytes[name]!
let url = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(name)-\(how).pdf")
try data.write(to: url)
func say(_ document: PDFDocument?) { print("answer:", document.map { "document, \($0.pageCount) pages" } ?? "nil") }
switch how {
case "data": say(PDFDocument(data: data))
case "url": say(PDFDocument(url: url))
case "missing": say(PDFDocument(url: url.appendingPathExtension("gone")))
case "cg-url": print("answer:", CGPDFDocument(url as CFURL).map { "document, \($0.numberOfPages) pages" } ?? "nil")
case "cg-data": print("answer:", CGDataProvider(data: data as CFData).flatMap { CGPDFDocument($0) }.map { "document, \($0.numberOfPages) pages" } ?? "nil")
case "string": print("answer:", PDFDocument(url: url)?.string?.debugDescription ?? "nil")
case "page-minus-1": print("answer:", PDFDocument(url: url)?.page(at: -1) as Any)
case "page-0": print("answer:", PDFDocument(url: url)?.page(at: 0) as Any)
default: fatalError("unknown case")
}

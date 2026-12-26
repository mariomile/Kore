@_exported import Foundation
@_exported import FoundationNetworking
@_exported import FoundationXML

// What Apple's Foundation has and Linux's does not. Files and the network
// have a file each beside this one.

extension NSString {
    /// Linux's own stops the process on a name of one letter.
    @_disfavoredOverload
    var deletingLastPathComponent: String { length == 1 && self != "/" ? "" : self.Foundation::deletingLastPathComponent }
}

// Core Foundation, only to tell a JSON `true` from a 1.
typealias CFTypeRef = AnyObject

func CFBooleanGetTypeID() -> UInt { 1 }

func CFGetTypeID(_ value: AnyObject) -> UInt {
    (value as? NSNumber).map { CChar(bitPattern: UInt8(ascii: "c")) == $0.objCType.pointee } == true ? CFBooleanGetTypeID() : 0
}

/// Finds web links only, which is all Kore asks of it.
final class NSDataDetector {
    private let links = /https?:\/\/[^\s<>"]*[^\s<>".,;:!?)\]]/

    init(types: UInt64) throws {}

    func matches(in text: String, range: NSRange) -> [NSTextCheckingResult.Link] {
        text.matches(of: links).map { NSTextCheckingResult.Link(url: URL(string: String($0.output))) }
    }
}

extension NSTextCheckingResult {
    struct Link { let url: URL? }
}

func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }

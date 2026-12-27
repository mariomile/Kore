public typealias vDSP_Stride = Int
public typealias vDSP_Length = UInt

/// Apple's function of the same name: the sum of the products of two vectors.
public func vDSP_dotpr(_ first: UnsafePointer<Float>, _ firstStride: vDSP_Stride, _ second: UnsafePointer<Float>, _ secondStride: vDSP_Stride,
                       _ sum: UnsafeMutablePointer<Float>, _ count: vDSP_Length) {
    sum.pointee = (0..<Int(count)).reduce(0) { $0 + first[$1 * firstStride] * second[$1 * secondStride] }
}

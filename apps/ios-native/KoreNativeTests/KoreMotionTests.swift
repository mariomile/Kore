@testable import Kore_Native
import SwiftUI
import XCTest

final class KoreMotionTests: XCTestCase {
    func testEverySpringIsTheFadeUnderReduceMotion() {
        let motion = KoreTokensGen.Motion.self
        for spring in [motion.snappy, motion.smooth, motion.bouncy, motion.arrive, motion.leave, motion.glide] {
            XCTAssertEqual(Animation.kore(spring, reduceMotion: true), .easeOut(duration: 0.15))
            XCTAssertNotEqual(Animation.kore(spring, reduceMotion: false), .easeOut(duration: 0.15))
        }
    }
}

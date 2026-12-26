import SwiftUI
import XCTest
@testable import Kore_Native

/// With a grey accent Kore draws the switch itself in the dark: it must be as
/// large as the system's, which the light pages show, at every control size.
@MainActor
final class KoreSwitchTests: XCTestCase {
    func testTheDarkSwitchIsAsLargeAsTheLightOne() {
        for size in [ControlSize.mini, .small, .regular] {
            let light = measure(size, .light)
            let dark = measure(size, .dark)
            XCTAssertGreaterThan(light.width, 0)
            XCTAssertEqual(dark.width, light.width, accuracy: 0.5, "\(size)")
            XCTAssertEqual(dark.height, light.height, accuracy: 0.5, "\(size)")
        }
    }

    private func measure(_ size: ControlSize, _ scheme: ColorScheme) -> CGSize {
        let style = KoreSwitchStyle(fill: .white, darkKnob: .black, isBare: true)
        let toggle = Toggle("Switch", isOn: .constant(true)).toggleStyle(style).controlSize(size)
        return NSHostingView(rootView: toggle.environment(\.colorScheme, scheme)).fittingSize
    }
}

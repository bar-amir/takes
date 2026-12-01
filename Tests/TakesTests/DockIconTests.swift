import AppKit
import XCTest
@testable import Takes

@MainActor
final class DockIconTests: XCTestCase {
    func testTheIconStaysWhileAnyWindowWantsIt() {
        let dock = DockIcon()
        var policies: [NSApplication.ActivationPolicy] = []
        dock.apply = { policies.append($0) }
        dock.show(for: "onboarding")
        dock.show(for: "settings")
        dock.hide(for: "settings")
        XCTAssertEqual(policies, [.regular, .regular], "Onboarding is still open: the icon stays")
        dock.hide(for: "onboarding")
        XCTAssertEqual(policies.last, .accessory)
        dock.hide(for: "onboarding")
        XCTAssertEqual(policies.count, 3, "Hiding again changes nothing")
    }
}

import AppKit
import XCTest
@testable import Takes

/// The menu-bar menu is rebuilt on every settings or setup change, and two of its rows are kept across rebuilds.
/// Adding an item that's still in the old menu makes AppKit throw, which also dropped onboarding's update when
/// Accessibility was turned on.
@MainActor
final class StatusMenuRebuildTests: XCTestCase {
    func testKeptRowsMoveToTheNewMenu() {
        let rows = [
            NSMenuItem(title: "Coach", action: nil, keyEquivalent: ""),
            NSMenuItem(title: "Model", action: nil, keyEquivalent: ""),
        ]
        let first = NSMenu()
        AppDelegate.move(rows, to: first)
        let second = NSMenu()
        second.addItem(.separator())
        AppDelegate.move(rows, to: second)

        XCTAssertEqual(first.items.count, 0)
        XCTAssertEqual(second.items.count, 3)
        XCTAssertTrue(rows.allSatisfy { $0.menu === second })
        XCTAssertEqual(second.items.map(\.title).suffix(2), ["Coach", "Model"])
    }
}

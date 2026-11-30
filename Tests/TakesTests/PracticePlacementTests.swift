import XCTest
@testable import Takes

/// Onboarding's practice step: the panel must leave the practice box and the steps under it in view.
/// Cocoa coordinates (origin bottom-left).
final class PracticePlacementTests: XCTestCase {
    private let window = CGSize(width: 780, height: 620)
    private let panel = CGSize(width: 1060, height: 520)

    /// The onboarding window centred on `visible`, with its box and steps 150 pt below its top, 230 pt tall.
    private func centred(in visible: CGRect) -> (window: CGRect, area: CGRect) {
        let frame = CGRect(x: visible.midX - window.width / 2, y: visible.midY - window.height / 2,
                           width: window.width, height: window.height)
        return (frame, CGRect(x: frame.minX + 40, y: frame.maxY - 150 - 230, width: 700, height: 230))
    }

    private func panelFrame(_ plan: PracticePlacement.Plan, in visible: CGRect) -> CGRect {
        CGRect(origin: PanelPlacement.place(size: panel, keepClear: plan.keepClear, in: visible).origin, size: panel)
    }

    func testLaptopKeepsTheBoxAndStepsClear() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let (frame, area) = centred(in: visible)
        XCTAssertTrue(panelFrame(PracticePlacement.Plan(window: frame, keepClear: area), in: visible).intersects(area),
                      "Where it is, the panel covers the steps")

        let plan = PracticePlacement.plan(window: frame, area: area, panel: panel, in: visible)
        let moved = plan.window.minY - frame.minY
        let placed = panelFrame(plan, in: visible)
        XCTAssertEqual(plan.keepClear, area.offsetBy(dx: 0, dy: moved))
        XCTAssertFalse(placed.intersects(plan.keepClear))
        XCTAssertTrue(visible.contains(plan.keepClear))
        XCTAssertTrue(visible.contains(placed))
        XCTAssertLessThanOrEqual(plan.window.maxY, visible.maxY, "The window's top stays on screen")
    }

    func testLargeScreenShowsBothWindowsWhole() {
        let visible = CGRect(x: 0, y: 0, width: 2560, height: 1415)
        let (frame, area) = centred(in: visible)
        let plan = PracticePlacement.plan(window: frame, area: area, panel: panel, in: visible)
        XCTAssertEqual(plan.keepClear, plan.window, "Room for the panel beside the whole window")
        XCTAssertTrue(visible.contains(plan.window))
        XCTAssertFalse(panelFrame(plan, in: visible).intersects(plan.window))
    }

    func testWindowWithRoomAlreadyStaysPut() {
        let visible = CGRect(x: 0, y: 0, width: 2560, height: 1415)
        let frame = CGRect(x: 40, y: 400, width: window.width, height: window.height)
        let area = CGRect(x: 80, y: 600, width: 700, height: 230)
        let plan = PracticePlacement.plan(window: frame, area: area, panel: panel, in: visible)
        XCTAssertEqual(plan.window, frame)
        XCTAssertEqual(plan.keepClear, frame)
    }

    func testScreenTooSmallLeavesTheWindowAlone() {
        let visible = CGRect(x: 0, y: 0, width: 1024, height: 640)
        let (frame, area) = centred(in: visible)
        let plan = PracticePlacement.plan(window: frame, area: area, panel: panel, in: visible)
        XCTAssertEqual(plan.window, frame)
        XCTAssertEqual(plan.keepClear, area)
    }
}

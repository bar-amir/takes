import XCTest

@testable import Takes

final class ToastDismissTests: XCTestCase {
    /// The paste toast can sit over the text box, so it goes quickly; the coach's line gets longer to be read.
    func testPasteToastIsShortAndLongerWithTheCoachLine() {
        XCTAssertEqual(ToastController.pasteToastSeconds(hasCoachNote: false), 3)
        XCTAssertEqual(ToastController.pasteToastSeconds(hasCoachNote: true), 6)
        XCTAssertLessThan(ToastController.pasteToastSeconds(hasCoachNote: false),
                          ToastController.pasteToastSeconds(hasCoachNote: true))
    }

    /// "Writing…" stays up until the run ends, so it has no × and a click doesn't close it; every result does.
    func testOnlyResultToastsCanBeClickedAway() {
        XCTAssertNil(InstantToast.State.writing(preset: "Polish").hideAfter)
        let results: [InstantToast.State] = [
            .pasted(clipboardBack: true, hotKey: nil), .unchanged(hotKey: nil),
            .failed(message: "No", hotKey: nil), .cancelled,
        ]
        for state in results { XCTAssertNotNil(state.hideAfter, "\(state)") }
    }
}

import XCTest
@testable import GeminiAutoApprover

final class CardMatcherTests: XCTestCase {
    func testMatchButtonsSupportsAllowCancelAllowRejectAndContinueStop() {
        XCTAssertEqual(
            CardMatcher.matchButtons(ids: ["tab_stop_取消", "tab_stop_允许"]),
            .matched(confirmIndex: 1, expectedLabel: "允许", rejects: false, controls: .allowCancel)
        )
        XCTAssertEqual(
            CardMatcher.matchButtons(ids: ["tab_stop_拒绝", "tab_stop_允许"]),
            .matched(confirmIndex: 1, expectedLabel: "允许", rejects: true, controls: .allowReject)
        )
        XCTAssertEqual(
            CardMatcher.matchButtons(ids: ["tab_stop_停止", "tab_stop_继续"]),
            .matched(confirmIndex: 1, expectedLabel: "继续", rejects: false, controls: .continueStop)
        )
        XCTAssertEqual(
            CardMatcher.matchButtons(ids: ["tab_stop_Stop", "tab_stop_Continue"]),
            .matched(confirmIndex: 1, expectedLabel: "Continue", rejects: false, controls: .continueStop)
        )
    }

    func testMatchButtonsIgnoresUnrelatedAndRejectsAmbiguousPairs() {
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["other_1", "other_2"]), .none)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_继续"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Continue"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_停止", "tab_stop_允许"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Stop", "tab_stop_继续"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_停止", "tab_stop_继续", "extra"]), .ambiguous)
    }

    func testConfirmLabelExtractsLeadingButtonTitle() {
        XCTAssertEqual(CardMatcher.confirmLabel(from: "继续，键盘快捷键为 Command Return"), "继续")
        XCTAssertEqual(CardMatcher.confirmLabel(from: "Continue，键盘快捷键为 Command Return"), "Continue")
        XCTAssertEqual(CardMatcher.confirmLabel(from: "允许, Command Return"), "允许")
        XCTAssertNil(CardMatcher.confirmLabel(from: nil))
    }
}

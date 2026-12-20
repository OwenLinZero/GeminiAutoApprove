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
        XCTAssertEqual(
            CardMatcher.matchButtons(ids: ["tab_stop_Cancel", "tab_stop_Allow"]),
            .matched(confirmIndex: 1, expectedLabel: "Allow", rejects: false, controls: .allowCancel)
        )
        XCTAssertEqual(
            CardMatcher.matchButtons(ids: ["tab_stop_Deny", "tab_stop_Allow"]),
            .matched(confirmIndex: 1, expectedLabel: "Allow", rejects: true, controls: .allowReject)
        )
    }

    func testMatchButtonsSupportsThreeButtonAllowOnceCards() {
        XCTAssertEqual(
            CardMatcher.matchButtons(ids: ["tab_stop_不允许", "tab_stop_允许一次", "tab_stop_始终允许"]),
            .matched(confirmIndex: 1, expectedLabel: "允许一次", rejects: false, controls: .allowOnce)
        )
        XCTAssertEqual(
            CardMatcher.matchButtons(ids: ["tab_stop_Don't allow", "tab_stop_Allow once", "tab_stop_Always allow"]),
            .matched(confirmIndex: 1, expectedLabel: "Allow once", rejects: false, controls: .allowOnce)
        )
    }

    func testMatchButtonsIgnoresUnrelatedAndRejectsAmbiguousPairs() {
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["other_1", "other_2"]), .none)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_继续"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Continue"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Allow"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Cancel"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Deny"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_停止", "tab_stop_允许"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Stop", "tab_stop_继续"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_取消", "tab_stop_Allow"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Cancel", "tab_stop_允许"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_停止", "tab_stop_继续", "extra"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Cancel", "tab_stop_Allow", "extra"]), .ambiguous)
    }

    func testMatchButtonsRejectsIncompleteMixedAndExtraThreeButtonCards() {
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_不允许", "tab_stop_允许一次"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_允许一次", "tab_stop_始终允许"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Don't allow", "tab_stop_Allow once"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Allow once", "tab_stop_Always allow"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_不允许", "tab_stop_允许一次", "tab_stop_允许一次"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Don't allow", "tab_stop_允许一次", "tab_stop_始终允许"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_不允许", "tab_stop_Allow once", "tab_stop_Always allow"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_不允许", "tab_stop_允许一次", "tab_stop_始终允许", "extra"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Don't allow", "tab_stop_Allow once", "tab_stop_Always allow", "extra"]), .ambiguous)
    }

    func testConfirmLabelExtractsLeadingButtonTitle() {
        XCTAssertEqual(CardMatcher.confirmLabel(from: "继续，键盘快捷键为 Command Return"), "继续")
        XCTAssertEqual(CardMatcher.confirmLabel(from: "Continue，键盘快捷键为 Command Return"), "Continue")
        XCTAssertEqual(CardMatcher.confirmLabel(from: "允许, Command Return"), "允许")
        XCTAssertEqual(CardMatcher.confirmLabel(from: "Allow"), "Allow")
        XCTAssertEqual(CardMatcher.confirmLabel(from: "Allow, Command Return"), "Allow")
        XCTAssertEqual(CardMatcher.confirmLabel(from: "允许一次"), "允许一次")
        XCTAssertEqual(CardMatcher.confirmLabel(from: "允许一次，键盘快捷键为 Command Return"), "允许一次")
        XCTAssertEqual(CardMatcher.confirmLabel(from: "Allow once"), "Allow once")
        XCTAssertEqual(CardMatcher.confirmLabel(from: "Allow once, Command Return"), "Allow once")
        XCTAssertNil(CardMatcher.confirmLabel(from: nil))
    }
}

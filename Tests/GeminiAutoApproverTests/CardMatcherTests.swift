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
        let zhPermutations: [([String], Int)] = [
            (["tab_stop_不允许", "tab_stop_允许一次", "tab_stop_始终允许"], 1),
            (["tab_stop_不允许", "tab_stop_始终允许", "tab_stop_允许一次"], 2),
            (["tab_stop_允许一次", "tab_stop_不允许", "tab_stop_始终允许"], 0),
            (["tab_stop_允许一次", "tab_stop_始终允许", "tab_stop_不允许"], 0),
            (["tab_stop_始终允许", "tab_stop_不允许", "tab_stop_允许一次"], 2),
            (["tab_stop_始终允许", "tab_stop_允许一次", "tab_stop_不允许"], 1),
        ]
        for (ids, expectedIndex) in zhPermutations {
            XCTAssertEqual(
                CardMatcher.matchButtons(ids: ids),
                .matched(confirmIndex: expectedIndex, expectedLabel: "允许一次", rejects: false, controls: .allowOnce)
            )
        }

        let enPermutations: [([String], Int)] = [
            (["tab_stop_Don't allow", "tab_stop_Allow once", "tab_stop_Always allow"], 1),
            (["tab_stop_Don't allow", "tab_stop_Always allow", "tab_stop_Allow once"], 2),
            (["tab_stop_Allow once", "tab_stop_Don't allow", "tab_stop_Always allow"], 0),
            (["tab_stop_Allow once", "tab_stop_Always allow", "tab_stop_Don't allow"], 0),
            (["tab_stop_Always allow", "tab_stop_Don't allow", "tab_stop_Allow once"], 2),
            (["tab_stop_Always allow", "tab_stop_Allow once", "tab_stop_Don't allow"], 1),
        ]
        for (ids, expectedIndex) in enPermutations {
            XCTAssertEqual(
                CardMatcher.matchButtons(ids: ids),
                .matched(confirmIndex: expectedIndex, expectedLabel: "Allow once", rejects: false, controls: .allowOnce)
            )
        }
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
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_不允许", "tab_stop_始终允许"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Don't allow", "tab_stop_Allow once"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Allow once", "tab_stop_Always allow"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Don't allow", "tab_stop_Always allow"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_不允许", "tab_stop_允许一次", "tab_stop_允许一次"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Don't allow", "tab_stop_允许一次", "tab_stop_始终允许"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_不允许", "tab_stop_Allow once", "tab_stop_Always allow"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_不允许", "tab_stop_允许一次", "tab_stop_始终允许", "extra"]), .ambiguous)
        XCTAssertEqual(CardMatcher.matchButtons(ids: ["tab_stop_Don't allow", "tab_stop_Allow once", "tab_stop_Always allow", "extra"]), .ambiguous)
    }

    func testCardContentRereadDetectsAuthorizationControlAndTargetChanges() {
        let heading = "Gitea"
        let text = ["Let Gemini use tool?", "Choose to let Gemini take action on this app without asking again."]
        let allowOnceEn = CardContent(
            heading: heading, text: text, rejects: false, networkNotice: false,
            controls: .allowOnce, confirmID: "tab_stop_Allow once", confirmLabel: "Allow once"
        )
        let allowEn = CardContent(
            heading: heading, text: text, rejects: false, networkNotice: false,
            controls: .allowCancel, confirmID: "tab_stop_Allow", confirmLabel: "Allow"
        )
        let continueEn = CardContent(
            heading: heading, text: text, rejects: false, networkNotice: false,
            controls: .continueStop, confirmID: "tab_stop_Continue", confirmLabel: "Continue"
        )
        let allowOnceZh = CardContent(
            heading: heading, text: text, rejects: false, networkNotice: false,
            controls: .allowOnce, confirmID: "tab_stop_允许一次", confirmLabel: "允许一次"
        )
        let allowZh = CardContent(
            heading: heading, text: text, rejects: false, networkNotice: false,
            controls: .allowCancel, confirmID: "tab_stop_允许", confirmLabel: "允许"
        )

        XCTAssertNotEqual(allowOnceEn, allowEn)
        XCTAssertNotEqual(allowOnceZh, allowZh)
        XCTAssertNotEqual(continueEn, allowEn)
        XCTAssertNotEqual(allowOnceEn, allowOnceZh)
        XCTAssertEqual(
            allowOnceEn,
            CardContent(
                heading: heading, text: text, rejects: false, networkNotice: false,
                controls: .allowOnce, confirmID: "tab_stop_Allow once", confirmLabel: "Allow once"
            )
        )
        XCTAssertEqual(
            allowEn,
            CardContent(
                heading: heading, text: text, rejects: false, networkNotice: false,
                controls: .allowCancel, confirmID: "tab_stop_Allow", confirmLabel: "Allow"
            )
        )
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

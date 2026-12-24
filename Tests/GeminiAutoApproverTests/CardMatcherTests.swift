import ApplicationServices
import XCTest
@testable import GeminiAutoApprover

final class CardMatcherTests: XCTestCase {
    private struct MockButton: Equatable {
        let tag: String
        let identifierStatus: AXError
        let identifierValue: CFTypeRef?
        let descriptionStatus: AXError
        let descriptionValue: CFTypeRef?

        init(
            tag: String,
            identifierStatus: AXError,
            identifierValue: CFTypeRef? = nil,
            descriptionStatus: AXError = .noValue,
            descriptionValue: CFTypeRef? = nil
        ) {
            self.tag = tag
            self.identifierStatus = identifierStatus
            self.identifierValue = identifierValue
            self.descriptionStatus = descriptionStatus
            self.descriptionValue = descriptionValue
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.tag == rhs.tag
                && AXTextRead(status: lhs.identifierStatus, value: lhs.identifierValue)
                    == AXTextRead(status: rhs.identifierStatus, value: rhs.identifierValue)
                && AXTextRead(status: lhs.descriptionStatus, value: lhs.descriptionValue)
                    == AXTextRead(status: rhs.descriptionStatus, value: rhs.descriptionValue)
        }

        static func action(_ tag: String, id: String, description: String) -> Self {
            Self(
                tag: tag,
                identifierStatus: .success,
                identifierValue: id as CFString,
                descriptionStatus: .success,
                descriptionValue: description as CFString
            )
        }

        static func zhDisclosure(_ prompt: String, tag: String = "disclosure") -> Self {
            Self(
                tag: tag,
                identifierStatus: .noValue,
                identifierValue: nil,
                descriptionStatus: .success,
                descriptionValue: prompt as CFString
            )
        }
    }

    private func resolve(_ buttons: [MockButton], descriptionReads: UnsafeMutablePointer<Int>? = nil) -> ButtonGroupResolution<MockButton> {
        CardMatcher.resolveButtonGroup(
            buttons,
            readIdentifier: { AXTextRead(status: $0.identifierStatus, value: $0.identifierValue) },
            readDescription: { button in
                descriptionReads?.pointee += 1
                return AXTextRead(status: button.descriptionStatus, value: button.descriptionValue)
            }
        )
    }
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

    func testAXTextReadDistinguishesValueNoValueInvalidTypeAndErrors() {
        XCTAssertEqual(AXTextRead(status: .success, value: "tab_stop_允许一次" as CFString), .value("tab_stop_允许一次"))
        XCTAssertEqual(AXTextRead(status: .success, value: "" as CFString), .value(""))
        XCTAssertEqual(AXTextRead(status: .noValue, value: nil), .noValue)
        XCTAssertEqual(AXTextRead(status: .success, value: NSNumber(value: 1)), .invalidType)
        XCTAssertEqual(AXTextRead(status: .success, value: nil), .invalidType)
        XCTAssertEqual(AXTextRead(status: .attributeUnsupported, value: nil), .error(.attributeUnsupported))
        XCTAssertEqual(AXTextRead(status: .cannotComplete, value: nil), .error(.cannotComplete))
        XCTAssertEqual(AXTextRead(status: .failure, value: nil), .error(.failure))

        XCTAssertFalse(AXTextRead.noValue.isTransientError)
        XCTAssertFalse(AXTextRead.invalidType.isTransientError)
        XCTAssertFalse(AXTextRead.error(.attributeUnsupported).isTransientError)
        XCTAssertTrue(AXTextRead.error(.cannotComplete).isTransientError)
        XCTAssertTrue(AXTextRead.error(.invalidUIElement).isTransientError)
        XCTAssertTrue(AXTextRead.error(.failure).isTransientError)
    }

    func testResolveButtonGroupMatchesCapturedZhCollapsedThreeButtonCardAtOriginalIndex2() {
        // Desensitized reproduction of Gemini 1.159.4.1815 collapsed 3-button card with leading disclosure button.
        let prompt = "要允许 Gemini 使用“sample_tool”吗？"
        let rawButtons: [MockButton] = [
            .zhDisclosure(prompt),
            .action("disallow", id: "tab_stop_不允许", description: "不允许"),
            .action("allowOnce", id: "tab_stop_允许一次", description: "允许一次"),
            .action("alwaysAllow", id: "tab_stop_始终允许", description: "始终允许"),
        ]
        var descriptionReads = 0
        let resolution = resolve(rawButtons, descriptionReads: &descriptionReads)

        XCTAssertEqual(
            resolution,
            .matched(
                button: rawButtons[2],
                confirmIndex: 2,
                confirmID: "tab_stop_允许一次",
                expectedLabel: "允许一次",
                rejects: false,
                controls: .allowOnce,
                detailPrompt: prompt
            )
        )
        XCTAssertEqual(descriptionReads, 1)

        // Unrelated button groups must not trigger description reads or match.
        var unrelatedReads = 0
        let unrelated = resolve(
            [MockButton(tag: "plain", identifierStatus: .noValue), .action("copy", id: "copy-button", description: "复制")],
            descriptionReads: &unrelatedReads
        )
        XCTAssertEqual(unrelated, .none)
        XCTAssertEqual(unrelatedReads, 0)
    }

    func testResolveButtonGroupPreservesOriginalButtonIndexAcrossZhThreeButtonPermutations() {
        let prompt = "要允许 Gemini 使用“open_page”吗？"
        let disclosure = MockButton.zhDisclosure(prompt)
        let disallow = MockButton.action("disallow", id: "tab_stop_不允许", description: "不允许")
        let allowOnce = MockButton.action("allowOnce", id: "tab_stop_允许一次", description: "允许一次")
        let alwaysAllow = MockButton.action("alwaysAllow", id: "tab_stop_始终允许", description: "始终允许")

        let cases: [([MockButton], Int)] = [
            ([disclosure, disallow, allowOnce, alwaysAllow], 2),
            ([disclosure, disallow, alwaysAllow, allowOnce], 3),
            ([disclosure, allowOnce, disallow, alwaysAllow], 1),
            ([disclosure, allowOnce, alwaysAllow, disallow], 1),
            ([disclosure, alwaysAllow, disallow, allowOnce], 3),
            ([disclosure, alwaysAllow, allowOnce, disallow], 2),
        ]

        for (rawButtons, expectedOriginalIndex) in cases {
            let resolution = resolve(rawButtons)
            XCTAssertEqual(
                resolution,
                .matched(
                    button: allowOnce,
                    confirmIndex: expectedOriginalIndex,
                    confirmID: "tab_stop_允许一次",
                    expectedLabel: "允许一次",
                    rejects: false,
                    controls: .allowOnce,
                    detailPrompt: prompt
                )
            )
            XCTAssertEqual(rawButtons[expectedOriginalIndex], allowOnce)
            XCTAssertNotEqual(rawButtons[expectedOriginalIndex], alwaysAllow)
        }
    }

    func testResolveButtonGroupRejectsInvalidEmptyOrUnreadableDisclosurePrompts() {
        let actions: [MockButton] = [
            .action("disallow", id: "tab_stop_不允许", description: "不允许"),
            .action("allowOnce", id: "tab_stop_允许一次", description: "允许一次"),
            .action("alwaysAllow", id: "tab_stop_始终允许", description: "始终允许"),
        ]

        let invalidPrompts = [
            "",
            "   ",
            "查看详情",
            "要允许 Gemini 使用“”吗？",
            "要允许 Gemini 使用“   ”吗？",
            "要允许 Gemini 使用“\t”吗？",
            "要允许 Gemini 使用“a\nb”吗？",
            "要允许 Gemini 使用“a”或“b”吗？",
            " 要允许 Gemini 使用“sample_tool”吗？",
            "要允许 Gemini 使用“sample_tool”吗？ ",
            "要允许 Gemini 使用“sample_tool”吗?",
            "要允许 Gemini 使用\"sample_tool\"吗？",
            "要运行“sample_tool”吗？",
            "Allow Gemini to use \"sample_tool\"?",
            "要允许 Gemini 使用“\(String(repeating: "a", count: 161))”吗？",
        ]
        for prompt in invalidPrompts {
            XCTAssertEqual(
                resolve([.zhDisclosure(prompt)] + actions),
                .ambiguous,
                "Unexpected match for prompt: \(prompt)"
            )
        }

        let nonTransientBadDescriptions: [MockButton] = [
            MockButton(tag: "noDesc", identifierStatus: .noValue, descriptionStatus: .noValue),
            MockButton(tag: "unsupportedDesc", identifierStatus: .noValue, descriptionStatus: .attributeUnsupported),
            MockButton(tag: "intDesc", identifierStatus: .noValue, descriptionStatus: .success, descriptionValue: NSNumber(value: 7)),
            MockButton(tag: "nilDesc", identifierStatus: .noValue, descriptionStatus: .success, descriptionValue: nil),
        ]
        for badDisclosure in nonTransientBadDescriptions {
            XCTAssertEqual(resolve([badDisclosure] + actions), .ambiguous)
        }

        for transientError in [AXError.cannotComplete, .failure, .invalidUIElement] {
            let unreadableDisclosure = MockButton(
                tag: "transientDesc",
                identifierStatus: .noValue,
                descriptionStatus: transientError
            )
            XCTAssertEqual(resolve([unreadableDisclosure] + actions), .unreadable)
        }
    }

    func testResolveButtonGroupRejectsOrRetriesIdentifierReadFailuresAndTypeAnomalies() {
        let prompt = "要允许 Gemini 使用“sample_tool”吗？"
        let actions: [MockButton] = [
            .action("disallow", id: "tab_stop_不允许", description: "不允许"),
            .action("allowOnce", id: "tab_stop_允许一次", description: "允许一次"),
            .action("alwaysAllow", id: "tab_stop_始终允许", description: "始终允许"),
        ]

        // Transient AX read failures on AXIdentifier must return .unreadable (triggers transient retry, never approves).
        for transientError in [AXError.cannotComplete, .failure, .invalidUIElement, .apiDisabled] {
            let failingDisclosure = MockButton(
                tag: "failingId",
                identifierStatus: transientError,
                descriptionStatus: .success,
                descriptionValue: prompt as CFString
            )
            XCTAssertEqual(resolve([failingDisclosure] + actions), .unreadable)
        }

        // Non-.noValue identifier anomalies (attributeUnsupported, non-String type, nil-on-success, empty String) must be rejected.
        let nonNoValueDisclosures: [MockButton] = [
            MockButton(tag: "unsupportedId", identifierStatus: .attributeUnsupported, descriptionStatus: .success, descriptionValue: prompt as CFString),
            MockButton(tag: "numberId", identifierStatus: .success, identifierValue: NSNumber(value: 1), descriptionStatus: .success, descriptionValue: prompt as CFString),
            MockButton(tag: "nilSuccessId", identifierStatus: .success, identifierValue: nil, descriptionStatus: .success, descriptionValue: prompt as CFString),
            MockButton(tag: "emptyStringId", identifierStatus: .success, identifierValue: "" as CFString, descriptionStatus: .success, descriptionValue: prompt as CFString),
        ]
        for badDisclosure in nonNoValueDisclosures {
            XCTAssertEqual(resolve([badDisclosure] + actions), .ambiguous)
        }

        // Read failure or type anomaly on an authorization button itself must also never match.
        let failingAuth = MockButton(tag: "brokenAuth", identifierStatus: .cannotComplete)
        let badTypeAuth = MockButton(tag: "numberAuth", identifierStatus: .success, identifierValue: NSNumber(value: 9))
        XCTAssertEqual(resolve([.zhDisclosure(prompt), failingAuth, actions[1], actions[2]]), .unreadable)
        XCTAssertEqual(resolve([.zhDisclosure(prompt), badTypeAuth, actions[1], actions[2]]), .ambiguous)
    }

    func testResolveButtonGroupRejectsMultipleDisclosuresWrongPositionsExtraOrMalformedActions() {
        let prompt = "要允许 Gemini 使用“sample_tool”吗？"
        let disclosure = MockButton.zhDisclosure(prompt)
        let secondDisclosure = MockButton.zhDisclosure("要允许 Gemini 使用“other_tool”吗？", tag: "disclosure2")
        let disallow = MockButton.action("disallow", id: "tab_stop_不允许", description: "不允许")
        let allowOnce = MockButton.action("allowOnce", id: "tab_stop_允许一次", description: "允许一次")
        let alwaysAllow = MockButton.action("alwaysAllow", id: "tab_stop_始终允许", description: "始终允许")
        let extraAction = MockButton.action("extra", id: "tab_stop_其他", description: "其他")

        // Multiple disclosure buttons.
        XCTAssertEqual(resolve([disclosure, secondDisclosure, disallow, allowOnce, alwaysAllow]), .ambiguous)
        XCTAssertEqual(resolve([disclosure, secondDisclosure, disallow, allowOnce]), .ambiguous)

        // Disclosure button at non-leading positions (indices 1, 2, 3).
        XCTAssertEqual(resolve([disallow, disclosure, allowOnce, alwaysAllow]), .ambiguous)
        XCTAssertEqual(resolve([disallow, allowOnce, disclosure, alwaysAllow]), .ambiguous)
        XCTAssertEqual(resolve([disallow, allowOnce, alwaysAllow, disclosure]), .ambiguous)

        // Extra unknown action button.
        XCTAssertEqual(resolve([disclosure, disallow, allowOnce, alwaysAllow, extraAction]), .ambiguous)
        XCTAssertEqual(resolve([disclosure, disallow, allowOnce, extraAction]), .ambiguous)

        // Missing, duplicate, or mixed-language authorization buttons with disclosure.
        XCTAssertEqual(resolve([disclosure, disallow, allowOnce]), .ambiguous)
        XCTAssertEqual(resolve([disclosure, allowOnce, alwaysAllow]), .ambiguous)
        XCTAssertEqual(resolve([disclosure, disallow, alwaysAllow]), .ambiguous)
        XCTAssertEqual(resolve([disclosure, disallow, allowOnce, allowOnce]), .ambiguous)
        XCTAssertEqual(resolve([disclosure, disallow, disallow, allowOnce]), .ambiguous)
        XCTAssertEqual(resolve([disclosure, allowOnce, alwaysAllow, alwaysAllow]), .ambiguous)
        XCTAssertEqual(
            resolve([
                disclosure,
                .action("enDisallow", id: "tab_stop_Don't allow", description: "Don't allow"),
                allowOnce,
                alwaysAllow,
            ]),
            .ambiguous
        )
        XCTAssertEqual(
            resolve([
                disclosure,
                disallow,
                .action("enAllowOnce", id: "tab_stop_Allow once", description: "Allow once"),
                alwaysAllow,
            ]),
            .ambiguous
        )

        // Unverified layouts (English 3-button, 2-button Allow/Cancel, Continue/Stop) must NOT accept disclosure buttons.
        let enDisclosure = MockButton.zhDisclosure("Allow Gemini to use \"sample_tool\"?", tag: "enDisclosure")
        let enThreeActions: [MockButton] = [
            .action("enDisallow", id: "tab_stop_Don't allow", description: "Don't allow"),
            .action("enAllowOnce", id: "tab_stop_Allow once", description: "Allow once"),
            .action("enAlways", id: "tab_stop_Always allow", description: "Always allow"),
        ]
        XCTAssertEqual(resolve([disclosure] + enThreeActions), .ambiguous)
        XCTAssertEqual(resolve([enDisclosure] + enThreeActions), .ambiguous)
        XCTAssertEqual(
            resolve([
                disclosure,
                .action("cancel", id: "tab_stop_取消", description: "取消"),
                .action("allow", id: "tab_stop_允许", description: "允许"),
            ]),
            .ambiguous
        )
        XCTAssertEqual(
            resolve([
                disclosure,
                .action("stop", id: "tab_stop_停止", description: "停止"),
                .action("continue", id: "tab_stop_继续", description: "继续"),
            ]),
            .ambiguous
        )
    }

    func testCardContentRereadBlocksDifferentToolPromptsAndDisclosurePresenceChanges() throws {
        let heading = "Sample Connector"
        let text = ["选择允许 Gemini 在此应用上执行操作，无需再询问。查看权限"]
        let actions: [MockButton] = [
            .action("disallow", id: "tab_stop_不允许", description: "不允许"),
            .action("allowOnce", id: "tab_stop_允许一次", description: "允许一次"),
            .action("alwaysAllow", id: "tab_stop_始终允许", description: "始终允许"),
        ]

        func makeContent(from buttons: [MockButton]) -> CardContent? {
            guard case .matched(_, _, let confirmID, let expectedLabel, let rejects, let controls, let detailPrompt) = resolve(buttons) else {
                return nil
            }
            return CardContent(
                heading: heading,
                text: text,
                rejects: rejects,
                networkNotice: false,
                controls: controls,
                confirmID: confirmID,
                confirmLabel: expectedLabel,
                detailPrompt: detailPrompt
            )
        }

        let toolA = try XCTUnwrap(makeContent(from: [.zhDisclosure("要允许 Gemini 使用“open_page”吗？")] + actions))
        let toolARepeat = try XCTUnwrap(makeContent(from: [.zhDisclosure("要允许 Gemini 使用“open_page”吗？")] + actions))
        let toolB = try XCTUnwrap(makeContent(from: [.zhDisclosure("要允许 Gemini 使用“run_script”吗？")] + actions))
        let toolACase = try XCTUnwrap(makeContent(from: [.zhDisclosure("要允许 Gemini 使用“Open_Page”吗？")] + actions))
        let toolANFC = try XCTUnwrap(makeContent(from: [.zhDisclosure("要允许 Gemini 使用“é”吗？")] + actions))
        let toolANFD = try XCTUnwrap(makeContent(from: [.zhDisclosure("要允许 Gemini 使用“e\u{301}”吗？")] + actions))
        let withoutDisclosure = try XCTUnwrap(makeContent(from: actions))

        XCTAssertEqual(toolA, toolARepeat)
        XCTAssertNotEqual(toolA, toolB)
        XCTAssertNotEqual(toolA, toolACase)
        XCTAssertNotEqual(toolANFC, toolANFD)
        XCTAssertNotEqual(toolA, withoutDisclosure)
        XCTAssertNotEqual(withoutDisclosure, toolA)

        // Ensure CardSample never persists raw tool prompts, server names, or URLs.
        let permission = PermissionCard.classify(heading: heading, text: text, networkNotice: false)
        let sample = CardSample(controls: toolA.controls, heading: true, textFields: text.count,
                                details: false, networkNotice: false, permission: permission)
        let encoded = String(decoding: try JSONEncoder().encode(sample), as: UTF8.self)
        XCTAssertFalse(encoded.contains("open_page"))
        XCTAssertFalse(encoded.contains("要允许"))
        XCTAssertFalse(encoded.contains(heading))
        XCTAssertFalse(encoded.contains("https://"))
    }

    func testFlatTranscriptPaneSelectionAndAmbiguity() {
        // Matches transcript AXScrollArea (index 1) while skipping composer AXScrollArea (contains AXTextArea).
        XCTAssertEqual(
            CardMatcher.isFlatTranscriptPane(
                anchorIDs: ["chat.turnNavigationScrubber", "tab_stop_model_selector", "stop_button"],
                scrollAreaChildRoles: [
                    [kAXTextAreaRole],
                    [kAXGroupRole, kAXScrollBarRole],
                ]
            ),
            1
        )
        // Requires a known chat-pane anchor to avoid matching sidebar or unrelated panes.
        XCTAssertNil(
            CardMatcher.isFlatTranscriptPane(
                anchorIDs: [nil, "unrelated_id"],
                scrollAreaChildRoles: [
                    [kAXGroupRole, kAXScrollBarRole],
                ]
            )
        )
        // Rejects ambiguous panes with two candidate non-composer AXScrollAreas.
        XCTAssertNil(
            CardMatcher.isFlatTranscriptPane(
                anchorIDs: ["tab_stop_model_selector"],
                scrollAreaChildRoles: [
                    [kAXGroupRole, kAXScrollBarRole],
                    [kAXGroupRole, kAXScrollBarRole],
                ]
            )
        )
        // Rejects an AXScrollArea with multiple AXGroup children.
        XCTAssertNil(
            CardMatcher.isFlatTranscriptPane(
                anchorIDs: ["chat.turnNavigationScrubber"],
                scrollAreaChildRoles: [
                    [kAXGroupRole, kAXGroupRole, kAXScrollBarRole],
                ]
            )
        )
    }

    func testTranscriptDefaultsToTableLayout() {
        let app = AXUIElementCreateSystemWide()
        let table = Transcript(scrollArea: app, list: app)
        let flat = Transcript(scrollArea: app, list: app, layout: .flat)
        XCTAssertEqual(table.layout, .table)
        XCTAssertEqual(flat.layout, .flat)
    }

    func testEvaluateFlatRowRetirement() {
        // Empty wrapper after approval (observed in Gemini 1.159.5) counts as retired.
        XCTAssertTrue(CardMatcher.evaluateFlatRowRetirement(
            rowPresent: true, rowChildCount: 0, waitingForInput: nil, containsPreviousCard: nil
        ))
        // Wrapper removed and old card absent from tail counts as retired.
        XCTAssertTrue(CardMatcher.evaluateFlatRowRetirement(
            rowPresent: false, rowChildCount: nil, waitingForInput: nil, containsPreviousCard: false
        ))
        // Wrapper removed but old card still found or unreadable stays unretired (fail-closed).
        XCTAssertFalse(CardMatcher.evaluateFlatRowRetirement(
            rowPresent: false, rowChildCount: nil, waitingForInput: nil, containsPreviousCard: true
        ))
        XCTAssertFalse(CardMatcher.evaluateFlatRowRetirement(
            rowPresent: false, rowChildCount: nil, waitingForInput: nil, containsPreviousCard: nil
        ))
        // Present non-empty wrapper must have waiting=false and card absent.
        XCTAssertTrue(CardMatcher.evaluateFlatRowRetirement(
            rowPresent: true, rowChildCount: 2, waitingForInput: false, containsPreviousCard: false
        ))
        XCTAssertFalse(CardMatcher.evaluateFlatRowRetirement(
            rowPresent: true, rowChildCount: 2, waitingForInput: true, containsPreviousCard: false
        ))
        XCTAssertFalse(CardMatcher.evaluateFlatRowRetirement(
            rowPresent: true, rowChildCount: 2, waitingForInput: false, containsPreviousCard: true
        ))
        XCTAssertFalse(CardMatcher.evaluateFlatRowRetirement(
            rowPresent: true, rowChildCount: nil, waitingForInput: false, containsPreviousCard: false
        ))
    }

    func testEvaluateTableRowRemovedRetirement() {
        XCTAssertTrue(CardMatcher.evaluateTableRowRemovedRetirement(
            sameAsCurrentRow: false, containsPreviousCardInTail: false
        ))
        XCTAssertFalse(CardMatcher.evaluateTableRowRemovedRetirement(
            sameAsCurrentRow: true, containsPreviousCardInTail: false
        ))
        XCTAssertFalse(CardMatcher.evaluateTableRowRemovedRetirement(
            sameAsCurrentRow: false, containsPreviousCardInTail: true
        ))
        XCTAssertFalse(CardMatcher.evaluateTableRowRemovedRetirement(
            sameAsCurrentRow: false, containsPreviousCardInTail: nil
        ))
    }
}

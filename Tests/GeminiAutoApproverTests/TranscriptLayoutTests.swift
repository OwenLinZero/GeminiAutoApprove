import ApplicationServices
import XCTest
@testable import GeminiAutoApprover

/// Injectable AX attribute store for driving production CardMatcher and AttemptGate directly.
private final class MockAXTree {
    private var nextPID: pid_t = 90_000
    private var attributes: [AXUIElement: [String: (AXError, CFTypeRef?)]] = [:]
    private var sequences: [AXUIElement: [String: [(AXError, CFTypeRef?)]]] = [:]

    func makeElement(
        role: String? = nil,
        subrole: String? = nil,
        identifier: String? = nil,
        value: String? = nil,
        description: String? = nil,
        children: [AXUIElement]? = nil
    ) -> AXUIElement {
        nextPID += 1
        let element = AXUIElementCreateApplication(nextPID)
        var attrs: [String: (AXError, CFTypeRef?)] = [:]
        if let role { attrs[kAXRoleAttribute] = (.success, role as CFString) }
        if let subrole { attrs[kAXSubroleAttribute] = (.success, subrole as CFString) }
        if let identifier { attrs[kAXIdentifierAttribute] = (.success, identifier as CFString) }
        if let value { attrs[kAXValueAttribute] = (.success, value as CFString) }
        if let description { attrs[kAXDescriptionAttribute] = (.success, description as CFString) }
        if let children { attrs[kAXChildrenAttribute] = (.success, children as CFArray) }
        attributes[element] = attrs
        return element
    }

    func set(_ element: AXUIElement, attribute: String, status: AXError, value: CFTypeRef? = nil) {
        attributes[element, default: [:]][attribute] = (status, value)
        sequences[element]?.removeValue(forKey: attribute)
    }

    func setSequence(_ element: AXUIElement, attribute: String, responses: [(AXError, CFTypeRef?)]) {
        sequences[element, default: [:]][attribute] = responses
    }

    func setChildren(_ element: AXUIElement, _ children: [AXUIElement], status: AXError = .success) {
        set(element, attribute: kAXChildrenAttribute, status: status, value: status == .success ? (children as CFArray) : nil)
    }

    func setValue(_ element: AXUIElement, _ text: String) {
        set(element, attribute: kAXValueAttribute, status: .success, value: text as CFString)
    }

    func readAttribute(_ element: AXUIElement, _ attribute: String) -> (AXError, CFTypeRef?) {
        if var queue = sequences[element]?[attribute], !queue.isEmpty {
            let next = queue.count > 1 ? queue.removeFirst() : queue[0]
            sequences[element]?[attribute] = queue
            return next
        }
        return attributes[element]?[attribute] ?? (.noValue, nil)
    }

    func makeMatcher() -> CardMatcher {
        CardMatcher { [weak self] element, attribute in
            self?.readAttribute(element, attribute) ?? (.invalidUIElement, nil)
        }
    }

    // MARK: - Fixture Builders

    struct WindowFixture {
        let window: AXUIElement
        let scrollArea: AXUIElement
        let list: AXUIElement
    }

    struct CommandCardFixture {
        let row: AXUIElement
        let message: AXUIElement
        let wrapper: AXUIElement
        let card: AXUIElement
        let scrollArea: AXUIElement
        let commandText: AXUIElement
        let rejectButton: AXUIElement
        let allowButton: AXUIElement
        let waitingText: AXUIElement
    }

    func buildSidebarPane() -> AXUIElement {
        let outline = makeElement(role: kAXOutlineRole, children: [])
        let scroll = makeElement(role: kAXScrollAreaRole, children: [outline])
        return makeElement(role: kAXGroupRole, children: [scroll])
    }

    func buildTableWindow(listChildren: [AXUIElement]) -> WindowFixture {
        let contentColumn = makeElement(role: kAXColumnRole, identifier: "content", children: [])
        let list = makeElement(role: kAXGroupRole, children: [contentColumn] + listChildren)
        let scroll = makeElement(role: kAXScrollAreaRole, children: [list])
        let chatPane = makeElement(role: kAXGroupRole, children: [scroll])
        let splitter = makeElement(role: kAXSplitterRole)
        let splitGroup = makeElement(role: kAXSplitGroupRole, children: [buildSidebarPane(), splitter, chatPane])
        let hosting = makeElement(role: kAXGroupRole, children: [splitGroup])
        let window = makeElement(role: kAXWindowRole, children: [hosting])
        return WindowFixture(window: window, scrollArea: scroll, list: list)
    }

    func buildFlatWindow(listChildren: [AXUIElement], extraChatChildren: [AXUIElement] = []) -> WindowFixture {
        let scrubber = makeElement(role: kAXUnknownRole, identifier: "chat.turnNavigationScrubber")
        let composerArea = makeElement(role: kAXTextAreaRole, value: "")
        let composerScroll = makeElement(role: kAXScrollAreaRole, children: [composerArea])
        let modelButton = makeElement(role: kAXButtonRole, identifier: "tab_stop_model_selector")
        let stopButton = makeElement(role: kAXButtonRole, identifier: "stop_button")
        let list = makeElement(role: kAXGroupRole, children: listChildren)
        let scrollBar = makeElement(role: kAXScrollBarRole)
        let transcriptScroll = makeElement(role: kAXScrollAreaRole, children: [list, scrollBar])
        let chatPane = makeElement(
            role: kAXGroupRole,
            children: [scrubber, composerScroll, modelButton, stopButton, transcriptScroll] + extraChatChildren
        )
        let splitter = makeElement(role: kAXSplitterRole)
        let splitGroup = makeElement(role: kAXSplitGroupRole, children: [buildSidebarPane(), splitter, chatPane])
        let hosting = makeElement(role: kAXGroupRole, children: [splitGroup])
        let window = makeElement(role: kAXWindowRole, children: [hosting])
        return WindowFixture(window: window, scrollArea: transcriptScroll, list: list)
    }

    func buildCommandCardComponents(
        command: String = "curl -s https://example.test/status",
        waiting: Bool = true
    ) -> (
        wrapper: AXUIElement,
        card: AXUIElement,
        scrollArea: AXUIElement,
        commandText: AXUIElement,
        rejectButton: AXUIElement,
        allowButton: AXUIElement,
        waitingText: AXUIElement
    ) {
        let heading = makeElement(role: kAXHeadingRole, description: "运行命令")
        let prompt = makeElement(role: kAXStaticTextRole, value: "允许 Gemini 运行此命令吗？")
        let cmdLabel = makeElement(role: kAXStaticTextRole, value: "命令")
        let commandText = makeElement(role: kAXStaticTextRole, value: command)
        let scrollBar = makeElement(role: kAXScrollBarRole)
        let scrollArea = makeElement(role: kAXScrollAreaRole, children: [commandText, scrollBar])
        let footer = makeElement(role: kAXStaticTextRole, value: "运行前请检查命令")
        let rejectButton = makeElement(role: kAXButtonRole, identifier: "tab_stop_拒绝", description: "拒绝")
        let allowButton = makeElement(role: kAXButtonRole, identifier: "tab_stop_允许", description: "允许，键盘快捷键为 Command Return")
        let card = makeElement(
            role: kAXGroupRole,
            children: [heading, prompt, cmdLabel, scrollArea, footer, rejectButton, allowButton]
        )
        let wrapper = makeElement(role: kAXGroupRole, children: [card])
        let waitingText = makeElement(role: kAXStaticTextRole, value: waiting ? "正在等待输入" : "已完成")
        return (wrapper, card, scrollArea, commandText, rejectButton, allowButton, waitingText)
    }

    func buildFlatCardRow(
        command: String = "curl -s https://example.test/status",
        waiting: Bool = true
    ) -> CommandCardFixture {
        let parts = buildCommandCardComponents(command: command, waiting: waiting)
        let row = makeElement(role: kAXGroupRole, children: [parts.wrapper, parts.waitingText])
        return CommandCardFixture(
            row: row,
            message: row,
            wrapper: parts.wrapper,
            card: parts.card,
            scrollArea: parts.scrollArea,
            commandText: parts.commandText,
            rejectButton: parts.rejectButton,
            allowButton: parts.allowButton,
            waitingText: parts.waitingText
        )
    }

    func buildTableCardRow(
        command: String = "curl -s https://example.test/status",
        waiting: Bool = true,
        includeNetworkNotice: Bool = false
    ) -> CommandCardFixture {
        let parts = buildCommandCardComponents(command: command, waiting: waiting)
        var messageChildren: [AXUIElement] = []
        if includeNetworkNotice {
            let noticeField = makeElement(role: kAXTextAreaRole, value: "我需要运行一个需要网络访问权限的命令。")
            let noticeGroup = makeElement(role: kAXGroupRole, children: [noticeField])
            messageChildren.append(noticeGroup)
        }
        messageChildren.append(parts.wrapper)
        messageChildren.append(parts.waitingText)
        let message = makeElement(role: kAXGroupRole, children: messageChildren)
        let cell = makeElement(role: kAXCellRole, children: [message])
        let row = makeElement(role: kAXRowRole, children: [cell])
        return CommandCardFixture(
            row: row,
            message: message,
            wrapper: parts.wrapper,
            card: parts.card,
            scrollArea: parts.scrollArea,
            commandText: parts.commandText,
            rejectButton: parts.rejectButton,
            allowButton: parts.allowButton,
            waitingText: parts.waitingText
        )
    }
}

final class TranscriptLayoutTests: XCTestCase {
    // MARK: - Layout Detection & Priority

    func testTableLayoutPriorityAndFlatLayoutCompatibility() throws {
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()

        // 1. Legacy table layout resolves with .table.
        let tableCard = tree.buildTableCardRow(includeNetworkNotice: true)
        let tableWindow = tree.buildTableWindow(listChildren: [tableCard.row])
        let tableTranscript = try XCTUnwrap(matcher.transcript(in: tableWindow.window))
        XCTAssertEqual(tableTranscript.layout, .table)
        XCTAssertEqual(tableTranscript.scrollArea, tableWindow.scrollArea)
        XCTAssertEqual(tableTranscript.list, tableWindow.list)

        if case .pending(let id, let content, let permission, _) = matcher.scan(tableTranscript) {
            XCTAssertEqual(id, CardIdentity(row: tableCard.row, card: tableCard.card, button: tableCard.allowButton))
            XCTAssertTrue(content.networkNotice)
            XCTAssertEqual(permission.category, .terminalNetwork)
            XCTAssertEqual(permission.parameters, .commandText)
        } else {
            XCTFail("Expected pending card in legacy table layout")
        }

        // 2. Flattened layout (Issue #28) resolves with .flat and classifies network notice.
        let flatNotice = tree.makeElement(role: kAXStaticTextRole, value: "我需要运行一个需要网络访问权限的命令。")
        let flatLink = tree.makeElement(role: "AXLink")
        let flatCard = tree.buildFlatCardRow()
        let flatWindow = tree.buildFlatWindow(listChildren: [flatNotice, flatLink, flatCard.row])
        let flatTranscript = try XCTUnwrap(matcher.transcript(in: flatWindow.window))
        XCTAssertEqual(flatTranscript.layout, .flat)
        XCTAssertEqual(flatTranscript.scrollArea, flatWindow.scrollArea)
        XCTAssertEqual(flatTranscript.list, flatWindow.list)

        if case .pending(let id, let content, let permission, _) = matcher.scan(flatTranscript) {
            XCTAssertEqual(id, CardIdentity(row: flatCard.row, card: flatCard.card, button: flatCard.allowButton))
            XCTAssertTrue(content.networkNotice)
            XCTAssertEqual(content.nestedText, ["curl -s https://example.test/status"])
            XCTAssertEqual(permission.category, .terminalNetwork)
            XCTAssertEqual(permission.parameters, .commandText)
        } else {
            XCTFail("Expected pending card in flattened layout")
        }

        // 3. When both table and flat candidates exist in a window, table layout takes priority.
        let mixedComposerArea = tree.makeElement(role: kAXTextAreaRole, value: "")
        let mixedComposerScroll = tree.makeElement(role: kAXScrollAreaRole, children: [mixedComposerArea])
        let flatList = tree.makeElement(role: kAXGroupRole, children: [flatCard.row])
        let flatScroll = tree.makeElement(role: kAXScrollAreaRole, children: [flatList])
        let contentCol = tree.makeElement(role: kAXColumnRole, identifier: "content", children: [])
        let tableList = tree.makeElement(role: kAXGroupRole, children: [contentCol, tableCard.row])
        let tableScroll = tree.makeElement(role: kAXScrollAreaRole, children: [tableList])
        let mixedPane = tree.makeElement(role: kAXGroupRole, children: [mixedComposerScroll, flatScroll, tableScroll])
        let splitGroup = tree.makeElement(role: kAXSplitGroupRole, children: [tree.buildSidebarPane(), mixedPane])
        let hosting = tree.makeElement(role: kAXGroupRole, children: [splitGroup])
        let mixedWindow = tree.makeElement(role: kAXWindowRole, children: [hosting])

        let preferred = try XCTUnwrap(matcher.transcript(in: mixedWindow))
        XCTAssertEqual(preferred.layout, .table)
        XCTAssertEqual(preferred.list, tableList)
    }

    func testFlatTranscriptRejectsAmbiguousMultipleCandidatesAndMissingComposer() {
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()

        // Two non-composer scroll areas in the chat pane -> ambiguous -> nil.
        let extraList = tree.makeElement(role: kAXGroupRole, children: [])
        let extraScroll = tree.makeElement(role: kAXScrollAreaRole, children: [extraList])
        let ambiguousWindow = tree.buildFlatWindow(listChildren: [], extraChatChildren: [extraScroll])
        XCTAssertNil(matcher.transcript(in: ambiguousWindow.window))

        // Pane without composer AXTextArea -> nil.
        let orphanList = tree.makeElement(role: kAXGroupRole, children: [])
        let orphanScroll = tree.makeElement(role: kAXScrollAreaRole, children: [orphanList])
        let orphanPane = tree.makeElement(role: kAXGroupRole, children: [orphanScroll])
        let split = tree.makeElement(role: kAXSplitGroupRole, children: [tree.buildSidebarPane(), orphanPane])
        let hosting = tree.makeElement(role: kAXGroupRole, children: [split])
        let noComposerWindow = tree.makeElement(role: kAXWindowRole, children: [hosting])
        XCTAssertNil(matcher.transcript(in: noComposerWindow))

        // Live Gemini 1.159.5.1849 Home/Welcome screen (no active conversation selected):
        // Pane[1] has a single outer AXScrollArea wrapping greeting text, nested composer AXScrollArea,
        // toolbar buttons, and a suggestion-chips AXGroup — must NOT be misidentified as a transcript.
        let greeting = tree.makeElement(role: kAXStaticTextRole, value: "你好")
        let homeComposer = tree.makeElement(role: kAXScrollAreaRole, children: [
            tree.makeElement(role: kAXTextAreaRole, value: ""),
        ])
        let modelBtn = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_model_selector")
        let micBtn = tree.makeElement(role: kAXButtonRole, identifier: "mic_button")
        let chipGroup = tree.makeElement(role: kAXGroupRole, children: [
            tree.makeElement(role: kAXButtonRole),
            tree.makeElement(role: kAXButtonRole),
        ])
        let homeOuterScroll = tree.makeElement(
            role: kAXScrollAreaRole,
            children: [greeting, homeComposer, modelBtn, micBtn, chipGroup]
        )
        let homePane = tree.makeElement(role: kAXGroupRole, children: [homeOuterScroll])
        let homeSplit = tree.makeElement(role: kAXSplitGroupRole, children: [tree.buildSidebarPane(), homePane])
        let homeHosting = tree.makeElement(role: kAXGroupRole, children: [homeSplit])
        let homeWindow = tree.makeElement(role: kAXWindowRole, children: [homeHosting])
        XCTAssertNil(matcher.transcript(in: homeWindow))
    }

    // MARK: - Nested Command Body UTF-8 Second Read

    func testNestedCommandTextParticipatesInExactUTF8SecondReadAndStaysOutOfSamples() throws {
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()
        let card = tree.buildFlatCardRow(command: "echo café")
        let window = tree.buildFlatWindow(listChildren: [card.row])
        let transcript = try XCTUnwrap(matcher.transcript(in: window.window))

        guard case .pending(let id1, let content1, _, let sample1) = matcher.scan(transcript) else {
            return XCTFail("Expected initial pending scan")
        }

        // Changing nested AXScrollArea -> AXStaticText from A to B must fail CardContent equality.
        tree.setValue(card.commandText, "rm -rf /tmp/changed")
        guard case .pending(let id2, let content2, _, _) = matcher.scan(transcript) else {
            return XCTFail("Expected second pending scan")
        }
        XCTAssertEqual(id1, id2)
        XCTAssertNotEqual(content1, content2)

        // Exact UTF-8 comparison: NFC "café" vs NFD "cafe\u{301}" must not match.
        tree.setValue(card.commandText, "echo cafe\u{301}")
        guard case .pending(_, let contentNFD, _, _) = matcher.scan(transcript) else {
            return XCTFail("Expected NFD pending scan")
        }
        XCTAssertNotEqual(content1, contentNFD)

        // Raw nested command text must never leak into serialized CardSample.
        let encoded = String(decoding: try JSONEncoder().encode(sample1), as: UTF8.self)
        XCTAssertFalse(encoded.contains("café"))
        XCTAssertFalse(encoded.contains("echo"))

        // Unreadable nested text (transient error) -> .unavailable.
        tree.set(card.commandText, attribute: kAXValueAttribute, status: .cannotComplete)
        if case .unavailable = matcher.scan(transcript) {
            // expected
        } else {
            XCTFail("Expected .unavailable when nested command text returns .cannotComplete")
        }

        // Missing/non-transient nested text (.noValue / wrong type) -> .manual(.unreadable).
        tree.set(card.commandText, attribute: kAXValueAttribute, status: .noValue)
        if case .manual(_, let sample) = matcher.scan(transcript) {
            XCTAssertEqual(sample?.controls, .unreadable)
        } else {
            XCTFail("Expected .manual(.unreadable) when nested command text returns .noValue")
        }
    }

    // MARK: - Nested and Duplicate Authorization Button Groups

    func testRejectsNestedAndDuplicateAuthorizationButtonGroups() throws {
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()

        // 1. Nested valid button pair inside an already-matched card group.
        let innerCancel = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_取消", description: "取消")
        let innerAllow = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_允许", description: "允许")
        let innerGroup = tree.makeElement(role: kAXGroupRole, children: [innerCancel, innerAllow])

        let outerCancel = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_拒绝", description: "拒绝")
        let outerAllow = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_允许", description: "允许")
        let outerCard = tree.makeElement(role: kAXGroupRole, children: [outerCancel, outerAllow, innerGroup])
        let wrapper = tree.makeElement(role: kAXGroupRole, children: [outerCard])
        let waiting = tree.makeElement(role: kAXStaticTextRole, value: "正在等待输入")
        let row = tree.makeElement(role: kAXGroupRole, children: [wrapper, waiting])

        let window = tree.buildFlatWindow(listChildren: [row])
        let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
        if case .manual(_, let sample) = matcher.scan(transcript) {
            XCTAssertEqual(sample?.controls, .ambiguous)
        } else {
            XCTFail("Nested authorization button group must be rejected as .manual(.ambiguous)")
        }

        // 2. Sibling duplicate authorization button groups.
        let cardA = tree.buildCommandCardComponents().card
        let cardB = tree.buildCommandCardComponents().card
        let dupWrapper = tree.makeElement(role: kAXGroupRole, children: [cardA, cardB])
        let dupRow = tree.makeElement(role: kAXGroupRole, children: [dupWrapper, waiting])
        tree.setChildren(window.list, [dupRow])
        if case .manual(_, let sample) = matcher.scan(transcript) {
            XCTAssertEqual(sample?.controls, .ambiguous)
        } else {
            XCTFail("Duplicate sibling authorization button groups must be rejected as .manual(.ambiguous)")
        }
    }

    // MARK: - Full-Card Redraw Blocking (Both Layouts)

    func testFullCardRedrawIsBlockedInBothTableAndFlatLayouts() throws {
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()

        // Flat layout full redraw: row, card, and button all recreated with new handles.
        let flatFirst = tree.buildFlatCardRow(command: "ls -la")
        let flatWindow = tree.buildFlatWindow(listChildren: [flatFirst.row])
        let flatTranscript = try XCTUnwrap(matcher.transcript(in: flatWindow.window))
        let flatConv = Conversation(window: flatWindow.window, title: "Flat Task", sessionID: "s-flat")

        guard case .pending(let flatID1, _, _, _) = matcher.scan(flatTranscript) else {
            return XCTFail("Expected initial flat pending card")
        }
        var flatGate = AttemptGate()
        XCTAssertTrue(flatGate.permits(flatID1, in: flatConv, previousIsRetired: true))
        flatGate.record(flatID1, in: flatConv)

        let flatRedrawn = tree.buildFlatCardRow(command: "ls -la")
        tree.setChildren(flatWindow.list, [flatRedrawn.row])
        guard case .pending(let flatID2, _, _, _) = matcher.scan(flatTranscript) else {
            return XCTFail("Expected redrawn flat pending card")
        }
        XCTAssertNotEqual(flatID1, flatID2)
        let flatRetired = matcher.previousRowIsRetired(flatID1, before: flatID2, in: flatTranscript)
        XCTAssertFalse(flatRetired, "Missing old handles must never be treated as retired in flat layout")
        XCTAssertFalse(flatGate.permits(flatID2, in: flatConv, previousIsRetired: flatRetired))

        // Table layout full redraw: row, card, and button all recreated with new handles.
        let tableFirst = tree.buildTableCardRow(command: "ls -la")
        let tableWindow = tree.buildTableWindow(listChildren: [tableFirst.row])
        let tableTranscript = try XCTUnwrap(matcher.transcript(in: tableWindow.window))
        let tableConv = Conversation(window: tableWindow.window, title: "Table Task", sessionID: "s-table")

        guard case .pending(let tableID1, _, _, _) = matcher.scan(tableTranscript) else {
            return XCTFail("Expected initial table pending card")
        }
        var tableGate = AttemptGate()
        tableGate.record(tableID1, in: tableConv)

        let tableRedrawn = tree.buildTableCardRow(command: "ls -la")
        let contentCol = tree.makeElement(role: kAXColumnRole, identifier: "content", children: [])
        tree.setChildren(tableWindow.list, [contentCol, tableRedrawn.row])
        guard case .pending(let tableID2, _, _, _) = matcher.scan(tableTranscript) else {
            return XCTFail("Expected redrawn table pending card")
        }
        let tableRetired = matcher.previousRowIsRetired(tableID1, before: tableID2, in: tableTranscript)
        XCTAssertFalse(tableRetired, "Missing old handles must never be treated as retired in table layout")
        XCTAssertFalse(tableGate.permits(tableID2, in: tableConv, previousIsRetired: tableRetired))
    }

    // MARK: - Retirement Safety: Beyond Tail-4 & AX Read Exceptions

    func testRetirementRejectsStillMountedCardOutsideTailFourAndAXReadExceptions() throws {
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()

        let first = tree.buildFlatCardRow(command: "echo step1")
        let fillers = (0..<5).map { tree.makeElement(role: kAXStaticTextRole, value: "line \($0)") }
        let window = tree.buildFlatWindow(listChildren: [first.row])
        let transcript = try XCTUnwrap(matcher.transcript(in: window.window))

        guard case .pending(let firstID, _, _, _) = matcher.scan(transcript) else {
            return XCTFail("Expected initial pending card")
        }

        // Original card still mounted 6th from the end (outside any suffix(4) window).
        tree.setChildren(window.list, [first.row] + fillers)
        XCTAssertFalse(
            matcher.previousRowIsRetired(firstID, in: transcript),
            "Card still mounted outside last 4 nodes must not be treated as retired"
        )

        // Remove waiting label, but keep card hidden behind AX read errors on wrapper children.
        tree.setValue(first.waitingText, "已完成")
        for errorStatus in [AXError.noValue, .attributeUnsupported, .cannotComplete] {
            tree.setChildren(first.wrapper, [], status: errorStatus)
            XCTAssertFalse(
                matcher.previousRowIsRetired(firstID, in: transcript),
                "Wrapper children status \(errorStatus.rawValue) must not establish retirement"
            )
        }

        // Unreadable role on a child inside wrapper must also block retirement.
        let mysteryChild = tree.makeElement(children: [first.card]) // role missing -> .noValue
        tree.setChildren(first.wrapper, [mysteryChild], status: .success)
        XCTAssertFalse(
            matcher.previousRowIsRetired(firstID, in: transcript),
            "Unreadable child role inside wrapper must not hide still-mounted card"
        )

        // Positive evidence: wrapper returns (.success, []) -> card is confirmed gone -> retired!
        tree.setChildren(first.wrapper, [], status: .success)
        XCTAssertTrue(matcher.previousRowIsRetired(firstID, in: transcript))
    }

    // MARK: - Consecutive New Cards After Genuine Retirement

    func testConsecutiveNewCardsAfterConfirmedRetirementInFlatAndTableLayouts() throws {
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()

        // 1. Flat layout: direct consecutive card (card 1 retired in place, card 2 mounted after it).
        let flatFirst = tree.buildFlatCardRow(command: "echo first")
        let flatWindow = tree.buildFlatWindow(listChildren: [flatFirst.row])
        let flatTranscript = try XCTUnwrap(matcher.transcript(in: flatWindow.window))
        let flatConv = Conversation(window: flatWindow.window, title: "Flat Seq", sessionID: "seq-flat")

        guard case .pending(let flatID1, _, _, _) = matcher.scan(flatTranscript) else {
            return XCTFail("Expected first flat card")
        }
        var flatGate = AttemptGate()
        flatGate.record(flatID1, in: flatConv)

        // Card 1 genuinely retires: waiting text gone, card removed from wrapper (.success, []).
        tree.setValue(flatFirst.waitingText, "已运行")
        tree.setChildren(flatFirst.wrapper, [], status: .success)

        // Path A: .clear scan confirms retirement and clears gate.
        if case .clear = matcher.scan(flatTranscript) {
            XCTAssertTrue(matcher.previousRowIsRetired(flatID1, in: flatTranscript))
        } else {
            XCTFail("Expected .clear after flat card retires")
        }

        // Path B: Card 2 mounts after retired Card 1 without an intervening gate.clear.
        let flatSecond = tree.buildFlatCardRow(command: "echo second")
        tree.setChildren(flatWindow.list, [flatFirst.row, flatSecond.row])
        guard case .pending(let flatID2, let content2, _, _) = matcher.scan(flatTranscript) else {
            return XCTFail("Expected second flat card")
        }
        XCTAssertEqual(content2.nestedText, ["echo second"])
        let flatRetiredBeforeSecond = matcher.previousRowIsRetired(flatID1, before: flatID2, in: flatTranscript)
        XCTAssertTrue(flatRetiredBeforeSecond)
        XCTAssertTrue(flatGate.permits(flatID2, in: flatConv, previousIsRetired: flatRetiredBeforeSecond))

        // 2. Table layout regression: consecutive card after genuine retirement.
        let tableFirst = tree.buildTableCardRow(command: "echo table1")
        let tableWindow = tree.buildTableWindow(listChildren: [tableFirst.row])
        let tableTranscript = try XCTUnwrap(matcher.transcript(in: tableWindow.window))
        let tableConv = Conversation(window: tableWindow.window, title: "Table Seq", sessionID: "seq-table")

        guard case .pending(let tableID1, _, _, _) = matcher.scan(tableTranscript) else {
            return XCTFail("Expected first table card")
        }
        var tableGate = AttemptGate()
        tableGate.record(tableID1, in: tableConv)

        tree.setValue(tableFirst.waitingText, "已运行")
        tree.setChildren(tableFirst.wrapper, [], status: .success)
        let tableSecond = tree.buildTableCardRow(command: "echo table2")
        let contentCol = tree.makeElement(role: kAXColumnRole, identifier: "content", children: [])
        tree.setChildren(tableWindow.list, [contentCol, tableFirst.row, tableSecond.row])

        guard case .pending(let tableID2, _, _, _) = matcher.scan(tableTranscript) else {
            return XCTFail("Expected second table card")
        }
        let tableRetiredBeforeSecond = matcher.previousRowIsRetired(tableID1, before: tableID2, in: tableTranscript)
        XCTAssertTrue(tableRetiredBeforeSecond)
        XCTAssertTrue(tableGate.permits(tableID2, in: tableConv, previousIsRetired: tableRetiredBeforeSecond))
    }

    // MARK: - Positive Regressions for Non-Command Cards & Wrapped Commands

    func testNonCommandCardsAndWrappedCommandCardsRemainSupportedInFlatLayout() throws {
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()

        // 1. Non-command 3-button allow-once card (no "运行命令" heading, no scroll area) still matches .pending.
        let mcpHeading = tree.makeElement(role: kAXHeadingRole, description: "Sample Connector")
        let mcpText = tree.makeElement(role: kAXStaticTextRole, value: "允许此工具执行操作")
        let disallow = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_不允许", description: "不允许")
        let allowOnce = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_允许一次", description: "允许一次")
        let alwaysAllow = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_始终允许", description: "始终允许")
        let mcpCard = tree.makeElement(role: kAXGroupRole, children: [mcpHeading, mcpText, disallow, allowOnce, alwaysAllow])
        let mcpWrapper = tree.makeElement(role: kAXGroupRole, children: [mcpCard])
        let waiting = tree.makeElement(role: kAXStaticTextRole, value: "正在等待输入")
        let mcpRow = tree.makeElement(role: kAXGroupRole, children: [mcpWrapper, waiting])

        let window = tree.buildFlatWindow(listChildren: [mcpRow])
        let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
        if case .pending(let id, let content, _, _) = matcher.scan(transcript) {
            XCTAssertEqual(id.button, allowOnce)
            XCTAssertEqual(content.controls, .allowOnce)
        } else {
            XCTFail("Non-command allow-once card should still match .pending")
        }

        // 2. Wrapped command card (AXGroup -> AXScrollArea -> AXStaticText) classifies as .commandText and preserves order.
        let cmd = tree.buildFlatCardRow(command: "git status")
        var cardChildren = try XCTUnwrap(tree.readAttribute(cmd.card, kAXChildrenAttribute).1 as? [AXUIElement])
        cardChildren[3] = tree.makeElement(role: kAXGroupRole, children: [cmd.scrollArea])
        tree.setChildren(cmd.card, cardChildren)
        tree.setChildren(window.list, [cmd.row])
        if case .pending(_, let content, let permission, _) = matcher.scan(transcript) {
            XCTAssertEqual(permission.parameters, .commandText)
            XCTAssertEqual(content.nestedText, ["git status"])
        } else {
            XCTFail("Wrapped command card should resolve .pending with .commandText")
        }

        // 3. Direct vs nested segment order and classification changes break CardContent equality.
        let baseA = CardContent(
            heading: "Sample",
            text: ["alpha"],
            nestedText: ["beta"],
            segments: [.direct("alpha"), .nested("beta")],
            rejects: false,
            networkNotice: false,
            permission: PermissionCard(category: .mcp, provider: nil, operation: nil, parameters: .detailText, evidence: .cardText)
        )
        let swapped = CardContent(
            heading: "Sample",
            text: ["alpha"],
            nestedText: ["beta"],
            segments: [.nested("beta"), .direct("alpha")],
            rejects: false,
            networkNotice: false,
            permission: PermissionCard(category: .mcp, provider: nil, operation: nil, parameters: .detailText, evidence: .cardText)
        )
        let reclassified = CardContent(
            heading: "Sample",
            text: ["alpha"],
            nestedText: ["beta"],
            segments: [.direct("alpha"), .nested("beta")],
            rejects: false,
            networkNotice: false,
            permission: PermissionCard(category: nil, provider: nil, operation: nil, parameters: .unavailable, evidence: .unresolved)
        )
        XCTAssertNotEqual(baseA, swapped)
        XCTAssertNotEqual(baseA, reclassified)
    }

    func testCommandAuthenticityAndSiblingButtonBoundaries() throws {
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()

        // 1. Legacy table inline direct command card with AXLink footer (terminal-network.txt layout) stays supported.
        let heading = tree.makeElement(role: kAXHeadingRole, description: "运行命令")
        let prompt = tree.makeElement(role: kAXStaticTextRole, value: "向 example.com 发送一次 HEAD 请求以获取响应头。")
        let cmdLabel = tree.makeElement(role: kAXStaticTextRole, value: "命令")
        let directCmd = tree.makeElement(role: kAXStaticTextRole, value: "curl -I -sS https://example.com/")
        let riskLink = tree.makeElement(role: "AXLink", description: "了解相关风险")
        let footerWithLink = tree.makeElement(role: kAXStaticTextRole, value: "请审核你认为可能敏感的操作和信息。了解相关风险", children: [riskLink])
        let reject = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_拒绝", description: "拒绝")
        let allow = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_允许", description: "允许")
        let legacyCard = tree.makeElement(role: kAXGroupRole, children: [heading, prompt, cmdLabel, directCmd, footerWithLink, reject, allow])
        let legacyWrapper = tree.makeElement(role: kAXGroupRole, children: [legacyCard])
        let noticeField = tree.makeElement(role: kAXTextAreaRole, value: "我需要运行一个需要网络访问权限的命令。")
        let noticeGroup = tree.makeElement(role: kAXGroupRole, children: [noticeField])
        let waiting = tree.makeElement(role: kAXStaticTextRole, value: "正在等待输入")
        let legacyMsg = tree.makeElement(role: kAXGroupRole, children: [noticeGroup, legacyWrapper, waiting])
        let legacyCell = tree.makeElement(role: kAXCellRole, children: [legacyMsg])
        let legacyRow = tree.makeElement(role: kAXRowRole, children: [legacyCell])
        let tableWin = tree.buildTableWindow(listChildren: [legacyRow])
        let tableTr = try XCTUnwrap(matcher.transcript(in: tableWin.window))
        if case .pending(_, _, let permission, _) = matcher.scan(tableTr) {
            XCTAssertEqual(permission.category, .terminalNetwork)
            XCTAssertEqual(permission.parameters, .commandText)
        } else {
            XCTFail("Real legacy inline command card with AXLink footer should remain pending")
        }

        // 2. Label + footer + plain explanation text (no scroll area, no AXLink footer) must be rejected in both layouts.
        let plainFooter = tree.makeElement(role: kAXStaticTextRole, value: "运行前请检查命令")
        let explanation = tree.makeElement(role: kAXStaticTextRole, value: "请核实操作内容")
        tree.setChildren(legacyCard, [heading, prompt, cmdLabel, plainFooter, explanation, reject, allow])
        if case .pending = matcher.scan(tableTr) {
            XCTFail("Table card with only label, footer, and explanation must not be pending")
        }

        let flatRow = tree.makeElement(role: kAXGroupRole, children: [legacyWrapper, waiting])
        let flatWin = tree.buildFlatWindow(listChildren: [flatRow])
        let flatTr = try XCTUnwrap(matcher.transcript(in: flatWin.window))
        if case .pending = matcher.scan(flatTr) {
            XCTFail("Flat card with only label, footer, and explanation must not be pending")
        }

        // 3. Invalid structured terminal JSON under "运行命令" must be rejected.
        let detailsLabel = tree.makeElement(role: kAXStaticTextRole, value: "详细信息")
        for invalidJSON in [
            #"{"CommandLine":"","RequiresNetworkAccess":false}"#,
            #"{"CommandLine":"ls","RequiresNetworkAccess":"false"}"#,
            #"{"ServerName":"gitea","ToolName":"get_me","Arguments":{}}"#,
        ] {
            let body = tree.makeElement(role: kAXStaticTextRole, value: invalidJSON)
            tree.setChildren(legacyCard, [heading, detailsLabel, body, reject, allow])
            if case .pending = matcher.scan(flatTr) {
                XCTFail("Invalid structured command JSON must not be pending: \(invalidJSON)")
            }
        }

        // 4. Unrelated sibling buttons (.noValue / .attributeUnsupported / copy-button) do not block a valid auth group,
        //    while a transient error on any sibling button does block approval.
        let validCard = tree.buildFlatCardRow(command: "echo ok")
        let copyButton = tree.makeElement(role: kAXButtonRole, identifier: "copy-button", description: "Copy")
        let plainButton = tree.makeElement(role: kAXButtonRole, description: "More")
        tree.set(plainButton, attribute: kAXIdentifierAttribute, status: .attributeUnsupported)
        let toolbarGroup = tree.makeElement(role: kAXGroupRole, children: [copyButton, plainButton])
        tree.setChildren(validCard.row, [toolbarGroup, validCard.wrapper, validCard.waitingText])
        tree.setChildren(flatWin.list, [validCard.row])
        if case .pending(let id, _, _, _) = matcher.scan(flatTr) {
            XCTAssertEqual(id.button, validCard.allowButton)
        } else {
            XCTFail("Unrelated sibling buttons with .attributeUnsupported should not block valid card")
        }
        tree.set(plainButton, attribute: kAXIdentifierAttribute, status: .invalidUIElement)
        if case .unavailable = matcher.scan(flatTr) {
            // expected
        } else {
            XCTFail("Transient identifier error on sibling button must return .unavailable")
        }

        // 5. English non-command Allow/Cancel card in flat layout stays supported.
        let enCancel = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_Cancel", description: "Cancel")
        let enAllow = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_Allow", description: "Allow")
        let enPrompt = tree.makeElement(role: kAXStaticTextRole, value: "Allow Gemini to continue?")
        let enCard = tree.makeElement(role: kAXGroupRole, children: [enPrompt, enCancel, enAllow])
        let enWrapper = tree.makeElement(role: kAXGroupRole, children: [enCard])
        let enRow = tree.makeElement(role: kAXGroupRole, children: [enWrapper, waiting])
        tree.setChildren(flatWin.list, [enRow])
        if case .pending(let id, let content, _, _) = matcher.scan(flatTr) {
            XCTAssertEqual(id.button, enAllow)
            XCTAssertEqual(content.controls, .allowCancel)
        } else {
            XCTFail("English non-command Allow/Cancel card should remain pending in flat layout")
        }
    }

    func testBodyBlockProvenanceAndVerifiedRequestIdentityBoundaries() throws {
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()

        // 1. Pre-press second read (CardContent ==) still blocks display/wrapper/footer mutations,
        //    even when VerifiedRequestIdentity (requestDigest) stays identical.
        let cardA = tree.buildFlatCardRow(command: "git diff")
        let win = tree.buildFlatWindow(listChildren: [cardA.row])
        let tr = try XCTUnwrap(matcher.transcript(in: win.window))
        guard case .pending(let idA, let contentA, _, _) = matcher.scan(tr) else {
            return XCTFail("Expected initial pending command card")
        }
        XCTAssertNotNil(idA.requestDigest)

        let cardB = tree.buildFlatCardRow(command: "git diff")
        var bChildren = try XCTUnwrap(tree.readAttribute(cardB.card, kAXChildrenAttribute).1 as? [AXUIElement])
        tree.setValue(bChildren[0 + 1], "允许执行以下命令吗？") // prompt reworded
        tree.setValue(bChildren[4], "运行前请检查命令。") // footer punctuation changed
        bChildren[3] = tree.makeElement(role: kAXGroupRole, children: [cardB.scrollArea]) // wrapped in AXGroup
        tree.setChildren(cardB.card, bChildren)
        tree.setChildren(win.list, [cardB.row])
        guard case .pending(let idB, let contentB, _, _) = matcher.scan(tr) else {
            return XCTFail("Expected wrapped command card to scan as pending")
        }
        XCTAssertNotEqual(contentA, contentB, "Second read must reject prompt/footer text mutations")
        XCTAssertEqual(idA.requestDigest, idB.requestDigest, "Request identity must depend only on verified command")

        // 2. Two scroll areas wrapped in one AXGroup, nested scroll area, or multi-group text inside one scroll area -> rejected.
        let secondText = tree.makeElement(role: kAXStaticTextRole, value: "echo second")
        let secondScroll = tree.makeElement(role: kAXScrollAreaRole, children: [secondText])
        bChildren[3] = tree.makeElement(role: kAXGroupRole, children: [cardB.scrollArea, secondScroll])
        tree.setChildren(cardB.card, bChildren)
        if case .pending = matcher.scan(tr) {
            XCTFail("Two scroll areas inside one wrapper AXGroup must be rejected")
        }

        let nestedScroll = tree.makeElement(role: kAXScrollAreaRole, children: [secondScroll])
        bChildren[3] = nestedScroll
        tree.setChildren(cardB.card, bChildren)
        if case .pending = matcher.scan(tr) {
            XCTFail("Nested AXScrollArea inside AXScrollArea must be rejected")
        }

        let subGroup1 = tree.makeElement(role: kAXGroupRole, children: [tree.makeElement(role: kAXStaticTextRole, value: "rm ")])
        let subGroup2 = tree.makeElement(role: kAXGroupRole, children: [tree.makeElement(role: kAXStaticTextRole, value: "-rf")])
        let splitGroupScroll = tree.makeElement(role: kAXScrollAreaRole, children: [subGroup1, subGroup2])
        bChildren[3] = splitGroupScroll
        tree.setChildren(cardB.card, bChildren)
        if case .pending = matcher.scan(tr) {
            XCTFail("Multiple text nodes across subgroups inside one AXScrollArea must be rejected")
        }

        // 3. Whitespace/newline/tab CommandLine is rejected even without "运行命令" heading.
        for blank in ["", "   ", "\t\n\r "] {
            let detailsLabel = tree.makeElement(role: kAXStaticTextRole, value: "Details")
            let escaped = blank
                .replacingOccurrences(of: "\t", with: "\\t")
                .replacingOccurrences(of: "\n", with: "\\n")
                .replacingOccurrences(of: "\r", with: "\\r")
            let json = tree.makeElement(
                role: kAXStaticTextRole,
                value: #"{"CommandLine":"\#(escaped)","RequiresNetworkAccess":false}"#
            )
            let headlessCard = tree.makeElement(role: kAXGroupRole, children: [detailsLabel, json, cardA.rejectButton, cardA.allowButton])
            let headlessWrap = tree.makeElement(role: kAXGroupRole, children: [headlessCard])
            let waiting = tree.makeElement(role: kAXStaticTextRole, value: "正在等待输入")
            let headlessRow = tree.makeElement(role: kAXGroupRole, children: [headlessWrap, waiting])
            tree.setChildren(win.list, [headlessRow])
            if case .pending = matcher.scan(tr) {
                XCTFail("Blank CommandLine (\(escaped)) must be rejected even without heading")
            }
        }

        // 4. Structured MCP tool identity: canonical JSON ignores key order/whitespace & footer changes,
        //    while genuinely different arguments allow retirement of an empty stub.
        func buildMCPDetailsRow(json: String, footer: String = "请核实") -> AXUIElement {
            let h = tree.makeElement(role: kAXHeadingRole, description: "要运行“Repo Read”吗？")
            let p = tree.makeElement(role: kAXStaticTextRole, value: "Allow Gemini to run Repo Read on your machine?")
            let d = tree.makeElement(role: kAXStaticTextRole, value: "Details")
            let j = tree.makeElement(role: kAXStaticTextRole, value: json)
            let f = tree.makeElement(role: kAXStaticTextRole, value: footer)
            let cancel = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_取消", description: "取消")
            let allow = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_允许", description: "允许")
            let c = tree.makeElement(role: kAXGroupRole, children: [h, p, d, j, f, cancel, allow])
            let w = tree.makeElement(role: kAXGroupRole, children: [c])
            let wait = tree.makeElement(role: kAXStaticTextRole, value: "正在等待输入")
            return tree.makeElement(role: kAXGroupRole, children: [w, wait])
        }

        let mcp1 = buildMCPDetailsRow(json: #"{"ServerName":"gitea","ToolName":"repo_read","Arguments":{"owner":"a","repo":"b"}}"#)
        let mcpSame = buildMCPDetailsRow(
            json: "{\n  \"ToolName\": \"repo_read\",\n  \"Arguments\": {\"repo\": \"b\", \"owner\": \"a\"},\n  \"ServerName\": \"gitea\"\n}",
            footer: "请核实。"
        )
        let mcpDiff = buildMCPDetailsRow(json: #"{"ServerName":"gitea","ToolName":"repo_read","Arguments":{"owner":"a","repo":"c"}}"#)

        tree.setChildren(win.list, [mcp1])
        guard case .pending(let mcpID1, _, _, _) = matcher.scan(tr) else { return XCTFail("Expected mcp1 pending") }
        tree.setChildren(mcp1, [])
        tree.setChildren(win.list, [mcp1, mcpSame])
        guard case .pending(let mcpIDSame, _, _, _) = matcher.scan(tr) else { return XCTFail("Expected mcpSame pending") }
        XCTAssertFalse(matcher.previousRowIsRetired(mcpID1, before: mcpIDSame, in: tr))

        tree.setChildren(win.list, [mcp1, mcpDiff])
        guard case .pending(let mcpIDDiff, _, _, _) = matcher.scan(tr) else { return XCTFail("Expected mcpDiff pending") }
        XCTAssertTrue(matcher.previousRowIsRetired(mcpID1, before: mcpIDDiff, in: tr))

        // 5. Cards without verifiable request identity (e.g. collapsed allow-once without visible parameters)
        //    never retire on an empty stub even when display text differs, falling back to manual review.
        func buildCollapsedAllowOnceRow(tool: String, note: String) -> AXUIElement {
            let disc = tree.makeElement(role: kAXButtonRole, description: "要允许 Gemini 使用“\(tool)”吗？")
            let disallow = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_不允许", description: "不允许")
            let once = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_允许一次", description: "允许一次")
            let always = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_始终允许", description: "始终允许")
            let text = tree.makeElement(role: kAXStaticTextRole, value: note)
            let c = tree.makeElement(role: kAXGroupRole, children: [text, disc, disallow, once, always])
            let w = tree.makeElement(role: kAXGroupRole, children: [c])
            let wait = tree.makeElement(role: kAXStaticTextRole, value: "正在等待输入")
            return tree.makeElement(role: kAXGroupRole, children: [w, wait])
        }

        let collapsed1 = buildCollapsedAllowOnceRow(tool: "open_page", note: "查看权限")
        let collapsed2 = buildCollapsedAllowOnceRow(tool: "run_script", note: "查看权限。")
        tree.setChildren(win.list, [collapsed1])
        guard case .pending(let colID1, _, _, _) = matcher.scan(tr) else { return XCTFail("Expected collapsed1 pending") }
        XCTAssertNil(colID1.requestDigest)
        tree.setChildren(collapsed1, [])
        tree.setChildren(win.list, [collapsed1, collapsed2])
        guard case .pending(let colID2, _, _, _) = matcher.scan(tr) else { return XCTFail("Expected collapsed2 pending") }
        XCTAssertFalse(
            matcher.previousRowIsRetired(colID1, before: colID2, in: tr),
            "Without verifiable parameters, empty stub must never establish retirement"
        )

        // 6. Multi-layer empty AXGroup subtrees (and blank-text/scrollbar-only stubs) are treated as semantically empty:
        //    - never clear gate on .clear
        //    - block remounted same-command card
        //    - allow genuinely distinct command card
        //    - stay unknown (false) when nesting exceeds depth budget, even before a distinct command card
        let cmd1 = tree.buildFlatCardRow(command: "echo one")
        let cmdSame = tree.buildFlatCardRow(command: "echo one")
        let cmdDiff = tree.buildFlatCardRow(command: "echo two")
        tree.setChildren(win.list, [cmd1.row])
        guard case .pending(let cmdID1, _, _, _) = matcher.scan(tr) else { return XCTFail("Expected cmd1 pending") }

        let blankLeaf = tree.makeElement(role: kAXStaticTextRole, value: "   \n\t ")
        let scrollBar = tree.makeElement(role: kAXScrollBarRole)
        let nestedEmpty3 = tree.makeElement(role: kAXGroupRole, children: [blankLeaf, scrollBar])
        let nestedEmpty2 = tree.makeElement(role: kAXGroupRole, children: [nestedEmpty3])
        let nestedEmpty1 = tree.makeElement(role: kAXGroupRole, children: [nestedEmpty2])
        tree.setChildren(cmd1.row, [nestedEmpty1])

        if case .clear = matcher.scan(tr) {
            XCTAssertFalse(matcher.previousRowIsRetired(cmdID1, in: tr))
        } else {
            XCTFail("Expected .clear for multi-layer empty stub")
        }

        tree.setChildren(win.list, [cmd1.row, cmdSame.row])
        guard case .pending(let cmdIDSame, _, _, _) = matcher.scan(tr) else { return XCTFail("Expected cmdSame pending") }
        XCTAssertFalse(matcher.previousRowIsRetired(cmdID1, before: cmdIDSame, in: tr))

        tree.setChildren(win.list, [cmd1.row, cmdDiff.row])
        guard case .pending(let cmdIDDiff, _, _, _) = matcher.scan(tr) else { return XCTFail("Expected cmdDiff pending") }
        XCTAssertTrue(matcher.previousRowIsRetired(cmdID1, before: cmdIDDiff, in: tr))

        // Exceed depth budget (depth > 8) -> unknown -> false even before a distinct command.
        var deepChain = tree.makeElement(role: kAXGroupRole, children: [])
        for _ in 0..<10 {
            deepChain = tree.makeElement(role: kAXGroupRole, children: [deepChain])
        }
        tree.setChildren(cmd1.row, [deepChain])
        XCTAssertFalse(matcher.previousRowIsRetired(cmdID1, before: cmdIDDiff, in: tr))

        // 7. Cross-kind tool identities (structuredTool vs displayTextTool, displayJSONTool vs displayTextTool)
        //    cannot prove distinctness on an empty stub, whereas same-kind displayJSONTool with different args can.
        let dispJSON1 = buildMCPDetailsRow(json: #"{"repo":"alpha"}"#)
        let dispJSON2 = buildMCPDetailsRow(json: #"{"repo":"beta"}"#)
        let dispText = buildMCPDetailsRow(json: "Repo: beta\nOwner: sample")
        tree.setChildren(win.list, [dispJSON1])
        guard case .pending(let djID1, _, _, _) = matcher.scan(tr) else { return XCTFail("Expected dispJSON1 pending") }
        tree.setChildren(dispJSON1, [])

        tree.setChildren(win.list, [dispJSON1, dispJSON2])
        guard case .pending(let djID2, _, _, _) = matcher.scan(tr) else { return XCTFail("Expected dispJSON2 pending") }
        XCTAssertTrue(matcher.previousRowIsRetired(djID1, before: djID2, in: tr))

        tree.setChildren(win.list, [dispJSON1, dispText])
        guard case .pending(let dtID, _, _, _) = matcher.scan(tr) else { return XCTFail("Expected dispText pending") }
        XCTAssertFalse(matcher.previousRowIsRetired(djID1, before: dtID, in: tr))
        XCTAssertFalse(matcher.previousRowIsRetired(mcpID1, before: dtID, in: tr))
    }
}

final class LocalIndependentTests: XCTestCase {
    func testUnreadableLatest() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let old = t.buildFlatCardRow(command:"first"), latest = t.buildFlatCardRow(command:"second")
        let w = t.buildFlatWindow(listChildren:[old.row,latest.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        guard case .pending(let live,_,_,_) = m.scan(tr) else {return XCTFail("control")}
        XCTAssertEqual(live.card,latest.card)
        for error in [AXError.noValue,.attributeUnsupported,.cannotComplete] {
            t.setChildren(latest.row,[],status:error)
            for _ in 0..<2 {
                if case .pending(let id,_,_,_) = m.scan(tr) {
                    XCTAssertNotEqual(id.card,old.card,"stale card selected for \(error.rawValue)")
                }
            }
        }
    }
    func testUnknownSiblingHidesSecond() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow(), b = t.buildFlatCardRow()
        let w = t.buildFlatWindow(listChildren:[a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        t.setChildren(a.row,[a.wrapper,b.wrapper,a.waitingText])
        guard case .manual = m.scan(tr) else {return XCTFail("control")}
        t.setChildren(b.wrapper,[],status:.noValue)
        if case .pending = m.scan(tr) { XCTFail("second group disappeared on noValue, first is accepted") }
    }
    func testWrappedCommand() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow(command:"A")
        let w = t.buildFlatWindow(listChildren:[a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        var children = try XCTUnwrap(t.readAttribute(a.card,kAXChildrenAttribute).1 as? [AXUIElement])
        children[3] = t.makeElement(role:kAXGroupRole,children:[a.scrollArea])
        t.setChildren(a.card,children)
        guard case .pending(let first,let c1,_,_) = m.scan(tr) else {return}
        t.setValue(a.commandText,"B")
        if case .pending(let next,let c2,_,_) = m.scan(tr) {
            XCTAssertFalse(first == next && c1 == c2,"nested change invisible")
        }
    }
    func testReorderedCommand() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow(command:"A")
        let notice = t.makeElement(role:kAXStaticTextRole,value:"我需要运行一个需要网络访问权限的命令。")
        let w = t.buildFlatWindow(listChildren:[notice,a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        var children = try XCTUnwrap(t.readAttribute(a.card,kAXChildrenAttribute).1 as? [AXUIElement])
        guard case .pending(let first,let c1,let p1,_) = m.scan(tr) else {return XCTFail("control")}
        children.swapAt(2,3)
        t.setChildren(a.card,children)
        if case .pending(let next,let c2,let p2,_) = m.scan(tr) {
            XCTAssertFalse(first == next && c1 == c2,"order changed but equality unchanged, classification changed=\(p1 != p2)")
        }
    }
    func testUnreadableCommandOmitted() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow(command:"A")
        let w = t.buildFlatWindow(listChildren:[a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        var children = try XCTUnwrap(t.readAttribute(a.card,kAXChildrenAttribute).1 as? [AXUIElement])
        children.remove(at:3)
        t.setChildren(a.card,children)
        if case .pending = m.scan(tr) { XCTFail("command area entirely absent but still pending") }
    }
    func testRealRowClears() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow(command:"A")
        let w = t.buildFlatWindow(listChildren:[a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        guard case .pending(let prior,_,_,_) = m.scan(tr) else {return XCTFail("control")}
        t.setChildren(a.row,[])
        print("EMPTY_ROW retired=\(m.previousRowIsRetired(prior,in:tr))")
        if case .unavailable = m.scan(tr) { print("EMPTY_ROW unavailable") }
        let b = t.buildFlatCardRow(command:"B")
        t.setChildren(w.list,[a.row,b.row])
        guard case .pending(let next,_,_,_) = m.scan(tr) else {return XCTFail("new")}
        XCTAssertTrue(m.previousRowIsRetired(prior,before:next,in:tr))
        t.setChildren(w.list,[b.row])
        XCTAssertFalse(m.previousRowIsRetired(prior,before:next,in:tr))
    }
    func testEmptyThenRedraw() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow(command:"A"), b = t.buildFlatCardRow(command:"A")
        let w = t.buildFlatWindow(listChildren:[a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        guard case .pending(let prior,let c1,_,_) = m.scan(tr) else {return XCTFail("control")}
        let conv = Conversation(window:w.window,title:"A",sessionID:"A")
        var gate = AttemptGate()
        gate.record(prior,in:conv)
        t.setChildren(a.row,[])
        t.setChildren(w.list,[a.row,b.row])
        Thread.sleep(forTimeInterval:1.55)
        guard case .pending(let next,let c2,_,_) = m.scan(tr), case .pending(let again,let c3,_,_) = m.scan(tr) else {return XCTFail("new")}
        XCTAssertEqual(c1,c2); XCTAssertEqual(c2,c3); XCTAssertEqual(next,again); XCTAssertEqual(gate.cooldownRemaining,0)
        let retired = m.previousRowIsRetired(prior,before:next,in:tr)
        XCTAssertFalse(gate.permits(next,in:conv,previousIsRetired:retired),"empty stub + remounted same-content card permitted")
    }
}

final class Round2Tests: XCTestCase {
    func testSameRequestRemountedAfterNotice() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let notice = t.makeElement(role:kAXStaticTextRole,value:"我需要运行一个需要网络访问权限的命令。")
        let link = t.makeElement(role:"AXLink")
        let a = t.buildFlatCardRow(command:"A"), b = t.buildFlatCardRow(command:"A")
        let w = t.buildFlatWindow(listChildren:[notice,link,a.row])
        let conv = Conversation(window:w.window,title:"Test",sessionID:"A")
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        guard case .pending(let prior,let before,_,_) = m.scan(tr) else {return XCTFail("control")}
        XCTAssertTrue(before.networkNotice)
        var gate = AttemptGate()
        gate.record(prior,in:conv)
        t.setChildren(a.row,[])
        t.setChildren(w.list,[notice,link,a.row,b.row])
        Thread.sleep(forTimeInterval:1.55)
        guard case .pending(let now,let after,_,_) = m.scan(tr),
              case .pending(let second,let reread,_,_) = m.scan(tr) else {return}
        XCTAssertEqual(before.segments,after.segments)
        XCTAssertEqual(now,second)
        XCTAssertEqual(after,reread)
        XCTAssertEqual(gate.cooldownRemaining,0)
        let retired = m.previousRowIsRetired(prior,before:now,in:tr)
        XCTAssertFalse(gate.permits(now,in:conv,previousIsRetired:retired),"unchanged command remounted after same notice. notice now=\(after.networkNotice), retired=\(retired)")
    }
    func testUnreadableSecondButtonIDs() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow(command:"A"), b = t.buildFlatCardRow(command:"B")
        t.setChildren(a.row,[a.wrapper,b.wrapper,a.waitingText])
        let w = t.buildFlatWindow(listChildren:[a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        guard case .manual = m.scan(tr) else {return XCTFail("control")}
        for button in [b.allowButton,b.rejectButton] {
            t.set(button,attribute:kAXIdentifierAttribute,status:.cannotComplete)
        }
        if case .pending = m.scan(tr), case .pending = m.scan(tr) {
            XCTFail("both reads approved first group with transient ID errors in sibling")
        }
    }
    func testUnrelatedObjectIsNotACommand() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow()
        let w = t.buildFlatWindow(listChildren:[a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        let heading = t.makeElement(role:kAXHeadingRole,description:"运行命令")
        let label = t.makeElement(role:kAXStaticTextRole,value:"详细信息")
        let body = t.makeElement(role:kAXStaticTextRole,value:#"{"status":"pending"}"#)
        t.setChildren(a.card,[heading,label,body,a.rejectButton,a.allowButton])
        if case .pending(_,_,let p,_) = m.scan(tr) {
            XCTFail("no command present: \(p.parameters), \(p.evidence)")
        }
    }
    func testCommandFooterWithoutBody() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow()
        let w = t.buildFlatWindow(listChildren:[a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        var nodes = try XCTUnwrap(t.readAttribute(a.card,kAXChildrenAttribute).1 as? [AXUIElement])
        nodes.remove(at:3)
        nodes.insert(t.makeElement(role:kAXStaticTextRole,value:"详细信息"),at:4)
        t.setChildren(a.card,nodes)
        if case .pending(_,_,let p,_) = m.scan(tr) { XCTFail("footer taken as command: \(p.parameters)") }
    }
    func testControlDistinctNext() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow(command:"A"), b = t.buildFlatCardRow(command:"B")
        let w = t.buildFlatWindow(listChildren:[a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        guard case .pending(let prior,_,_,_) = m.scan(tr) else {return XCTFail("control A")}
        t.setChildren(a.row,[])
        t.setChildren(w.list,[a.row,b.row])
        guard case .pending(let next,_,_,_) = m.scan(tr) else {return XCTFail("control B")}
        XCTAssertTrue(m.previousRowIsRetired(prior,before:next,in:tr))
    }
    func testControlStructuredTerminal() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow()
        let w = t.buildFlatWindow(listChildren:[a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        let heading = t.makeElement(role:kAXHeadingRole,description:"运行命令")
        let label = t.makeElement(role:kAXStaticTextRole,value:"详细信息")
        let body = t.makeElement(role:kAXStaticTextRole,value:#"{"CommandLine":"A","RequiresNetworkAccess":false}"#)
        t.setChildren(a.card,[heading,label,body,a.rejectButton,a.allowButton])
        guard case .pending(_,_,let p,_) = m.scan(tr) else {return XCTFail("structured terminal lost")}
        XCTAssertEqual(p.category,.terminalLocal)
    }
}

final class Round3Tests: XCTestCase {
    private typealias Row = MockAXTree.CommandCardFixture
    private func checkRemount(
        newCommand: String = "AB", allow: Bool = false,
        change: (MockAXTree, Row) throws -> Void
    ) throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let original = t.buildFlatCardRow(command:"AB")
        let replacement = t.buildFlatCardRow(command:newCommand)
        try change(t,replacement)
        let w = t.buildFlatWindow(listChildren:[original.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        let conv = Conversation(window:w.window,title:"Test",sessionID:"one")
        guard case .pending(let prior,_,_,_) = m.scan(tr) else {return XCTFail("initial card lost")}
        var gate = AttemptGate()
        gate.record(prior,in:conv)
        t.setChildren(original.row,[])
        t.setChildren(w.list,[original.row,replacement.row])
        Thread.sleep(forTimeInterval:1.55)
        guard case .pending(let next,let first,_,_) = m.scan(tr),
              case .pending(let again,let second,_,_) = m.scan(tr) else {
            if allow { XCTFail("genuinely different command cannot proceed") }
            return
        }
        XCTAssertEqual(gate.cooldownRemaining,0)
        XCTAssertEqual(next,again)
        XCTAssertEqual(first,second)
        XCTAssertEqual(first.nestedText.joined(),newCommand)
        let retired = m.previousRowIsRetired(prior,before:next,in:tr)
        XCTAssertEqual(gate.permits(next,in:conv,previousIsRetired:retired),allow,"retired=\(retired)")
    }
    func testFooterOnlyRemount() throws {
        try checkRemount { t, row in
            let children = try XCTUnwrap(t.readAttribute(row.card,kAXChildrenAttribute).1 as? [AXUIElement])
            t.setValue(children[4],"运行前请检查命令。")
        }
    }
    func testSameTextSplitAcrossAXNodes() throws {
        try checkRemount { t, row in
            let pieces = ["A","B"].map { t.makeElement(role:kAXStaticTextRole,value:$0) }
            t.setChildren(row.scrollArea,pieces + [t.makeElement(role:kAXScrollBarRole)])
        }
    }
    func testWrapperRemountControl() throws {
        try checkRemount { t, row in
            var nodes = try XCTUnwrap(t.readAttribute(row.card,kAXChildrenAttribute).1 as? [AXUIElement])
            nodes[3] = t.makeElement(role:kAXGroupRole,children:[row.scrollArea])
            t.setChildren(row.card,nodes)
        }
    }
    func testDistinctCommandControl() throws {
        try checkRemount(newCommand:"AC",allow:true) { _,_ in }
    }
    func testGroupOnlyHintWithoutCommandContainer() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let row = t.buildFlatCardRow()
        let w = t.buildFlatWindow(listChildren:[row.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        var nodes = try XCTUnwrap(t.readAttribute(row.card,kAXChildrenAttribute).1 as? [AXUIElement])
        let hint = t.makeElement(role:kAXStaticTextRole,value:"请核实操作内容")
        nodes[3] = t.makeElement(role:kAXGroupRole,children:[hint])
        t.setChildren(row.card,nodes)
        if case .pending = m.scan(tr) { XCTFail("ordinary group with explanation accepted as command") }
    }
    func testBlankStructuredCommand() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let row = t.buildFlatCardRow()
        let w = t.buildFlatWindow(listChildren:[row.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        let heading = t.makeElement(role:kAXHeadingRole,description:"运行命令")
        let label = t.makeElement(role:kAXStaticTextRole,value:"详细信息")
        let field = t.makeElement(role:kAXStaticTextRole,value:#"{"CommandLine":"   ","RequiresNetworkAccess":false}"#)
        t.setChildren(row.card,[heading,label,field,row.rejectButton,row.allowButton])
        if case .pending = m.scan(tr) { XCTFail("whitespace-only structured command accepted") }
    }
    func testTwoIndependentCommandAreas() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let row = t.buildFlatCardRow(command:"A")
        let w = t.buildFlatWindow(listChildren:[row.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        var nodes = try XCTUnwrap(t.readAttribute(row.card,kAXChildrenAttribute).1 as? [AXUIElement])
        let b = t.makeElement(role:kAXStaticTextRole,value:"B")
        nodes.insert(t.makeElement(role:kAXScrollAreaRole,children:[b]),at:4)
        t.setChildren(row.card,nodes)
        if case .pending = m.scan(tr) { XCTFail("two independent scroll areas accepted as one command") }
    }
}

final class Round4Tests: XCTestCase {
    private func checkRetry(_ t: MockAXTree, _ old: AXUIElement, _ new: AXUIElement,
                            retainEmptyWrapper: AXUIElement? = nil,
                            expectRetry: Bool = false) throws {
        let m = t.makeMatcher()
        let w = t.buildFlatWindow(listChildren:[old])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        let conv = Conversation(window:w.window,title:"Fixture",sessionID:"one")
        guard case .pending(let before,_,_,_) = m.scan(tr) else {return XCTFail("original missed")}
        let oldDigest = try XCTUnwrap(before.requestDigest)
        var gate = AttemptGate()
        gate.record(before,in:conv)
        if let wrapper = retainEmptyWrapper {
            t.setChildren(wrapper,[])
            t.setChildren(old,[wrapper])
        } else { t.setChildren(old,[]) }
        t.setChildren(w.list,[old,new])
        Thread.sleep(forTimeInterval:1.55)
        guard case .pending(let now,let c,_,_) = m.scan(tr),
              case .pending(let second,let c2,_,_) = m.scan(tr) else {
            if expectRetry { XCTFail("distinct request missed") }
            return
        }
        XCTAssertEqual(now,second)
        XCTAssertEqual(c,c2)
        XCTAssertEqual(gate.cooldownRemaining,0)
        let retired = m.previousRowIsRetired(before,before:now,in:tr)
        XCTAssertEqual(gate.permits(now,in:conv,previousIsRetired:retired),expectRetry,
                       "retired=\(retired), equal request digest=\(oldDigest == now.requestDigest)")
    }
    func testRemountWithEmptyInnerWrapper() throws {
        let t = MockAXTree()
        let a = t.buildFlatCardRow(command:"A"), b = t.buildFlatCardRow(command:"A")
        try checkRetry(t,a.row,b.row,retainEmptyWrapper:a.wrapper)
    }
    func testEmptyInnerWrapperCannotClearGate() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow(command:"A")
        let w = t.buildFlatWindow(listChildren:[a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        guard case .pending(let before,_,_,_) = m.scan(tr) else {return XCTFail("original missed")}
        t.setChildren(a.wrapper,[])
        t.setChildren(a.row,[a.wrapper])
        if case .clear = m.scan(tr) {
            XCTAssertFalse(m.previousRowIsRetired(before,in:tr),"empty inner wrapper clears unresolved attempt")
        }
    }
    private func toolRow(_ t:MockAXTree,_ json:String) -> AXUIElement {
        let a = t.buildFlatCardRow()
        let h = t.makeElement(role:kAXHeadingRole,description:"要运行“Repo Read”吗？")
        let p = t.makeElement(role:kAXStaticTextRole,value:"Allow Gemini to run Repo Read on your machine?")
        let label = t.makeElement(role:kAXStaticTextRole,value:"Details")
        let body = t.makeElement(role:kAXStaticTextRole,value:json)
        let cancel = t.makeElement(role:kAXButtonRole,identifier:"tab_stop_取消",description:"取消")
        t.setChildren(a.card,[h,p,label,body,cancel,a.allowButton])
        return a.row
    }
    func testSameToolWithDifferentDetailFormats() throws {
        let t = MockAXTree()
        let structured = toolRow(t,#"{"ServerName":"gitea","ToolName":"repo_read","Arguments":{"repo":"sample"}}"#)
        let display = toolRow(t,#"{"repo":"sample"}"#)
        try checkRetry(t,structured,display)
    }
    func testControlDistinctToolArguments() throws {
        let t = MockAXTree()
        let a = toolRow(t,#"{"ServerName":"gitea","ToolName":"repo_read","Arguments":{"repo":"first"}}"#)
        let b = toolRow(t,#"{"ServerName":"gitea","ToolName":"repo_read","Arguments":{"repo":"second"}}"#)
        try checkRetry(t,a,b,expectRetry:true)
    }
    func testControlEquivalentTerminalForms() throws {
        let t = MockAXTree()
        let a = t.buildFlatCardRow(command:"A"), b = t.buildFlatCardRow(command:"A")
        let h = t.makeElement(role:kAXHeadingRole,description:"运行命令")
        let d = t.makeElement(role:kAXStaticTextRole,value:"详细信息")
        let val = t.makeElement(role:kAXStaticTextRole,value:#"{"CommandLine":"A","RequiresNetworkAccess":false}"#)
        t.setChildren(b.card,[h,d,val,b.rejectButton,b.allowButton])
        try checkRetry(t,a.row,b.row)
    }
    func testControlExplicitCompletion() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow(command:"A")
        let w = t.buildFlatWindow(listChildren:[a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        guard case .pending(let before,_,_,_) = m.scan(tr) else {return XCTFail("original missed")}
        t.setChildren(a.wrapper,[])
        t.setValue(a.waitingText,"已运行")
        guard case .clear = m.scan(tr) else {return XCTFail("completion missed")}
        XCTAssertTrue(m.previousRowIsRetired(before,in:tr))
    }
    func testIsolateWrapperOnlyChange() throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow(command:"A")
        let w = t.buildFlatWindow(listChildren:[a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        guard case .pending(let id,let first,_,_) = m.scan(tr) else {return XCTFail("original missed")}
        var nodes = try XCTUnwrap(t.readAttribute(a.card,kAXChildrenAttribute).1 as? [AXUIElement])
        nodes[3] = t.makeElement(role:kAXGroupRole,children:[a.scrollArea])
        t.setChildren(a.card,nodes)
        guard case .pending(let id2,let second,_,_) = m.scan(tr) else {return XCTFail("wrapped missed")}
        XCTAssertEqual(id.requestDigest,id2.requestDigest)
        print("wrapperOnly sameHandles=\(id == id2) equalSecondRead=\(first == second)")
    }
}

final class Round5Tests: XCTestCase {
    private func runFlatCase(status: AXError?, provenCompletion: Bool = false, distinct: Bool = false,
                             oldAuthorization: Bool = false, waitForCooldown: Bool = false) throws {
        let t = MockAXTree(), m = t.makeMatcher()
        let a = t.buildFlatCardRow(command:"A"), b = t.buildFlatCardRow(command:distinct ? "B" : "A")
        let w = t.buildFlatWindow(listChildren:[a.row])
        let tr = try XCTUnwrap(m.transcript(in:w.window))
        let conv = Conversation(window:w.window,title:"Test",sessionID:"one")
        guard case .pending(let prior,_,_,_) = m.scan(tr) else { return XCTFail("missing first card") }
        var gate = AttemptGate()
        gate.record(prior,in:conv)
        var residual = [AXUIElement]()
        if let status {
            let unknown = t.makeElement(role:kAXButtonRole,description:"允许")
            t.set(unknown,attribute:kAXIdentifierAttribute,status:status)
            residual.append(unknown)
        }
        if provenCompletion { residual.append(t.makeElement(role:kAXStaticTextRole,value:"已运行")) }
        if oldAuthorization { residual.append(t.makeElement(role:kAXButtonRole,identifier:"tab_stop_允许",description:"允许")) }
        t.setChildren(a.wrapper,residual)
        t.setChildren(a.row,[a.wrapper])
        let explicit = provenCompletion && status == nil && !oldAuthorization
        if case .clear = m.scan(tr) {
            XCTAssertEqual(m.previousRowIsRetired(prior,in:tr),explicit,"clear path without a new request")
        }
        t.setChildren(w.list,[a.row,b.row])
        if waitForCooldown { Thread.sleep(forTimeInterval:1.55); XCTAssertEqual(gate.cooldownRemaining,0) }
        guard case .pending(let i,let c,_,_) = m.scan(tr),
              case .pending(let j,let d,_,_) = m.scan(tr) else {return XCTFail("missing next card")}
        XCTAssertEqual(i,j)
        XCTAssertEqual(c,d)
        XCTAssertEqual(prior.requestDigest == i.requestDigest,!distinct)
        let retired = m.previousRowIsRetired(prior,before:i,in:tr)
        let mayProceed = explicit || (distinct && status == nil && !oldAuthorization)
        XCTAssertEqual(gate.permits(i,in:conv,previousIsRetired:retired),mayProceed,"pending path")
    }

    func testNoValueAloneCannotProveCompletion() throws {
        try runFlatCase(status:.noValue,waitForCooldown:true)
    }
    func testUnsupportedIDAloneCannotProveCompletion() throws {
        try runFlatCase(status:.attributeUnsupported)
    }
    func testTransientIDErrorBlocksDistinct() throws {
        try runFlatCase(status:.cannotComplete,distinct:true)
    }
    func testControlActiveButtonOverridesCompletion() throws {
        try runFlatCase(status:nil,provenCompletion:true,distinct:true,oldAuthorization:true)
    }
    func testControlExplicitCompletion() throws {
        try runFlatCase(status:nil,provenCompletion:true,distinct:true)
    }
    func testControlEmptySame() throws { try runFlatCase(status:nil) }
    func testControlEmptyDistinct() throws { try runFlatCase(status:nil,distinct:true) }
}

final class TableNativeControlRetirementTests: XCTestCase {
    private struct AllowOnceTableRow {
        let row: AXUIElement
        let message: AXUIElement
        let wrapper: AXUIElement
        let card: AXUIElement
        let allowOnceButton: AXUIElement
        let waitingText: AXUIElement
    }

    private func makeStepListGroup(
        _ tree: MockAXTree,
        entries: [String] = ["检查偏好设置", "SampleTool：List items", "SampleTool · 允许一次"]
    ) -> AXUIElement {
        let items = entries.map { text -> AXUIElement in
            let label = tree.makeElement(role: kAXStaticTextRole, value: text)
            let inner = tree.makeElement(role: kAXGroupRole, children: [label])
            return tree.makeElement(role: kAXGroupRole, children: [inner])
        }
        return tree.makeElement(role: kAXGroupRole, children: items)
    }

    private func makeEmptyTextAreaGroup(_ tree: MockAXTree) -> AXUIElement {
        let area = tree.makeElement(role: kAXTextAreaRole, value: "")
        return tree.makeElement(role: kAXGroupRole, children: [area])
    }

    private func makeTopDisclosureButton(
        _ tree: MockAXTree,
        description: String = "需要输入内容",
        value: String = "已收起",
        identifier: String? = nil
    ) -> AXUIElement {
        tree.makeElement(role: kAXButtonRole, identifier: identifier, value: value, description: description)
    }

    private func makeResponseActionBar(
        _ tree: MockAXTree,
        moreActionsIdentifier: String? = nil,
        moreActionsDescription: String = "More actions",
        copyDescription: String = "Copy response",
        thumbUpIdentifier: String = "thumb-up-unselected"
    ) -> AXUIElement {
        let thumbUp = tree.makeElement(role: kAXButtonRole, identifier: thumbUpIdentifier, description: "Good response")
        let thumbDown = tree.makeElement(role: kAXButtonRole, identifier: "thumb-down-unselected", description: "Bad response")
        let copy = tree.makeElement(role: kAXButtonRole, identifier: "copy-button", description: copyDescription)
        let more = tree.makeElement(role: kAXButtonRole, identifier: moreActionsIdentifier, description: moreActionsDescription)
        return tree.makeElement(role: kAXGroupRole, children: [thumbUp, thumbDown, copy, more])
    }

    private func makeAllowOnceCardWrapper(
        _ tree: MockAXTree,
        service: String = "SampleTool",
        tool: String = "list items"
    ) -> (wrapper: AXUIElement, card: AXUIElement, allowOnceButton: AXUIElement) {
        let heading = tree.makeElement(role: kAXHeadingRole, description: service)
        let prompt = tree.makeElement(role: kAXStaticTextRole, value: "要允许 Gemini 使用“\(tool)”吗？")
        let link = tree.makeElement(role: "AXLink", identifier: "https://example.test/permissions", description: "查看权限")
        let notice = tree.makeElement(
            role: kAXStaticTextRole,
            value: "选择允许 Gemini 在此应用上执行操作，无需再询问。查看权限",
            children: [link]
        )
        let disallow = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_不允许", description: "不允许")
        let allowOnce = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_允许一次", description: "允许一次")
        let alwaysAllow = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_始终允许", description: "始终允许")
        let card = tree.makeElement(
            role: kAXGroupRole,
            description: service,
            children: [heading, prompt, notice, disallow, allowOnce, alwaysAllow]
        )
        let wrapper = tree.makeElement(role: kAXGroupRole, children: [card])
        return (wrapper, card, allowOnce)
    }

    private func buildAllowOnceTableRow(
        _ tree: MockAXTree,
        service: String = "SampleTool",
        tool: String = "list items"
    ) -> AllowOnceTableRow {
        let disclosure = makeTopDisclosureButton(tree, description: "需要输入内容", value: "已收起")
        let steps = makeStepListGroup(tree, entries: ["检查偏好设置", "\(service)：准备调用"])
        let emptyArea = makeEmptyTextAreaGroup(tree)
        let cardParts = makeAllowOnceCardWrapper(tree, service: service, tool: tool)
        let waiting = tree.makeElement(role: kAXStaticTextRole, value: "正在等待输入")
        let message = tree.makeElement(
            role: kAXGroupRole,
            children: [disclosure, steps, emptyArea, cardParts.wrapper, waiting]
        )
        let cell = tree.makeElement(role: kAXCellRole, children: [message])
        let row = tree.makeElement(role: kAXRowRole, children: [cell])
        return AllowOnceTableRow(
            row: row,
            message: message,
            wrapper: cardParts.wrapper,
            card: cardParts.card,
            allowOnceButton: cardParts.allowOnceButton,
            waitingText: waiting
        )
    }

    // MARK: - Positive Cases

    func testTableRetirementSucceedsWithTopDisclosureButtonCollapsedAndExpanded() throws {
        for disclosureState in ["已收起", "已展开"] {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree, tool: "list projects")
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected initial pending card (\(disclosureState))")
            }

            let disclosure = makeTopDisclosureButton(tree, description: "需要输入内容", value: disclosureState)
            let steps = makeStepListGroup(tree, entries: ["检查偏好设置", "SampleTool：List projects", "SampleTool · 允许一次"])
            tree.setChildren(row.message, [disclosure, steps, makeEmptyTextAreaGroup(tree)])

            guard case .clear = matcher.scan(transcript) else {
                return XCTFail("Expected clear after first card disappears (\(disclosureState))")
            }
            XCTAssertTrue(
                matcher.previousRowIsRetired(prior, in: transcript),
                "Expected table retirement with top disclosure state \(disclosureState)"
            )
        }

        // Completed collapsed reply where topNodes[1] is directly the non-empty reply StaticText.
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()
        let row = buildAllowOnceTableRow(tree, tool: "list projects")
        let window = tree.buildTableWindow(listChildren: [row.row])
        let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
        guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
            return XCTFail("Expected initial pending card")
        }
        let disclosure = makeTopDisclosureButton(tree, description: "完成了工具调用。", value: "已收起")
        let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成只读查询。")
        tree.setChildren(row.message, [disclosure, reply])
        guard case .clear = matcher.scan(transcript) else { return XCTFail("Expected clear") }
        XCTAssertTrue(matcher.previousRowIsRetired(prior, in: transcript))
    }

    func testSameTableRowSecondIndependentCardProceedsAfterClearAndGateClear() throws {
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()
        let row = buildAllowOnceTableRow(tree, tool: "list projects")
        let window = tree.buildTableWindow(listChildren: [row.row])
        let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
        let conversation = Conversation(window: window.window, title: "Fixture", sessionID: "sess-1")

        guard case .pending(let firstID, _, _, _) = matcher.scan(transcript) else {
            return XCTFail("Expected first pending card")
        }
        var gate = AttemptGate()
        gate.record(firstID, in: conversation)

        // First card disappears while assistant keeps running in the same AXRow.
        let disclosure = makeTopDisclosureButton(tree, description: "正在运行", value: "已收起")
        let steps = makeStepListGroup(tree, entries: ["SampleTool：List projects", "SampleTool · 允许一次"])
        let emptyArea = makeEmptyTextAreaGroup(tree)
        tree.setChildren(row.message, [disclosure, steps, emptyArea])

        guard case .clear = matcher.scan(transcript) else {
            return XCTFail("Expected clear between consecutive cards in same row")
        }
        XCTAssertTrue(matcher.previousRowIsRetired(firstID, in: transcript))
        gate.clear(in: conversation)

        // Second independent card mounts in the exact same AXRow.
        let secondCard = makeAllowOnceCardWrapper(tree, service: "SampleTool", tool: "list models")
        let secondWaiting = tree.makeElement(role: kAXStaticTextRole, value: "正在等待输入")
        tree.setChildren(row.message, [disclosure, steps, emptyArea, secondCard.wrapper, secondWaiting])

        guard case .pending(let secondID, let secondContent, _, _) = matcher.scan(transcript),
              case .pending(let rereadID, let rereadContent, _, _) = matcher.scan(transcript) else {
            return XCTFail("Expected second pending card in same row")
        }
        XCTAssertEqual(secondID, rereadID)
        XCTAssertEqual(secondContent, rereadContent)
        XCTAssertEqual(secondID.row, firstID.row)
        XCTAssertNil(gate.considerationBlockReason(secondID, in: conversation))
        XCTAssertTrue(gate.permits(secondID, in: conversation, previousIsRetired: true))
    }

    func testCompletedReplyWithTopDisclosureAndBottomMoreActionsAllowsNextTurnRow() throws {
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()
        let firstRow = buildAllowOnceTableRow(tree, tool: "list projects")
        let window = tree.buildTableWindow(listChildren: [firstRow.row])
        let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
        let conversation = Conversation(window: window.window, title: "Fixture", sessionID: "sess-1")

        guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
            return XCTFail("Expected first pending card")
        }
        var gate = AttemptGate()
        gate.record(prior, in: conversation)

        // Turn 1 finishes with top disclosure, step list, final reply text, and bottom 4-button action bar.
        let disclosure = makeTopDisclosureButton(tree, description: "完成了项目列表查询。", value: "已收起")
        let steps = makeStepListGroup(tree, entries: ["SampleTool：List projects", "SampleTool · 允许一次"])
        let reply = tree.makeElement(role: kAXStaticTextRole, value: "已列出可用项目。")
        let actionBar = makeResponseActionBar(tree)
        tree.setChildren(firstRow.message, [disclosure, steps, reply, actionBar])

        // Turn 2 mounts a new AXRow with a new authorization card.
        let nextRow = buildAllowOnceTableRow(tree, tool: "list models")
        let contentColumn = tree.makeElement(role: kAXColumnRole, identifier: "content", children: [])
        tree.setChildren(window.list, [contentColumn, firstRow.row, nextRow.row])

        guard case .pending(let current, _, _, _) = matcher.scan(transcript) else {
            return XCTFail("Expected next-turn pending card")
        }
        let retired = matcher.previousRowIsRetired(prior, before: current, in: transcript)
        XCTAssertTrue(retired)
        XCTAssertTrue(gate.permits(current, in: conversation, previousIsRetired: retired))
    }

    func testTopDisclosureAndBottomMoreActionsEachWorkIndependentlyWithCompletedContent() throws {
        // 1. Top disclosure button only (no bottom action bar).
        do {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree, tool: "list projects")
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected pending card")
            }
            let disclosure = makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起")
            let steps = makeStepListGroup(tree, entries: ["SampleTool · 允许一次"])
            tree.setChildren(row.message, [disclosure, steps])
            XCTAssertTrue(matcher.previousRowIsRetired(prior, in: transcript))
        }

        // 2. Bottom More actions bar only (no top disclosure button).
        do {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree, tool: "list projects")
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected pending card")
            }
            let reply = tree.makeElement(role: kAXStaticTextRole, value: "已返回最终结果。")
            let actionBar = makeResponseActionBar(tree)
            tree.setChildren(row.message, [reply, actionBar])
            XCTAssertTrue(matcher.previousRowIsRetired(prior, in: transcript))
        }
    }

    // MARK: - Negative Cases

    func testSpoofedDisclosureOrMoreActionsOutsideVerifiedStructureAreRejected() throws {
        let cases: [(String, (MockAXTree, AXUIElement) -> Void)] = [
            ("disclosure at non-zero top index", { tree, message in
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成。")
                let spoof = self.makeTopDisclosureButton(tree, description: "步骤详情", value: "已收起")
                tree.setChildren(message, [reply, spoof])
            }),
            ("disclosure nested inside AXGroup", { tree, message in
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成。")
                let spoof = self.makeTopDisclosureButton(tree, description: "步骤详情", value: "已收起")
                let nested = tree.makeElement(role: kAXGroupRole, children: [spoof])
                tree.setChildren(message, [reply, nested])
            }),
            ("standalone More actions button at top level", { tree, message in
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成。")
                let spoof = tree.makeElement(role: kAXButtonRole, description: "More actions")
                tree.setChildren(message, [reply, spoof])
            }),
            ("More actions bar nested inside extra wrapper AXGroup", { tree, message in
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成。")
                let nestedBar = tree.makeElement(role: kAXGroupRole, children: [self.makeResponseActionBar(tree)])
                tree.setChildren(message, [reply, nestedBar])
            }),
            ("More actions bar not at last top-level position", { tree, message in
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成。")
                let actionBar = self.makeResponseActionBar(tree)
                let trailing = tree.makeElement(role: kAXStaticTextRole, value: "后续文本")
                tree.setChildren(message, [reply, actionBar, trailing])
            }),
            ("top disclosure followed by non-step group with button", { tree, message in
                let disclosure = self.makeTopDisclosureButton(tree, description: "步骤详情", value: "已收起")
                let otherButton = tree.makeElement(role: kAXButtonRole, identifier: "other-control", description: "Other")
                let nonStepGroup = tree.makeElement(role: kAXGroupRole, children: [otherButton])
                tree.setChildren(message, [disclosure, nonStepGroup])
            }),
        ]

        for (label, mutate) in cases {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree)
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected pending card for \(label)")
            }
            mutate(tree, row.message)
            XCTAssertFalse(matcher.previousRowIsRetired(prior, in: transcript), "Must reject: \(label)")
        }
    }

    func testToolDisclosureNoIDAuthAndUnknownButtonsAreRejected() throws {
        let badTopButtons: [(String, (MockAXTree) -> AXUIElement)] = [
            ("tool disclosure prompt at topNodes[0]", { tree in
                self.makeTopDisclosureButton(tree, description: "要允许 Gemini 使用“list models”吗？", value: "已收起")
            }),
            ("no-ID zh allow button disguised as disclosure", { tree in
                self.makeTopDisclosureButton(tree, description: "允许一次", value: "已收起")
            }),
            ("no-ID zh shortcut allow button disguised as disclosure", { tree in
                self.makeTopDisclosureButton(tree, description: "允许，键盘快捷键为 Command Return", value: "已收起")
            }),
            ("no-ID en allow button disguised as disclosure", { tree in
                self.makeTopDisclosureButton(tree, description: "Allow once", value: "已收起")
            }),
            ("waiting marker disguised as disclosure", { tree in
                self.makeTopDisclosureButton(tree, description: "正在等待输入", value: "已收起")
            }),
            ("unverified English Collapsed disclosure value", { tree in
                self.makeTopDisclosureButton(tree, description: "Completed steps", value: "Collapsed")
            }),
            ("unknown no-ID button without disclosure value", { tree in
                tree.makeElement(role: kAXButtonRole, description: "查看详情")
            }),
        ]

        for (label, makeButton) in badTopButtons {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree)
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected pending card for \(label)")
            }
            let steps = makeStepListGroup(tree, entries: ["已完成步骤"])
            tree.setChildren(row.message, [makeButton(tree), steps])
            XCTAssertFalse(matcher.previousRowIsRetired(prior, in: transcript), "Must reject: \(label)")
        }
    }

    func testAttributeErrorsBlankIDAndMissingOrVariantActionBarSiblingsAreRejected() throws {
        let cases: [(String, (MockAXTree, AXUIElement) -> Void)] = [
            ("disclosure button with empty string identifier", { tree, message in
                let button = self.makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起", identifier: "")
                tree.setChildren(message, [button, self.makeStepListGroup(tree, entries: ["步骤完成"])])
            }),
            ("disclosure button with whitespace identifier", { tree, message in
                let button = self.makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起", identifier: "   ")
                tree.setChildren(message, [button, self.makeStepListGroup(tree, entries: ["步骤完成"])])
            }),
            ("disclosure button with transient identifier read error", { tree, message in
                let button = self.makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起")
                tree.set(button, attribute: kAXIdentifierAttribute, status: .cannotComplete)
                tree.setChildren(message, [button, self.makeStepListGroup(tree, entries: ["步骤完成"])])
            }),
            ("disclosure button with attributeUnsupported identifier", { tree, message in
                let button = self.makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起")
                tree.set(button, attribute: kAXIdentifierAttribute, status: .attributeUnsupported)
                tree.setChildren(message, [button, self.makeStepListGroup(tree, entries: ["步骤完成"])])
            }),
            ("disclosure button with invalidType identifier", { tree, message in
                let button = self.makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起")
                tree.set(button, attribute: kAXIdentifierAttribute, status: .success, value: NSNumber(value: 1))
                tree.setChildren(message, [button, self.makeStepListGroup(tree, entries: ["步骤完成"])])
            }),
            ("More actions with empty string identifier", { tree, message in
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成回复。")
                let bar = self.makeResponseActionBar(tree, moreActionsIdentifier: "")
                tree.setChildren(message, [reply, bar])
            }),
            ("More actions with transient identifier read error", { tree, message in
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成回复。")
                let thumbUp = tree.makeElement(role: kAXButtonRole, identifier: "thumb-up-unselected", description: "Good response")
                let thumbDown = tree.makeElement(role: kAXButtonRole, identifier: "thumb-down-unselected", description: "Bad response")
                let copy = tree.makeElement(role: kAXButtonRole, identifier: "copy-button", description: "Copy response")
                let more = tree.makeElement(role: kAXButtonRole, description: "More actions")
                tree.set(more, attribute: kAXIdentifierAttribute, status: .cannotComplete)
                let bar = tree.makeElement(role: kAXGroupRole, children: [thumbUp, thumbDown, copy, more])
                tree.setChildren(message, [reply, bar])
            }),
            ("action bar missing copy-button sibling", { tree, message in
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成回复。")
                let thumbUp = tree.makeElement(role: kAXButtonRole, identifier: "thumb-up-unselected", description: "Good response")
                let thumbDown = tree.makeElement(role: kAXButtonRole, identifier: "thumb-down-unselected", description: "Bad response")
                let more = tree.makeElement(role: kAXButtonRole, description: "More actions")
                let bar = tree.makeElement(role: kAXGroupRole, children: [thumbUp, thumbDown, more])
                tree.setChildren(message, [reply, bar])
            }),
            ("action bar siblings out of order", { tree, message in
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成回复。")
                let thumbDown = tree.makeElement(role: kAXButtonRole, identifier: "thumb-down-unselected", description: "Bad response")
                let thumbUp = tree.makeElement(role: kAXButtonRole, identifier: "thumb-up-unselected", description: "Good response")
                let copy = tree.makeElement(role: kAXButtonRole, identifier: "copy-button", description: "Copy response")
                let more = tree.makeElement(role: kAXButtonRole, description: "More actions")
                let bar = tree.makeElement(role: kAXGroupRole, children: [thumbDown, thumbUp, copy, more])
                tree.setChildren(message, [reply, bar])
            }),
            ("unverified Chinese action bar variant", { tree, message in
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成回复。")
                let bar = self.makeResponseActionBar(tree, moreActionsDescription: "更多操作", copyDescription: "复制回复")
                tree.setChildren(message, [reply, bar])
            }),
            ("unverified thumb-up-selected action bar variant", { tree, message in
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成回复。")
                let bar = self.makeResponseActionBar(tree, thumbUpIdentifier: "thumb-up-selected")
                tree.setChildren(message, [reply, bar])
            }),
            ("disclosure button with transient description read error", { tree, message in
                let button = self.makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起")
                tree.set(button, attribute: kAXDescriptionAttribute, status: .cannotComplete)
                tree.setChildren(message, [button, self.makeStepListGroup(tree, entries: ["步骤完成"])])
            }),
            ("disclosure button with transient value read error", { tree, message in
                let button = self.makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起")
                tree.set(button, attribute: kAXValueAttribute, status: .cannotComplete)
                tree.setChildren(message, [button, self.makeStepListGroup(tree, entries: ["步骤完成"])])
            }),
            ("unverified 5-button action bar with Regenerate", { tree, message in
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成回复。")
                let thumbUp = tree.makeElement(role: kAXButtonRole, identifier: "thumb-up-unselected", description: "Good response")
                let thumbDown = tree.makeElement(role: kAXButtonRole, identifier: "thumb-down-unselected", description: "Bad response")
                let regenerate = tree.makeElement(role: kAXButtonRole, description: "Regenerate")
                let copy = tree.makeElement(role: kAXButtonRole, identifier: "copy-button", description: "Copy response")
                let more = tree.makeElement(role: kAXButtonRole, description: "More actions")
                let bar = tree.makeElement(role: kAXGroupRole, children: [thumbUp, thumbDown, regenerate, copy, more])
                tree.setChildren(message, [reply, bar])
            }),
        ]

        for (label, mutate) in cases {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree)
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected pending card for \(label)")
            }
            mutate(tree, row.message)
            XCTAssertFalse(matcher.previousRowIsRetired(prior, in: transcript), "Must reject: \(label)")
        }
    }

    func testResidualCardButtonWaitingMarkerOrAuthButtonOverridesNativeControls() throws {
        let cases: [(String, (MockAXTree, AllowOnceTableRow) -> [AXUIElement])] = [
            ("previous.card still mounted", { tree, row in
                [
                    self.makeTopDisclosureButton(tree, description: "已完成", value: "已收起"),
                    self.makeStepListGroup(tree, entries: ["步骤完成"]),
                    row.card,
                    self.makeResponseActionBar(tree),
                ]
            }),
            ("previous.button still mounted", { tree, row in
                [
                    self.makeTopDisclosureButton(tree, description: "已完成", value: "已收起"),
                    self.makeStepListGroup(tree, entries: ["步骤完成"]),
                    row.allowOnceButton,
                    self.makeResponseActionBar(tree),
                ]
            }),
            ("waiting marker still present", { tree, _ in
                [
                    self.makeTopDisclosureButton(tree, description: "已完成", value: "已收起"),
                    self.makeStepListGroup(tree, entries: ["步骤完成"]),
                    tree.makeElement(role: kAXStaticTextRole, value: "正在等待输入"),
                    self.makeResponseActionBar(tree),
                ]
            }),
            ("residual authorization button still present", { tree, _ in
                let residualAuth = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_允许一次", description: "允许一次")
                let holder = tree.makeElement(role: kAXGroupRole, children: [residualAuth])
                return [
                    self.makeTopDisclosureButton(tree, description: "已完成", value: "已收起"),
                    self.makeStepListGroup(tree, entries: ["步骤完成"]),
                    holder,
                    self.makeResponseActionBar(tree),
                ]
            }),
        ]

        for (label, buildChildren) in cases {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree)
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected pending card for \(label)")
            }
            tree.setChildren(row.message, buildChildren(tree, row))
            XCTAssertFalse(matcher.previousRowIsRetired(prior, in: transcript), "Must block when \(label)")
        }
    }

    func testExemptNativeControlsAloneWithoutCompletedContentFailClosed() throws {
        let cases: [(String, (MockAXTree) -> [AXUIElement])] = [
            ("top disclosure alone", { tree in
                [self.makeTopDisclosureButton(tree, description: "已完成", value: "已收起")]
            }),
            ("top disclosure with empty group", { tree in
                [
                    self.makeTopDisclosureButton(tree, description: "已完成", value: "已收起"),
                    tree.makeElement(role: kAXGroupRole, children: []),
                ]
            }),
            ("top disclosure with whitespace-only step text", { tree in
                [
                    self.makeTopDisclosureButton(tree, description: "已完成", value: "已收起"),
                    self.makeStepListGroup(tree, entries: ["   "]),
                ]
            }),
            ("bottom action bar alone", { tree in
                [self.makeResponseActionBar(tree)]
            }),
            ("empty static text plus bottom action bar", { tree in
                [
                    tree.makeElement(role: kAXStaticTextRole, value: ""),
                    self.makeResponseActionBar(tree),
                ]
            }),
            ("top disclosure plus empty text area plus bottom action bar", { tree in
                [
                    self.makeTopDisclosureButton(tree, description: "已完成", value: "已收起"),
                    self.makeEmptyTextAreaGroup(tree),
                    self.makeResponseActionBar(tree),
                ]
            }),
        ]

        for (label, buildChildren) in cases {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree)
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected pending card for \(label)")
            }
            tree.setChildren(row.message, buildChildren(tree))
            XCTAssertFalse(matcher.previousRowIsRetired(prior, in: transcript), "Must reject without completed content: \(label)")
        }
    }

    func testSameTableRowSecondCardWithoutReliableRetirementRemainsBlockedByGate() throws {
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()
        let row = buildAllowOnceTableRow(tree, tool: "list projects")
        let window = tree.buildTableWindow(listChildren: [row.row])
        let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
        let conversation = Conversation(window: window.window, title: "Fixture", sessionID: "sess-1")

        guard case .pending(let firstID, _, _, _) = matcher.scan(transcript) else {
            return XCTFail("Expected first pending card")
        }
        var gate = AttemptGate()
        gate.record(firstID, in: conversation)

        // Mount a second distinct card directly in the same AXRow without clearing the unresolved attempt.
        let disclosure = makeTopDisclosureButton(tree, description: "需要输入内容", value: "已收起")
        let steps = makeStepListGroup(tree, entries: ["SampleTool · 允许一次"])
        let secondCard = makeAllowOnceCardWrapper(tree, service: "SampleTool", tool: "list models")
        let secondWaiting = tree.makeElement(role: kAXStaticTextRole, value: "正在等待输入")
        tree.setChildren(row.message, [disclosure, steps, secondCard.wrapper, secondWaiting])

        guard case .pending(let secondID, _, _, _) = matcher.scan(transcript) else {
            return XCTFail("Expected second pending card")
        }
        XCTAssertEqual(secondID.row, firstID.row)
        XCTAssertEqual(gate.considerationBlockReason(secondID, in: conversation), .sameRowRedraw)
        XCTAssertFalse(gate.permits(secondID, in: conversation, previousIsRetired: false))
    }

    func testFlatLayoutDoesNotExemptTableNativeControls() throws {
        // 1. Flat layout with top disclosure button + step group must still fail closed.
        do {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = tree.buildFlatCardRow(command: "echo first")
            let window = tree.buildFlatWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            XCTAssertEqual(transcript.layout, .flat)
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected pending card in flat layout")
            }
            let disclosure = makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起")
            let steps = makeStepListGroup(tree, entries: ["已完成"])
            tree.setChildren(row.row, [disclosure, steps])
            XCTAssertFalse(matcher.previousRowIsRetired(prior, in: transcript))
        }

        // 2. Flat layout with reply text + bottom 4-button action bar must still fail closed.
        do {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = tree.buildFlatCardRow(command: "echo first")
            let window = tree.buildFlatWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            XCTAssertEqual(transcript.layout, .flat)
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected pending card in flat layout")
            }
            let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成。")
            let actionBar = makeResponseActionBar(tree)
            tree.setChildren(row.row, [reply, actionBar])
            XCTAssertFalse(matcher.previousRowIsRetired(prior, in: transcript))
        }
    }

    // MARK: - First-Review Audit Regression Cases (Stateful Reads, StaticText Descendants & Prompt Suffixes)

    func testStatefulTopButtonIdentifierErrorCannotBeMaskedBySecondRead() throws {
        let tree = MockAXTree()
        let matcher = tree.makeMatcher()
        let row = buildAllowOnceTableRow(tree, tool: "list projects")
        let window = tree.buildTableWindow(listChildren: [row.row])
        let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
        guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
            return XCTFail("Expected initial pending card")
        }

        let topButton = makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起")
        tree.setSequence(topButton, attribute: kAXIdentifierAttribute, responses: [
            (.cannotComplete, nil),
            (.success, "other-control" as CFString),
        ])
        let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成只读查询。")
        tree.setChildren(row.message, [topButton, reply])

        XCTAssertFalse(
            matcher.previousRowIsRetired(prior, in: transcript),
            "Transient identifier error on first read of top button must fail closed without a second read masking it"
        )
    }

    func testStatefulTrailingActionBarChildrenErrorCannotBeMaskedBySecondRead() throws {
        // 1. Action bar AXChildren fails transiently on read 1, then returns empty array on read 2 -> must fail closed.
        do {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree, tool: "list projects")
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected initial pending card")
            }

            let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成回复。")
            let actionBar = makeResponseActionBar(tree)
            tree.setSequence(actionBar, attribute: kAXChildrenAttribute, responses: [
                (.cannotComplete, nil),
                (.success, [] as CFArray),
            ])
            tree.setChildren(row.message, [reply, actionBar])

            XCTAssertFalse(
                matcher.previousRowIsRetired(prior, in: transcript),
                "Transient children error on first read of trailing action bar must fail closed without a second read masking it"
            )
        }

        // 2. Stateful child identifier error inside 4-button action bar must also fail closed on first read.
        do {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree, tool: "list projects")
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected initial pending card")
            }

            let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成回复。")
            let thumbUp = tree.makeElement(role: kAXButtonRole, identifier: "thumb-up-unselected", description: "Good response")
            let thumbDown = tree.makeElement(role: kAXButtonRole, identifier: "thumb-down-unselected", description: "Bad response")
            let copy = tree.makeElement(role: kAXButtonRole, identifier: "copy-button", description: "Copy response")
            let more = tree.makeElement(role: kAXButtonRole, description: "More actions")
            tree.setSequence(thumbUp, attribute: kAXIdentifierAttribute, responses: [
                (.cannotComplete, nil),
                (.success, "thumb-up-unselected" as CFString),
            ])
            let actionBar = tree.makeElement(role: kAXGroupRole, children: [thumbUp, thumbDown, copy, more])
            tree.setChildren(row.message, [reply, actionBar])

            XCTAssertFalse(matcher.previousRowIsRetired(prior, in: transcript))
        }

        // 3. Control: a normal non-action-bar trailing AXGroup (e.g. summary text group) still retires cleanly.
        do {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree, tool: "list projects")
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected initial pending card")
            }

            let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成回复。")
            let trailingGroup = tree.makeElement(
                role: kAXGroupRole,
                children: [tree.makeElement(role: kAXStaticTextRole, value: "补充说明")]
            )
            tree.setChildren(row.message, [reply, trailingGroup])

            XCTAssertTrue(matcher.previousRowIsRetired(prior, in: transcript))
        }
    }

    func testResidualAuthControlsInsideStaticTextDescendantsAreBlockedWhileRealAXLinksPass() throws {
        // 1. Top disclosure followed by non-empty StaticText containing prior.button as child -> must block.
        do {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree, tool: "list projects")
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected initial pending card")
            }

            let disclosure = makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起")
            let poisonedReply = tree.makeElement(
                role: kAXStaticTextRole,
                value: "已完成只读查询。",
                children: [prior.button]
            )
            tree.setChildren(row.message, [disclosure, poisonedReply])

            XCTAssertFalse(
                matcher.previousRowIsRetired(prior, in: transcript),
                "StaticText containing prior.button as a descendant must block retirement"
            )
        }

        // 2. Step-list StaticText containing prior.button, or nested AXLink -> prior.button, or waiting/auth child -> must block.
        let poisonedSubtrees: [(String, (MockAXTree, CardIdentity) -> [AXUIElement])] = [
            ("step-list StaticText with prior.button child", { tree, prior in
                let disclosure = self.makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起")
                let stepLabel = tree.makeElement(role: kAXStaticTextRole, value: "SampleTool · 允许一次", children: [prior.button])
                let inner = tree.makeElement(role: kAXGroupRole, children: [stepLabel])
                let stepGroup = tree.makeElement(role: kAXGroupRole, children: [inner])
                return [disclosure, stepGroup]
            }),
            ("reply StaticText -> AXLink -> prior.button", { tree, prior in
                let disclosure = self.makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起")
                let poisonedLink = tree.makeElement(role: "AXLink", description: "查看详情", children: [prior.button])
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成，查看详情", children: [poisonedLink])
                return [disclosure, reply]
            }),
            ("reply StaticText with residual auth button child (no top disclosure)", { tree, _ in
                let authBtn = tree.makeElement(role: kAXButtonRole, identifier: "tab_stop_允许一次", description: "允许一次")
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成回复。", children: [authBtn])
                return [reply, self.makeResponseActionBar(tree)]
            }),
            ("reply StaticText with waiting marker child", { tree, _ in
                let waiting = tree.makeElement(role: kAXStaticTextRole, value: "正在等待输入")
                let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成回复。", children: [waiting])
                return [self.makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起"), reply]
            }),
        ]

        for (label, buildChildren) in poisonedSubtrees {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree, tool: "list projects")
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected initial pending card for \(label)")
            }
            tree.setChildren(row.message, buildChildren(tree, prior))
            XCTAssertFalse(matcher.previousRowIsRetired(prior, in: transcript), "Must block: \(label)")
        }

        // 3. Positive control: real AXStaticText containing a genuine leaf AXLink still retires cleanly.
        do {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree, tool: "list projects")
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected initial pending card")
            }

            let disclosure = makeTopDisclosureButton(tree, description: "已完成步骤", value: "已收起")
            let realLink = tree.makeElement(
                role: "AXLink",
                identifier: "https://example.test/doc",
                description: "查看文档"
            )
            let replyWithLink = tree.makeElement(
                role: kAXStaticTextRole,
                value: "已完成查询，详见查看文档。",
                children: [realLink]
            )
            let actionBar = makeResponseActionBar(tree)
            tree.setChildren(row.message, [disclosure, replyWithLink, actionBar])

            XCTAssertTrue(
                matcher.previousRowIsRetired(prior, in: transcript),
                "Real AXStaticText with leaf AXLink child must remain allowed"
            )
        }
    }

    func testSuffixedAndPunctuationVariantAuthorizationPromptsAreRejectedDuringRetirement() throws {
        let disallowedDescriptions = [
            "要允许 Gemini 使用“list models”吗？, details",
            "要允许 Gemini 使用“list models”吗？，详细信息",
            "要允许 Gemini 使用\"list models\"吗?, details",
            "要允许 Gemini 使用 list models 吗?",
            "要运行“Issue Write”吗？, details",
            "允许 Gemini 运行此命令吗？",
            "允许运行此命令吗？, details",
            "是否允许 Gemini 使用 gflow？",
            "Allow Gemini to run Issue Write on your machine?, details",
            "Allow Gemini to use list models?",
            "Allow tool execution?, details",
            "允许一次 (⌘↩)",
            "Allow once · details",
        ]

        for description in disallowedDescriptions {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree, tool: "list projects")
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected initial pending card for \(description)")
            }

            let topButton = makeTopDisclosureButton(tree, description: description, value: "已收起")
            let reply = tree.makeElement(role: kAXStaticTextRole, value: "已完成。")
            tree.setChildren(row.message, [topButton, reply])

            XCTAssertFalse(
                matcher.previousRowIsRetired(prior, in: transcript),
                "Must reject authorization prompt/label description: \(description)"
            )
        }

        // Confirm normal authorization card tool disclosure matcher was NOT loosened.
        XCTAssertFalse(CardMatcher.isZhToolDisclosurePrompt("要允许 Gemini 使用“list models”吗？, details"))
        XCTAssertTrue(CardMatcher.isZhToolDisclosurePrompt("要允许 Gemini 使用“list models”吗？"))
    }

    // MARK: - Second-Review Audit Regression Cases (Flat Isolation & TextArea/TextField Descendants)

    func testFlatLayoutEmptyStaticTextAndHeadingChildrenDoNotCreateCompletionEvidence() throws {
        // Case A: flat row replaced by empty AXStaticText whose child is non-empty AXStaticText("Details").
        do {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = tree.buildFlatCardRow(command: "echo flat-a")
            let window = tree.buildFlatWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            XCTAssertEqual(transcript.layout, .flat)
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected initial flat pending card (Case A)")
            }

            let childDetail = tree.makeElement(role: kAXStaticTextRole, value: "Details")
            let emptyText = tree.makeElement(role: kAXStaticTextRole, value: "", children: [childDetail])
            tree.setChildren(row.row, [emptyText])

            guard case .clear = matcher.scan(transcript) else {
                return XCTFail("Expected .clear for flat Case A")
            }
            XCTAssertFalse(
                matcher.previousRowIsRetired(prior, in: transcript),
                "Flat retirement must not treat children of empty AXStaticText as completion evidence"
            )
        }

        // Case B: flat row replaced by empty AXHeading whose child is non-empty AXStaticText("Details").
        do {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = tree.buildFlatCardRow(command: "echo flat-b")
            let window = tree.buildFlatWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            XCTAssertEqual(transcript.layout, .flat)
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected initial flat pending card (Case B)")
            }

            let childDetail = tree.makeElement(role: kAXStaticTextRole, value: "Details")
            let emptyHeading = tree.makeElement(role: kAXHeadingRole, description: "", children: [childDetail])
            tree.setChildren(row.row, [emptyHeading])

            guard case .clear = matcher.scan(transcript) else {
                return XCTFail("Expected .clear for flat Case B")
            }
            XCTAssertFalse(
                matcher.previousRowIsRetired(prior, in: transcript),
                "Flat retirement must not treat children of empty AXHeading as completion evidence"
            )
        }
    }

    func testTableTextAreaAndTextFieldDescendantsBlockResidualAuthButtonAndPreserveMarkdownAttachment() throws {
        // 1. Exact second-review repros: AXTextArea and AXTextField containing prior.button must block.
        for textRole in [kAXTextAreaRole, kAXTextFieldRole] {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree, tool: "list projects")
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected initial table pending card (\(textRole))")
            }

            let disclosure = makeTopDisclosureButton(tree, description: "正在运行", value: "已收起")
            let steps = makeStepListGroup(tree, entries: ["SampleTool：List projects", "SampleTool · 允许一次"])
            let poisonedTextControl = tree.makeElement(role: textRole, value: "", children: [prior.button])
            let trailingGroup = tree.makeElement(role: kAXGroupRole, children: [poisonedTextControl])
            tree.setChildren(row.message, [disclosure, steps, trailingGroup])

            guard case .clear = matcher.scan(transcript) else {
                return XCTFail("Expected .clear (\(textRole))")
            }
            XCTAssertFalse(
                matcher.previousRowIsRetired(prior, in: transcript),
                "\(textRole) containing prior.button as descendant must block table retirement"
            )
        }

        // 2. Additional table negative checks: attachment alone cannot prove completion;
        //    poisoned attachment, non-attachment AXUnknown, and read error must block.
        let negativeCases: [(String, (MockAXTree, CardIdentity) -> [AXUIElement])] = [
            ("empty AXTextArea with AXTextAttachment alone provides no completion evidence", { tree, _ in
                let attachment = tree.makeElement(role: kAXUnknownRole, subrole: "AXTextAttachment")
                let area = tree.makeElement(role: kAXTextAreaRole, value: "", children: [attachment])
                return [tree.makeElement(role: kAXGroupRole, children: [area])]
            }),
            ("object-replacement AXTextArea with AXTextAttachment alone provides no completion evidence", { tree, _ in
                let attachment = tree.makeElement(role: kAXUnknownRole, subrole: "AXTextAttachment")
                let area = tree.makeElement(role: kAXTextAreaRole, value: "\u{FFFC}", children: [attachment])
                return [tree.makeElement(role: kAXGroupRole, children: [area])]
            }),
            ("AXTextArea -> AXTextAttachment -> prior.button", { tree, prior in
                let poisonedAttachment = tree.makeElement(
                    role: kAXUnknownRole,
                    subrole: "AXTextAttachment",
                    children: [prior.button]
                )
                let area = tree.makeElement(role: kAXTextAreaRole, value: "", children: [poisonedAttachment])
                return [
                    self.makeTopDisclosureButton(tree, description: "已完成", value: "已收起"),
                    self.makeStepListGroup(tree, entries: ["步骤完成"]),
                    tree.makeElement(role: kAXGroupRole, children: [area]),
                ]
            }),
            ("AXTextArea -> AXUnknown without AXTextAttachment subrole", { tree, _ in
                let unknown = tree.makeElement(role: kAXUnknownRole)
                let area = tree.makeElement(role: kAXTextAreaRole, value: "", children: [unknown])
                return [
                    self.makeTopDisclosureButton(tree, description: "已完成", value: "已收起"),
                    self.makeStepListGroup(tree, entries: ["步骤完成"]),
                    tree.makeElement(role: kAXGroupRole, children: [area]),
                ]
            }),
            ("AXTextArea children read error fails closed", { tree, _ in
                let area = tree.makeElement(role: kAXTextAreaRole, value: "")
                tree.setSequence(area, attribute: kAXChildrenAttribute, responses: [
                    (.cannotComplete, nil),
                    (.success, [] as CFArray),
                ])
                return [
                    self.makeTopDisclosureButton(tree, description: "已完成", value: "已收起"),
                    self.makeStepListGroup(tree, entries: ["步骤完成"]),
                    tree.makeElement(role: kAXGroupRole, children: [area]),
                ]
            }),
        ]

        for (label, buildChildren) in negativeCases {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree, tool: "list projects")
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected pending card for \(label)")
            }
            tree.setChildren(row.message, buildChildren(tree, prior))
            guard case .clear = matcher.scan(transcript) else {
                return XCTFail("Expected .clear for \(label)")
            }
            XCTAssertFalse(matcher.previousRowIsRetired(prior, in: transcript), "Must block: \(label)")
        }

        // 3. Positive control: real Markdown table attachment AXTextArea -> AXUnknown(AXSubrole="AXTextAttachment")
        //    alongside completed reply content retires cleanly.
        do {
            let tree = MockAXTree()
            let matcher = tree.makeMatcher()
            let row = buildAllowOnceTableRow(tree, tool: "list projects")
            let window = tree.buildTableWindow(listChildren: [row.row])
            let transcript = try XCTUnwrap(matcher.transcript(in: window.window))
            guard case .pending(let prior, _, _, _) = matcher.scan(transcript) else {
                return XCTFail("Expected initial table pending card")
            }

            let disclosure = makeTopDisclosureButton(tree, description: "已完成表格输出。", value: "已收起")
            let steps = makeStepListGroup(tree, entries: ["SampleTool：List projects", "SampleTool · 允许一次"])
            let introArea = tree.makeElement(role: kAXTextAreaRole, value: "查询结果汇总如下：")
            let attachment = tree.makeElement(role: kAXUnknownRole, subrole: "AXTextAttachment")
            let attachmentArea = tree.makeElement(role: kAXTextAreaRole, value: "\u{FFFC}", children: [attachment])
            let markdownGroup = tree.makeElement(role: kAXGroupRole, children: [introArea, attachmentArea])
            let actionBar = makeResponseActionBar(tree)
            tree.setChildren(row.message, [disclosure, steps, markdownGroup, actionBar])

            guard case .clear = matcher.scan(transcript) else {
                return XCTFail("Expected .clear for Markdown table attachment reply")
            }
            XCTAssertTrue(
                matcher.previousRowIsRetired(prior, in: transcript),
                "Real AXTextArea -> AXUnknown(AXTextAttachment) Markdown table reply must remain compatible"
            )
        }
    }
}

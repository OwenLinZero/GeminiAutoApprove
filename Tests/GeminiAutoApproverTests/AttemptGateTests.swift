import ApplicationServices
import XCTest
@testable import GeminiAutoApprover

final class AttemptGateTests: XCTestCase {
    private let conversation = Conversation(window: AXUIElementCreateApplication(60_000), title: "Task")

    private func card(_ row: pid_t, _ container: pid_t, _ button: pid_t) -> CardIdentity {
        CardIdentity(row: AXUIElementCreateApplication(row), card: AXUIElementCreateApplication(container),
                     button: AXUIElementCreateApplication(button))
    }

    func testRedrawDuringSidebarLossMustRemainBlocked() {
        var gate = AttemptGate()
        let known = Conversation(window: conversation.window, title: conversation.title, sessionID: "A")
        gate.record(card(60_001, 60_002, 60_003), in: known)
        let redraw = card(60_001, 60_010, 60_011)
        XCTAssertFalse(gate.canConsider(redraw, in: known))
        XCTAssertFalse(gate.permits(redraw, in: conversation, previousIsRetired: false))
    }

    func testHistoryRotationDoesNotUnlockUnresolvedRowInSameSession() {
        var gate = AttemptGate()
        let first = card(60_001, 60_002, 60_003)
        gate.record(first, in: conversation)
        let other = Conversation(window: conversation.window, title: "Other")
        for i in 0..<AttemptGate.historyLimit {
            let base = pid_t(61_000 + i * 3)
            gate.record(card(base, base + 1, base + 2), in: other)
            gate.clear(in: other)
        }
        XCTAssertEqual(gate.unresolvedCount, 1)
        XCTAssertEqual(gate.considerationBlockReason(first, in: conversation), .sameRowRedraw)
    }

    func testSecondCardRequiresEvidenceEarlierMessageIsNoLongerWaiting() {
        var gate = AttemptGate()
        let first = card(60_001, 60_002, 60_003)
        let second = card(60_004, 60_005, 60_006)
        XCTAssertTrue(gate.permits(first, in: conversation, previousIsRetired: false))
        gate.record(first, in: conversation)

        XCTAssertEqual(gate.previous(in: conversation), first)
        XCTAssertTrue(gate.canConsider(second, in: conversation))
        XCTAssertFalse(gate.permits(second, in: conversation, previousIsRetired: false))
        XCTAssertTrue(gate.permits(second, in: conversation, previousIsRetired: true))

        gate.record(second, in: conversation)
        XCTAssertEqual(gate.previous(in: conversation), second)
        XCTAssertFalse(gate.permits(first, in: conversation, previousIsRetired: true))
        XCTAssertFalse(gate.permits(second, in: conversation, previousIsRetired: true))
    }

    func testRedrawnCardInUnresolvedRowRemainsBlocked() {
        var gate = AttemptGate()
        let first = card(60_001, 60_002, 60_003)
        let redraw = card(60_001, 60_010, 60_011)
        gate.record(first, in: conversation)
        XCTAssertFalse(gate.canConsider(redraw, in: conversation))
        XCTAssertFalse(gate.permits(redraw, in: conversation, previousIsRetired: true))
    }

    func testClearAllowsNextOccurrenceAndStillRejectsSameCard() {
        var gate = AttemptGate()
        let first = card(60_001, 60_002, 60_003)
        let later = card(60_001, 60_010, 60_011)
        gate.record(first, in: conversation)
        gate.clear(in: conversation)
        XCTAssertNil(gate.previous(in: conversation))
        XCTAssertFalse(gate.permits(first, in: conversation, previousIsRetired: true))
        XCTAssertTrue(gate.permits(later, in: conversation, previousIsRetired: false))
    }

    func testRetryBudgetStopsAtLimitAndResets() {
        var budget = RetryBudget()
        XCTAssertEqual(budget.nextDelay(), 0.3)
        XCTAssertEqual(budget.nextDelay(), 0.6)
        XCTAssertEqual(budget.nextDelay(), 1.2)
        XCTAssertNil(budget.nextDelay())
        budget.reset()
        XCTAssertEqual(budget.nextDelay(), 0.3)
    }

    func testUnresolvedCapacityBlocksNewConversationsWithoutEvictingActiveOnes() {
        var gate = AttemptGate()
        var activeWindows = Set<AXUIElement>()
        for index in 0..<AttemptGate.historyLimit {
            let pid = pid_t(70_000 + index)
            let window = AXUIElementCreateApplication(pid)
            activeWindows.insert(window)
            let conv = Conversation(window: window, title: "Task \(index)")
            let entry = card(pid, pid + 1000, pid + 2000)
            XCTAssertNil(gate.considerationBlockReason(entry, in: conv))
            gate.record(entry, in: conv)
        }
        XCTAssertTrue(gate.isAtCapacity)

        let overflowWindow = AXUIElementCreateApplication(79_999)
        let overflowConv = Conversation(window: overflowWindow, title: "Overflow")
        let overflowCard = card(79_001, 79_002, 79_003)
        XCTAssertEqual(gate.considerationBlockReason(overflowCard, in: overflowConv), .capacityReached)
        XCTAssertFalse(gate.canConsider(overflowCard, in: overflowConv))

        let firstWindow = AXUIElementCreateApplication(70_000)
        let firstConv = Conversation(window: firstWindow, title: "Task 0")
        XCTAssertNotNil(gate.previous(in: firstConv))

        activeWindows.remove(firstWindow)
        let pruned = gate.pruneUnresolved(keepingWindows: activeWindows)
        XCTAssertEqual(pruned, 1)
        XCTAssertNil(gate.previous(in: firstConv))
        XCTAssertNil(gate.considerationBlockReason(overflowCard, in: overflowConv))
    }

    func testSessionIDDeduplicatesAcrossTitleRenameAndSeparatesSameTitle() {
        var gate = AttemptGate()
        let window = AXUIElementCreateApplication(80_000)
        let initial = Conversation(window: window, title: "新对话", sessionID: "sidebar.conversation.c_aaaa1111")
        let renamed = Conversation(window: window, title: "自动生成的新标题", sessionID: "sidebar.conversation.c_aaaa1111")
        let siblingSameTitle = Conversation(window: window, title: "自动生成的新标题", sessionID: "sidebar.conversation.c_bbbb2222")

        XCTAssertEqual(initial, renamed)
        XCTAssertEqual(initial.hashValue, renamed.hashValue)
        XCTAssertNotEqual(renamed, siblingSameTitle)

        let firstCard = card(80_001, 80_002, 80_003)
        let siblingCard = card(80_011, 80_012, 80_013)
        gate.record(firstCard, in: initial)

        XCTAssertEqual(gate.previous(in: renamed), firstCard)
        XCTAssertNil(gate.previous(in: siblingSameTitle))
        XCTAssertTrue(gate.permits(siblingCard, in: siblingSameTitle, previousIsRetired: false))
    }

    func testNilSessionIDFallsBackToWindowAndTitle() {
        var gate = AttemptGate()
        let window = AXUIElementCreateApplication(81_000)
        let convA = Conversation(window: window, title: "Same Title", sessionID: nil)
        let convASame = Conversation(window: window, title: "Same Title")
        let convB = Conversation(window: window, title: "Different Title", sessionID: nil)
        let convWithID = Conversation(window: window, title: "Same Title", sessionID: "sidebar.conversation.c_cccc3333")

        XCTAssertEqual(convA, convASame)
        XCTAssertNotEqual(convA, convB)
        XCTAssertNotEqual(convA, convWithID)

        let entry = card(81_001, 81_002, 81_003)
        gate.record(entry, in: convA)
        XCTAssertEqual(gate.previous(in: convASame), entry)
        XCTAssertNil(gate.previous(in: convB))
        XCTAssertNil(gate.previous(in: convWithID))
    }

    func testRestoredSessionIDBlocksSharedCardOrButtonOnlyInSameWindow() {
        var gate = AttemptGate()
        gate.record(card(60_001, 60_002, 60_003), in: conversation)
        let restored = Conversation(window: conversation.window, title: "Renamed", sessionID: "A")
        let other = Conversation(window: AXUIElementCreateApplication(60_100), title: "Renamed", sessionID: "A")
        for redraw in [card(60_010, 60_002, 60_011), card(60_010, 60_012, 60_003)] {
            XCTAssertEqual(gate.considerationBlockReason(redraw, in: restored), .sameRowRedraw)
            XCTAssertNil(gate.considerationBlockReason(redraw, in: other))
        }
    }
}

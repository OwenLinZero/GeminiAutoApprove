import ApplicationServices
import XCTest
@testable import GeminiAutoApprover

final class AttemptGateTests: XCTestCase {
    private let conversation = Conversation(window: AXUIElementCreateApplication(60_000), title: "Task")

    private func card(_ row: pid_t, _ container: pid_t, _ button: pid_t) -> CardIdentity {
        CardIdentity(row: AXUIElementCreateApplication(row), card: AXUIElementCreateApplication(container),
                     button: AXUIElementCreateApplication(button))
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
}

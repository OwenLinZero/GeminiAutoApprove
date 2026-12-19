import XCTest
@testable import GeminiAutoApprover

final class UnattendedTests: XCTestCase {
    private let background = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 0 })

    private func tick(_ scheduler: inout ConversationScheduler, selected: String?,
                      candidates: [String] = []) -> SchedulerAction {
        scheduler.tick(selectedID: selected, backgroundCandidateIDs: candidates,
                       hasActiveCardInCurrentSession: false, dryRun: false, idleGate: background)
    }

    func testLastReturnMustLeaveAWakeupForFutureBackgroundWork() {
        var now = ContinuousClock.now
        var scheduler = ConversationScheduler(now: { now })
        _ = tick(&scheduler, selected: "A", candidates: ["B"])
        _ = tick(&scheduler, selected: "B")
        _ = scheduler.markTargetApprovalTriggered()
        _ = scheduler.finishTargetAttempt(.succeeded)
        let landing = tick(&scheduler, selected: "A")
        now += .seconds(5)
        XCTAssertEqual(landing, .logAndScheduleCheck("已切回原会话", after: 0.5))
        XCTAssertTrue(GeminiMonitor.shouldRunBackgroundPoll(
            enabled: true, dryRun: false, isFrontmost: false, schedulerState: scheduler.state,
            hasSchedulerTimer: true, now: now))
        guard case .pressConversation("C", _) = tick(&scheduler, selected: "A", candidates: ["C"]) else {
            return XCTFail("A new candidate should be eligible after five seconds")
        }
    }

    func testManualReturnDuringWaitMustNotPressOriginAgain() {
        var now = ContinuousClock.now
        var scheduler = ConversationScheduler(now: { now })
        _ = tick(&scheduler, selected: "A", candidates: ["B"])
        _ = tick(&scheduler, selected: "B")
        XCTAssertTrue(scheduler.isAwaitingCard(for: "B"))
        _ = tick(&scheduler, selected: "A")
        XCTAssertEqual(scheduler.state, .idle)
        XCTAssertEqual(scheduler.emptyCardStreakCount(for: "B"), 0)
        now += .seconds(3)
        let action = tick(&scheduler, selected: "A")
        if case .pressConversation = action { XCTFail("Already back at A") }
    }

    func testRepeatedInterruptedSwitchesReleaseCooldownHistory() {
        var now = ContinuousClock.now
        var scheduler = ConversationScheduler(now: { now })
        for i in 0..<500 {
            let target = "target-\(i)"
            _ = tick(&scheduler, selected: "A", candidates: [target])
            _ = tick(&scheduler, selected: target)
            _ = scheduler.finishTargetAttempt(.needsManualAttention)
            XCTAssertEqual(scheduler.emptyCardStreakCount(for: target), 1)
            _ = scheduler.handlePressFailure()
            now += .seconds(16)
            _ = tick(&scheduler, selected: "A")
            XCTAssertEqual(scheduler.state, .idle)
            XCTAssertEqual(scheduler.emptyCardStreakCount(for: target), 0)
            XCTAssertFalse(scheduler.isTargetCoolingDown(target))
        }
    }

    func testManualReturnDuringRetirementAbortsWithoutBackoff() {
        var scheduler = ConversationScheduler()
        _ = tick(&scheduler, selected: "A", candidates: ["B"])
        _ = tick(&scheduler, selected: "B")
        _ = scheduler.markTargetApprovalTriggered()
        XCTAssertTrue(scheduler.isAwaitingRetirement(for: "B"))
        let action = tick(&scheduler, selected: "A")
        if case .pressConversation = action { XCTFail("Already back at A") }
        XCTAssertEqual(scheduler.state, .idle)
        XCTAssertEqual(scheduler.emptyCardStreakCount(for: "B"), 0)
        XCTAssertFalse(scheduler.isTargetCoolingDown("B"))
    }

    func testSwitchBlocksOriginCardUntilTargetArrives() {
        var scheduler = ConversationScheduler()
        _ = tick(&scheduler, selected: "A", candidates: ["B"])
        _ = scheduler.tick(selectedID: "A", backgroundCandidateIDs: ["B"],
                           hasActiveCardInCurrentSession: true, dryRun: false, idleGate: background)
        XCTAssertFalse(GeminiMonitor.canProcessCurrentCard(in: scheduler.state))
        _ = tick(&scheduler, selected: "B")
        XCTAssertTrue(GeminiMonitor.canProcessCurrentCard(in: scheduler.state))
        _ = scheduler.finishTargetAttempt(.failed)
        XCTAssertFalse(GeminiMonitor.canProcessCurrentCard(in: scheduler.state))
    }

    func testObserverRecoveryWaitsForRetriesAndCapsBackoff() {
        var recovery = ObserverRecovery()
        var now = ContinuousClock.now
        XCTAssertFalse(recovery.shouldAttempt(at: now, needed: true, retryPending: true))
        for delay in [5, 10, 20, 40, 60, 60] {
            XCTAssertTrue(recovery.shouldAttempt(at: now, needed: true, retryPending: false))
            now += .seconds(delay)
            XCTAssertFalse(recovery.shouldAttempt(at: now - .seconds(1), needed: true, retryPending: false))
        }
        XCTAssertFalse(recovery.shouldAttempt(at: now, needed: false, retryPending: false))
        XCTAssertTrue(recovery.shouldAttempt(at: now, needed: true, retryPending: false))
    }
}

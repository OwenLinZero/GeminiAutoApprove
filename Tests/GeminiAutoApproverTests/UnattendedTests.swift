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
        let polls = GeminiMonitor.shouldRunBackgroundPoll(
            enabled: true, dryRun: false, isFrontmost: false, schedulerState: scheduler.state)
        let scheduled: Bool
        switch landing {
        case .scheduleCheck, .logAndScheduleCheck: scheduled = true
        default: scheduled = false
        }
        // A fresh event still works. The missing wakeup is the failure.
        guard case .pressConversation("C", _) = tick(&scheduler, selected: "A", candidates: ["C"]) else {
            return XCTFail("A new candidate should be eligible after five seconds")
        }
        #if os(macOS)
        XCTExpectFailure("Last return leaves cooldown without a timer or health poll")
        #endif
        XCTAssertTrue(polls || scheduled)
    }

    func testManualReturnDuringWaitMustNotPressOriginAgain() {
        var now = ContinuousClock.now
        var scheduler = ConversationScheduler(now: { now })
        _ = tick(&scheduler, selected: "A", candidates: ["B"])
        _ = tick(&scheduler, selected: "B")
        XCTAssertTrue(scheduler.isAwaitingCard(for: "B"))
        _ = tick(&scheduler, selected: "A")
        now += .seconds(3)
        let action = tick(&scheduler, selected: "A")
        #if os(macOS)
        XCTExpectFailure("Awaiting card does not recognize a manual return to the origin")
        #endif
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
}

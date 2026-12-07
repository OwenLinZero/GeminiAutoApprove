import Foundation
import XCTest
@testable import GeminiAutoApprover

final class ConversationSchedulerTests: XCTestCase {
    private let originID = "sidebar.conversation.c_origin00000001"
    private let targetID = "sidebar.conversation.c_target00000002"
    private let thirdID = "sidebar.conversation.c_third000000003"

    func testFullFiveStateLifecycle() {
        var now = ContinuousClock.now
        let gate = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 0 })
        var scheduler = ConversationScheduler(now: { now })

        XCTAssertEqual(scheduler.state, .idle)

        // 1. idle -> switchingTo
        let step1 = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertEqual(step1, .pressConversation(sessionID: targetID, logMessage: "正在切换至后台待审批会话"))
        XCTAssertEqual(scheduler.state, .switchingTo(targetID: targetID, returnTo: originID, startedAt: now))

        // 2. switchingTo -> awaitingCard
        now += .milliseconds(200)
        let step2 = scheduler.tick(
            selectedID: targetID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertEqual(scheduler.state, .awaitingCard(targetID: targetID, returnTo: originID, enteredAt: now))
        if case .scheduleCheck(let delay) = step2 {
            XCTAssertEqual(delay, 2.5, accuracy: 0.01)
        } else {
            XCTFail("Expected scheduleCheck after entering awaitingCard, got \(step2)")
        }

        // 3. awaitingCard -> awaitingRetirement -> returningTo (after approval triggers and retires)
        now += .milliseconds(300)
        let awaitAction = scheduler.markTargetApprovalTriggered()
        XCTAssertEqual(scheduler.state, .awaitingRetirement(targetID: targetID, returnTo: originID, enteredAt: now))
        XCTAssertTrue(scheduler.isAwaitingRetirement(for: targetID))
        XCTAssertFalse(scheduler.isAwaitingRetirement(for: nil))
        if case .scheduleCheck(let delay) = awaitAction {
            XCTAssertEqual(delay, 1.5, accuracy: 0.01)
        } else {
            XCTFail("Expected scheduleCheck after entering awaitingRetirement, got \(awaitAction)")
        }

        now += .milliseconds(100)
        let step3 = scheduler.finishTargetAttempt(.succeeded)
        XCTAssertEqual(step3, .pressConversation(sessionID: originID, logMessage: "后台审批已处理，正在切回原会话"))
        XCTAssertEqual(scheduler.state, .returningTo(originID: originID, startedAt: now))
        XCTAssertTrue(scheduler.isTargetCoolingDown(targetID))

        // 4. returningTo -> cooldown
        now += .milliseconds(200)
        let step4 = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertEqual(step4, .logOnly("已切回原会话"))
        XCTAssertEqual(scheduler.state, .cooldown(until: now + ConversationScheduler.defaultGlobalCooldown))

        // 5. cooldown -> idle
        now += .milliseconds(600)
        let step5 = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertEqual(step5, .none)
        XCTAssertEqual(scheduler.state, .idle)
    }

    func testAwaitTimeoutAndFailureForceReturnWithTenSecondAntiPingPongCooldown() {
        var now = ContinuousClock.now
        let gate = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 0 })
        var scheduler = ConversationScheduler(now: { now })

        // Switch and arrive at target
        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        now += .milliseconds(100)
        _ = scheduler.tick(
            selectedID: targetID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )

        // Advance past 2.5s awaitCardTimeout -> 1st empty-card timeout applies 15s backoff
        now += .milliseconds(2_600)
        let timeoutAction = scheduler.tick(
            selectedID: targetID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertEqual(
            timeoutAction,
            .pressConversation(sessionID: originID, logMessage: "后台会话等待超时（无待审批卡片），正在切回原会话并进入 15 秒冷却")
        )
        XCTAssertEqual(scheduler.state, .returningTo(originID: originID, startedAt: now))
        XCTAssertEqual(scheduler.emptyCardStreakCount(for: targetID), 1)
        XCTAssertTrue(scheduler.isTargetCoolingDown(targetID))

        // Return lands and global cooldown expires, but targetID is still within 15s cooldown at 10s
        now += .milliseconds(200)
        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        now += .seconds(10)
        let blockedByCooldown = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        if case .scheduleCheck(let remaining) = blockedByCooldown {
            XCTAssertEqual(remaining, 4.8, accuracy: 0.3)
            XCTAssertEqual(scheduler.state, .idle)
        } else {
            XCTFail("Expected targetID to stay blocked during 15s backoff at 10s, got \(blockedByCooldown)")
        }

        // After 16s cooldown expires, targetID can be retried; if attempt fails, must return and apply 10s cooldown
        now += .seconds(6)
        let retrySwitch = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertEqual(retrySwitch, .pressConversation(sessionID: targetID, logMessage: "正在切换至后台待审批会话"))

        now += .milliseconds(100)
        _ = scheduler.tick(
            selectedID: targetID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        let failureReturn = scheduler.finishTargetAttempt(.failed)
        XCTAssertEqual(
            failureReturn,
            .pressConversation(sessionID: originID, logMessage: "后台审批未通过或失败，正在切回原会话并进入冷却")
        )
        XCTAssertTrue(scheduler.isTargetCoolingDown(targetID))

        // Failure still uses 10s targetCooldown (blocked at 5s, retried after 11s)
        now += .milliseconds(200)
        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        now += .seconds(5)
        let blockedAfterFailure = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        if case .scheduleCheck(let remainingAfterFailure) = blockedAfterFailure {
            XCTAssertEqual(remainingAfterFailure, 4.8, accuracy: 0.3)
            XCTAssertEqual(scheduler.state, .idle)
        } else {
            XCTFail("Expected targetID to stay blocked during 10s failure cooldown, got \(blockedAfterFailure)")
        }

        now += .seconds(6)
        let retryAfterFailureCooldown = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertEqual(retryAfterFailureCooldown, .pressConversation(sessionID: targetID, logMessage: "正在切换至后台待审批会话"))
    }

    func testUserIdleGateDefersWhenFrontmostAndActiveAllowsWhenIdleOrBackground() {
        let now = ContinuousClock.now

        // Frontmost + active (< 30.0s) -> defer
        let activeGate = UserIdleGate(isGeminiFrontmost: { true }, idleSeconds: { 1.2 })
        XCTAssertTrue(activeGate.isUserActivelyUsingGemini)
        if case .deferUntilIdle(let retryAfter) = activeGate.decision() {
            XCTAssertEqual(retryAfter, 28.8, accuracy: 0.01)
        } else {
            XCTFail("Expected deferUntilIdle when frontmost and idle < 30.0s")
        }

        var scheduler = ConversationScheduler(now: { now })
        let deferredAction = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: activeGate
        )
        if case .scheduleCheck(let delay) = deferredAction {
            XCTAssertEqual(delay, 28.8, accuracy: 0.01)
            XCTAssertEqual(scheduler.state, .idle)
        } else {
            XCTFail("Expected deferred scheduleCheck, got \(deferredAction)")
        }

        // Frontmost + idle (>= 30.0s) -> allow
        let idleFrontmostGate = UserIdleGate(isGeminiFrontmost: { true }, idleSeconds: { 30.0 })
        XCTAssertFalse(idleFrontmostGate.isUserActivelyUsingGemini)
        XCTAssertEqual(idleFrontmostGate.decision(), .allow)

        let allowedFrontmost = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: idleFrontmostGate
        )
        XCTAssertEqual(allowedFrontmost, .pressConversation(sessionID: targetID, logMessage: "正在切换至后台待审批会话"))

        // Manual switch to a third session aborts to idle
        let aborted = scheduler.tick(
            selectedID: thirdID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: idleFrontmostGate
        )
        XCTAssertEqual(aborted, .logOnly("检测到手动切换至其他会话，已中止本轮后台调度"))
        XCTAssertEqual(scheduler.state, .idle)

        // Background Gemini -> allow even if user is typing in another app (idle = 0.1s)
        let backgroundGate = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 0.1 })
        XCTAssertFalse(backgroundGate.isUserActivelyUsingGemini)
        XCTAssertEqual(backgroundGate.decision(), .allow)
    }

    func testDryRunNeverTriggersSidebarSwitch() {
        let now = ContinuousClock.now
        let gate = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 10 })
        var scheduler = ConversationScheduler(now: { now })

        let action = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: true,
            idleGate: gate
        )
        XCTAssertEqual(action, .none)
        XCTAssertEqual(scheduler.state, .idle)
    }

    func testMonitorResetOnPauseAndAccessibilityRevocation() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let samples = CardSampleStore(directory: dir)

        var now = ContinuousClock.now
        let gate = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 10 })
        var seededScheduler = ConversationScheduler(now: { now })
        _ = seededScheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertNotEqual(seededScheduler.state, .idle)

        // 1. Pause (stop) resets scheduler to .idle
        var trusted = true
        let monitor = GeminiMonitor(
            duration: .fifteenMinutes,
            samples: samples,
            dryRun: true,
            idleGate: gate,
            scheduler: seededScheduler,
            isTrusted: { trusted },
            promptForTrust: { true }
        )
        XCTAssertNotEqual(monitor.schedulerState, .idle)
        monitor.stop()
        XCTAssertEqual(monitor.schedulerState, .idle)

        // 2. Accessibility revocation resets scheduler to .idle
        now += .seconds(1)
        var secondScheduler = ConversationScheduler(now: { now })
        _ = secondScheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        let monitor2 = GeminiMonitor(
            duration: .fifteenMinutes,
            samples: samples,
            dryRun: true,
            idleGate: gate,
            scheduler: secondScheduler,
            isTrusted: { trusted },
            promptForTrust: { true }
        )
        monitor2.toggle()
        trusted = false
        XCTAssertFalse(monitor2.checkAccessibilityHealth())
        XCTAssertEqual(monitor2.schedulerState, .idle)
    }

    func testRefusesBackgroundSwitchWhenSelectedSessionIsNil() {
        let now = ContinuousClock.now
        let gate = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 10 })
        var scheduler = ConversationScheduler(now: { now })

        let action = scheduler.tick(
            selectedID: nil,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertEqual(action, .none)
        XCTAssertEqual(scheduler.state, .idle)
    }

    func testNilSessionIDNeverMatchesAwaitingCard() {
        var now = ContinuousClock.now
        let gate = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 10 })
        var scheduler = ConversationScheduler(now: { now })

        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        now += .milliseconds(100)
        _ = scheduler.tick(
            selectedID: targetID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )

        XCTAssertTrue(scheduler.isAwaitingCard(for: targetID))
        XCTAssertFalse(scheduler.isAwaitingCard(for: originID))
        XCTAssertFalse(scheduler.isAwaitingCard(for: nil))
    }

    func testThreeConsecutiveBackgroundTasksWakeAutomaticallyWithoutNewAXEvents() {
        var now = ContinuousClock.now
        let gate = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 10 })
        var scheduler = ConversationScheduler(now: { now })
        let targets = [
            "sidebar.conversation.c_batch00000001",
            "sidebar.conversation.c_batch00000002",
            "sidebar.conversation.c_batch00000003",
        ]

        for (index, target) in targets.enumerated() {
            let remainingBefore = Array(targets[index...])
            let remainingAfter = Array(targets[(index + 1)...])

            let switchAction = scheduler.tick(
                selectedID: originID,
                backgroundCandidateIDs: remainingBefore,
                hasActiveCardInCurrentSession: false,
                dryRun: false,
                idleGate: gate
            )
            XCTAssertEqual(switchAction, .pressConversation(sessionID: target, logMessage: "正在切换至后台待审批会话"))

            now += .milliseconds(100)
            _ = scheduler.tick(
                selectedID: target,
                backgroundCandidateIDs: remainingAfter,
                hasActiveCardInCurrentSession: false,
                dryRun: false,
                idleGate: gate
            )
            XCTAssertTrue(scheduler.isAwaitingCard(for: target))

            now += .milliseconds(100)
            let returnAction = scheduler.finishTargetAttempt(.succeeded)
            XCTAssertEqual(returnAction, .pressConversation(sessionID: originID, logMessage: "后台审批已处理，正在切回原会话"))

            now += .milliseconds(100)
            let landedAction = scheduler.tick(
                selectedID: originID,
                backgroundCandidateIDs: remainingAfter,
                hasActiveCardInCurrentSession: false,
                dryRun: false,
                idleGate: gate
            )
            if remainingAfter.isEmpty {
                XCTAssertEqual(landedAction, .logOnly("已切回原会话"))
            } else if case .logAndScheduleCheck(let message, let delay) = landedAction {
                XCTAssertEqual(message, "已切回原会话")
                XCTAssertEqual(delay, 0.5, accuracy: 0.01)
                now += .milliseconds(Int64((delay * 1_000).rounded(.up)))
            } else {
                XCTFail("Expected logAndScheduleCheck when remaining candidates exist, got \(landedAction)")
            }
        }
    }

    func testReturnTimeoutAndPressFailureScheduleFollowUpOnlyWhenCandidatesRemain() {
        var now = ContinuousClock.now
        let gate = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 10 })
        var scheduler = ConversationScheduler(now: { now })

        // 1. returningTo timeout WITH remaining candidates -> logAndScheduleCheck
        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID, thirdID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        now += .milliseconds(100)
        _ = scheduler.tick(
            selectedID: targetID,
            backgroundCandidateIDs: [thirdID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        _ = scheduler.finishTargetAttempt(.succeeded)
        now += .milliseconds(1_600)
        let timeoutWithCandidates = scheduler.tick(
            selectedID: targetID,
            backgroundCandidateIDs: [thirdID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        if case .logAndScheduleCheck(let message, let delay) = timeoutWithCandidates {
            XCTAssertEqual(message, "切回原会话超时，已进入冷却")
            XCTAssertEqual(delay, 0.5, accuracy: 0.01)
        } else {
            XCTFail("Expected logAndScheduleCheck on return timeout with candidates, got \(timeoutWithCandidates)")
        }

        // 2. returningTo timeout WITHOUT remaining candidates -> logOnly
        now += .milliseconds(600)
        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [thirdID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        now += .milliseconds(100)
        _ = scheduler.tick(
            selectedID: thirdID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        _ = scheduler.finishTargetAttempt(.succeeded)
        now += .milliseconds(1_600)
        let timeoutWithoutCandidates = scheduler.tick(
            selectedID: thirdID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertEqual(timeoutWithoutCandidates, .logOnly("切回原会话超时，已进入冷却"))

        // 3. handlePressFailure WITH remaining candidates -> returns cooldown delay
        now += .seconds(11)
        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID, thirdID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        let retryDelay = scheduler.handlePressFailure(hasBackgroundCandidates: true)
        XCTAssertNotNil(retryDelay)
        XCTAssertEqual(retryDelay ?? 0, 0.5, accuracy: 0.01)

        // 4. handlePressFailure WITHOUT remaining candidates -> returns nil
        now += .milliseconds(600)
        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [thirdID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertNil(scheduler.handlePressFailure(hasBackgroundCandidates: false))

        // 5. handlePressFailure from idle -> returns nil
        now += .milliseconds(600)
        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertEqual(scheduler.state, .idle)
        XCTAssertNil(scheduler.handlePressFailure(hasBackgroundCandidates: true))
    }

    func testApprovalTriggeredEntersAwaitingRetirementAndReturnsOnClear() {
        var now = ContinuousClock.now
        let gate = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 0 })
        var scheduler = ConversationScheduler(now: { now })

        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        now += .milliseconds(100)
        _ = scheduler.tick(
            selectedID: targetID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertTrue(scheduler.isAwaitingCard(for: targetID))

        now += .milliseconds(100)
        let awaitAction = scheduler.markTargetApprovalTriggered()
        XCTAssertEqual(scheduler.state, .awaitingRetirement(targetID: targetID, returnTo: originID, enteredAt: now))
        XCTAssertTrue(scheduler.isAwaitingRetirement(for: targetID))
        XCTAssertFalse(scheduler.isAwaitingCard(for: targetID))
        if case .scheduleCheck(let delay) = awaitAction {
            XCTAssertEqual(delay, 1.5, accuracy: 0.01)
        } else {
            XCTFail("Expected scheduleCheck while awaiting retirement, got \(awaitAction)")
        }

        now += .milliseconds(250)
        let returnAction = scheduler.finishTargetAttempt(.succeeded)
        XCTAssertEqual(returnAction, .pressConversation(sessionID: originID, logMessage: "后台审批已处理，正在切回原会话"))
        XCTAssertEqual(scheduler.state, .returningTo(originID: originID, startedAt: now))
        XCTAssertTrue(scheduler.isTargetCoolingDown(targetID))
    }

    func testAwaitingRetirementTimeoutForcesReturnToOrigin() {
        var now = ContinuousClock.now
        let gate = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 0 })
        var scheduler = ConversationScheduler(now: { now })

        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        now += .milliseconds(100)
        _ = scheduler.tick(
            selectedID: targetID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        _ = scheduler.markTargetApprovalTriggered()

        now += .milliseconds(1_600)
        let timeoutAction = scheduler.tick(
            selectedID: targetID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertEqual(
            timeoutAction,
            .pressConversation(sessionID: originID, logMessage: "后台卡片退场等待超时，正在切回原会话并进入冷却")
        )
        XCTAssertEqual(scheduler.state, .returningTo(originID: originID, startedAt: now))
        XCTAssertTrue(scheduler.isTargetCoolingDown(targetID))
    }

    func testNeedsManualAttentionAppliesExponentialBackoff() {
        var now = ContinuousClock.now
        let gate = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 0 })
        var scheduler = ConversationScheduler(now: { now })

        let expectedCooldowns: [Int] = [15, 120, 600]
        for (index, expectedSeconds) in expectedCooldowns.enumerated() {
            _ = scheduler.tick(
                selectedID: originID,
                backgroundCandidateIDs: [targetID],
                hasActiveCardInCurrentSession: false,
                dryRun: false,
                idleGate: gate
            )
            now += .milliseconds(100)
            _ = scheduler.tick(
                selectedID: targetID,
                backgroundCandidateIDs: [],
                hasActiveCardInCurrentSession: false,
                dryRun: false,
                idleGate: gate
            )

            let returnAction = scheduler.finishTargetAttempt(.needsManualAttention)
            XCTAssertEqual(
                returnAction,
                .pressConversation(sessionID: originID, logMessage: "后台会话需人工确认，正在切回原会话并进入 \(expectedSeconds) 秒冷却")
            )
            XCTAssertEqual(scheduler.emptyCardStreakCount(for: targetID), index + 1)

            now += .milliseconds(100)
            _ = scheduler.tick(
                selectedID: originID,
                backgroundCandidateIDs: [targetID],
                hasActiveCardInCurrentSession: false,
                dryRun: false,
                idleGate: gate
            )
            now += .seconds(expectedSeconds - 1)
            let stillBlocked = scheduler.tick(
                selectedID: originID,
                backgroundCandidateIDs: [targetID],
                hasActiveCardInCurrentSession: false,
                dryRun: false,
                idleGate: gate
            )
            if case .scheduleCheck = stillBlocked {
                XCTAssertEqual(scheduler.state, .idle)
            } else {
                XCTFail("Expected targetID to remain blocked before \(expectedSeconds)s, got \(stillBlocked)")
            }

            now += .seconds(2)
        }
    }

    func testConsecutiveFalseFlagsEscalate15s120s600sAndResetOnSuccessOrIdleClear() {
        var now = ContinuousClock.now
        let gate = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 0 })
        var scheduler = ConversationScheduler(now: { now })

        // 4 consecutive empty-card timeouts -> 15s, 120s, 600s, 600s
        let expectedCooldowns: [Int] = [15, 120, 600, 600]
        for (index, expectedSeconds) in expectedCooldowns.enumerated() {
            let switchAction = scheduler.tick(
                selectedID: originID,
                backgroundCandidateIDs: [targetID],
                hasActiveCardInCurrentSession: false,
                dryRun: false,
                idleGate: gate
            )
            XCTAssertEqual(switchAction, .pressConversation(sessionID: targetID, logMessage: "正在切换至后台待审批会话"))

            // While switchingTo / awaitingCard, targetID is selected and absent from backgroundCandidateIDs:
            // streak must NOT be cleared prematurely.
            now += .milliseconds(100)
            _ = scheduler.tick(
                selectedID: targetID,
                backgroundCandidateIDs: [],
                hasActiveCardInCurrentSession: false,
                dryRun: false,
                idleGate: gate
            )
            XCTAssertEqual(scheduler.emptyCardStreakCount(for: targetID), index)

            now += .milliseconds(2_600)
            let timeoutAction = scheduler.tick(
                selectedID: targetID,
                backgroundCandidateIDs: [],
                hasActiveCardInCurrentSession: false,
                dryRun: false,
                idleGate: gate
            )
            XCTAssertEqual(
                timeoutAction,
                .pressConversation(
                    sessionID: originID,
                    logMessage: "后台会话等待超时（无待审批卡片），正在切回原会话并进入 \(expectedSeconds) 秒冷却"
                )
            )
            XCTAssertEqual(scheduler.emptyCardStreakCount(for: targetID), index + 1)

            now += .milliseconds(100)
            _ = scheduler.tick(
                selectedID: originID,
                backgroundCandidateIDs: [targetID],
                hasActiveCardInCurrentSession: false,
                dryRun: false,
                idleGate: gate
            )
            now += .seconds(expectedSeconds + 1)
        }

        // 1) Clearing on .succeeded resets streak to 0
        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        now += .milliseconds(100)
        _ = scheduler.tick(
            selectedID: targetID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        _ = scheduler.finishTargetAttempt(.succeeded)
        XCTAssertEqual(scheduler.emptyCardStreakCount(for: targetID), 0)

        now += .milliseconds(100)
        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        now += .seconds(11)

        // 2) Build up streak again, then clear when red flag disappears in .idle
        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [targetID],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        now += .milliseconds(100)
        _ = scheduler.tick(
            selectedID: targetID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        now += .milliseconds(2_600)
        let firstRestartTimeout = scheduler.tick(
            selectedID: targetID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertEqual(
            firstRestartTimeout,
            .pressConversation(sessionID: originID, logMessage: "后台会话等待超时（无待审批卡片），正在切回原会话并进入 15 秒冷却")
        )
        XCTAssertEqual(scheduler.emptyCardStreakCount(for: targetID), 1)

        now += .milliseconds(100)
        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        now += .seconds(16)
        // Now in .idle and targetID is gone from backgroundCandidateIDs -> streak must clear
        _ = scheduler.tick(
            selectedID: originID,
            backgroundCandidateIDs: [],
            hasActiveCardInCurrentSession: false,
            dryRun: false,
            idleGate: gate
        )
        XCTAssertEqual(scheduler.emptyCardStreakCount(for: targetID), 0)
    }

    func testDefaultUserIdleGateThresholdIsThirtySeconds() {
        XCTAssertEqual(UserIdleGate.defaultIdleThreshold, 30.0)

        let almostIdle = UserIdleGate(isGeminiFrontmost: { true }, idleSeconds: { 29.0 })
        XCTAssertTrue(almostIdle.isUserActivelyUsingGemini)
        if case .deferUntilIdle(let retryAfter) = almostIdle.decision() {
            XCTAssertEqual(retryAfter, 1.0, accuracy: 0.01)
        } else {
            XCTFail("Expected deferUntilIdle at 29.0s")
        }

        let idleAtThreshold = UserIdleGate(isGeminiFrontmost: { true }, idleSeconds: { 30.0 })
        XCTAssertFalse(idleAtThreshold.isUserActivelyUsingGemini)
        XCTAssertEqual(idleAtThreshold.decision(), .allow)

        let backgroundActive = UserIdleGate(isGeminiFrontmost: { false }, idleSeconds: { 0.1 })
        XCTAssertFalse(backgroundActive.isUserActivelyUsingGemini)
        XCTAssertEqual(backgroundActive.decision(), .allow)
    }
}

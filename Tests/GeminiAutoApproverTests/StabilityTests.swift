import ApplicationServices
import XCTest
@testable import GeminiAutoApprover

final class StabilityTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GeminiAutoApproverTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testSingleInstanceLockPreventsDuplicateAndReleasesCleanly() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = try SingleInstanceLock.acquire(in: dir)
        XCTAssertNotNil(first)
        XCTAssertNil(try SingleInstanceLock.acquire(in: dir))

        first?.release()
        let reacquired = try SingleInstanceLock.acquire(in: dir)
        XCTAssertNotNil(reacquired)
        reacquired?.release()
    }

    func testTransientRetryClassificationCoversMissingControlsAndUnavailable() {
        XCTAssertTrue(GeminiMonitor.shouldRetryTransiently(.unavailable))
        XCTAssertTrue(GeminiMonitor.shouldRetryTransiently(.manual("等待输入，未找到唯一确认卡片", sample: CardSample(controls: .missing))))
        XCTAssertFalse(GeminiMonitor.shouldRetryTransiently(.manual("无法核验", sample: CardSample(controls: .ambiguous))))
        XCTAssertFalse(GeminiMonitor.shouldRetryTransiently(.manual("无法核验", sample: CardSample(controls: .unreadable))))
        XCTAssertFalse(GeminiMonitor.shouldRetryTransiently(.clear))
    }

    func testAccessibilityRevocationPausesMonitorAndSetsIssue() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let samples = CardSampleStore(directory: dir)
        var trusted = true
        let monitor = GeminiMonitor(
            samples: samples,
            dryRun: true,
            isTrusted: { trusted },
            promptForTrust: { trusted }
        )

        var stateChanges = 0
        monitor.onStateChange = { stateChanges += 1 }
        monitor.toggle()
        XCTAssertTrue(monitor.enabled)
        XCTAssertNil(monitor.issue)

        trusted = false
        XCTAssertFalse(monitor.checkAccessibilityHealth())
        XCTAssertFalse(monitor.enabled)
        XCTAssertEqual(monitor.issue, .accessibilityRevoked)
        XCTAssertGreaterThanOrEqual(stateChanges, 2)
        monitor.stop()
    }

    func testPressOutcomeDistinguishesSuccessFailureAndDryRunRetry() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let samples = CardSampleStore(directory: dir)

        let liveMonitor = GeminiMonitor(samples: samples, dryRun: false)
        let failed = liveMonitor.recordPressOutcome(canPress: true) { .cannotComplete }
        XCTAssertFalse(failed.shouldRetry)
        XCTAssertEqual(failed.outcome, "点击返回失败（\(AXError.cannotComplete.rawValue)）")
        XCTAssertEqual(liveMonitor.issue, .pressFailed(AXError.cannotComplete.rawValue))

        let liveSuccessMonitor = GeminiMonitor(samples: samples, dryRun: false)
        _ = liveSuccessMonitor.recordPressOutcome(canPress: true) { .cannotComplete }
        XCTAssertEqual(liveSuccessMonitor.issue, .pressFailed(AXError.cannotComplete.rawValue))
        liveSuccessMonitor.clearPressIssueIfNeeded()
        XCTAssertNil(liveSuccessMonitor.issue)

        _ = liveSuccessMonitor.recordPressOutcome(canPress: true) { .cannotComplete }
        XCTAssertEqual(liveSuccessMonitor.issue, .pressFailed(AXError.cannotComplete.rawValue))
        let succeeded = liveSuccessMonitor.recordPressOutcome(canPress: true) { .success }
        XCTAssertFalse(succeeded.shouldRetry)
        XCTAssertEqual(succeeded.outcome, "已触发允许点击")
        XCTAssertNil(liveSuccessMonitor.issue)

        let dryRunMonitor = GeminiMonitor(samples: samples, dryRun: true)
        let dryRunNotReady = dryRunMonitor.recordPressOutcome(canPress: false) { .success }
        XCTAssertTrue(dryRunNotReady.shouldRetry)
        let dryRunReady = dryRunMonitor.recordPressOutcome(canPress: true) { .cannotComplete }
        XCTAssertFalse(dryRunReady.shouldRetry)
        XCTAssertEqual(dryRunReady.outcome, "允许按钮可用 · 只读观察")
        XCTAssertNil(dryRunMonitor.issue)
    }

    func testAcceptedSidebarPressResultAcceptsSuccessAndAttributeUnsupported() {
        XCTAssertTrue(GeminiMonitor.isAcceptedSidebarPressResult(.success))
        XCTAssertTrue(GeminiMonitor.isAcceptedSidebarPressResult(.attributeUnsupported))
        XCTAssertEqual(AXError.attributeUnsupported.rawValue, -25205)
        XCTAssertFalse(GeminiMonitor.isAcceptedSidebarPressResult(.cannotComplete))
        XCTAssertFalse(GeminiMonitor.isAcceptedSidebarPressResult(.invalidUIElement))
    }

    func testBackgroundPollRequiresLiveBackgroundAndRecoversExpiredCooldown() {
        XCTAssertTrue(
            GeminiMonitor.shouldRunBackgroundPoll(
                enabled: true,
                dryRun: false,
                isFrontmost: false,
                schedulerState: .idle
            )
        )
        XCTAssertFalse(
            GeminiMonitor.shouldRunBackgroundPoll(
                enabled: false,
                dryRun: false,
                isFrontmost: false,
                schedulerState: .idle
            )
        )
        XCTAssertFalse(
            GeminiMonitor.shouldRunBackgroundPoll(
                enabled: true,
                dryRun: true,
                isFrontmost: false,
                schedulerState: .idle
            )
        )
        XCTAssertFalse(
            GeminiMonitor.shouldRunBackgroundPoll(
                enabled: true,
                dryRun: false,
                isFrontmost: true,
                schedulerState: .idle
            )
        )
        XCTAssertTrue(
            GeminiMonitor.shouldRunBackgroundPoll(
                enabled: true,
                dryRun: false,
                isFrontmost: false,
                schedulerState: .cooldown(until: ContinuousClock.now),
                hasSchedulerTimer: true
            )
        )
    }

    func testAppLogFormatTimestampUsesLocalTimeWithoutUTCZ() {
        let date = Date(timeIntervalSince1970: 1_765_065_645) // 2025-12-07 00:00:45 UTC
        let gmtPlus8 = TimeZone(secondsFromGMT: 8 * 3600)!
        let formatted = AppLog.formatTimestamp(date, timeZone: gmtPlus8)
        XCTAssertEqual(formatted, "2025-12-07 08:00:45")
        XCTAssertFalse(formatted.contains("Z"))
    }

    func testBackgroundPollRescuesMissingSchedulerTimer() {
        let state = SchedulerState.switchingTo(targetID: "B", returnTo: "A", startedAt: .now)
        for active in [true, false] {
            XCTAssertEqual(GeminiMonitor.shouldRunBackgroundPoll(
                enabled: true, dryRun: false, isFrontmost: false,
                schedulerState: state, hasSchedulerTimer: active), !active)
        }
    }

    func testCapacityIssueClearsAfterPruneOrRetirement() throws {
        let dir = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let monitor = GeminiMonitor(samples: CardSampleStore(directory: dir))
        var changes = 0
        monitor.onStateChange = { changes += 1 }
        var gate = AttemptGate()
        let windows = (0..<AttemptGate.historyLimit).map { AXUIElementCreateApplication(pid_t(90_000 + $0)) }
        for window in windows {
            gate.record(CardIdentity(row: window, card: window, button: window),
                        in: Conversation(window: window, title: nil))
        }
        for prune in [true, false] {
            var attempts = gate
            monitor.updateCapacityIssue(for: attempts)
            XCTAssertEqual(monitor.issue, .gateCapacityReached)
            if prune {
                attempts.pruneUnresolved(keepingWindows: Set(windows.dropFirst()))
            } else {
                attempts.clear(in: Conversation(window: windows[0], title: nil))
            }
            XCTAssertEqual(attempts.unresolvedCount, 63)
            monitor.updateCapacityIssue(for: attempts)
            XCTAssertNil(monitor.issue)
            monitor.updateCapacityIssue(for: attempts)
        }
        XCTAssertEqual(changes, 4)
    }
}

import XCTest
@testable import GeminiAutoApprover

final class MonitoringSessionTests: XCTestCase {
    func testDeadlineBlocksAtExactEndAndAfterElapsedTime() {
        let start = ContinuousClock.now
        let session = MonitoringSession(duration: .fifteenMinutes, startedAt: start)

        XCTAssertFalse(session.hasExpired(at: start.advanced(by: .seconds(899))))
        XCTAssertTrue(session.hasExpired(at: start.advanced(by: .seconds(900))))
        XCTAssertTrue(session.hasExpired(at: start.advanced(by: .seconds(10_000))))
        XCTAssertEqual(session.remainingSeconds(at: start.advanced(by: .milliseconds(899_500))), 1)
        XCTAssertEqual(session.remainingSeconds(at: start.advanced(by: .seconds(900))), 0)
    }

    func testUnlimitedSessionHasNoDeadline() {
        let start = ContinuousClock.now
        let session = MonitoringSession(duration: .always, startedAt: start)

        XCTAssertNil(session.deadline)
        XCTAssertNil(session.remainingSeconds(at: start))
        XCTAssertFalse(session.hasExpired(at: start.advanced(by: .seconds(90_000))))
    }

    func testReselectionUsesNewStartAndPresetLengths() {
        let start = ContinuousClock.now
        let selectedLater = start.advanced(by: .seconds(800))

        for (choice, seconds): (MonitoringDuration, Int64) in [
            (.oneHour, 3_600), (.sixHours, 21_600), (.twelveHours, 43_200), (.twentyFourHours, 86_400),
        ] {
            let session = MonitoringSession(duration: choice, startedAt: selectedLater)
            XCTAssertEqual(session.remainingSeconds(at: selectedLater), seconds)
            XCTAssertEqual(session.deadline, selectedLater.advanced(by: .seconds(seconds)))
        }
    }

    func testSavedPreferenceDoesNotRepresentAnActiveSession() {
        XCTAssertEqual(MonitoringDuration(savedValue: nil), .fifteenMinutes)
        XCTAssertEqual(MonitoringDuration(savedValue: "unsupported"), .fifteenMinutes)
        XCTAssertEqual(MonitoringDuration(savedValue: MonitoringDuration.always.rawValue), .always)
    }
}

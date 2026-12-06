import XCTest
@testable import GeminiAutoApprover

final class LocalLogTests: XCTestCase {
    func testRotationRetainsOnePreviousFileAndPrivatePermissions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = LocalLog(directory: directory, maxBytes: 8)
        let previous = directory.appendingPathComponent("activity.previous.log")

        log.append("one")
        log.append("two")
        log.append("three")
        log.flush()

        XCTAssertEqual(try String(contentsOf: log.fileURL, encoding: .utf8), "three\n")
        XCTAssertEqual(try String(contentsOf: previous, encoding: .utf8), "one\ntwo\n")
        let permissions = try FileManager.default.attributesOfItem(atPath: log.fileURL.path)
        XCTAssertEqual((permissions[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        log.append("four")
        log.flush()
        XCTAssertEqual(try String(contentsOf: log.fileURL, encoding: .utf8), "four\n")
        XCTAssertEqual(try String(contentsOf: previous, encoding: .utf8), "three\n")
    }

    func testTwoWritersKeepCompleteEntries() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let installed = LocalLog(directory: directory)
        let terminal = LocalLog(directory: directory)
        let expected = (1...24).flatMap { ["installed \($0)", "terminal \($0)"] }.sorted()

        for index in 1...24 {
            installed.append("installed \(index)")
            terminal.append("terminal \(index)")
        }
        installed.flush()
        terminal.flush()

        let lines = try String(contentsOf: installed.fileURL, encoding: .utf8)
            .split(separator: "\n").map(String.init).sorted()
        XCTAssertEqual(lines, expected)
    }
}

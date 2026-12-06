import XCTest
@testable import GeminiAutoApprover

final class CardSampleStoreTests: XCTestCase {
    func testShapeDeduplicatesAcrossStoresAndExcludesRawCardFields() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = CardSampleStore(directory: directory)
        let second = CardSampleStore(directory: directory)
        let privateTool = PermissionCard(category: .mcp, provider: "private-provider", operation: "private-tool",
                                         parameters: .empty, evidence: .details)
        let anotherTool = PermissionCard(category: .mcp, provider: "another-provider", operation: "another-tool",
                                         parameters: .empty, evidence: .details)
        let sample = CardSample(controls: .allowCancel, heading: true, textFields: 3, details: true,
                                networkNotice: false, permission: privateTool)
        let sameShape = CardSample(controls: .allowCancel, heading: true, textFields: 3, details: true,
                                   networkNotice: false, permission: anotherTool)
        first.record(sample)
        first.record(sample)
        second.record(sameShape)
        first.flush()
        second.flush()

        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        XCTAssertEqual(urls.count, 1)
        let url = try XCTUnwrap(urls.first)
        let bytes = try Data(contentsOf: url)
        XCTAssertEqual(try JSONDecoder().decode(CardSample.self, from: bytes), sample)
        let report = String(decoding: bytes, as: UTF8.self)
        XCTAssertFalse(report.contains("private-"))
        XCTAssertFalse(report.contains("another-"))
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
    }

    func testShapeStoreKeepsUnknownCardsAndHonorsTheLimit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CardSampleStore(directory: directory, limit: 1)
        let unknown = CardSample(controls: .missing)
        store.record(unknown)
        store.record(CardSample(controls: .ambiguous))
        store.flush()

        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        XCTAssertEqual(urls.count, 1)
        let bytes = try Data(contentsOf: XCTUnwrap(urls.first))
        XCTAssertEqual(try JSONDecoder().decode(CardSample.self, from: bytes), unknown)
    }
}

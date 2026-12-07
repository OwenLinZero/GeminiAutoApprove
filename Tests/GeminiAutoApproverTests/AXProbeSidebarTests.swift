import ApplicationServices
import XCTest
@testable import GeminiAccessibility

final class AXProbeSidebarTests: XCTestCase {
    func testDefaultOptionsPreserveBackwardCompatibility() throws {
        let options = try AXProbeOptions.parse(["AXProbe"])
        XCTAssertEqual(options, AXProbeOptions(pendingDetails: false, sidebarOnly: false, maxRows: 5))

        let pending = try AXProbeOptions.parse(["AXProbe", "--pending-details"])
        XCTAssertEqual(pending, AXProbeOptions(pendingDetails: true, sidebarOnly: false, maxRows: 5))
    }

    func testSidebarOnlyAndMaxRowsParsing() throws {
        let defaultSidebar = try AXProbeOptions.parse(["AXProbe", "--sidebar-only"])
        XCTAssertEqual(defaultSidebar, AXProbeOptions(pendingDetails: false, sidebarOnly: true, maxRows: 5))

        let spaced = try AXProbeOptions.parse(["AXProbe", "--sidebar-only", "--max-rows", "3"])
        XCTAssertEqual(spaced, AXProbeOptions(pendingDetails: false, sidebarOnly: true, maxRows: 3))

        let equals = try AXProbeOptions.parse(["AXProbe", "--sidebar-only", "--max-rows=7"])
        XCTAssertEqual(equals, AXProbeOptions(pendingDetails: false, sidebarOnly: true, maxRows: 7))
    }

    func testInvalidMaxRowsThrows() {
        for args in [
            ["AXProbe", "--sidebar-only", "--max-rows"],
            ["AXProbe", "--sidebar-only", "--max-rows", "0"],
            ["AXProbe", "--sidebar-only", "--max-rows", "-2"],
            ["AXProbe", "--sidebar-only", "--max-rows", "abc"],
            ["AXProbe", "--sidebar-only", "--max-rows=0"],
        ] {
            XCTAssertThrowsError(try AXProbeOptions.parse(args)) { error in
                XCTAssertEqual(error as? AXProbeOptionError, .invalidMaxRows)
            }
        }
    }

    func testTruncateSidebarRowsRespectsLimit() {
        XCTAssertEqual(truncateSidebarRows([1, 2, 3, 4, 5, 6, 7], maxRows: 5), [1, 2, 3, 4, 5])
        XCTAssertEqual(truncateSidebarRows([1, 2], maxRows: 5), [1, 2])
        XCTAssertEqual(truncateSidebarRows([1, 2, 3], maxRows: 0), [])
    }

    func testRedactSidebarTextPreservesStatusAndHidesBody() {
        let attention = redactSidebarText("“Gitea 权限授权测试”，需要注意", attribute: kAXDescriptionAttribute)
        XCTAssertTrue(attention.contains("len=19"))
        XCTAssertTrue(attention.contains("需要注意"))
        XCTAssertFalse(attention.contains("Gitea"))
        XCTAssertFalse(attention.contains("权限授权测试"))

        let pinned = redactSidebarText("Secret Project Plan, pinned", attribute: kAXDescriptionAttribute)
        XCTAssertTrue(pinned.contains("pinned"))
        XCTAssertFalse(pinned.contains("Project Plan"))

        let convID = redactSidebarText("sidebar.conversation.c_3cc189362e7e8998", attribute: kAXIdentifierAttribute)
        XCTAssertEqual(convID, "\"sidebar.conversation.c_3c…(len=39)\"")

        let filterID = redactSidebarText("sidebar.taskFilterMenu", attribute: kAXIdentifierAttribute)
        XCTAssertEqual(filterID, "\"sidebar.taskFilterMenu\"")

        let badge = redactSidebarText("3", attribute: kAXValueAttribute)
        XCTAssertEqual(badge, "\"3 (badge,len=1)\"")
    }
}

import ApplicationServices
import XCTest
@testable import GeminiAutoApprover

final class SidebarMatcherTests: XCTestCase {
    private func row(
        id: String?,
        description: String? = nil,
        rowSelected: Bool = false,
        buttonSelected: Bool = false,
        canPress: Bool = true
    ) -> SidebarRowDescriptor {
        SidebarRowDescriptor(
            identifier: id,
            description: description,
            rowSelected: rowSelected,
            buttonSelected: buttonSelected,
            canPress: canPress
        )
    }

    func testThreePinnedThenSelectedAndBackgroundAttention() {
        let rows: [SidebarRowDescriptor] = [
            row(id: nil, description: "全部"),
            row(id: "sidebar.conversation.c_pin0000000000001", description: "置顶任务 1，已固定"),
            row(id: "sidebar.conversation.c_pin0000000000002", description: "置顶任务 2，已固定"),
            row(id: "sidebar.conversation.c_pin0000000000003", description: "置顶任务 3，已固定"),
            row(id: "sidebar.conversation.c_active0000000004", description: "当前前台任务", rowSelected: true),
            row(id: "sidebar.conversation.c_bgwait0000000005", description: "“后台任务”，需要注意"),
        ]

        let result = SidebarMatcher.selectBounded(rows)
        XCTAssertEqual(result.selected?.sessionID, "sidebar.conversation.c_active0000000004")
        XCTAssertEqual(result.backgroundNeedingAttention.map(\.sessionID), ["sidebar.conversation.c_bgwait0000000005"])
        XCTAssertEqual(result.scannedCount, 6)
    }

    func testSixPinnedRowsDoNotCrowdOutTopFiveUnpinned() {
        var rows: [SidebarRowDescriptor] = []
        for idx in 1...6 {
            rows.append(row(id: "sidebar.conversation.c_pin\(idx)", description: "置顶 \(idx)，已固定"))
        }
        for idx in 1...7 {
            let desc = idx == 5 ? "非置顶第5条，需要注意" : (idx == 6 ? "非置顶第6条，需要注意" : "非置顶 \(idx)")
            rows.append(row(id: "sidebar.conversation.c_unpin\(idx)", description: desc, rowSelected: idx == 1))
        }

        var evaluated = 0
        let lazyRows = rows.lazy.map { item -> SidebarRowDescriptor in
            evaluated += 1
            return item
        }

        let result = SidebarMatcher.selectBounded(lazyRows)
        XCTAssertEqual(result.selected?.sessionID, "sidebar.conversation.c_unpin1")
        XCTAssertEqual(result.backgroundNeedingAttention.map(\.sessionID), ["sidebar.conversation.c_unpin5"])
        XCTAssertEqual(result.scannedCount, 11)
        XCTAssertEqual(evaluated, 11, "Must stop immediately after 5 unpinned rows without touching row 12+")
    }

    func testHardCapStopsScanningAtTwentyRows() {
        var rows: [SidebarRowDescriptor] = []
        for idx in 1...18 {
            rows.append(row(id: nil, description: "分组或导航项 \(idx)"))
        }
        rows.append(row(id: "sidebar.conversation.c_hit19", description: "第19行，需要注意"))
        rows.append(row(id: "sidebar.conversation.c_hit20", description: "第20行", buttonSelected: true))
        rows.append(row(id: "sidebar.conversation.c_miss21", description: "第21行，需要注意"))
        rows.append(row(id: "sidebar.conversation.c_miss22", description: "第22行，需要注意"))

        var evaluated = 0
        let lazyRows = rows.lazy.map { item -> SidebarRowDescriptor in
            evaluated += 1
            return item
        }

        let result = SidebarMatcher.selectBounded(lazyRows)
        XCTAssertEqual(result.scannedCount, 20)
        XCTAssertEqual(evaluated, 20, "Must break at maxScannedRows=20 before reading row 21")
        XCTAssertEqual(result.selected?.sessionID, "sidebar.conversation.c_hit20")
        XCTAssertEqual(result.backgroundNeedingAttention.map(\.sessionID), ["sidebar.conversation.c_hit19"])
    }

    func testLocalizedStatusParsingAndFallbacksForUnpressableOrMissingSidebar() {
        let rows: [SidebarRowDescriptor] = [
            row(id: "sidebar.conversation.c_en_pin", description: "Pinned Task, pinned, needs attention", canPress: true),
            row(id: "sidebar.conversation.c_zh_sel", description: "当前任务，需要注意", buttonSelected: true, canPress: true),
            row(id: "sidebar.conversation.c_disabled", description: "Disabled Task, needs attention", canPress: false),
            row(id: "sidebar.taskFilterMenu", description: "过滤菜单，需要注意", canPress: true),
        ]

        let result = SidebarMatcher.selectBounded(rows)
        XCTAssertEqual(result.selected?.sessionID, "sidebar.conversation.c_zh_sel")
        XCTAssertEqual(result.selected?.needsAttention, true)
        XCTAssertEqual(result.backgroundNeedingAttention.map(\.sessionID), ["sidebar.conversation.c_en_pin"])
        XCTAssertEqual(result.backgroundNeedingAttention.first?.isPinned, true)

        let emptyResult = SidebarMatcher.selectBounded([])
        XCTAssertNil(emptyResult.selected)
        XCTAssertTrue(emptyResult.backgroundNeedingAttention.isEmpty)
        XCTAssertEqual(emptyResult.scannedCount, 0)

        let matcher = SidebarMatcher()
        let fakeWindow = AXUIElementCreateApplication(99_999)
        XCTAssertNil(matcher.snapshot(in: fakeWindow))
    }

    func testOutlineBFSRespectsNodeBudgetAndReturnsFallback() {
        // Tree: 0 -> [1 (fallback AXOutline), 2, 3, 4, 5, 6 (named Sidebar)]
        // With maxNodes = 4, only nodes 0, 1, 2, 3 are visited; node 6 is beyond budget.
        let childrenMap: [Int: [Int]] = [
            0: [1, 2, 3, 4, 5, 6],
        ]
        var visited: [Int] = []
        let found = SidebarMatcher.findSidebarOutline(
            from: 0,
            maxNodes: 4,
            maxDepth: 16,
            role: { node in
                visited.append(node)
                return (node == 1 || node == 6) ? kAXOutlineRole : kAXGroupRole
            },
            description: { node in
                node == 6 ? "Sidebar" : nil
            },
            children: { childrenMap[$0] }
        )

        XCTAssertEqual(found, 1)
        XCTAssertEqual(visited, [0, 1, 2, 3])
    }

    func testOutlineBFSRespectsDepthBudget() {
        // Linear chain 0 -> 1 -> 2 -> 3 -> 4 (named "边栏")
        // With maxDepth = 2, nodes at depth 0, 1, 2 are visited; depth 3+ are never expanded.
        var visited: [Int] = []
        var childrenLookups: [Int] = []
        let found = SidebarMatcher.findSidebarOutline(
            from: 0,
            maxNodes: 256,
            maxDepth: 2,
            role: { node in
                visited.append(node)
                return node == 4 ? kAXOutlineRole : kAXGroupRole
            },
            description: { node in
                node == 4 ? "边栏" : nil
            },
            children: { node in
                childrenLookups.append(node)
                return node < 4 ? [node + 1] : []
            }
        )

        XCTAssertNil(found)
        XCTAssertEqual(visited, [0, 1, 2])
        XCTAssertEqual(childrenLookups, [0, 1])
    }
}

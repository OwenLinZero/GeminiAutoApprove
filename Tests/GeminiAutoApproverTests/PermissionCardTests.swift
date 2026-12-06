import XCTest
@testable import GeminiAutoApprover

final class PermissionCardTests: XCTestCase {
    func testRereadChecksExactDetailsEvenWhenClassificationIsIdentical() {
        func content(_ repo: String) -> CardContent {
            CardContent(heading: "要运行“Issue Write”吗？",
                        text: ["Allow Gemini to run Issue Write on your machine?", "Details", "Repo: " + repo],
                        rejects: false, networkNotice: false)
        }
        XCTAssertEqual(content("Test"), content("Test"))
        XCTAssertNotEqual(content("Test"), content("test"))
        XCTAssertNotEqual(content("é"), content("e\u{301}"))
    }

    func testIssueWriteTextDoesNotEstablishProviderOrSuboperation() {
        let card = PermissionCard.classify(heading: "要运行“Issue Write”吗？", text: [
            "Allow Gemini to run Issue Write on your machine?", "Details",
            "Title: Example\nBody: \nMethod: create\nOwner: sample\nRepo: Test"
        ])
        XCTAssertEqual(card.category, .mcp)
        XCTAssertEqual(card.operation, "issue_write")
        XCTAssertEqual(card.parameters, .detailText)
        XCTAssertNil(card.provider)
    }

    private func classify(_ json: String) -> PermissionCard {
        PermissionCard.classify(heading: nil, text: ["Details", json])
    }

    func testCapturedGetMeIsAProvisionalMCPClassificationWithEmptyArguments() {
        let card = PermissionCard.classify(
            heading: "要运行“Get Me”吗？",
            text: ["Allow Gemini to run Get Me on your machine?", "Details", "{}"]
        )
        XCTAssertEqual(card.category, .mcp)
        XCTAssertNil(card.provider)
        XCTAssertEqual(card.operation, "get_me")
        XCTAssertEqual(card.parameters, .empty)
        XCTAssertEqual(card.evidence, .cardText)
    }

    func testMCPProvidersAndArgumentsCanBeNotedFromStructuredTestCards() {
        let fixtures = [
            ("gitea-928851", "repo_read", "Gitea"),
            ("tabby", "sftp_upload", "Tabby"),
            ("hostinger", "execute", "Hostinger"),
            ("obsidian", "obsidian_patch_note", "Obsidian"),
        ]
        for (server, tool, provider) in fixtures {
            let card = classify("""
                {"ServerName":"\(server)","ToolName":"\(tool)","Arguments":{"test":1}}
                """)
            XCTAssertEqual(card.category, .mcp)
            XCTAssertEqual(card.provider, provider)
            XCTAssertEqual(card.operation, tool)
            XCTAssertEqual(card.parameters, .object)
            XCTAssertEqual(card.evidence, .details)
        }
    }

    func testCapturedTabbySessionListIsAnMCPHintWithoutVerifiedSource() {
        let card = PermissionCard.classify(
            heading: "要运行“Get Session List”吗？",
            text: ["Allow Gemini to run Get Session List on your machine?", "Details", "{}"]
        )
        XCTAssertEqual(card.category, .mcp)
        XCTAssertEqual(card.operation, "get_session_list")
        XCTAssertEqual(card.parameters, .empty)
        XCTAssertEqual(card.evidence, .cardText)
        XCTAssertNil(card.provider)
    }

    func testUnseenToolNameCanBeClassifiedFromTheObservedCardFormat() {
        let text = ["Allow Gemini to run Inspect Something on your machine?", "Details", #"{"item":1}"#]
        let card = PermissionCard.classify(heading: "要运行“Inspect Something”吗？", text: text)
        XCTAssertEqual(card.category, .mcp)
        XCTAssertNil(card.provider)
        XCTAssertNil(card.operation)
        XCTAssertEqual(card.parameters, .object)
        XCTAssertEqual(card.evidence, .cardText)
        XCTAssertNil(PermissionCard.classify(heading: "要运行“Inspect Something”吗？", text: Array(text.prefix(1))).category)
    }

    func testUnrecognizedProviderAndToolNamesAreNotReturnedForLogging() {
        let card = classify(#"{"ServerName":"private-name","ToolName":"custom-operation","Arguments":{}}"#)
        XCTAssertEqual(card.category, .mcp)
        XCTAssertNil(card.provider)
        XCTAssertNil(card.operation)
        XCTAssertEqual(card.parameters, .empty)
    }

    func testStructuredTerminalDistinguishesNetworkFromLocalAndRequiresBoolean() {
        XCTAssertEqual(classify(#"{"CommandLine":"synthetic","RequiresNetworkAccess":true}"#).category, .terminalNetwork)
        XCTAssertEqual(classify(#"{"CommandLine":"synthetic","RequiresNetworkAccess":false}"#).category, .terminalLocal)
        XCTAssertNil(classify(#"{"CommandLine":"synthetic","RequiresNetworkAccess":1}"#).category)
        XCTAssertNil(classify(#"{"CommandLine":"synthetic","RequiresNetworkAccess":"true"}"#).category)
    }

    func testCapturedCommandCardNeedsTheAdjacentNetworkNotice() {
        let text = ["向 example.com 发送一次 HEAD 请求以获取响应头。", "命令",
                    "curl -I -sS https://example.com/", "请审核你认为可能敏感的操作和信息。了解相关风险"]
        let card = PermissionCard.classify(heading: "运行命令", text: text, networkNotice: true)
        XCTAssertEqual(card.category, .terminalNetwork)
        XCTAssertEqual(card.parameters, .commandText)
        XCTAssertEqual(card.evidence, .cardText)
        XCTAssertNil(card.operation)
        XCTAssertNil(PermissionCard.classify(heading: "运行命令", text: text).category)
        XCTAssertNil(PermissionCard.classify(heading: "运行命令", text: ["命令", ""], networkNotice: true).category)
    }

    func testExternalActionsAreSeparateFromMCP() {
        let actions = [("gmail:send_message", "Gmail"), ("drive:share_file", "Drive"), ("calendar:delete_event", "Calendar")]
        for (tool, provider) in actions {
            let card = classify("""
                {"ToolName":"\(tool)","Arguments":{"test":1}}
                """)
            XCTAssertEqual(card.category, .externalChange)
            XCTAssertEqual(card.provider, provider)
        }
    }

    func testConflictingOrIncompleteEvidenceStaysUnclassified() {
        XCTAssertNil(classify(#"{"ServerName":"gitea","ToolName":"repo_read"}"#).category)
        XCTAssertNil(classify(#"{"ServerName":"tabby","ToolName":"gmail:send_message","Arguments":{}}"#).category)
        XCTAssertNil(classify(#"{"ServerName":"tabby","ToolName":"exec_command","Arguments":{},"CommandLine":"synthetic","RequiresNetworkAccess":true}"#).category)

        let card = PermissionCard.classify(
            heading: "要运行“Execute”吗？",
            text: ["Allow Gemini to run Execute on your machine?", "Details", "{}"]
        )
        XCTAssertEqual(card.category, .mcp)
        XCTAssertEqual(card.evidence, .cardText)
        XCTAssertNil(card.operation)

        let conflicted = PermissionCard.classify(
            heading: "要运行“Get Me”吗？",
            text: ["Allow Gemini to run Get Me on your machine?", "Details",
                   #"{"CommandLine":"synthetic","RequiresNetworkAccess":true}"#]
        )
        XCTAssertNil(conflicted.category)
    }

    func testOnlyDetailsBodyIsParsedAsStructuredEvidence() {
        let card = PermissionCard.classify(
            heading: nil,
            text: [#"{"CommandLine":"synthetic","RequiresNetworkAccess":true}"#, "Details", "{}"]
        )
        XCTAssertNil(card.category)
        XCTAssertEqual(card.parameters, .empty)
    }
}

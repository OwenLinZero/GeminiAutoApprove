import CryptoKit
import Foundation
import CoreFoundation

enum RequestIdentityKind: Equatable {
    case terminalCommand
    case structuredTool
    case displayJSONTool
    case displayTextTool
}

enum VerifiedRequestIdentity: Equatable {
    case terminalCommand(String)
    case structuredTool(server: String, tool: String, canonicalArguments: Data)
    case displayJSONTool(tool: String, canonicalArguments: Data)
    case displayTextTool(tool: String, parameterPayload: Data)

    var kind: RequestIdentityKind {
        switch self {
        case .terminalCommand: return .terminalCommand
        case .structuredTool: return .structuredTool
        case .displayJSONTool: return .displayJSONTool
        case .displayTextTool: return .displayTextTool
        }
    }

    var sha256Digest: Data {
        var hasher = SHA256()
        func feedByte(_ byte: UInt8) {
            var b = byte
            withUnsafeBytes(of: &b) { hasher.update(bufferPointer: $0) }
        }
        func feedData(_ data: Data) {
            var length = UInt64(data.count).littleEndian
            withUnsafeBytes(of: &length) { hasher.update(bufferPointer: $0) }
            hasher.update(data: data)
        }
        func feedString(_ string: String) {
            feedData(Data(string.utf8))
        }
        switch self {
        case .terminalCommand(let command):
            feedByte(1)
            feedString(command)
        case .structuredTool(let server, let tool, let canonicalArguments):
            feedByte(2)
            feedString(server.lowercased())
            feedString(tool)
            feedData(canonicalArguments)
        case .displayJSONTool(let tool, let canonicalArguments):
            feedByte(3)
            feedString(tool)
            feedData(canonicalArguments)
        case .displayTextTool(let tool, let parameterPayload):
            feedByte(4)
            feedString(tool)
            feedData(parameterPayload)
        }
        return Data(hasher.finalize())
    }
}

enum PermissionCategory: String, CaseIterable, Codable {
    case mcp
    case terminalNetwork
    case terminalLocal
    case externalChange

    var label: String {
        switch self {
        case .mcp: return "MCP 工具"
        case .terminalNetwork: return "终端联网"
        case .terminalLocal: return "本地终端"
        case .externalChange: return "对外发送与变更"
        }
    }
}

struct PermissionCard: Equatable {
    enum Parameters: String, Codable {
        case empty = "空对象"
        case object = "非空对象"
        case detailText = "详情文本可读"
        case commandText = "命令文本可读"
        case unavailable = "未读到参数对象"

        init(_ object: [String: Any]?) {
            guard let object else { self = .unavailable; return }
            self = object.isEmpty ? .empty : .object
        }
    }

    enum Evidence: String, Codable {
        case cardText = "卡片文案"
        case details = "卡片参数"
        case unresolved = "类型未核实"
    }

    let category: PermissionCategory?
    let provider: String?
    let operation: String?
    let parameters: Parameters
    let evidence: Evidence

    // Log labels come from this catalog. Card text and parameter values stay out of logs.
    private static let mcpTools: [String: [String]] = [
        "Gitea": ["get_me", "repo_read", "issue_read", "issue_write", "pull_request_read"],
        "Tabby": ["get_session_list", "exec_command", "send_input", "open_profile", "sftp_upload", "sftp_write_file", "sftp_delete"],
        "Hostinger": ["search", "execute", "multi-execute"],
        "Obsidian": ["obsidian_read_note", "obsidian_search_notes", "obsidian_create_note", "obsidian_patch_note",
                     "obsidian_delete_note", "obsidian_move_note"],
    ]
    private static let externalTools: [String: String] = [
        "gmail:send_message": "Gmail", "gmail:reply": "Gmail", "gmail:forward": "Gmail",
        "gmail:apply_sensitive_message_label": "Gmail", "gmail:batch_apply_sensitive_thread_labels": "Gmail",
        "gmail:batch_initiate_unsubscribe": "Gmail", "drive:share_file": "Drive", "calendar:delete_event": "Calendar",
    ]

    static func classify(heading: String?, text: [String], networkNotice: Bool = false) -> Self {
        if heading == "运行命令" {
            let hasDetailsMarker = text.contains("Details") || text.contains("详细信息")
            let commandLabels = text.indices.filter { text[$0] == "命令" }
            if !hasDetailsMarker, commandLabels.count == 1, commandLabels[0] > 0, commandLabels[0] + 2 < text.count,
               !text[commandLabels[0] + 1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return Self(category: networkNotice ? .terminalNetwork : nil, provider: nil, operation: nil,
                            parameters: .commandText, evidence: networkNotice ? .cardText : .unresolved)
            }
        }
        let markers = text.indices.filter { text[$0] == "Details" || text[$0] == "详细信息" }
        let details = markers.count == 1 && markers[0] + 1 < text.count
            ? object(from: text[markers[0] + 1]) : nil
        let displayTool = heading.flatMap { title in text.first.flatMap { displayedTool(heading: title, prompt: $0) } }
        let knownDisplayTool = displayTool.flatMap { tool -> String? in
            guard tool != "execute", tool != "search",
                  mcpTools.values.filter({ $0.contains(tool) }).count == 1 else { return nil }
            return tool
        }
        if let details, let classification = structured(details) {
            if let knownDisplayTool, classification.category != .mcp ||
                (classification.operation != nil && classification.operation != knownDisplayTool) {
                return unresolved(details)
            }
            return classification
        }

        if knownDisplayTool != nil || (displayTool != nil && details != nil) {
            let hasDetailText = details == nil && markers == [1] && text.count == 3
                && !text[2].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return Self(category: .mcp, provider: nil, operation: knownDisplayTool,
                        parameters: hasDetailText ? .detailText : Parameters(details), evidence: .cardText)
        }
        return Self(category: nil, provider: nil, operation: nil,
                    parameters: Parameters(details), evidence: .unresolved)
    }

    private static func structured(_ details: [String: Any]) -> Self? {
        let server = details["ServerName"] as? String
        let tool = details["ToolName"] as? String
        let arguments = details["Arguments"] as? [String: Any]
        let command = details["CommandLine"] as? String
        let network = details["RequiresNetworkAccess"] as? NSNumber
        let hasTerminalEvidence = details["CommandLine"] != nil || details["RequiresNetworkAccess"] != nil
        if hasTerminalEvidence {
            guard details["ServerName"] == nil, details["ToolName"] == nil,
                  let command, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let network, CFGetTypeID(network) == CFBooleanGetTypeID() else { return unresolved(details) }
            let category: PermissionCategory = network.boolValue ? .terminalNetwork : .terminalLocal
            return Self(category: category, provider: nil, operation: nil, parameters: .object, evidence: .details)
        }
        if let tool, let provider = externalTools[tool] {
            guard details["ServerName"] == nil else { return unresolved(details) }
            return Self(category: .externalChange, provider: provider, operation: tool,
                        parameters: Parameters(arguments), evidence: .details)
        }
        if let server, !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let tool, !tool.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let arguments {
            let provider = mcpProvider(for: server)
            let operation = provider.flatMap { mcpTools[$0]?.first(where: { $0 == tool }) }
            return Self(category: .mcp, provider: provider, operation: operation,
                        parameters: Parameters(arguments), evidence: .details)
        }
        return nil
    }

    static func extractDetailsIdentity(
        heading: String?,
        prompt: String?,
        rawPayload: String,
        allowsPlainDetailText: Bool
    ) -> VerifiedRequestIdentity? {
        let displayTool = heading.flatMap { title in prompt.flatMap { displayedTool(heading: title, prompt: $0) } }
        let knownDisplayTool = displayTool.flatMap { tool -> String? in
            guard tool != "execute", tool != "search",
                  mcpTools.values.filter({ $0.contains(tool) }).count == 1 else { return nil }
            return tool
        }
        if let details = object(from: rawPayload) {
            let hasTerminalEvidence = details["CommandLine"] != nil || details["RequiresNetworkAccess"] != nil
            if hasTerminalEvidence {
                guard knownDisplayTool == nil,
                      details["ServerName"] == nil,
                      details["ToolName"] == nil,
                      let command = details["CommandLine"] as? String,
                      !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let network = details["RequiresNetworkAccess"] as? NSNumber,
                      CFGetTypeID(network) == CFBooleanGetTypeID() else {
                    return nil
                }
                return .terminalCommand(command)
            }
            if let tool = details["ToolName"] as? String, externalTools[tool] != nil {
                guard knownDisplayTool == nil,
                      details["ServerName"] == nil,
                      let arguments = details["Arguments"] as? [String: Any],
                      let canonical = canonicalJSON(arguments) else {
                    return nil
                }
                return .structuredTool(server: "", tool: tool, canonicalArguments: canonical)
            }
            if let server = details["ServerName"] as? String,
               !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let tool = details["ToolName"] as? String,
               !tool.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let arguments = details["Arguments"] as? [String: Any] {
                let provider = mcpProvider(for: server)
                let operation = provider.flatMap { mcpTools[$0]?.first(where: { $0 == tool }) }
                if let knownDisplayTool, operation != nil, operation != knownDisplayTool {
                    return nil
                }
                guard let canonical = canonicalJSON(arguments) else { return nil }
                return .structuredTool(server: server, tool: tool, canonicalArguments: canonical)
            }
            if let knownDisplayTool, let canonical = canonicalJSON(details) {
                return .displayJSONTool(tool: knownDisplayTool, canonicalArguments: canonical)
            }
            return nil
        }
        if allowsPlainDetailText,
           let knownDisplayTool,
           !rawPayload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .displayTextTool(tool: knownDisplayTool, parameterPayload: Data(rawPayload.utf8))
        }
        return nil
    }

    static func hasInvalidTerminalDetails(in rawPayload: String) -> Bool {
        guard let details = object(from: rawPayload) else { return false }
        guard details["CommandLine"] != nil || details["RequiresNetworkAccess"] != nil else { return false }
        guard details["ServerName"] == nil,
              details["ToolName"] == nil,
              let command = details["CommandLine"] as? String,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let network = details["RequiresNetworkAccess"] as? NSNumber,
              CFGetTypeID(network) == CFBooleanGetTypeID() else {
            return true
        }
        return false
    }

    private static func canonicalJSON(_ object: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(object) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private static func unresolved(_ object: [String: Any]) -> Self {
        Self(category: nil, provider: nil, operation: nil, parameters: Parameters(object), evidence: .unresolved)
    }

    private static func mcpProvider(for server: String) -> String? {
        switch server.lowercased() {
        case "gitea", "gitea-928851": return "Gitea"
        case "tabby", "tabby-04827c": return "Tabby"
        case "hostinger": return "Hostinger"
        case "obsidian": return "Obsidian"
        default: return nil
        }
    }

    private static func displayedTool(heading: String, prompt: String) -> String? {
        let prefix = "要运行“"
        let suffix = "”吗？"
        guard heading.hasPrefix(prefix), heading.hasSuffix(suffix) else { return nil }
        let display = String(heading.dropFirst(prefix.count).dropLast(suffix.count))
        guard !display.isEmpty, display.utf8.count <= 160,
              prompt == "Allow Gemini to run \(display) on your machine?" else { return nil }
        return display.lowercased().replacingOccurrences(of: " ", with: "_")
    }

    private static func object(from text: String) -> [String: Any]? {
        guard text.utf8.count <= 16_384, let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

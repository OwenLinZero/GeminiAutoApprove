import ApplicationServices
import Foundation

public struct AXProbeOptions: Equatable {
    public let pendingDetails: Bool
    public let sidebarOnly: Bool
    public let maxRows: Int

    public init(pendingDetails: Bool = false, sidebarOnly: Bool = false, maxRows: Int = 5) {
        self.pendingDetails = pendingDetails
        self.sidebarOnly = sidebarOnly
        self.maxRows = maxRows
    }

    public static func parse(_ arguments: [String]) throws -> AXProbeOptions {
        var pendingDetails = false
        var sidebarOnly = false
        var maxRows = 5

        var index = 1
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--pending-details":
                pendingDetails = true
            case "--sidebar-only":
                sidebarOnly = true
            case "--max-rows":
                index += 1
                guard index < arguments.count, let parsed = Int(arguments[index]), parsed >= 1 else {
                    throw AXProbeOptionError.invalidMaxRows
                }
                maxRows = parsed
            default:
                if arg.hasPrefix("--max-rows=") {
                    let raw = String(arg.dropFirst("--max-rows=".count))
                    guard let parsed = Int(raw), parsed >= 1 else {
                        throw AXProbeOptionError.invalidMaxRows
                    }
                    maxRows = parsed
                }
            }
            index += 1
        }

        return AXProbeOptions(
            pendingDetails: pendingDetails,
            sidebarOnly: sidebarOnly,
            maxRows: maxRows
        )
    }
}

public enum AXProbeOptionError: Error, LocalizedError, Equatable {
    case invalidMaxRows

    public var errorDescription: String? {
        switch self {
        case .invalidMaxRows:
            return "--max-rows 需要一个大于等于 1 的整数。"
        }
    }
}

public func truncateSidebarRows<T>(_ rows: [T], maxRows: Int) -> [T] {
    Array(rows.prefix(max(0, maxRows)))
}

private let sidebarStatusMarkers: [(pattern: String, label: String)] = [
    ("需要注意", "需要注意"),
    ("已固定", "已固定"),
    ("已展开", "已展开"),
    ("已折叠", "已折叠"),
    ("正在等待", "正在等待"),
    ("等待", "等待"),
    ("允许", "允许"),
    ("确认", "确认"),
    ("进行中", "进行中"),
    ("已完成", "已完成"),
    ("失败", "失败"),
    ("错误", "错误"),
    ("needs attention", "needs attention"),
    ("pinned", "pinned"),
    ("waiting", "waiting"),
    ("running", "running"),
    ("completed", "completed"),
    ("error", "error"),
]

public func redactSidebarText(_ text: String, attribute: String) -> String {
    if attribute == kAXIdentifierAttribute {
        if text.hasPrefix("sidebar.conversation.") {
            let suffix = text.dropFirst("sidebar.conversation.".count)
            let prefix = String(suffix.prefix(4))
            return "\"sidebar.conversation.\(prefix)…(len=\(text.count))\""
        }
        if text.hasPrefix("sidebar.") {
            return String(reflecting: text)
        }
    }

    if text.isEmpty {
        return "\"\""
    }

    if text.allSatisfy(\.isNumber) {
        return "\"\(text) (badge,len=\(text.count))\""
    }

    let lowered = text.lowercased()
    var flags: [String] = []
    for marker in sidebarStatusMarkers {
        if lowered.contains(marker.pattern), !flags.contains(marker.label) {
            flags.append(marker.label)
        }
    }

    let prefix = String(text.prefix(3))
    let base = "\"\(prefix)…(len=\(text.count))\""
    if flags.isEmpty {
        return base
    }
    return "\(base) [flags: \(flags.joined(separator: ","))]"
}

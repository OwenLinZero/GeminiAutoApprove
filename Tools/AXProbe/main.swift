import AppKit
import ApplicationServices
import Foundation
import GeminiAccessibility

let nodeAttributes = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute,
                      kAXDescriptionAttribute, kAXValueAttribute, kAXIdentifierAttribute]

let sidebarAttributes = [
    kAXRoleAttribute,
    kAXSubroleAttribute,
    kAXIdentifierAttribute,
    kAXSelectedAttribute,
    kAXEnabledAttribute,
    kAXTitleAttribute,
    kAXDescriptionAttribute,
    kAXValueAttribute,
    kAXHelpAttribute,
]

let redactedSidebarAttributes: Set<String> = [
    kAXIdentifierAttribute,
    kAXTitleAttribute,
    kAXDescriptionAttribute,
    kAXValueAttribute,
    kAXHelpAttribute,
]

func describeRead(_ status: AXError, _ value: CFTypeRef?) -> String {
    switch status {
    case .success:
        guard let value else { return "<missing result>" }
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue ? "true" : "false"
        }
        return String(reflecting: value as? String ?? String(describing: value))
    case .noValue:
        return "<no value>"
    case .attributeUnsupported:
        return "<unsupported>"
    default:
        return "<AXError \(status.rawValue)>"
    }
}

func describeSidebarRead(_ status: AXError, _ value: CFTypeRef?, attribute: String) -> String {
    if status == .success, let str = value as? String, redactedSidebarAttributes.contains(attribute) {
        return redactSidebarText(str, attribute: attribute)
    }
    return describeRead(status, value)
}

func describeActions(_ element: AXUIElement) -> (String, Int) {
    var names: CFArray?
    let status = AXUIElementCopyActionNames(element, &names)
    switch status {
    case .success:
        let list = (names as? [String]) ?? []
        return ("[\(list.map { String(reflecting: $0) }.joined(separator: ", "))]", 0)
    case .noValue, .attributeUnsupported, .actionUnsupported:
        return ("[]", 0)
    default:
        return ("<AXError \(status.rawValue)>", 1)
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("\(message) 本次未生成报告，已有报告会保留。\n".utf8))
    exit(EXIT_FAILURE)
}

enum Visit {
    case enter(AXUIElement)
    case leave(AXUIElement)
}

// Keep the ordinary tree format intact. Link extra fields to its 1-based lines.
func appendDetails(_ element: AXUIElement, line: Int, to report: inout [String]) -> Int {
    var names: CFArray?
    let status = AXUIElementCopyAttributeNames(element, &names)
    guard status == .success, let attributes = names as? [String] else {
        report.append("Line \(line) attribute list: \(describeRead(status, nil))")
        return 1
    }
    var errors = 0
    for key in attributes.sorted() where !nodeAttributes.contains(key) && key != kAXChildrenAttribute {
        let (status, value) = readAttribute(element, key)
        if status == .noValue || status == .attributeUnsupported { continue }
        if status != .success || value == nil { errors += 1 }
        // Avoid following references into other messages or windows.
        if let value, !(value is String || value is NSNumber || value is URL) {
            report.append("Line \(line) \(key)=<non-scalar>")
            continue
        }
        report.append("Line \(line) \(key)=\(describeRead(status, value))")
    }
    return errors
}

func appendTree(_ window: AXUIElement, inspectPending: Bool, to report: inout [String]) -> Int {
    var pending: [Visit] = [.enter(window)]
    var ancestors = Set<AXUIElement>()
    var row: AXUIElement?
    var rowNodes: [(AXUIElement, Int)] = []
    var details: [String] = []
    var readErrors = 0

    while let visit = pending.popLast() {
        let element: AXUIElement
        switch visit {
        case .enter(let node):
            element = node
        case .leave(let node):
            if node == row {
                let lines = rowNodes.map { report[$0.1 - 1] }
                if lines.contains(where: { $0.contains("AXValue=\"正在等待输入\"") }),
                   lines.contains(where: { $0.contains("AXIdentifier=\"tab_stop_允许\"") }) {
                    for (element, line) in rowNodes {
                        readErrors += appendDetails(element, line: line, to: &details)
                    }
                }
                row = nil
                rowNodes.removeAll(keepingCapacity: true)
            }
            ancestors.remove(node)
            continue
        }

        let indent = String(repeating: "  ", count: ancestors.count)
        guard ancestors.insert(element).inserted else {
            report.append(indent + "<AXChildren cycle>")
            readErrors += 1
            continue
        }
        pending.append(.leave(element))

        let fields = nodeAttributes.map { attribute in
            let (status, value) = readAttribute(element, attribute)
            if status != .noValue && status != .attributeUnsupported && (status != .success || value == nil) {
                readErrors += 1
            }
            return "\(attribute)=\(describeRead(status, value))"
        }
        report.append(indent + fields.joined(separator: "  "))
        if inspectPending, row == nil, fields.first == "AXRole=\"AXRow\"" { row = element }
        if row != nil { rowNodes.append((element, report.count)) }

        let (status, value) = readAttribute(element, kAXChildrenAttribute)
        if status == .success, let children = value as? [AXUIElement] {
            pending.append(contentsOf: children.reversed().map(Visit.enter))
        } else if status != .noValue && status != .attributeUnsupported {
            let detail = status == .success ? "<expected AX element array>" : describeRead(status, value)
            report.append(indent + "  AXChildren=\(detail)")
            readErrors += 1
        }
    }
    report.append(contentsOf: details)
    return readErrors
}

func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
    let (status, value) = readAttribute(element, attribute)
    guard status == .success else { return nil }
    return value as? String
}

func findSidebarOutline(in window: AXUIElement) -> AXUIElement? {
    var queue: [AXUIElement] = [window]
    var visited = Set<AXUIElement>()
    var fallback: AXUIElement?

    while !queue.isEmpty {
        let current = queue.removeFirst()
        guard visited.insert(current).inserted else { continue }

        let role = stringAttribute(current, kAXRoleAttribute)
        if role == kAXOutlineRole {
            let desc = stringAttribute(current, kAXDescriptionAttribute)
            if desc == "边栏" || desc == "Sidebar" {
                return current
            }
            if fallback == nil {
                fallback = current
            }
            continue
        }

        // Avoid descending into non-sidebar content rows or web areas.
        if role == kAXRowRole || role == "AXWebArea" || role == "AXTextArea" {
            continue
        }

        let (status, value) = readAttribute(current, kAXChildrenAttribute)
        if status == .success, let children = value as? [AXUIElement] {
            queue.append(contentsOf: children)
        }
    }
    return fallback
}

func rowHasConversationIdentifier(_ row: AXUIElement) -> Bool {
    var stack: [AXUIElement] = [row]
    var visited = Set<AXUIElement>()
    while let node = stack.popLast() {
        guard visited.insert(node).inserted else { continue }
        if let identifier = stringAttribute(node, kAXIdentifierAttribute),
           identifier.hasPrefix("sidebar.conversation.") {
            return true
        }
        let (status, value) = readAttribute(node, kAXChildrenAttribute)
        if status == .success, let children = value as? [AXUIElement] {
            stack.append(contentsOf: children)
        }
    }
    return false
}

func appendSidebarRowTree(_ row: AXUIElement, to report: inout [String]) -> Int {
    var pending: [Visit] = [.enter(row)]
    var ancestors = Set<AXUIElement>()
    var readErrors = 0

    while let visit = pending.popLast() {
        let element: AXUIElement
        switch visit {
        case .enter(let node):
            element = node
        case .leave(let node):
            ancestors.remove(node)
            continue
        }

        let indent = String(repeating: "  ", count: ancestors.count + 1)
        guard ancestors.insert(element).inserted else {
            report.append(indent + "<AXChildren cycle>")
            readErrors += 1
            continue
        }
        pending.append(.leave(element))

        var fields = sidebarAttributes.map { attribute in
            let (status, value) = readAttribute(element, attribute)
            if status != .noValue && status != .attributeUnsupported && (status != .success || value == nil) {
                readErrors += 1
            }
            return "\(attribute)=\(describeSidebarRead(status, value, attribute: attribute))"
        }
        let (actionsText, actionErrors) = describeActions(element)
        readErrors += actionErrors
        fields.append("AXActions=\(actionsText)")
        report.append(indent + fields.joined(separator: "  "))

        let (status, value) = readAttribute(element, kAXChildrenAttribute)
        if status == .success, let children = value as? [AXUIElement] {
            pending.append(contentsOf: children.reversed().map(Visit.enter))
        } else if status != .noValue && status != .attributeUnsupported {
            let detail = status == .success ? "<expected AX element array>" : describeRead(status, value)
            report.append(indent + "  AXChildren=\(detail)")
            readErrors += 1
        }
    }
    return readErrors
}

func appendSidebarSection(_ window: AXUIElement, maxRows: Int, to report: inout [String]) -> Int {
    let (titleStatus, titleValue) = readAttribute(window, kAXTitleAttribute)
    let windowTitle = describeSidebarRead(titleStatus, titleValue, attribute: kAXTitleAttribute)
    report.append("Window AXTitle: \(windowTitle)")

    guard let outline = findSidebarOutline(in: window) else {
        report.append("Sidebar container: <not found>")
        return 0
    }

    let (childrenStatus, childrenValue) = readAttribute(outline, kAXChildrenAttribute)
    guard childrenStatus == .success, let children = childrenValue as? [AXUIElement] else {
        report.append("Sidebar container: AXOutline (AXChildren=\(describeRead(childrenStatus, childrenValue)))")
        return childrenStatus == .noValue ? 0 : 1
    }

    let allRows = children.filter { stringAttribute($0, kAXRoleAttribute) == kAXRowRole }
    let conversationRows = allRows.filter(rowHasConversationIdentifier)
    let targetRows = conversationRows.isEmpty ? allRows : conversationRows
    let rowKind = conversationRows.isEmpty ? "outline-row" : "conversation"
    let capturedRows = truncateSidebarRows(targetRows, maxRows: maxRows)

    report.append(
        "Sidebar container: AXOutline (total visible rows: \(allRows.count), " +
        "conversation rows: \(conversationRows.count), kind: \(rowKind), " +
        "captured: \(capturedRows.count), maxRows: \(maxRows))"
    )

    var readErrors = 0
    for (index, row) in capturedRows.enumerated() {
        report.append("")
        report.append("### SidebarRow[\(index)]")
        readErrors += appendSidebarRowTree(row, to: &report)
    }
    return readErrors
}

func writeReport(_ report: [String], to output: URL, tempPrefix: String) throws {
    let directory = output.deletingLastPathComponent()
    try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
    )
    let temporary = directory.appendingPathComponent(".\(tempPrefix).\(ProcessInfo.processInfo.processIdentifier).tmp")
    let fd = open(temporary.path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    let payload = Data((report.joined(separator: "\n") + "\n").utf8)
    do {
        try FileHandle(fileDescriptor: fd, closeOnDealloc: true).write(contentsOf: payload)
    } catch {
        unlink(temporary.path)
        throw error
    }
    guard rename(temporary.path, output.path) == 0 else {
        let code = POSIXErrorCode(rawValue: errno) ?? .EIO
        unlink(temporary.path)
        throw POSIXError(code)
    }
}

let options: AXProbeOptions
do {
    options = try AXProbeOptions.parse(CommandLine.arguments)
} catch {
    fail(error.localizedDescription)
}

let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
guard AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary) else {
    fail("辅助功能权限未获授权。请在「系统设置 → 隐私与安全性 → 辅助功能」允许运行命令的终端应用，然后重新运行。")
}

if !options.sidebarOnly {
    print("辅助功能权限已通过。请切到 Gemini，触发授权弹窗并保持打开。")
    for seconds in stride(from: 5, through: 1, by: -1) {
        print("\(seconds)…")
        fflush(stdout)
        Thread.sleep(forTimeInterval: 1)
    }
}

let candidates = NSRunningApplication.runningApplications(withBundleIdentifier: geminiBundleID)
    .filter { !$0.isTerminated }
guard let target = candidates.first else {
    fail("未找到运行中的 Gemini 主客户端（\(geminiBundleID)）。请先打开 Gemini。")
}
guard candidates.count == 1 else {
    let pids = candidates.map { String($0.processIdentifier) }.joined(separator: "、")
    fail("找到多个 Gemini 主客户端实例（\(geminiBundleID)），请关闭多余的实例后重试。PID：\(pids)。")
}

let capturedAt = ISO8601DateFormatter().string(from: Date())
let application = AXUIElementCreateApplication(target.processIdentifier)
let (windowStatus, windowValue) = readAttribute(application, kAXWindowsAttribute)
guard windowStatus == .success else {
    fail("无法读取 Gemini 的 AXWindows（\(describeRead(windowStatus, windowValue))）。请确认 Gemini 窗口已打开。")
}
guard let windows = windowValue as? [AXUIElement], !windows.isEmpty else {
    fail("Gemini 未返回可读取的 AX 窗口。请确认 Gemini 窗口已打开。")
}

let version = target.bundleURL.flatMap { Bundle(url: $0) }?
    .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
var report = [
    options.sidebarOnly ? "# Gemini AXProbe (Sidebar Only, Redacted)" : "# Gemini AXProbe",
    "Captured at: \(capturedAt)",
    "Application: \(target.localizedName ?? "unknown")",
    "Bundle ID: \(target.bundleIdentifier ?? "unknown")",
    "Version: \(version ?? "unknown")",
    "PID: \(target.processIdentifier)",
    "Accessibility trusted: true",
    "AXWindows count: \(windows.count)",
]
var readErrors = 0
for (index, window) in windows.enumerated() {
    report.append("")
    report.append("## AXWindows[\(index)]")
    if options.sidebarOnly {
        readErrors += appendSidebarSection(window, maxRows: options.maxRows, to: &report)
    } else {
        readErrors += appendTree(window, inspectPending: options.pendingDetails, to: &report)
    }
}
report.append("\nRead errors: \(readErrors)")

let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    .appendingPathComponent("probe_output", isDirectory: true)
let outputName = options.sidebarOnly ? "sidebar_tree.txt" : "ax_tree.txt"
let tempPrefix = options.sidebarOnly ? "sidebar_tree" : "ax_tree"
let output = directory.appendingPathComponent(outputName)
do {
    try writeReport(report, to: output, tempPrefix: tempPrefix)
} catch {
    fail("报告写入失败（\(error.localizedDescription)）。")
}

if options.sidebarOnly {
    print("已保存 \(windows.count) 个窗口的侧栏 AX 树（脱敏，最多 \(options.maxRows) 行）：\(output.path)")
} else {
    print("已保存 \(windows.count) 个窗口的 AX 树：\(output.path)")
}
if readErrors > 0 {
    FileHandle.standardError.write(Data("报告有 \(readErrors) 处读取异常，相关节点已标记。\n".utf8))
    exit(2)
}

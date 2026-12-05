import ApplicationServices
import Foundation
import GeminiAccessibility

struct CardLabels {
    let messageColumn = "content"
    let waiting = "正在等待输入"
    let allowID = "tab_stop_允许"
    let cancelID = "tab_stop_取消"
    let allowLabel = "允许"

    // The exact read-only sample and empty argument payload from Phase 1.
    let connectorLabel = "Agent-Workbench-audit"
    let toolHeading = "要运行“Get Me”吗？"
    let toolPrompt = "Allow Gemini to run Get Me on your machine?"
    let detailsLabel = "Details"
    let emptyArguments = "{}"
}

struct Transcript {
    let pane: AXUIElement
    let scrollArea: AXUIElement
    let list: AXUIElement
}

struct CardIdentity: Equatable {
    let row: AXUIElement
    let card: AXUIElement
    let button: AXUIElement
}

enum CardScan {
    case unavailable
    case clear
    case manual(String)
    case match(CardIdentity)
}

enum AX {
    static func text(_ node: AXUIElement, _ key: String) -> String? {
        let (status, value) = readAttribute(node, key)
        return status == .success ? value as? String : nil
    }

    static func role(_ node: AXUIElement) -> String? { text(node, kAXRoleAttribute) }

    static func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
        let (status, rawValue) = readAttribute(node, key)
        guard status == .success, let rawValue, CFGetTypeID(rawValue) == AXUIElementGetTypeID() else {
            return nil
        }
        return (rawValue as! AXUIElement)
    }

    static func children(_ node: AXUIElement) -> [AXUIElement]? {
        let (status, value) = readAttribute(node, kAXChildrenAttribute)
        switch status {
        case .success: return value as? [AXUIElement]
        case .noValue, .attributeUnsupported: return []
        default: return nil
        }
    }

    static func children(_ node: AXUIElement, role expected: String) -> [AXUIElement]? {
        guard let children = children(node) else { return nil }
        var result: [AXUIElement] = []
        for child in children {
            guard let role = role(child) else { return nil }
            if role == expected { result.append(child) }
        }
        return result
    }

    static func canPress(_ button: AXUIElement) -> Bool {
        let (status, value) = readAttribute(button, kAXEnabledAttribute)
        guard status == .success, let value, CFGetTypeID(value) == CFBooleanGetTypeID(),
              CFEqual(value, kCFBooleanTrue) else { return false }
        var actions: CFArray?
        return AXUIElementCopyActionNames(button, &actions) == .success
            && (actions as? [String] ?? []).contains(kAXPressAction)
    }
}

struct CardMatcher {
    let labels = CardLabels()

    func transcript(in window: AXUIElement) -> Transcript? {
        guard let hosting = AX.children(window, role: kAXGroupRole),
              let splits = descendants(hosting, role: kAXSplitGroupRole),
              let panes = descendants(splits, role: kAXGroupRole) else { return nil }
        var result: Transcript?
        for pane in panes {
            guard let scrolls = AX.children(pane, role: kAXScrollAreaRole) else { return nil }
            for scroll in scrolls {
                guard let groups = AX.children(scroll, role: kAXGroupRole) else { return nil }
                for list in groups {
                    guard let columns = AX.children(list, role: kAXColumnRole) else { return nil }
                    guard columns.contains(where: {
                        AX.text($0, kAXIdentifierAttribute) == labels.messageColumn
                    }) else { continue }
                    guard result == nil else { return nil }
                    result = Transcript(pane: pane, scrollArea: scroll, list: list)
                }
            }
        }
        return result
    }

    private func descendants(_ roots: [AXUIElement], role: String) -> [AXUIElement]? {
        var result: [AXUIElement] = []
        for root in roots {
            guard let children = AX.children(root, role: role) else { return nil }
            result.append(contentsOf: children)
        }
        return result
    }

    func scan(_ transcript: Transcript) -> CardScan {
        guard let children = AX.children(transcript.list) else { return .unavailable }
        for row in children.reversed() {
            guard let role = AX.role(row) else { return .unavailable }
            guard role == kAXRowRole else { continue }
            guard let cells = AX.children(row, role: kAXCellRole),
                  let groups = descendants(cells, role: kAXGroupRole) else { return .unavailable }
            guard !groups.isEmpty else { continue }
            guard cells.count == 1, groups.count == 1, let message = groups.first else {
                return .manual("尾部消息结构有歧义")
            }
            return scan(row: row, message: message, pane: transcript.pane)
        }
        return .unavailable
    }

    private func scan(row: AXUIElement, message: AXUIElement, pane: AXUIElement) -> CardScan {
        guard let statusNodes = AX.children(message, role: kAXStaticTextRole),
              let wrappers = AX.children(message, role: kAXGroupRole),
              let groups = descendants(wrappers, role: kAXGroupRole) else { return .unavailable }
        let waitingText = statusNodes.compactMap { AX.text($0, kAXValueAttribute) }
        guard waitingText.count == statusNodes.count else { return .unavailable }
        guard waitingText.contains(labels.waiting) else { return .clear }

        var candidates: [(AXUIElement, AXUIElement)] = []
        for group in groups {
            guard let buttons = AX.children(group, role: kAXButtonRole) else { return .unavailable }
            let allow = buttons.filter { AX.text($0, kAXIdentifierAttribute) == labels.allowID }
            let cancel = buttons.filter { AX.text($0, kAXIdentifierAttribute) == labels.cancelID }
            guard !allow.isEmpty || !cancel.isEmpty else { continue }
            guard buttons.count == 2, allow.count == 1, cancel.count == 1, let button = allow.first else {
                return .manual("确认按钮不唯一")
            }
            candidates.append((group, button))
        }
        guard candidates.count == 1, let (card, button) = candidates.first else {
            return .manual("等待输入，未找到唯一确认卡片")
        }
        let buttonLabel = AX.text(button, kAXDescriptionAttribute)?
            .split(whereSeparator: { $0 == "，" || $0 == "," }).first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard buttonLabel == labels.allowLabel,
              let headings = AX.children(card, role: kAXHeadingRole),
              headings.count == 1,
              headings.first.flatMap({ AX.text($0, kAXDescriptionAttribute) }) == labels.toolHeading,
              AX.text(card, kAXDescriptionAttribute) == labels.toolHeading,
              let textNodes = AX.children(card, role: kAXStaticTextRole),
              textNodes.count == 3,
              textNodes.compactMap({ AX.text($0, kAXValueAttribute) })
                == [labels.toolPrompt, labels.detailsLabel, labels.emptyArguments],
              let paneButtons = AX.children(pane, role: kAXButtonRole),
              paneButtons.filter({ AX.text($0, kAXDescriptionAttribute) == labels.connectorLabel }).count == 1
        else {
            return .manual("检测到待确认卡片，请人工确认")
        }
        return .match(CardIdentity(row: row, card: card, button: button))
    }
}

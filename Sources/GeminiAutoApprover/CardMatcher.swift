import ApplicationServices
import Foundation
import GeminiAccessibility

struct CardLabels {
    let messageColumn = "content"
    let waiting = "正在等待输入"
    let allowID = "tab_stop_允许"
    let cancelID = "tab_stop_取消"
    let rejectID = "tab_stop_拒绝"
    let allowLabel = "允许"
    let allowEnID = "tab_stop_Allow"
    let cancelEnID = "tab_stop_Cancel"
    let denyEnID = "tab_stop_Deny"
    let allowEnLabel = "Allow"
    let allowOnceID = "tab_stop_允许一次"
    let disallowID = "tab_stop_不允许"
    let alwaysAllowID = "tab_stop_始终允许"
    let allowOnceLabel = "允许一次"
    let allowOnceEnID = "tab_stop_Allow once"
    let disallowEnID = "tab_stop_Don't allow"
    let alwaysAllowEnID = "tab_stop_Always allow"
    let allowOnceEnLabel = "Allow once"
    let continueID = "tab_stop_继续"
    let stopID = "tab_stop_停止"
    let continueLabel = "继续"
    let continueEnID = "tab_stop_Continue"
    let stopEnID = "tab_stop_Stop"
    let continueEnLabel = "Continue"
}

enum ButtonMatch: Equatable {
    case none
    case matched(confirmIndex: Int, expectedLabel: String, rejects: Bool, controls: CardSample.Controls)
    case ambiguous
}

struct Transcript {
    let scrollArea: AXUIElement
    let list: AXUIElement
}

struct CardIdentity: Equatable {
    let row: AXUIElement
    let card: AXUIElement
    let button: AXUIElement
}

// Kept only for the two scans, never stored in the observation history or log.
struct CardContent: Equatable {
    let heading: String?
    let text: [String]
    let rejects: Bool
    let networkNotice: Bool
    let controls: CardSample.Controls
    let confirmID: String
    let confirmLabel: String

    init(heading: String?, text: [String], rejects: Bool, networkNotice: Bool,
         controls: CardSample.Controls = .allowCancel,
         confirmID: String = "tab_stop_允许",
         confirmLabel: String = "允许") {
        self.heading = heading
        self.text = text
        self.rejects = rejects
        self.networkNotice = networkNotice
        self.controls = controls
        self.confirmID = confirmID
        self.confirmLabel = confirmLabel
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.rejects == rhs.rejects && lhs.networkNotice == rhs.networkNotice
            && lhs.controls == rhs.controls
            && lhs.confirmID.utf8.elementsEqual(rhs.confirmID.utf8)
            && lhs.confirmLabel.utf8.elementsEqual(rhs.confirmLabel.utf8)
            && lhs.heading.map { Array($0.utf8) } == rhs.heading.map { Array($0.utf8) }
            && lhs.text.elementsEqual(rhs.text) { $0.utf8.elementsEqual($1.utf8) }
    }
}

enum CardScan {
    case unavailable
    case clear
    case manual(String, sample: CardSample? = nil)
    case pending(CardIdentity, CardContent, PermissionCard, CardSample)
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

    static func press(_ button: AXUIElement) -> AXError {
        AXUIElementPerformAction(button, kAXPressAction as CFString)
    }
}

struct CardMatcher {
    let labels = CardLabels()

    func transcript(in window: AXUIElement) -> Transcript? {
        guard let panes = panes(in: window) else { return nil }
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
                    result = Transcript(scrollArea: scroll, list: list)
                }
            }
        }
        return result
    }

    private func panes(in window: AXUIElement) -> [AXUIElement]? {
        guard let hosting = AX.children(window, role: kAXGroupRole),
              let splits = descendants(hosting, role: kAXSplitGroupRole) else { return nil }
        return descendants(splits, role: kAXGroupRole)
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
            return scan(row: row, message: message)
        }
        return .unavailable
    }

    func previousRowIsRetired(_ previous: CardIdentity, before current: CardIdentity? = nil, in transcript: Transcript) -> Bool {
        guard let rows = AX.children(transcript.list),
              let previousIndex = rows.firstIndex(of: previous.row),
              rows.lastIndex(of: previous.row) == previousIndex,
              AX.role(previous.row) == kAXRowRole,
              let cells = AX.children(previous.row, role: kAXCellRole), cells.count == 1,
              let groups = descendants(cells, role: kAXGroupRole), groups.count == 1,
              let message = groups.first else { return false }
        if let current {
            guard let currentIndex = rows.firstIndex(of: current.row), previousIndex < currentIndex else { return false }
        }
        let (status, value) = readAttribute(message, kAXChildrenAttribute)
        guard status == .success, let nodes = value as? [AXUIElement], !nodes.isEmpty else { return false }
        guard waitingForInput(among: nodes) == false else { return false }
        for wrapper in nodes {
            guard let role = AX.role(wrapper) else { return false }
            if role == kAXGroupRole {
                let (status, children) = readAttribute(wrapper, kAXChildrenAttribute)
                guard status == .success, let children = children as? [AXUIElement],
                      !children.contains(previous.card) else { return false }
            }
        }
        return true
    }

    private func waitingForInput(among nodes: [AXUIElement]) -> Bool? {
        var waiting = false
        for node in nodes {
            guard let role = AX.role(node) else { return nil }
            if role == kAXStaticTextRole {
                guard let text = AX.text(node, kAXValueAttribute) else { return nil }
                waiting = waiting || text == labels.waiting
            }
        }
        return waiting
    }

    static func confirmLabel(from description: String?) -> String? {
        description?
            .split(whereSeparator: { $0 == "，" || $0 == "," }).first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func matchButtons(ids: [String?], labels: CardLabels = CardLabels()) -> ButtonMatch {
        let hasAllowZhGroup = ids.contains(labels.allowID) || ids.contains(labels.cancelID) || ids.contains(labels.rejectID)
        let hasAllowEnGroup = ids.contains(labels.allowEnID) || ids.contains(labels.cancelEnID) || ids.contains(labels.denyEnID)
        let hasAllowThreeZhGroup = ids.contains(labels.allowOnceID) || ids.contains(labels.disallowID) || ids.contains(labels.alwaysAllowID)
        let hasAllowThreeEnGroup = ids.contains(labels.allowOnceEnID) || ids.contains(labels.disallowEnID) || ids.contains(labels.alwaysAllowEnID)
        let hasContinueZhGroup = ids.contains(labels.continueID) || ids.contains(labels.stopID)
        let hasContinueEnGroup = ids.contains(labels.continueEnID) || ids.contains(labels.stopEnID)
        let activeGroupCount = (hasAllowZhGroup ? 1 : 0)
            + (hasAllowEnGroup ? 1 : 0)
            + (hasAllowThreeZhGroup ? 1 : 0)
            + (hasAllowThreeEnGroup ? 1 : 0)
            + (hasContinueZhGroup ? 1 : 0)
            + (hasContinueEnGroup ? 1 : 0)
        guard activeGroupCount > 0 else { return .none }
        guard activeGroupCount == 1 else { return .ambiguous }

        if hasAllowZhGroup || hasAllowEnGroup {
            let allowID = hasAllowEnGroup ? labels.allowEnID : labels.allowID
            let cancelID = hasAllowEnGroup ? labels.cancelEnID : labels.cancelID
            let rejectID = hasAllowEnGroup ? labels.denyEnID : labels.rejectID
            let expectedLabel = hasAllowEnGroup ? labels.allowEnLabel : labels.allowLabel
            let firstAllow = ids.firstIndex(of: allowID)
            let dismissals = ids.compactMap { $0 }.filter { $0 == cancelID || $0 == rejectID }
            guard ids.count == 2, let firstAllow, dismissals.count == 1 else { return .ambiguous }
            let rejects = dismissals[0] == rejectID
            return .matched(
                confirmIndex: firstAllow,
                expectedLabel: expectedLabel,
                rejects: rejects,
                controls: rejects ? .allowReject : .allowCancel
            )
        }

        if hasAllowThreeZhGroup || hasAllowThreeEnGroup {
            // Default to one-time approval so unattended mode never permanently allowlists tools.
            let allowOnceID = hasAllowThreeEnGroup ? labels.allowOnceEnID : labels.allowOnceID
            let disallowID = hasAllowThreeEnGroup ? labels.disallowEnID : labels.disallowID
            let alwaysAllowID = hasAllowThreeEnGroup ? labels.alwaysAllowEnID : labels.alwaysAllowID
            let expectedLabel = hasAllowThreeEnGroup ? labels.allowOnceEnLabel : labels.allowOnceLabel
            let firstAllowOnce = ids.firstIndex(of: allowOnceID)
            let disallows = ids.compactMap { $0 }.filter { $0 == disallowID }
            let alwaysAllows = ids.compactMap { $0 }.filter { $0 == alwaysAllowID }
            guard ids.count == 3, let firstAllowOnce, disallows.count == 1, alwaysAllows.count == 1 else {
                return .ambiguous
            }
            return .matched(
                confirmIndex: firstAllowOnce,
                expectedLabel: expectedLabel,
                rejects: false,
                controls: .allowOnce
            )
        }

        let confirmID = hasContinueEnGroup ? labels.continueEnID : labels.continueID
        let stopID = hasContinueEnGroup ? labels.stopEnID : labels.stopID
        let expectedLabel = hasContinueEnGroup ? labels.continueEnLabel : labels.continueLabel
        let firstContinue = ids.firstIndex(of: confirmID)
        let stops = ids.compactMap { $0 }.filter { $0 == stopID }
        guard ids.count == 2, let firstContinue, stops.count == 1 else { return .ambiguous }
        return .matched(
            confirmIndex: firstContinue,
            expectedLabel: expectedLabel,
            rejects: false,
            controls: .continueStop
        )
    }

    private func scan(row: AXUIElement, message: AXUIElement) -> CardScan {
        guard let nodes = AX.children(message), let waiting = waitingForInput(among: nodes) else { return .unavailable }
        guard waiting else { return .clear }
        var candidate: (card: AXUIElement, button: AXUIElement, wrapperIndex: Int, confirmID: String, expectedLabel: String, rejects: Bool, controls: CardSample.Controls)?
        for (index, wrapper) in nodes.enumerated() where AX.role(wrapper) == kAXGroupRole {
            guard let groups = AX.children(wrapper, role: kAXGroupRole) else { return .unavailable }
            for group in groups {
                guard let buttons = AX.children(group, role: kAXButtonRole) else { return .unavailable }
                let ids = buttons.map { AX.text($0, kAXIdentifierAttribute) }
                switch Self.matchButtons(ids: ids, labels: labels) {
                case .none:
                    continue
                case .ambiguous:
                    return .manual("无法核验唯一的确认和取消按钮", sample: CardSample(controls: .ambiguous))
                case .matched(let confirmIndex, let expectedLabel, let rejects, let controls):
                    guard candidate == nil, let confirmID = ids[confirmIndex] else {
                        return .manual("无法核验唯一的确认和取消按钮", sample: CardSample(controls: .ambiguous))
                    }
                    candidate = (group, buttons[confirmIndex], index, confirmID, expectedLabel, rejects, controls)
                }
            }
        }
        guard let (card, button, wrapperIndex, confirmID, expectedLabel, rejects, controls) = candidate else {
            return .manual("等待输入，未找到唯一确认卡片", sample: CardSample(controls: .missing))
        }
        let buttonLabel = Self.confirmLabel(from: AX.text(button, kAXDescriptionAttribute))
        guard buttonLabel == expectedLabel,
              let headings = AX.children(card, role: kAXHeadingRole),
              headings.count <= 1,
              let textNodes = AX.children(card, role: kAXStaticTextRole) else {
            return .manual("已发现待确认卡片，标题或按钮无法核验", sample: CardSample(controls: .unreadable))
        }
        let heading = headings.first.flatMap { AX.text($0, kAXDescriptionAttribute) }
        let text = textNodes.compactMap { AX.text($0, kAXValueAttribute) }
        guard text.count == textNodes.count, headings.isEmpty || heading != nil else { return .unavailable }
        let networkNotice = rejects && heading == "运行命令" && wrapperIndex > 0
            && hasNetworkNotice(in: nodes[wrapperIndex - 1])
        let permission = PermissionCard.classify(heading: heading, text: text, networkNotice: networkNotice)
        let sample = CardSample(controls: controls, heading: heading != nil,
                                textFields: text.count, details: text.contains("Details") || text.contains("详细信息"),
                                networkNotice: networkNotice, permission: permission)
        let content = CardContent(heading: heading, text: text, rejects: rejects, networkNotice: networkNotice,
                                  controls: controls, confirmID: confirmID, confirmLabel: expectedLabel)
        return .pending(CardIdentity(row: row, card: card, button: button), content, permission, sample)
    }

    private func hasNetworkNotice(in group: AXUIElement) -> Bool {
        guard AX.role(group) == kAXGroupRole, let fields = AX.children(group, role: kAXTextAreaRole),
              fields.count == 1, let field = fields.first,
              let text = AX.text(field, kAXValueAttribute) else { return false }
        return text.hasPrefix("我需要运行一个需要网络访问权限的命令。")
    }
}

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

    func isAuthorizationIdentifier(_ id: String) -> Bool {
        id == allowID || id == cancelID || id == rejectID
            || id == allowEnID || id == cancelEnID || id == denyEnID
            || id == allowOnceID || id == disallowID || id == alwaysAllowID
            || id == allowOnceEnID || id == disallowEnID || id == alwaysAllowEnID
            || id == continueID || id == stopID
            || id == continueEnID || id == stopEnID
    }
}

enum AXTextRead: Equatable {
    case value(String)
    case noValue
    case invalidType
    case error(AXError)

    init(status: AXError, value: CFTypeRef?) {
        switch status {
        case .success:
            if let text = value as? String {
                self = .value(text)
            } else {
                self = .invalidType
            }
        case .noValue:
            self = .noValue
        default:
            self = .error(status)
        }
    }

    var stringValue: String? {
        if case .value(let text) = self { return text }
        return nil
    }

    var isTransientError: Bool {
        if case .error(let code) = self {
            return code != .attributeUnsupported
        }
        return false
    }
}

struct CardButton: Equatable {
    let identifier: AXTextRead
    let description: AXTextRead

    init(identifier: AXTextRead, description: AXTextRead = .noValue) {
        self.identifier = identifier
        self.description = description
    }
}

enum ButtonMatch: Equatable {
    case none
    case matched(
        confirmIndex: Int,
        expectedLabel: String,
        rejects: Bool,
        controls: CardSample.Controls,
        detailPrompt: String? = nil
    )
    case ambiguous
    case unreadable
}

enum ButtonGroupResolution<Button: Equatable>: Equatable {
    case none
    case unreadable
    case ambiguous
    case matched(
        button: Button,
        confirmIndex: Int,
        confirmID: String,
        expectedLabel: String,
        rejects: Bool,
        controls: CardSample.Controls,
        detailPrompt: String? = nil
    )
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
    let detailPrompt: String?

    init(heading: String?, text: [String], rejects: Bool, networkNotice: Bool,
         controls: CardSample.Controls = .allowCancel,
         confirmID: String = "tab_stop_允许",
         confirmLabel: String = "允许",
         detailPrompt: String? = nil) {
        self.heading = heading
        self.text = text
        self.rejects = rejects
        self.networkNotice = networkNotice
        self.controls = controls
        self.confirmID = confirmID
        self.confirmLabel = confirmLabel
        self.detailPrompt = detailPrompt
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.rejects == rhs.rejects && lhs.networkNotice == rhs.networkNotice
            && lhs.controls == rhs.controls
            && lhs.confirmID.utf8.elementsEqual(rhs.confirmID.utf8)
            && lhs.confirmLabel.utf8.elementsEqual(rhs.confirmLabel.utf8)
            && lhs.heading.map { Array($0.utf8) } == rhs.heading.map { Array($0.utf8) }
            && lhs.detailPrompt.map { Array($0.utf8) } == rhs.detailPrompt.map { Array($0.utf8) }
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
    static func textRead(_ node: AXUIElement, _ key: String) -> AXTextRead {
        let (status, value) = readAttribute(node, key)
        return AXTextRead(status: status, value: value)
    }

    static func text(_ node: AXUIElement, _ key: String) -> String? {
        textRead(node, key).stringValue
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

    static func isZhToolDisclosurePrompt(_ prompt: String) -> Bool {
        let prefix = "要允许 Gemini 使用“"
        let suffix = "”吗？"
        guard prompt.hasPrefix(prefix), prompt.hasSuffix(suffix) else { return false }
        let tool = String(prompt.dropFirst(prefix.count).dropLast(suffix.count))
        guard !tool.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              tool.utf8.count <= 160,
              !tool.contains(where: \.isNewline),
              !tool.contains("“"),
              !tool.contains("”") else {
            return false
        }
        return true
    }

    static func matchButtons(ids: [String?], labels: CardLabels = CardLabels()) -> ButtonMatch {
        matchButtons(
            buttons: ids.map { CardButton(identifier: $0.map(AXTextRead.value) ?? .noValue) },
            labels: labels
        )
    }

    static func matchButtons(buttons: [CardButton], labels: CardLabels = CardLabels()) -> ButtonMatch {
        let idValues = buttons.map(\.identifier.stringValue)
        let hasAllowZhGroup = idValues.contains(labels.allowID) || idValues.contains(labels.cancelID) || idValues.contains(labels.rejectID)
        let hasAllowEnGroup = idValues.contains(labels.allowEnID) || idValues.contains(labels.cancelEnID) || idValues.contains(labels.denyEnID)
        let hasAllowThreeZhGroup = idValues.contains(labels.allowOnceID) || idValues.contains(labels.disallowID) || idValues.contains(labels.alwaysAllowID)
        let hasAllowThreeEnGroup = idValues.contains(labels.allowOnceEnID) || idValues.contains(labels.disallowEnID) || idValues.contains(labels.alwaysAllowEnID)
        let hasContinueZhGroup = idValues.contains(labels.continueID) || idValues.contains(labels.stopID)
        let hasContinueEnGroup = idValues.contains(labels.continueEnID) || idValues.contains(labels.stopEnID)
        let activeGroupCount = (hasAllowZhGroup ? 1 : 0)
            + (hasAllowEnGroup ? 1 : 0)
            + (hasAllowThreeZhGroup ? 1 : 0)
            + (hasAllowThreeEnGroup ? 1 : 0)
            + (hasContinueZhGroup ? 1 : 0)
            + (hasContinueEnGroup ? 1 : 0)
        guard activeGroupCount > 0 else { return .none }
        guard activeGroupCount == 1 else { return .ambiguous }
        if buttons.contains(where: { $0.identifier.isTransientError }) {
            return .unreadable
        }
        if buttons.contains(where: { $0.identifier == .invalidType || $0.identifier == .error(.attributeUnsupported) }) {
            return .ambiguous
        }

        if hasAllowZhGroup || hasAllowEnGroup {
            let allowID = hasAllowEnGroup ? labels.allowEnID : labels.allowID
            let cancelID = hasAllowEnGroup ? labels.cancelEnID : labels.cancelID
            let rejectID = hasAllowEnGroup ? labels.denyEnID : labels.rejectID
            let expectedLabel = hasAllowEnGroup ? labels.allowEnLabel : labels.allowLabel
            let firstAllow = buttons.firstIndex { $0.identifier == .value(allowID) }
            let dismissals = buttons.compactMap { button -> String? in
                guard case .value(let id) = button.identifier, id == cancelID || id == rejectID else { return nil }
                return id
            }
            guard buttons.count == 2, let firstAllow, dismissals.count == 1 else { return .ambiguous }
            let rejects = dismissals[0] == rejectID
            return .matched(
                confirmIndex: firstAllow,
                expectedLabel: expectedLabel,
                rejects: rejects,
                controls: rejects ? .allowReject : .allowCancel
            )
        }

        if hasAllowThreeZhGroup {
            // Default to one-time approval so unattended mode never permanently allowlists tools.
            // Verified Gemini 1.159.4.1815 layout: optional leading disclosure button (AXIdentifier=.noValue) at index 0.
            let actionButtons: ArraySlice<(offset: Int, element: CardButton)>
            let disclosureButton: CardButton?
            switch buttons.count {
            case 3:
                actionButtons = Array(buttons.enumerated())[...]
                disclosureButton = nil
            case 4:
                guard buttons[0].identifier == .noValue else { return .ambiguous }
                actionButtons = Array(buttons.enumerated()).dropFirst()
                disclosureButton = buttons[0]
            default:
                return .ambiguous
            }
            let allowOnces = actionButtons.filter { $0.element.identifier == .value(labels.allowOnceID) }
            let disallows = actionButtons.filter { $0.element.identifier == .value(labels.disallowID) }
            let alwaysAllows = actionButtons.filter { $0.element.identifier == .value(labels.alwaysAllowID) }
            guard allowOnces.count == 1, disallows.count == 1, alwaysAllows.count == 1,
                  let allowOnce = allowOnces.first else {
                return .ambiguous
            }
            let detailPrompt: String?
            if let disclosureButton {
                if disclosureButton.description.isTransientError { return .unreadable }
                guard case .value(let prompt) = disclosureButton.description,
                      Self.isZhToolDisclosurePrompt(prompt) else {
                    return .ambiguous
                }
                detailPrompt = prompt
            } else {
                detailPrompt = nil
            }
            return .matched(
                confirmIndex: allowOnce.offset,
                expectedLabel: labels.allowOnceLabel,
                rejects: false,
                controls: .allowOnce,
                detailPrompt: detailPrompt
            )
        }

        if hasAllowThreeEnGroup {
            let allowOnces = buttons.enumerated().filter { $0.element.identifier == .value(labels.allowOnceEnID) }
            let disallows = buttons.filter { $0.identifier == .value(labels.disallowEnID) }
            let alwaysAllows = buttons.filter { $0.identifier == .value(labels.alwaysAllowEnID) }
            guard buttons.count == 3, allowOnces.count == 1, disallows.count == 1, alwaysAllows.count == 1,
                  let allowOnce = allowOnces.first else {
                return .ambiguous
            }
            return .matched(
                confirmIndex: allowOnce.offset,
                expectedLabel: labels.allowOnceEnLabel,
                rejects: false,
                controls: .allowOnce
            )
        }

        let confirmID = hasContinueEnGroup ? labels.continueEnID : labels.continueID
        let stopID = hasContinueEnGroup ? labels.stopEnID : labels.stopID
        let expectedLabel = hasContinueEnGroup ? labels.continueEnLabel : labels.continueLabel
        let firstContinue = buttons.firstIndex { $0.identifier == .value(confirmID) }
        let stops = buttons.filter { $0.identifier == .value(stopID) }
        guard buttons.count == 2, let firstContinue, stops.count == 1 else { return .ambiguous }
        return .matched(
            confirmIndex: firstContinue,
            expectedLabel: expectedLabel,
            rejects: false,
            controls: .continueStop
        )
    }

    static func resolveButtonGroup<Button: Equatable>(
        _ rawButtons: [Button],
        labels: CardLabels = CardLabels(),
        readIdentifier: (Button) -> AXTextRead,
        readDescription: (Button) -> AXTextRead
    ) -> ButtonGroupResolution<Button> {
        let identifiers = rawButtons.map(readIdentifier)
        guard identifiers.contains(where: {
            guard case .value(let id) = $0 else { return false }
            return labels.isAuthorizationIdentifier(id)
        }) else {
            return .none
        }
        let buttons = zip(rawButtons, identifiers).map { button, identifier in
            let description: AXTextRead = identifier == .noValue ? readDescription(button) : .noValue
            return CardButton(identifier: identifier, description: description)
        }
        switch matchButtons(buttons: buttons, labels: labels) {
        case .none:
            return .none
        case .unreadable:
            return .unreadable
        case .ambiguous:
            return .ambiguous
        case .matched(let confirmIndex, let expectedLabel, let rejects, let controls, let detailPrompt):
            guard rawButtons.indices.contains(confirmIndex),
                  case .value(let confirmID) = identifiers[confirmIndex] else {
                return .ambiguous
            }
            return .matched(
                button: rawButtons[confirmIndex],
                confirmIndex: confirmIndex,
                confirmID: confirmID,
                expectedLabel: expectedLabel,
                rejects: rejects,
                controls: controls,
                detailPrompt: detailPrompt
            )
        }
    }

    private func scan(row: AXUIElement, message: AXUIElement) -> CardScan {
        guard let nodes = AX.children(message), let waiting = waitingForInput(among: nodes) else { return .unavailable }
        guard waiting else { return .clear }
        var candidate: (card: AXUIElement, button: AXUIElement, wrapperIndex: Int, confirmID: String, expectedLabel: String, rejects: Bool, controls: CardSample.Controls, detailPrompt: String?)?
        for (index, wrapper) in nodes.enumerated() where AX.role(wrapper) == kAXGroupRole {
            guard let groups = AX.children(wrapper, role: kAXGroupRole) else { return .unavailable }
            for group in groups {
                guard let buttons = AX.children(group, role: kAXButtonRole) else { return .unavailable }
                switch Self.resolveButtonGroup(
                    buttons,
                    labels: labels,
                    readIdentifier: { AX.textRead($0, kAXIdentifierAttribute) },
                    readDescription: { AX.textRead($0, kAXDescriptionAttribute) }
                ) {
                case .none:
                    continue
                case .unreadable:
                    return .unavailable
                case .ambiguous:
                    return .manual("无法核验唯一的确认和取消按钮", sample: CardSample(controls: .ambiguous))
                case .matched(let targetButton, _, let confirmID, let expectedLabel, let rejects, let controls, let detailPrompt):
                    guard candidate == nil else {
                        return .manual("无法核验唯一的确认和取消按钮", sample: CardSample(controls: .ambiguous))
                    }
                    candidate = (group, targetButton, index, confirmID, expectedLabel, rejects, controls, detailPrompt)
                }
            }
        }
        guard let (card, button, wrapperIndex, confirmID, expectedLabel, rejects, controls, detailPrompt) = candidate else {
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
                                  controls: controls, confirmID: confirmID, confirmLabel: expectedLabel,
                                  detailPrompt: detailPrompt)
        return .pending(CardIdentity(row: row, card: card, button: button), content, permission, sample)
    }

    private func hasNetworkNotice(in group: AXUIElement) -> Bool {
        guard AX.role(group) == kAXGroupRole, let fields = AX.children(group, role: kAXTextAreaRole),
              fields.count == 1, let field = fields.first,
              let text = AX.text(field, kAXValueAttribute) else { return false }
        return text.hasPrefix("我需要运行一个需要网络访问权限的命令。")
    }
}

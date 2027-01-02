import ApplicationServices
import CryptoKit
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

    private static let authorizationLabels: Set<String> = [
        "允许", "取消", "拒绝",
        "允许一次", "不允许", "始终允许",
        "继续", "停止",
        "allow", "cancel", "deny",
        "allow once", "don't allow", "always allow",
        "continue", "stop",
    ]

    func isAuthorizationLabel(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if Self.authorizationLabels.contains(trimmed.lowercased()) {
            return true
        }
        if let primary = CardMatcher.confirmLabel(from: trimmed)?.lowercased(),
           Self.authorizationLabels.contains(primary) {
            return true
        }
        return false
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

struct Transcript: Equatable {
    enum Layout: Equatable {
        case table
        case flat
    }

    let scrollArea: AXUIElement
    let list: AXUIElement
    let layout: Layout

    init(scrollArea: AXUIElement, list: AXUIElement, layout: Layout = .table) {
        self.scrollArea = scrollArea
        self.list = list
        self.layout = layout
    }
}

struct CardIdentity: Equatable {
    let row: AXUIElement
    let card: AXUIElement
    let button: AXUIElement
    let requestKind: RequestIdentityKind?
    let requestDigest: Data?

    init(
        row: AXUIElement,
        card: AXUIElement,
        button: AXUIElement,
        requestKind: RequestIdentityKind? = nil,
        requestDigest: Data? = nil
    ) {
        self.row = row
        self.card = card
        self.button = button
        self.requestKind = requestKind
        self.requestDigest = requestDigest
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.row == rhs.row && lhs.card == rhs.card && lhs.button == rhs.button
    }

    /// Returns true ONLY when both identities come from the same comparable representation
    /// and their verified request digests differ. Cross-kind differences (e.g. structured
    /// ServerName+ToolName+Arguments vs display-only Arguments) cannot reliably prove a distinct request.
    func isConfirmedDistinctRequest(from other: Self) -> Bool {
        guard let kind = requestKind,
              let otherKind = other.requestKind,
              kind == otherKind,
              let digest = requestDigest,
              let otherDigest = other.requestDigest else {
            return false
        }
        return digest != otherDigest
    }
}

// Kept only for the two scans, never stored in the observation history or log.
struct CardContent: Equatable {
    enum TextSegment: Equatable {
        case direct(String)
        case nested(String)

        var value: String {
            switch self {
            case .direct(let text), .nested(let text): return text
            }
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.direct(let l), .direct(let r)), (.nested(let l), .nested(let r)):
                return l.utf8.elementsEqual(r.utf8)
            default:
                return false
            }
        }
    }

    enum BodyBlock: Equatable {
        case directText(String, hasLink: Bool = false)
        case directTextArea(String)
        case groupText([String])
        case scrollArea([String])

        var texts: [String] {
            switch self {
            case .directText(let value, _), .directTextArea(let value):
                return [value]
            case .groupText(let values), .scrollArea(let values):
                return values
            }
        }

        var segments: [TextSegment] {
            switch self {
            case .directText(let value, _):
                return [.direct(value)]
            case .directTextArea(let value):
                return [.nested(value)]
            case .groupText(let values), .scrollArea(let values):
                return values.map(TextSegment.nested)
            }
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.directText(let l, let lLink), .directText(let r, let rLink)):
                return lLink == rLink && l.utf8.elementsEqual(r.utf8)
            case (.directTextArea(let l), .directTextArea(let r)):
                return l.utf8.elementsEqual(r.utf8)
            case (.groupText(let l), .groupText(let r)),
                 (.scrollArea(let l), .scrollArea(let r)):
                return l.elementsEqual(r) { $0.utf8.elementsEqual($1.utf8) }
            default:
                return false
            }
        }
    }

    let heading: String?
    let text: [String]
    let nestedText: [String]
    let segments: [TextSegment]
    let blocks: [BodyBlock]
    let rejects: Bool
    let networkNotice: Bool
    let controls: CardSample.Controls
    let confirmID: String
    let confirmLabel: String
    let detailPrompt: String?
    let permission: PermissionCard?

    init(heading: String?, text: [String], nestedText: [String] = [],
         segments: [TextSegment]? = nil, blocks: [BodyBlock]? = nil,
         rejects: Bool, networkNotice: Bool,
         controls: CardSample.Controls = .allowCancel,
         confirmID: String = "tab_stop_允许",
         confirmLabel: String = "允许",
         detailPrompt: String? = nil,
         permission: PermissionCard? = nil) {
        let resolvedSegments = segments
            ?? blocks?.flatMap(\.segments)
            ?? (text.map(TextSegment.direct) + nestedText.map(TextSegment.nested))
        let resolvedBlocks = blocks ?? resolvedSegments.map { segment in
            switch segment {
            case .direct(let value): return .directText(value)
            case .nested(let value): return .scrollArea([value])
            }
        }
        self.heading = heading
        self.text = text
        self.nestedText = nestedText
        self.segments = resolvedSegments
        self.blocks = resolvedBlocks
        self.rejects = rejects
        self.networkNotice = networkNotice
        self.controls = controls
        self.confirmID = confirmID
        self.confirmLabel = confirmLabel
        self.detailPrompt = detailPrompt
        self.permission = permission
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.rejects == rhs.rejects && lhs.networkNotice == rhs.networkNotice
            && lhs.controls == rhs.controls
            && lhs.permission == rhs.permission
            && lhs.confirmID.utf8.elementsEqual(rhs.confirmID.utf8)
            && lhs.confirmLabel.utf8.elementsEqual(rhs.confirmLabel.utf8)
            && lhs.heading.map { Array($0.utf8) } == rhs.heading.map { Array($0.utf8) }
            && lhs.detailPrompt.map { Array($0.utf8) } == rhs.detailPrompt.map { Array($0.utf8) }
            && lhs.segments == rhs.segments
            && lhs.blocks == rhs.blocks
    }
}

enum CardScan {
    case unavailable
    case clear
    case manual(String, sample: CardSample? = nil)
    case pending(CardIdentity, CardContent, PermissionCard, CardSample)
}

struct AXReader {
    let readAttribute: (AXUIElement, String) -> (AXError, CFTypeRef?)

    init(readAttribute: @escaping (AXUIElement, String) -> (AXError, CFTypeRef?) = GeminiAccessibility.readAttribute) {
        self.readAttribute = readAttribute
    }

    func textRead(_ node: AXUIElement, _ key: String) -> AXTextRead {
        let (status, value) = readAttribute(node, key)
        return AXTextRead(status: status, value: value)
    }

    func text(_ node: AXUIElement, _ key: String) -> String? {
        textRead(node, key).stringValue
    }

    func role(_ node: AXUIElement) -> String? { text(node, kAXRoleAttribute) }

    func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
        let (status, rawValue) = readAttribute(node, key)
        guard status == .success, let rawValue, CFGetTypeID(rawValue) == AXUIElementGetTypeID() else {
            return nil
        }
        return (rawValue as! AXUIElement)
    }

    func children(_ node: AXUIElement) -> [AXUIElement]? {
        let (status, value) = readAttribute(node, kAXChildrenAttribute)
        switch status {
        case .success: return value as? [AXUIElement]
        case .noValue, .attributeUnsupported: return []
        default: return nil
        }
    }

    func strictChildren(_ node: AXUIElement) -> [AXUIElement]? {
        let (status, value) = readAttribute(node, kAXChildrenAttribute)
        guard status == .success else { return nil }
        return value as? [AXUIElement]
    }

    func children(_ node: AXUIElement, role expected: String) -> [AXUIElement]? {
        guard let children = children(node) else { return nil }
        var result: [AXUIElement] = []
        for child in children {
            guard let role = role(child) else { return nil }
            if role == expected { result.append(child) }
        }
        return result
    }
}

enum AX {
    private static let live = AXReader()

    static func textRead(_ node: AXUIElement, _ key: String) -> AXTextRead { live.textRead(node, key) }

    static func text(_ node: AXUIElement, _ key: String) -> String? { live.text(node, key) }

    static func role(_ node: AXUIElement) -> String? { live.role(node) }

    static func element(_ node: AXUIElement, _ key: String) -> AXUIElement? { live.element(node, key) }

    static func children(_ node: AXUIElement) -> [AXUIElement]? { live.children(node) }

    static func children(_ node: AXUIElement, role expected: String) -> [AXUIElement]? {
        live.children(node, role: expected)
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
    private static let leafRoles: Set<String> = [
        kAXStaticTextRole,
        kAXButtonRole,
        kAXHeadingRole,
        "AXLink",
        kAXScrollBarRole,
        kAXImageRole,
        kAXTextAreaRole,
        kAXTextFieldRole,
        kAXCheckBoxRole,
        kAXRadioButtonRole,
        kAXPopUpButtonRole,
        kAXSplitterRole,
    ]

    private enum RetirementSubtreeState {
        case activeOrMounted
        case unknown
        case semanticallyEmpty
        case completedContent
    }

    private enum SafeStaticTextChildrenResult {
        case safe
        case activeOrMounted
        case unknown
    }

    private enum TableStepDisclosureMatch {
        case matched(siblingNodesVisited: Int)
        case activeOrMounted
        case unknown
    }

    private enum TableResponseActionBarMatch {
        case matched(childCount: Int)
        case completedButtons(childCount: Int)
        case notActionBar(children: [(element: AXUIElement, preReadRole: String?)])
        case activeOrMounted
        case unknown
    }

    private struct MatchedButtonCandidate {
        let card: AXUIElement
        let button: AXUIElement
        let wrapperIndex: Int
        let confirmID: String
        let expectedLabel: String
        let rejects: Bool
        let controls: CardSample.Controls
        let detailPrompt: String?
    }

    private enum ButtonSearchResult {
        case ok(MatchedButtonCandidate?)
        case unavailable
        case ambiguous
    }

    private enum CardBodyRead {
        case ok([CardContent.BodyBlock])
        case unavailable
        case ambiguous
    }

    let labels = CardLabels()
    private let ax: AXReader

    init(readAttribute: @escaping (AXUIElement, String) -> (AXError, CFTypeRef?) = GeminiAccessibility.readAttribute) {
        self.ax = AXReader(readAttribute: readAttribute)
    }

    func transcript(in window: AXUIElement) -> Transcript? {
        guard let panes = panes(in: window) else { return nil }
        var tableResult: Transcript?
        var tableCount = 0
        for pane in panes {
            guard let scrolls = ax.children(pane, role: kAXScrollAreaRole) else { return nil }
            for scroll in scrolls {
                guard let groups = ax.children(scroll, role: kAXGroupRole) else { return nil }
                for list in groups {
                    guard let columns = ax.children(list, role: kAXColumnRole) else { return nil }
                    guard columns.contains(where: {
                        ax.text($0, kAXIdentifierAttribute) == labels.messageColumn
                    }) else { continue }
                    tableCount += 1
                    tableResult = Transcript(scrollArea: scroll, list: list, layout: .table)
                }
            }
        }
        if tableCount > 0 {
            return tableCount == 1 ? tableResult : nil
        }
        return flatTranscript(in: panes)
    }

    private func flatTranscript(in panes: [AXUIElement]) -> Transcript? {
        var flatResult: Transcript?
        for pane in panes {
            guard let scrolls = ax.children(pane, role: kAXScrollAreaRole) else { return nil }
            var hasComposer = false
            var hasOutline = false
            var paneCandidates: [Transcript] = []
            for scroll in scrolls {
                guard let children = ax.children(scroll) else { return nil }
                var groups: [AXUIElement] = []
                var isComposer = false
                var isOutline = false
                var hasNonTranscriptChild = false
                for child in children {
                    guard let role = ax.role(child) else { return nil }
                    switch role {
                    case kAXTextAreaRole:
                        isComposer = true
                    case kAXOutlineRole:
                        isOutline = true
                    case kAXGroupRole:
                        groups.append(child)
                    case kAXScrollBarRole:
                        break
                    default:
                        hasNonTranscriptChild = true
                    }
                }
                if isComposer { hasComposer = true }
                if isOutline { hasOutline = true }
                guard !isComposer, !isOutline, !hasNonTranscriptChild,
                      groups.count == 1, let list = groups.first else { continue }
                guard let columns = ax.children(list, role: kAXColumnRole) else { return nil }
                guard columns.isEmpty else { continue }
                paneCandidates.append(Transcript(scrollArea: scroll, list: list, layout: .flat))
            }
            guard hasComposer, !hasOutline else { continue }
            for candidate in paneCandidates {
                guard flatResult == nil else { return nil }
                flatResult = candidate
            }
        }
        return flatResult
    }

    private func panes(in window: AXUIElement) -> [AXUIElement]? {
        guard let hosting = ax.children(window, role: kAXGroupRole),
              let splits = descendants(hosting, role: kAXSplitGroupRole) else { return nil }
        return descendants(splits, role: kAXGroupRole)
    }

    private func descendants(_ roots: [AXUIElement], role: String) -> [AXUIElement]? {
        var result: [AXUIElement] = []
        for root in roots {
            guard let children = ax.children(root, role: role) else { return nil }
            result.append(contentsOf: children)
        }
        return result
    }

    func scan(_ transcript: Transcript) -> CardScan {
        switch transcript.layout {
        case .table:
            return scanTable(transcript)
        case .flat:
            return scanFlat(transcript)
        }
    }

    private func scanTable(_ transcript: Transcript) -> CardScan {
        guard let children = ax.children(transcript.list) else { return .unavailable }
        for row in children.reversed() {
            guard let role = ax.role(row) else { return .unavailable }
            guard role == kAXRowRole else { continue }
            guard let cells = ax.children(row, role: kAXCellRole),
                  let groups = descendants(cells, role: kAXGroupRole) else { return .unavailable }
            guard !groups.isEmpty else { continue }
            guard cells.count == 1, groups.count == 1, let message = groups.first else {
                return .manual("尾部消息结构有歧义")
            }
            return scan(row: row, message: message, layout: .table, flatContext: nil)
        }
        return .unavailable
    }

    private func scanFlat(_ transcript: Transcript) -> CardScan {
        guard let children = ax.strictChildren(transcript.list), !children.isEmpty else { return .unavailable }
        for index in children.indices.reversed() {
            let node = children[index]
            guard let role = ax.role(node) else { return .unavailable }
            if role == kAXGroupRole {
                guard let groupChildren = ax.strictChildren(node) else { return .unavailable }
                if groupChildren.isEmpty { continue }
                return scan(row: node, message: node, layout: .flat, flatContext: (children, index))
            }
            if role == kAXStaticTextRole {
                guard let text = ax.text(node, kAXValueAttribute) else { return .unavailable }
                if text == labels.waiting {
                    return .manual("等待输入，未找到唯一确认卡片", sample: CardSample(controls: .missing))
                }
            }
            return .clear
        }
        return .unavailable
    }

    func previousRowIsRetired(_ previous: CardIdentity, before current: CardIdentity? = nil, in transcript: Transcript) -> Bool {
        guard let rows = ax.strictChildren(transcript.list),
              let previousIndex = rows.firstIndex(of: previous.row),
              rows.lastIndex(of: previous.row) == previousIndex else { return false }
        if let current {
            guard let currentIndex = rows.firstIndex(of: current.row),
                  rows.lastIndex(of: current.row) == currentIndex,
                  previousIndex < currentIndex else { return false }
        }
        let message: AXUIElement
        switch transcript.layout {
        case .table:
            guard ax.role(previous.row) == kAXRowRole,
                  let cells = ax.children(previous.row, role: kAXCellRole), cells.count == 1,
                  let groups = descendants(cells, role: kAXGroupRole), groups.count == 1,
                  let resolvedMessage = groups.first else { return false }
            message = resolvedMessage
        case .flat:
            guard ax.role(previous.row) == kAXGroupRole else { return false }
            message = previous.row
        }
        switch inspectRetirementSubtree(in: message, previous: previous, layout: transcript.layout) {
        case .activeOrMounted, .unknown:
            return false
        case .completedContent:
            return true
        case .semanticallyEmpty:
            guard transcript.layout == .flat, let current else { return false }
            return previous.isConfirmedDistinctRequest(from: current)
        }
    }

    private func inspectRetirementSubtree(
        in message: AXUIElement,
        previous: CardIdentity,
        layout: Transcript.Layout,
        maxDepth: Int = 8,
        maxNodes: Int = 256
    ) -> RetirementSubtreeState {
        guard let topNodes = ax.strictChildren(message) else { return .unknown }
        if topNodes.isEmpty { return .semanticallyEmpty }

        var visited = 0
        var hasCompletedContent = false
        var stack: [(element: AXUIElement, depth: Int, topIndex: Int?, preReadRole: String?)] = topNodes
            .enumerated()
            .reversed()
            .map { ($0.element, 1, $0.offset, nil) }

        while let (node, depth, topIndex, preReadRole) = stack.popLast() {
            if node == previous.card || node == previous.button {
                return .activeOrMounted
            }
            visited += 1
            if visited > maxNodes { return .unknown }
            guard let role = preReadRole ?? ax.role(node) else { return .unknown }

            // Only skip verified table-layout native controls; they never count as completion evidence.
            if layout == .table, depth == 1, let topIndex {
                if topIndex == 0, role == kAXButtonRole {
                    switch ax.textRead(node, kAXIdentifierAttribute) {
                    case .value(let id):
                        guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            return .unknown
                        }
                        if labels.isAuthorizationIdentifier(id) {
                            return .activeOrMounted
                        }
                        guard let buttonChildren = ax.children(node) else { return .unknown }
                        if !buttonChildren.isEmpty {
                            guard depth < maxDepth else { return .unknown }
                            for child in buttonChildren.reversed() {
                                stack.append((child, depth + 1, nil, nil))
                            }
                        }
                        hasCompletedContent = true
                        continue
                    case .invalidType, .error:
                        return .unknown
                    case .noValue:
                        switch matchVerifiedTableStepDisclosureButton(
                            node,
                            topNodes: topNodes,
                            previous: previous,
                            remainingNodeBudget: maxNodes - visited,
                            maxDepth: maxDepth
                        ) {
                        case .activeOrMounted:
                            return .activeOrMounted
                        case .unknown:
                            return .unknown
                        case .matched(let siblingNodesVisited):
                            visited += siblingNodesVisited
                            if visited > maxNodes { return .unknown }
                            hasCompletedContent = true
                            if stack.last?.topIndex == 1 {
                                stack.removeLast()
                            }
                            continue
                        }
                    }
                }
                if topIndex > 0, topIndex == topNodes.count - 1, role == kAXGroupRole {
                    switch matchVerifiedTableResponseActionBar(
                        node,
                        previous: previous,
                        remainingNodeBudget: maxNodes - visited
                    ) {
                    case .activeOrMounted:
                        return .activeOrMounted
                    case .unknown:
                        return .unknown
                    case .matched(let childCount):
                        visited += childCount
                        if visited > maxNodes { return .unknown }
                        continue
                    case .completedButtons(let childCount):
                        visited += childCount
                        if visited > maxNodes { return .unknown }
                        hasCompletedContent = true
                        continue
                    case .notActionBar(let children):
                        guard depth < maxDepth else { return .unknown }
                        for child in children.reversed() {
                            stack.append((child.element, depth + 1, nil, child.preReadRole))
                        }
                        continue
                    }
                }
            }

            if Self.leafRoles.contains(role) {
                switch role {
                case kAXScrollBarRole, kAXSplitterRole:
                    continue
                case kAXStaticTextRole:
                    guard case .value(let text) = ax.textRead(node, kAXValueAttribute) else {
                        return .unknown
                    }
                    if text == labels.waiting {
                        return .activeOrMounted
                    }
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        hasCompletedContent = true
                    }
                    guard let textChildren = ax.children(node) else { return .unknown }
                    if !textChildren.isEmpty {
                        guard depth < maxDepth else { return .unknown }
                        for child in textChildren.reversed() {
                            stack.append((child, depth + 1, nil, nil))
                        }
                    }
                case "AXLink":
                    guard let linkChildren = ax.children(node) else { return .unknown }
                    if !linkChildren.isEmpty {
                        guard depth < maxDepth else { return .unknown }
                        for child in linkChildren.reversed() {
                            stack.append((child, depth + 1, nil, nil))
                        }
                    }
                case kAXTextAreaRole, kAXTextFieldRole:
                    guard case .value(let text) = ax.textRead(node, kAXValueAttribute) else {
                        return .unknown
                    }
                    if text == labels.waiting {
                        return .activeOrMounted
                    }
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        hasCompletedContent = true
                    }
                case kAXButtonRole:
                    guard case .value(let id) = ax.textRead(node, kAXIdentifierAttribute),
                          !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        return .unknown
                    }
                    if labels.isAuthorizationIdentifier(id) {
                        return .activeOrMounted
                    }
                    guard let buttonChildren = ax.children(node) else { return .unknown }
                    if !buttonChildren.isEmpty {
                        guard depth < maxDepth else { return .unknown }
                        for child in buttonChildren.reversed() {
                            stack.append((child, depth + 1, nil, nil))
                        }
                    }
                    hasCompletedContent = true
                case kAXHeadingRole:
                    let descRead = ax.textRead(node, kAXDescriptionAttribute)
                    if descRead.isTransientError { return .unknown }
                    if case .value(let desc) = descRead,
                       !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        hasCompletedContent = true
                    }
                    guard let headingChildren = ax.children(node) else { return .unknown }
                    if !headingChildren.isEmpty {
                        guard depth < maxDepth else { return .unknown }
                        for child in headingChildren.reversed() {
                            stack.append((child, depth + 1, nil, nil))
                        }
                    }
                default:
                    continue
                }
                continue
            }

            guard depth < maxDepth else { return .unknown }
            guard let children = ax.strictChildren(node) else { return .unknown }
            for child in children.reversed() {
                stack.append((child, depth + 1, nil, nil))
            }
        }

        return hasCompletedContent ? .completedContent : .semanticallyEmpty
    }

    private func isUnsetTextAttribute(_ read: AXTextRead) -> Bool {
        read == .noValue || read == .error(.attributeUnsupported)
    }

    private static let retirementLabelSeparators: Set<Character> = [
        ",", "，", ";", "；", "(", "（", "[", "【", "·", ":", "：", "|", "/", "-", "—", "–", "?", "？", "!",
    ]

    private func isDisallowedRetirementDisclosureDescription(_ description: String) -> Bool {
        let normalized = description
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !normalized.isEmpty else { return true }
        if normalized.contains(labels.waiting)
            || labels.isAuthorizationLabel(normalized)
            || Self.isZhToolDisclosurePrompt(normalized) {
            return true
        }
        if let leading = normalized.split(whereSeparator: { Self.retirementLabelSeparators.contains($0) }).first {
            let trimmedLeading = leading.trimmingCharacters(in: .whitespacesAndNewlines)
            if labels.isAuthorizationLabel(trimmedLeading) {
                return true
            }
        }
        if normalized.hasPrefix("要允许")
            || normalized.hasPrefix("是否允许")
            || normalized.hasPrefix("允许 Gemini")
            || normalized.hasPrefix("允许Gemini")
            || normalized.hasPrefix("要运行")
            || normalized.hasPrefix("是否运行")
            || normalized.contains("允许 Gemini")
            || normalized.contains("允许Gemini")
            || ((normalized.hasPrefix("允许") || normalized.contains("要允许"))
                && (normalized.contains("吗") || normalized.contains("?") || normalized.contains("？"))) {
            return true
        }
        let lower = normalized.lowercased()
        if lower.hasPrefix("allow gemini")
            || lower.contains("allow gemini to ")
            || lower.hasPrefix("do you want to allow")
            || lower.hasPrefix("would you like to allow")
            || ((lower.hasPrefix("allow ") || lower.hasPrefix("run "))
                && (lower.contains("?") || lower.contains("？"))) {
            return true
        }
        return false
    }

    private func inspectSafeTableStaticTextChildren(
        _ textNode: AXUIElement,
        depth: Int,
        previous: CardIdentity,
        visited: inout Int,
        maxDepth: Int,
        maxNodes: Int
    ) -> SafeStaticTextChildrenResult {
        guard let initialChildren = ax.children(textNode) else { return .unknown }
        if initialChildren.isEmpty { return .safe }
        guard depth < maxDepth else { return .unknown }

        var stack: [(element: AXUIElement, depth: Int)] = initialChildren.reversed().map { ($0, depth + 1) }
        while let (child, childDepth) = stack.popLast() {
            if child == previous.card || child == previous.button {
                return .activeOrMounted
            }
            visited += 1
            if visited > maxNodes { return .unknown }
            guard let role = ax.role(child) else { return .unknown }
            guard role == "AXLink" else {
                return .unknown
            }
            guard let grandChildren = ax.children(child) else { return .unknown }
            if !grandChildren.isEmpty {
                guard childDepth < maxDepth else { return .unknown }
                for grandChild in grandChildren.reversed() {
                    stack.append((grandChild, childDepth + 1))
                }
            }
        }
        return .safe
    }

    private func matchVerifiedTableStepDisclosureButton(
        _ node: AXUIElement,
        topNodes: [AXUIElement],
        previous: CardIdentity,
        remainingNodeBudget: Int,
        maxDepth: Int
    ) -> TableStepDisclosureMatch {
        guard topNodes.count >= 2,
              isUnsetTextAttribute(ax.textRead(node, kAXTitleAttribute)) else {
            return .unknown
        }
        guard let buttonChildren = ax.children(node) else { return .unknown }
        if buttonChildren.contains(where: { $0 == previous.card || $0 == previous.button }) {
            return .activeOrMounted
        }
        guard buttonChildren.isEmpty else { return .unknown }
        guard case .value(let value) = ax.textRead(node, kAXValueAttribute),
              value == "已收起" || value == "已展开" else {
            return .unknown
        }
        guard case .value(let description) = ax.textRead(node, kAXDescriptionAttribute) else {
            return .unknown
        }
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.utf8.count <= 200,
              !trimmed.contains(where: \.isNewline),
              !isDisallowedRetirementDisclosureDescription(trimmed) else {
            return .unknown
        }

        let nextSibling = topNodes[1]
        if nextSibling == previous.card || nextSibling == previous.button {
            return .activeOrMounted
        }
        var siblingVisited = 1
        guard siblingVisited <= remainingNodeBudget,
              let nextRole = ax.role(nextSibling) else {
            return .unknown
        }
        if nextRole == kAXStaticTextRole {
            guard case .value(let text) = ax.textRead(nextSibling, kAXValueAttribute) else {
                return .unknown
            }
            if text == labels.waiting {
                return .activeOrMounted
            }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .unknown
            }
            switch inspectSafeTableStaticTextChildren(
                nextSibling,
                depth: 1,
                previous: previous,
                visited: &siblingVisited,
                maxDepth: maxDepth,
                maxNodes: remainingNodeBudget
            ) {
            case .safe:
                return .matched(siblingNodesVisited: siblingVisited)
            case .activeOrMounted:
                return .activeOrMounted
            case .unknown:
                return .unknown
            }
        }
        if nextRole == kAXGroupRole {
            return inspectVerifiedTableStepListGroup(
                nextSibling,
                previous: previous,
                visited: &siblingVisited,
                maxDepth: maxDepth,
                maxNodes: remainingNodeBudget
            )
        }
        return .unknown
    }

    private func inspectVerifiedTableStepListGroup(
        _ group: AXUIElement,
        previous: CardIdentity,
        visited: inout Int,
        maxDepth: Int,
        maxNodes: Int
    ) -> TableStepDisclosureMatch {
        guard let initialChildren = ax.strictChildren(group), !initialChildren.isEmpty else {
            return .unknown
        }
        var hasStepText = false
        var stack: [(element: AXUIElement, depth: Int)] = initialChildren.reversed().map { ($0, 2) }

        while let (node, depth) = stack.popLast() {
            if node == previous.card || node == previous.button {
                return .activeOrMounted
            }
            visited += 1
            if visited > maxNodes { return .unknown }
            guard let role = ax.role(node) else { return .unknown }

            switch role {
            case kAXStaticTextRole:
                guard case .value(let text) = ax.textRead(node, kAXValueAttribute) else {
                    return .unknown
                }
                if text == labels.waiting {
                    return .activeOrMounted
                }
                switch inspectSafeTableStaticTextChildren(
                    node,
                    depth: depth,
                    previous: previous,
                    visited: &visited,
                    maxDepth: maxDepth,
                    maxNodes: maxNodes
                ) {
                case .safe:
                    break
                case .activeOrMounted:
                    return .activeOrMounted
                case .unknown:
                    return .unknown
                }
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    hasStepText = true
                }
            case kAXGroupRole:
                guard depth < maxDepth,
                      let children = ax.strictChildren(node),
                      !children.isEmpty else {
                    return .unknown
                }
                for child in children.reversed() {
                    stack.append((child, depth + 1))
                }
            default:
                return .unknown
            }
        }
        return hasStepText ? .matched(siblingNodesVisited: visited) : .unknown
    }

    private func matchVerifiedTableResponseActionBar(
        _ group: AXUIElement,
        previous: CardIdentity,
        remainingNodeBudget: Int
    ) -> TableResponseActionBarMatch {
        let groupID = ax.textRead(group, kAXIdentifierAttribute)
        if groupID.isTransientError || groupID == .invalidType {
            return .unknown
        }
        guard let children = ax.strictChildren(group) else {
            return .unknown
        }
        guard groupID == .noValue, children.count == 4 else {
            return .notActionBar(children: children.map { ($0, nil) })
        }
        if children.contains(where: { $0 == previous.card || $0 == previous.button }) {
            return .activeOrMounted
        }
        guard children.count <= remainingNodeBudget else {
            return .unknown
        }
        var childRoles: [String] = []
        childRoles.reserveCapacity(4)
        for child in children {
            guard let childRole = ax.role(child) else {
                return .unknown
            }
            childRoles.append(childRole)
        }
        guard childRoles.allSatisfy({ $0 == kAXButtonRole }) else {
            return .notActionBar(children: zip(children, childRoles).map { ($0, Optional($1)) })
        }
        for child in children {
            guard let buttonChildren = ax.children(child) else {
                return .unknown
            }
            if buttonChildren.contains(where: { $0 == previous.card || $0 == previous.button }) {
                return .activeOrMounted
            }
            guard buttonChildren.isEmpty else {
                return .unknown
            }
        }
        var idReads: [AXTextRead] = []
        idReads.reserveCapacity(4)
        for child in children {
            let idRead = ax.textRead(child, kAXIdentifierAttribute)
            switch idRead {
            case .value(let id):
                guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return .unknown
                }
                if labels.isAuthorizationIdentifier(id) {
                    return .activeOrMounted
                }
            case .noValue:
                break
            case .invalidType, .error:
                return .unknown
            }
            idReads.append(idRead)
        }
        if idReads.allSatisfy({
            if case .value = $0 { return true }
            return false
        }) {
            return .completedButtons(childCount: children.count)
        }
        let verifiedSiblings: [(index: Int, id: String, description: String)] = [
            (0, "thumb-up-unselected", "Good response"),
            (1, "thumb-down-unselected", "Bad response"),
            (2, "copy-button", "Copy response"),
        ]
        for expected in verifiedSiblings {
            guard idReads[expected.index] == .value(expected.id),
                  ax.textRead(children[expected.index], kAXDescriptionAttribute) == .value(expected.description) else {
                return .unknown
            }
        }
        let moreActions = children[3]
        guard idReads[3] == .noValue,
              ax.textRead(moreActions, kAXDescriptionAttribute) == .value("More actions"),
              isUnsetTextAttribute(ax.textRead(moreActions, kAXValueAttribute)),
              isUnsetTextAttribute(ax.textRead(moreActions, kAXTitleAttribute)) else {
            return .unknown
        }
        return .matched(childCount: children.count)
    }

    private func waitingForInput(among nodes: [AXUIElement]) -> Bool? {
        var waiting = false
        for node in nodes {
            guard let role = ax.role(node) else { return nil }
            if role == kAXStaticTextRole {
                guard let text = ax.text(node, kAXValueAttribute) else { return nil }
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
        guard activeGroupCount > 0 else {
            return buttons.contains(where: { $0.identifier.isTransientError }) ? .unreadable : .none
        }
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
        if identifiers.contains(where: \.isTransientError) {
            return .unreadable
        }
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

    private func findUniqueButtonGroup(
        in message: AXUIElement,
        nodes: [AXUIElement],
        maxDepth: Int = 6,
        maxGroups: Int = 64
    ) -> ButtonSearchResult {
        var candidate: MatchedButtonCandidate?
        var visited = 0

        func inspect(_ group: AXUIElement, wrapperIndex: Int) -> (early: ButtonSearchResult?, childGroups: [AXUIElement]) {
            guard let children = ax.strictChildren(group) else { return (.unavailable, []) }
            var buttons: [AXUIElement] = []
            var childGroups: [AXUIElement] = []
            for child in children {
                guard let role = ax.role(child) else { return (.unavailable, []) }
                if role == kAXButtonRole {
                    buttons.append(child)
                } else if role == kAXGroupRole {
                    childGroups.append(child)
                }
            }
            switch Self.resolveButtonGroup(
                buttons,
                labels: labels,
                readIdentifier: { ax.textRead($0, kAXIdentifierAttribute) },
                readDescription: { ax.textRead($0, kAXDescriptionAttribute) }
            ) {
            case .none:
                return (nil, childGroups)
            case .unreadable:
                return (.unavailable, [])
            case .ambiguous:
                return (.ambiguous, [])
            case .matched(let targetButton, _, let confirmID, let expectedLabel, let rejects, let controls, let detailPrompt):
                guard candidate == nil else { return (.ambiguous, []) }
                candidate = MatchedButtonCandidate(
                    card: group,
                    button: targetButton,
                    wrapperIndex: wrapperIndex,
                    confirmID: confirmID,
                    expectedLabel: expectedLabel,
                    rejects: rejects,
                    controls: controls,
                    detailPrompt: detailPrompt
                )
                return (nil, childGroups)
            }
        }

        let rootInspection = inspect(message, wrapperIndex: 0)
        if let early = rootInspection.early {
            return early
        }

        for (wrapperIndex, wrapper) in nodes.enumerated() {
            guard let role = ax.role(wrapper) else { return .unavailable }
            guard role == kAXGroupRole else { continue }
            var stack: [(group: AXUIElement, depth: Int)] = [(wrapper, 0)]
            while let (group, depth) = stack.popLast() {
                visited += 1
                if visited > maxGroups { return .ambiguous }
                let inspection = inspect(group, wrapperIndex: wrapperIndex)
                if let early = inspection.early {
                    return early
                }
                if !inspection.childGroups.isEmpty {
                    guard depth < maxDepth else { return .ambiguous }
                    for child in inspection.childGroups.reversed() {
                        stack.append((child, depth + 1))
                    }
                }
            }
        }
        return .ok(candidate)
    }

    private func readCardBody(
        in card: AXUIElement,
        maxDepth: Int = 4,
        maxNodes: Int = 64
    ) -> CardBodyRead {
        guard let children = ax.strictChildren(card) else { return .unavailable }
        var blocks: [CardContent.BodyBlock] = []
        var visited = 0

        enum ScrollRead {
            case ok([String])
            case unavailable
            case ambiguous
        }

        func readSingleScrollArea(_ scrollArea: AXUIElement, depth: Int) -> ScrollRead {
            var pieces: [String] = []

            func walkScrollContent(_ container: AXUIElement, currentDepth: Int) -> ScrollRead? {
                guard let containerChildren = ax.strictChildren(container) else { return .unavailable }
                for child in containerChildren {
                    visited += 1
                    if visited > maxNodes { return .ambiguous }
                    guard let role = ax.role(child) else { return .unavailable }
                    switch role {
                    case kAXScrollBarRole, kAXImageRole, "AXLink":
                        continue
                    case kAXStaticTextRole, kAXTextAreaRole:
                        switch ax.textRead(child, kAXValueAttribute) {
                        case .value(let value):
                            pieces.append(value)
                        case .error(let code) where code != .attributeUnsupported:
                            return .unavailable
                        case .noValue, .invalidType, .error:
                            return .ambiguous
                        }
                    case kAXGroupRole:
                        guard currentDepth < maxDepth else { return .ambiguous }
                        if let failure = walkScrollContent(child, currentDepth: currentDepth + 1) {
                            return failure
                        }
                    default:
                        // Nested AXScrollArea or unknown controls inside a scroll area are rejected.
                        return .ambiguous
                    }
                }
                return nil
            }

            if let failure = walkScrollContent(scrollArea, currentDepth: depth) {
                return failure
            }
            guard !pieces.isEmpty else { return .unavailable }
            // Multiple sibling text nodes inside a scroll area lack recoverable delimiter semantics
            // (inline run vs space vs newline), so reject conservatively rather than guessing.
            guard pieces.count == 1 else { return .ambiguous }
            return .ok(pieces)
        }

        func walkCardGroup(_ group: AXUIElement, depth: Int) -> CardBodyRead? {
            guard let groupChildren = ax.strictChildren(group) else { return .unavailable }
            var pendingGroupTexts: [String] = []

            func flushGroupTexts() {
                if !pendingGroupTexts.isEmpty {
                    blocks.append(.groupText(pendingGroupTexts))
                    pendingGroupTexts.removeAll(keepingCapacity: true)
                }
            }

            for child in groupChildren {
                visited += 1
                if visited > maxNodes { return .ambiguous }
                guard let role = ax.role(child) else { return .unavailable }
                switch role {
                case kAXScrollBarRole, kAXImageRole, "AXLink":
                    continue
                case kAXStaticTextRole, kAXTextAreaRole:
                    switch ax.textRead(child, kAXValueAttribute) {
                    case .value(let value):
                        pendingGroupTexts.append(value)
                    case .error(let code) where code != .attributeUnsupported:
                        return .unavailable
                    case .noValue, .invalidType, .error:
                        return .ambiguous
                    }
                case kAXScrollAreaRole:
                    guard depth < maxDepth else { return .ambiguous }
                    flushGroupTexts()
                    switch readSingleScrollArea(child, depth: depth + 1) {
                    case .ok(let pieces):
                        blocks.append(.scrollArea(pieces))
                    case .unavailable:
                        return .unavailable
                    case .ambiguous:
                        return .ambiguous
                    }
                case kAXGroupRole:
                    guard depth < maxDepth else { return .ambiguous }
                    flushGroupTexts()
                    if let failure = walkCardGroup(child, depth: depth + 1) {
                        return failure
                    }
                default:
                    return .ambiguous
                }
            }
            flushGroupTexts()
            return nil
        }

        for child in children {
            guard let role = ax.role(child) else { return .unavailable }
            switch role {
            case kAXHeadingRole, kAXButtonRole, kAXScrollBarRole, kAXImageRole, "AXLink":
                continue
            case kAXStaticTextRole:
                switch ax.textRead(child, kAXValueAttribute) {
                case .value(let value):
                    guard let links = ax.children(child, role: "AXLink") else { return .unavailable }
                    blocks.append(.directText(value, hasLink: !links.isEmpty))
                case .noValue, .invalidType, .error:
                    return .unavailable
                }
            case kAXTextAreaRole:
                switch ax.textRead(child, kAXValueAttribute) {
                case .value(let value):
                    blocks.append(.directTextArea(value))
                case .error(let code) where code != .attributeUnsupported:
                    return .unavailable
                case .noValue, .invalidType, .error:
                    return .ambiguous
                }
            case kAXScrollAreaRole:
                switch readSingleScrollArea(child, depth: 0) {
                case .ok(let pieces):
                    blocks.append(.scrollArea(pieces))
                case .unavailable:
                    return .unavailable
                case .ambiguous:
                    return .ambiguous
                }
            case kAXGroupRole:
                if let failure = walkCardGroup(child, depth: 0) {
                    return failure
                }
            default:
                return .ambiguous
            }
        }
        return .ok(blocks)
    }

    enum CardSemantics: Equatable {
        case valid(VerifiedRequestIdentity?)
        case invalidCommand
    }

    static func evaluateCardSemantics(
        layout: Transcript.Layout,
        heading: String?,
        blocks: [CardContent.BodyBlock],
        permission: PermissionCard
    ) -> CardSemantics {
        let isDetailsMarker: (String) -> Bool = { $0 == "Details" || $0 == "详细信息" }
        let anyDetailsText = blocks.contains { $0.texts.contains(where: isDetailsMarker) }

        if anyDetailsText {
            if blocks.contains(where: { $0.texts.contains(where: PermissionCard.hasInvalidTerminalDetails) }) {
                return .invalidCommand
            }
            let detailsIdentity = extractDetailsRequestIdentity(heading: heading, blocks: blocks)
            if heading == "运行命令" {
                if case .terminalCommand = detailsIdentity,
                   permission.evidence == .details,
                   permission.category == .terminalLocal || permission.category == .terminalNetwork {
                    return .valid(detailsIdentity)
                }
                return .invalidCommand
            }
            return .valid(detailsIdentity)
        }

        if heading == "运行命令" {
            guard let command = extractVerifiedCommandBody(
                layout: layout,
                blocks: blocks,
                permission: permission
            ) else {
                return .invalidCommand
            }
            return .valid(.terminalCommand(command))
        }

        return .valid(nil)
    }

    private static func extractDetailsRequestIdentity(
        heading: String?,
        blocks: [CardContent.BodyBlock]
    ) -> VerifiedRequestIdentity? {
        let isDetailsMarker: (String) -> Bool = { $0 == "Details" || $0 == "详细信息" }
        var markerIndices: [Int] = []
        for (index, block) in blocks.enumerated() {
            if case .directText(let value, _) = block, isDetailsMarker(value) {
                markerIndices.append(index)
            } else if block.texts.contains(where: isDetailsMarker) {
                return nil
            }
        }
        guard markerIndices.count == 1,
              let markerIndex = markerIndices.first,
              markerIndex <= 1,
              markerIndex + 1 < blocks.count else {
            return nil
        }
        let prompt: String?
        if markerIndex == 1 {
            guard case .directText(let promptText, _) = blocks[0] else { return nil }
            prompt = promptText
        } else {
            prompt = nil
        }
        let rawPayload: String
        switch blocks[markerIndex + 1] {
        case .directText(let value, _), .directTextArea(let value):
            rawPayload = value
        case .scrollArea(let pieces) where pieces.count == 1:
            rawPayload = pieces[0]
        default:
            return nil
        }
        for trailing in blocks[(markerIndex + 2)...] {
            guard case .directText(let footer, _) = trailing,
                  !footer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
        }
        let allowsPlainDetailText = markerIndex == 1 && blocks.count == 3
        return PermissionCard.extractDetailsIdentity(
            heading: heading,
            prompt: prompt,
            rawPayload: rawPayload,
            allowsPlainDetailText: allowsPlainDetailText
        )
    }

    private static func extractVerifiedCommandBody(
        layout: Transcript.Layout,
        blocks: [CardContent.BodyBlock],
        permission: PermissionCard
    ) -> String? {
        guard permission.parameters == .commandText else { return nil }

        var labelIndices: [Int] = []
        var scrollIndices: [Int] = []
        for (index, block) in blocks.enumerated() {
            switch block {
            case .directText(let value, _):
                if value == "命令" { labelIndices.append(index) }
            case .scrollArea:
                scrollIndices.append(index)
            case .groupText, .directTextArea:
                // Ordinary AXGroup text or raw text areas cannot impersonate or accompany a command container.
                return nil
            }
        }
        guard labelIndices.count == 1, let labelIndex = labelIndices.first, labelIndex >= 1 else {
            return nil
        }
        for leading in blocks[0..<labelIndex] {
            guard case .directText(let prompt, _) = leading,
                  !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
        }

        // 1. Unique command AXScrollArea (direct or wrapped in AXGroup) immediately following "命令".
        if scrollIndices.count == 1 {
            guard scrollIndices[0] == labelIndex + 1,
                  case .scrollArea(let pieces) = blocks[labelIndex + 1],
                  pieces.count == 1 else {
                return nil
            }
            let command = pieces[0]
            guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  labelIndex + 2 < blocks.count else {
                return nil
            }
            for trailing in blocks[(labelIndex + 2)...] {
                guard case .directText(let footer, _) = trailing,
                      !footer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return nil
                }
            }
            return command
        }

        // 2. Legacy table-only 4-segment inline direct command with verified AXLink risk footer.
        if scrollIndices.isEmpty,
           layout == .table,
           blocks.count == 4,
           labelIndex == 1,
           case .directText(let command, let cmdHasLink) = blocks[2],
           !cmdHasLink,
           !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           case .directText(let footer, let footerHasLink) = blocks[3],
           footerHasLink,
           !footer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return command
        }

        return nil
    }

    private func scan(
        row: AXUIElement,
        message: AXUIElement,
        layout: Transcript.Layout,
        flatContext: (children: [AXUIElement], rowIndex: Int)?
    ) -> CardScan {
        guard let nodes = ax.strictChildren(message), let waiting = waitingForInput(among: nodes) else { return .unavailable }
        guard waiting else { return .clear }
        let candidate: MatchedButtonCandidate
        switch findUniqueButtonGroup(in: message, nodes: nodes) {
        case .unavailable:
            return .unavailable
        case .ambiguous:
            return .manual("无法核验唯一的确认和取消按钮", sample: CardSample(controls: .ambiguous))
        case .ok(let found):
            guard let found else {
                return .manual("等待输入，未找到唯一确认卡片", sample: CardSample(controls: .missing))
            }
            candidate = found
        }
        let buttonLabel = Self.confirmLabel(from: ax.text(candidate.button, kAXDescriptionAttribute))
        guard buttonLabel == candidate.expectedLabel,
              let headings = ax.children(candidate.card, role: kAXHeadingRole),
              headings.count <= 1 else {
            return .manual("已发现待确认卡片，标题或按钮无法核验", sample: CardSample(controls: .unreadable))
        }
        let heading = headings.first.flatMap { ax.text($0, kAXDescriptionAttribute) }
        guard headings.isEmpty || heading != nil else { return .unavailable }
        let blocks: [CardContent.BodyBlock]
        switch readCardBody(in: candidate.card) {
        case .unavailable:
            return .unavailable
        case .ambiguous:
            return .manual("已发现待确认卡片，标题或按钮无法核验", sample: CardSample(controls: .unreadable))
        case .ok(let readBlocks):
            blocks = readBlocks
        }
        let segments = blocks.flatMap(\.segments)
        let directText = segments.compactMap { segment -> String? in
            if case .direct(let value) = segment { return value }
            return nil
        }
        let nestedText = segments.compactMap { segment -> String? in
            if case .nested(let value) = segment { return value }
            return nil
        }
        let orderedText = segments.map(\.value)
        let hasNotice: Bool
        if let flatContext {
            hasNotice = hasFlatNetworkNotice(in: flatContext.children, before: flatContext.rowIndex)
                || (candidate.wrapperIndex > 0 && hasNetworkNotice(in: nodes[candidate.wrapperIndex - 1]))
        } else {
            hasNotice = candidate.wrapperIndex > 0 && hasNetworkNotice(in: nodes[candidate.wrapperIndex - 1])
        }
        let networkNotice = candidate.rejects && heading == "运行命令" && hasNotice
        let permission = PermissionCard.classify(heading: heading, text: orderedText, networkNotice: networkNotice)
        let sample = CardSample(controls: candidate.controls, heading: heading != nil,
                                textFields: orderedText.count,
                                details: orderedText.contains("Details") || orderedText.contains("详细信息"),
                                networkNotice: networkNotice, permission: permission)
        let requestIdentity: VerifiedRequestIdentity?
        switch Self.evaluateCardSemantics(
            layout: layout,
            heading: heading,
            blocks: blocks,
            permission: permission
        ) {
        case .invalidCommand:
            return .manual("运行命令卡片缺少可核验命令正文", sample: sample)
        case .valid(let identity):
            requestIdentity = identity
        }
        let content = CardContent(heading: heading, text: directText, nestedText: nestedText,
                                  segments: segments, blocks: blocks,
                                  rejects: candidate.rejects, networkNotice: networkNotice,
                                  controls: candidate.controls, confirmID: candidate.confirmID,
                                  confirmLabel: candidate.expectedLabel,
                                  detailPrompt: candidate.detailPrompt,
                                  permission: permission)
        let identity = CardIdentity(row: row, card: candidate.card, button: candidate.button,
                                    requestKind: requestIdentity?.kind,
                                    requestDigest: requestIdentity?.sha256Digest)
        return .pending(identity, content, permission, sample)
    }

    private func hasNetworkNotice(in group: AXUIElement) -> Bool {
        guard ax.role(group) == kAXGroupRole, let fields = ax.children(group, role: kAXTextAreaRole),
              fields.count == 1, let field = fields.first,
              let text = ax.text(field, kAXValueAttribute) else { return false }
        return text.hasPrefix("我需要运行一个需要网络访问权限的命令。")
    }

    private func hasFlatNetworkNotice(in listChildren: [AXUIElement], before rowIndex: Int) -> Bool {
        var index = rowIndex - 1
        while index >= 0 {
            let node = listChildren[index]
            guard let role = ax.role(node) else { return false }
            if role == "AXLink" {
                index -= 1
                continue
            }
            if role == kAXStaticTextRole, let text = ax.text(node, kAXValueAttribute) {
                return text.hasPrefix("我需要运行一个需要网络访问权限的命令。")
            }
            return hasNetworkNotice(in: node)
        }
        return false
    }
}

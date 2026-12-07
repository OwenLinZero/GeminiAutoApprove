import ApplicationServices
import Foundation
import GeminiAccessibility

struct SidebarRowDescriptor: Equatable {
    let identifier: String?
    let description: String?
    let rowSelected: Bool
    let buttonSelected: Bool
    let canPress: Bool
}

struct SidebarItem: Equatable {
    let sessionID: String
    let isPinned: Bool
    let isSelected: Bool
    let needsAttention: Bool
    let canPress: Bool
}

struct BoundedSidebarResult: Equatable {
    let selected: SidebarItem?
    let backgroundNeedingAttention: [SidebarItem]
    let scannedCount: Int
}

struct SidebarConversation {
    let sessionID: String
    let isPinned: Bool
    let isSelected: Bool
    let needsAttention: Bool
    let canPress: Bool
    let button: AXUIElement
}

struct SidebarSnapshot {
    let outline: AXUIElement
    let selected: SidebarConversation?
    let backgroundNeedingAttention: [SidebarConversation]
    let conversations: [SidebarConversation]
    let scannedCount: Int

    func button(for sessionID: String) -> AXUIElement? {
        conversations.first(where: { $0.sessionID == sessionID })?.button
    }
}

struct SidebarMatcher {
    static let conversationPrefix = "sidebar.conversation."
    static let defaultMaxPinned = 12
    static let defaultMaxUnpinned = 5
    static let defaultMaxScannedRows = 20
    static let defaultMaxOutlineSearchNodes = 256
    static let defaultMaxOutlineSearchDepth = 16

    let maxPinned: Int
    let maxUnpinned: Int
    let maxScannedRows: Int
    let maxOutlineSearchNodes: Int
    let maxOutlineSearchDepth: Int

    init(
        maxPinned: Int = defaultMaxPinned,
        maxUnpinned: Int = defaultMaxUnpinned,
        maxScannedRows: Int = defaultMaxScannedRows,
        maxOutlineSearchNodes: Int = defaultMaxOutlineSearchNodes,
        maxOutlineSearchDepth: Int = defaultMaxOutlineSearchDepth
    ) {
        self.maxPinned = maxPinned
        self.maxUnpinned = maxUnpinned
        self.maxScannedRows = maxScannedRows
        self.maxOutlineSearchNodes = maxOutlineSearchNodes
        self.maxOutlineSearchDepth = maxOutlineSearchDepth
    }

    static func parseRow(_ descriptor: SidebarRowDescriptor) -> SidebarItem? {
        guard let identifier = descriptor.identifier,
              identifier.hasPrefix(conversationPrefix),
              identifier.count > conversationPrefix.count else {
            return nil
        }
        let description = descriptor.description ?? ""
        let lowered = description.lowercased()
        let isPinned = description.contains("已固定") || lowered.contains("pinned")
        let needsAttention = description.contains("需要注意") || lowered.contains("needs attention")
        let isSelected = descriptor.rowSelected || descriptor.buttonSelected
        return SidebarItem(
            sessionID: identifier,
            isPinned: isPinned,
            isSelected: isSelected,
            needsAttention: needsAttention,
            canPress: descriptor.canPress
        )
    }

    static func selectBounded<S: Sequence>(
        _ rows: S,
        maxPinned: Int = defaultMaxPinned,
        maxUnpinned: Int = defaultMaxUnpinned,
        maxScannedRows: Int = defaultMaxScannedRows
    ) -> BoundedSidebarResult where S.Element == SidebarRowDescriptor {
        guard maxScannedRows > 0 else {
            return BoundedSidebarResult(selected: nil, backgroundNeedingAttention: [], scannedCount: 0)
        }
        var scannedCount = 0
        var pinnedCount = 0
        var unpinnedCount = 0
        var selected: SidebarItem?
        var backgroundNeedingAttention: [SidebarItem] = []

        for row in rows {
            scannedCount += 1

            if let item = parseRow(row) {
                var accepted = false
                if item.isPinned {
                    if pinnedCount < maxPinned {
                        pinnedCount += 1
                        accepted = true
                    }
                } else if unpinnedCount < maxUnpinned {
                    unpinnedCount += 1
                    accepted = true
                }

                if accepted {
                    if selected == nil, item.isSelected {
                        selected = item
                    }
                    if item.needsAttention, !item.isSelected, item.canPress {
                        backgroundNeedingAttention.append(item)
                    }
                }
            }

            if unpinnedCount >= maxUnpinned || scannedCount >= maxScannedRows {
                break
            }
        }

        return BoundedSidebarResult(
            selected: selected,
            backgroundNeedingAttention: backgroundNeedingAttention,
            scannedCount: scannedCount
        )
    }

    func snapshot(in window: AXUIElement) -> SidebarSnapshot? {
        guard let outline = findSidebarOutline(in: window),
              let children = AX.children(outline) else {
            return nil
        }
        guard maxScannedRows > 0 else {
            return SidebarSnapshot(
                outline: outline,
                selected: nil,
                backgroundNeedingAttention: [],
                conversations: [],
                scannedCount: 0
            )
        }

        var scannedCount = 0
        var pinnedCount = 0
        var unpinnedCount = 0
        var selected: SidebarConversation?
        var backgroundNeedingAttention: [SidebarConversation] = []
        var conversations: [SidebarConversation] = []

        for child in children {
            guard AX.role(child) == kAXRowRole else { continue }
            scannedCount += 1

            if let (descriptor, button) = readRow(child),
               let item = Self.parseRow(descriptor) {
                var accepted = false
                if item.isPinned {
                    if pinnedCount < maxPinned {
                        pinnedCount += 1
                        accepted = true
                    }
                } else if unpinnedCount < maxUnpinned {
                    unpinnedCount += 1
                    accepted = true
                }

                if accepted {
                    let conversation = SidebarConversation(
                        sessionID: item.sessionID,
                        isPinned: item.isPinned,
                        isSelected: item.isSelected,
                        needsAttention: item.needsAttention,
                        canPress: item.canPress,
                        button: button
                    )
                    conversations.append(conversation)
                    if selected == nil, conversation.isSelected {
                        selected = conversation
                    }
                    if conversation.needsAttention, !conversation.isSelected, conversation.canPress {
                        backgroundNeedingAttention.append(conversation)
                    }
                }
            }

            if unpinnedCount >= maxUnpinned || scannedCount >= maxScannedRows {
                break
            }
        }

        return SidebarSnapshot(
            outline: outline,
            selected: selected,
            backgroundNeedingAttention: backgroundNeedingAttention,
            conversations: conversations,
            scannedCount: scannedCount
        )
    }

    static func findSidebarOutline<Node: Hashable>(
        from root: Node,
        maxNodes: Int = defaultMaxOutlineSearchNodes,
        maxDepth: Int = defaultMaxOutlineSearchDepth,
        role: (Node) -> String?,
        description: (Node) -> String?,
        children: (Node) -> [Node]?
    ) -> Node? {
        guard maxNodes > 0, maxDepth >= 0 else { return nil }
        var queue: [(node: Node, depth: Int)] = [(root, 0)]
        var head = 0
        var visited = Set<Node>()
        var visitedCount = 0
        var fallback: Node?

        while head < queue.count, visitedCount < maxNodes {
            let (current, depth) = queue[head]
            head += 1
            guard visited.insert(current).inserted else { continue }
            visitedCount += 1

            let nodeRole = role(current)
            if nodeRole == kAXOutlineRole {
                let nodeDescription = description(current)
                if nodeDescription == "边栏" || nodeDescription == "Sidebar" {
                    return current
                }
                if fallback == nil {
                    fallback = current
                }
                continue
            }

            if nodeRole == kAXRowRole || nodeRole == "AXWebArea" || nodeRole == "AXTextArea" {
                continue
            }

            guard depth < maxDepth, visitedCount < maxNodes else { continue }
            if let nextChildren = children(current) {
                for child in nextChildren {
                    queue.append((child, depth + 1))
                }
            }
        }
        return fallback
    }

    private func findSidebarOutline(in window: AXUIElement) -> AXUIElement? {
        Self.findSidebarOutline(
            from: window,
            maxNodes: maxOutlineSearchNodes,
            maxDepth: maxOutlineSearchDepth,
            role: { AX.role($0) },
            description: { AX.text($0, kAXDescriptionAttribute) },
            children: { AX.children($0) }
        )
    }

    private func readRow(_ row: AXUIElement) -> (SidebarRowDescriptor, AXUIElement)? {
        guard let cells = AX.children(row, role: kAXCellRole) else { return nil }
        for cell in cells {
            guard let buttons = AX.children(cell, role: kAXButtonRole) else { continue }
            for button in buttons {
                guard let identifier = AX.text(button, kAXIdentifierAttribute),
                      identifier.hasPrefix(Self.conversationPrefix) else {
                    continue
                }
                let descriptor = SidebarRowDescriptor(
                    identifier: identifier,
                    description: AX.text(button, kAXDescriptionAttribute),
                    rowSelected: axBool(row, kAXSelectedAttribute),
                    buttonSelected: axBool(button, kAXSelectedAttribute),
                    canPress: AX.canPress(button)
                )
                return (descriptor, button)
            }
        }
        return nil
    }

    private func axBool(_ node: AXUIElement, _ key: String) -> Bool {
        let (status, value) = readAttribute(node, key)
        guard status == .success, let value, CFGetTypeID(value) == CFBooleanGetTypeID() else {
            return false
        }
        return CFEqual(value, kCFBooleanTrue)
    }
}

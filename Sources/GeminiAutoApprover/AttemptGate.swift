import ApplicationServices
import Foundation

struct Conversation: Hashable {
    let window: AXUIElement
    let title: String?
    let sessionID: String?

    init(window: AXUIElement, title: String?, sessionID: String? = nil) {
        self.window = window
        self.title = title
        self.sessionID = sessionID?.isEmpty == true ? nil : sessionID
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.window == rhs.window else { return false }
        if let leftID = lhs.sessionID, let rightID = rhs.sessionID {
            return leftID == rightID
        }
        guard lhs.sessionID == nil && rhs.sessionID == nil else { return false }
        return lhs.title == rhs.title
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(window)
        if let sessionID {
            hasher.combine(true)
            hasher.combine(sessionID)
        } else {
            hasher.combine(false)
            hasher.combine(title)
        }
    }
}

struct AttemptGate {
    enum BlockReason: Equatable {
        case alreadyAttempted
        case sameRowRedraw
        case capacityReached
    }

    static let historyLimit = 64
    private var unresolved: [Conversation: CardIdentity] = [:]
    private var recent: [CardIdentity] = []
    private var nextPress = DispatchTime.now()

    var unresolvedCount: Int { unresolved.count }
    var isAtCapacity: Bool { unresolved.count >= Self.historyLimit }

    func previous(in conversation: Conversation) -> CardIdentity? { unresolved[conversation] }

    mutating func clear(in conversation: Conversation) {
        unresolved.removeValue(forKey: conversation)
    }

    /// Drops unresolved entries for windows that no longer exist so closed windows never exhaust capacity.
    @discardableResult
    mutating func pruneUnresolved(keepingWindows activeWindows: Set<AXUIElement>) -> Int {
        let before = unresolved.count
        unresolved = unresolved.filter { activeWindows.contains($0.key.window) }
        return before - unresolved.count
    }

    func considerationBlockReason(_ card: CardIdentity, in conversation: Conversation) -> BlockReason? {
        guard !recent.contains(card) else { return .alreadyAttempted }
        // Sidebar availability can change between scans without retiring the row.
        if unresolved.contains(where: { key, prior in
            key.window == conversation.window &&
                (prior.row == card.row || prior.card == card.card || prior.button == card.button)
        }) {
            return .sameRowRedraw
        }
        return isAtCapacity && previous(in: conversation) == nil ? .capacityReached : nil
    }

    func canConsider(_ card: CardIdentity, in conversation: Conversation) -> Bool {
        considerationBlockReason(card, in: conversation) == nil
    }

    func permits(_ card: CardIdentity, in conversation: Conversation, previousIsRetired: Bool) -> Bool {
        canConsider(card, in: conversation) && (previous(in: conversation) == nil || previousIsRetired)
    }

    var cooldownRemaining: TimeInterval {
        let now = DispatchTime.now().uptimeNanoseconds
        let next = nextPress.uptimeNanoseconds
        return next > now ? Double(next - now) / 1_000_000_000 : 0
    }

    mutating func record(_ card: CardIdentity, in conversation: Conversation) {
        unresolved[conversation] = card
        recent.append(card)
        if recent.count > Self.historyLimit { recent.removeFirst() }
        nextPress = .now() + .milliseconds(1_500)
    }
}

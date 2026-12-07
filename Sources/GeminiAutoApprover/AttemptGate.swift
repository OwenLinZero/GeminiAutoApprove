import ApplicationServices
import Foundation

struct Conversation: Hashable {
    let window: AXUIElement
    let title: String?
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
        guard let prior = previous(in: conversation) else {
            return unresolved.count < Self.historyLimit ? nil : .capacityReached
        }
        let distinct = prior.row != card.row && prior.card != card.card && prior.button != card.button
        return distinct ? nil : .sameRowRedraw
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

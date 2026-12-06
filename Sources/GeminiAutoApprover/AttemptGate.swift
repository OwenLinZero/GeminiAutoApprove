import ApplicationServices
import Foundation

struct Conversation: Hashable {
    let window: AXUIElement
    let title: String?
}

struct AttemptGate {
    private static let historyLimit = 64
    private var unresolved: [Conversation: CardIdentity] = [:]
    private var recent: [CardIdentity] = []
    private var nextPress = DispatchTime.now()

    func previous(in conversation: Conversation) -> CardIdentity? { unresolved[conversation] }

    mutating func clear(in conversation: Conversation) {
        unresolved.removeValue(forKey: conversation)
    }

    func canConsider(_ card: CardIdentity, in conversation: Conversation) -> Bool {
        guard !recent.contains(card) else { return false }
        guard let prior = previous(in: conversation) else { return unresolved.count < Self.historyLimit }
        return prior.row != card.row && prior.card != card.card && prior.button != card.button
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

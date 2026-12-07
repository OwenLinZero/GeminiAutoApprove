import AppKit
import CoreGraphics
import Foundation
import GeminiAccessibility

enum SwitchGateDecision: Equatable {
    case allow
    case deferUntilIdle(retryAfter: TimeInterval)
}

struct UserIdleGate {
    static let defaultIdleThreshold: TimeInterval = 30.0
    static let defaultRetryFloor: TimeInterval = 0.5

    let idleThreshold: TimeInterval
    private let isGeminiFrontmost: () -> Bool
    private let idleSeconds: () -> TimeInterval

    init(
        idleThreshold: TimeInterval = defaultIdleThreshold,
        isGeminiFrontmost: @escaping () -> Bool = {
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier == geminiBundleID
        },
        idleSeconds: @escaping () -> TimeInterval = {
            // kCGAnyInputEventType is ((CGEventType)(~0)) in CGEventTypes.h.
            let anyInput = CGEventType(rawValue: UInt32.max)!
            return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        }
    ) {
        self.idleThreshold = idleThreshold
        self.isGeminiFrontmost = isGeminiFrontmost
        self.idleSeconds = idleSeconds
    }

    var isFrontmost: Bool { isGeminiFrontmost() }

    var isUserActivelyUsingGemini: Bool {
        guard isGeminiFrontmost() else { return false }
        let idle = idleSeconds()
        guard idle.isFinite, idle >= 0 else { return true }
        return idle < idleThreshold
    }

    func decision() -> SwitchGateDecision {
        guard isGeminiFrontmost() else { return .allow }
        let idle = idleSeconds()
        guard idle.isFinite, idle >= 0 else {
            return .deferUntilIdle(retryAfter: idleThreshold)
        }
        if idle >= idleThreshold {
            return .allow
        }
        let remaining = max(Self.defaultRetryFloor, idleThreshold - idle)
        return .deferUntilIdle(retryAfter: remaining)
    }
}

import Foundation

enum SchedulerState: Equatable {
    case idle
    case switchingTo(targetID: String, returnTo: String, startedAt: ContinuousClock.Instant)
    case awaitingCard(targetID: String, returnTo: String, enteredAt: ContinuousClock.Instant)
    case awaitingRetirement(targetID: String, returnTo: String, enteredAt: ContinuousClock.Instant)
    case returningTo(originID: String, startedAt: ContinuousClock.Instant)
    case cooldown(until: ContinuousClock.Instant)
}

enum TargetAttemptOutcome: Equatable {
    case succeeded
    case failed
    case needsManualAttention
}

enum SchedulerAction: Equatable {
    case none
    case pressConversation(sessionID: String, logMessage: String)
    case scheduleCheck(after: TimeInterval)
    case logOnly(String)
    case logAndScheduleCheck(String, after: TimeInterval)
}

struct ConversationScheduler {
    static let defaultSwitchTimeout: Duration = .milliseconds(1_500)
    static let defaultAwaitCardTimeout: Duration = .milliseconds(2_500)
    static let defaultAwaitRetirementTimeout: Duration = .milliseconds(1_500)
    static let defaultReturnTimeout: Duration = .milliseconds(1_500)
    static let defaultTargetCooldown: Duration = .seconds(10)
    static let defaultManualBlockedCooldown: Duration = .seconds(60)
    static let defaultEmptyCardBackoffSchedule: [Duration] = [.seconds(15), .seconds(120), .seconds(600)]
    static let defaultGlobalCooldown: Duration = .milliseconds(500)

    private(set) var state: SchedulerState = .idle
    private var targetCooldowns: [String: ContinuousClock.Instant] = [:]
    private var emptyCardStreak: [String: Int] = [:]

    let switchTimeout: Duration
    let awaitCardTimeout: Duration
    let awaitRetirementTimeout: Duration
    let returnTimeout: Duration
    let targetCooldown: Duration
    let manualBlockedCooldown: Duration
    let emptyCardBackoffSchedule: [Duration]
    let globalCooldown: Duration
    private let now: () -> ContinuousClock.Instant

    init(
        switchTimeout: Duration = defaultSwitchTimeout,
        awaitCardTimeout: Duration = defaultAwaitCardTimeout,
        awaitRetirementTimeout: Duration = defaultAwaitRetirementTimeout,
        returnTimeout: Duration = defaultReturnTimeout,
        targetCooldown: Duration = defaultTargetCooldown,
        manualBlockedCooldown: Duration = defaultManualBlockedCooldown,
        emptyCardBackoffSchedule: [Duration] = defaultEmptyCardBackoffSchedule,
        globalCooldown: Duration = defaultGlobalCooldown,
        now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.switchTimeout = switchTimeout
        self.awaitCardTimeout = awaitCardTimeout
        self.awaitRetirementTimeout = awaitRetirementTimeout
        self.returnTimeout = returnTimeout
        self.targetCooldown = targetCooldown
        self.manualBlockedCooldown = manualBlockedCooldown
        self.emptyCardBackoffSchedule = emptyCardBackoffSchedule
        self.globalCooldown = globalCooldown
        self.now = now
    }

    mutating func reset() {
        state = .idle
        targetCooldowns.removeAll()
        emptyCardStreak.removeAll()
    }

    func emptyCardStreakCount(for targetID: String) -> Int {
        emptyCardStreak[targetID] ?? 0
    }

    func isAwaitingCard(for sessionID: String?) -> Bool {
        guard case .awaitingCard(let targetID, _, _) = state else { return false }
        return sessionID == targetID
    }

    func isAwaitingRetirement(for sessionID: String?) -> Bool {
        guard case .awaitingRetirement(let targetID, _, _) = state else { return false }
        return sessionID == targetID
    }

    func isTargetCoolingDown(_ targetID: String) -> Bool {
        guard let until = targetCooldowns[targetID] else { return false }
        return now() < until
    }

    mutating func tick(
        selectedID: String?,
        backgroundCandidateIDs: [String],
        hasActiveCardInCurrentSession: Bool,
        dryRun: Bool,
        idleGate: UserIdleGate
    ) -> SchedulerAction {
        if dryRun {
            if state != .idle { state = .idle }
            return .none
        }

        let current = now()
        pruneCooldowns(at: current)

        if case .cooldown(let until) = state {
            if current < until {
                guard !backgroundCandidateIDs.isEmpty else { return .none }
                return .scheduleCheck(after: remainingSeconds(from: current, to: until))
            }
            state = .idle
        }

        switch state {
        case .idle:
            let activeCandidates = Set(backgroundCandidateIDs)
            emptyCardStreak = emptyCardStreak.filter { key, _ in
                activeCandidates.contains(key) || key == selectedID
            }
            guard !hasActiveCardInCurrentSession else { return .none }
            guard let targetID = backgroundCandidateIDs.first(where: { !isCoolingDown($0, at: current) }) else {
                if let nextReady = earliestCooldownExpiry(for: backgroundCandidateIDs, at: current) {
                    return .scheduleCheck(after: remainingSeconds(from: current, to: nextReady))
                }
                return .none
            }
            guard let originID = selectedID, originID != targetID else { return .none }
            switch idleGate.decision() {
            case .deferUntilIdle(let retryAfter):
                return .scheduleCheck(after: retryAfter)
            case .allow:
                state = .switchingTo(targetID: targetID, returnTo: originID, startedAt: current)
                return .pressConversation(sessionID: targetID, logMessage: "正在切换至后台待审批会话")
            }

        case .switchingTo(let targetID, let returnTo, let startedAt):
            if idleGate.isUserActivelyUsingGemini {
                state = .idle
                return .logOnly("检测到用户正在操作，已中止后台切换")
            }
            if let selectedID, selectedID != targetID, selectedID != returnTo {
                state = .idle
                return .logOnly("检测到手动切换至其他会话，已中止本轮后台调度")
            }
            if selectedID == targetID {
                state = .awaitingCard(targetID: targetID, returnTo: returnTo, enteredAt: current)
                return .scheduleCheck(after: seconds(of: awaitCardTimeout))
            }
            let deadline = startedAt + switchTimeout
            if current >= deadline {
                targetCooldowns[targetID] = current + targetCooldown
                return beginReturn(
                    originID: returnTo,
                    at: current,
                    logMessage: "后台会话切换超时，正在切回原会话并进入冷却"
                )
            }
            return .scheduleCheck(after: remainingSeconds(from: current, to: deadline))

        case .awaitingCard(let targetID, let returnTo, let enteredAt):
            if idleGate.isUserActivelyUsingGemini {
                state = .idle
                return .logOnly("检测到用户正在操作，已中止后台等待")
            }
            if let selectedID, selectedID != targetID, selectedID != returnTo {
                state = .idle
                return .logOnly("检测到手动切换至其他会话，已中止本轮后台调度")
            }
            let deadline = enteredAt + awaitCardTimeout
            if current >= deadline {
                let cooldownSeconds = recordEmptyCardBackoff(for: targetID, at: current)
                return beginReturn(
                    originID: returnTo,
                    at: current,
                    logMessage: "后台会话等待超时（无待审批卡片），正在切回原会话并进入 \(cooldownSeconds) 秒冷却"
                )
            }
            return .scheduleCheck(after: remainingSeconds(from: current, to: deadline))

        case .awaitingRetirement(let targetID, let returnTo, let enteredAt):
            if idleGate.isUserActivelyUsingGemini {
                state = .idle
                return .logOnly("检测到用户正在操作，已中止后台退场等待")
            }
            if let selectedID, selectedID != targetID, selectedID != returnTo {
                state = .idle
                return .logOnly("检测到手动切换至其他会话，已中止本轮后台调度")
            }
            let deadline = enteredAt + awaitRetirementTimeout
            if current >= deadline {
                targetCooldowns[targetID] = current + targetCooldown
                return beginReturn(
                    originID: returnTo,
                    at: current,
                    logMessage: "后台卡片退场等待超时，正在切回原会话并进入冷却"
                )
            }
            return .scheduleCheck(after: remainingSeconds(from: current, to: deadline))

        case .returningTo(let originID, let startedAt):
            if idleGate.isUserActivelyUsingGemini {
                state = .idle
                return .logOnly("检测到用户正在操作，已结束切回流程")
            }
            if selectedID == originID {
                return enterCooldown(
                    at: current,
                    logMessage: "已切回原会话",
                    hasBackgroundCandidates: !backgroundCandidateIDs.isEmpty
                )
            }
            let deadline = startedAt + returnTimeout
            if current >= deadline {
                return enterCooldown(
                    at: current,
                    logMessage: "切回原会话超时，已进入冷却",
                    hasBackgroundCandidates: !backgroundCandidateIDs.isEmpty
                )
            }
            return .scheduleCheck(after: remainingSeconds(from: current, to: deadline))

        case .cooldown:
            return .none
        }
    }

    mutating func markTargetApprovalTriggered() -> SchedulerAction {
        guard case .awaitingCard(let targetID, let returnTo, _) = state else {
            return .none
        }
        let current = now()
        state = .awaitingRetirement(targetID: targetID, returnTo: returnTo, enteredAt: current)
        return .scheduleCheck(after: seconds(of: awaitRetirementTimeout))
    }

    mutating func finishTargetAttempt(_ outcome: TargetAttemptOutcome) -> SchedulerAction {
        let targetID: String
        let returnTo: String
        switch state {
        case .awaitingCard(let id, let origin, _),
             .awaitingRetirement(let id, let origin, _):
            targetID = id
            returnTo = origin
        default:
            return .none
        }
        let current = now()
        let logMessage: String
        switch outcome {
        case .succeeded:
            emptyCardStreak.removeValue(forKey: targetID)
            targetCooldowns[targetID] = current + targetCooldown
            logMessage = "后台审批已处理，正在切回原会话"
        case .failed:
            targetCooldowns[targetID] = current + targetCooldown
            logMessage = "后台审批未通过或失败，正在切回原会话并进入冷却"
        case .needsManualAttention:
            let cooldownSeconds = recordEmptyCardBackoff(for: targetID, at: current)
            logMessage = "后台会话需人工确认，正在切回原会话并进入 \(cooldownSeconds) 秒冷却"
        }
        return beginReturn(
            originID: returnTo,
            at: current,
            logMessage: logMessage
        )
    }

    @discardableResult
    mutating func handlePressFailure(hasBackgroundCandidates: Bool = false) -> TimeInterval? {
        let current = now()
        let cooldownUntil = current + globalCooldown
        switch state {
        case .switchingTo(let targetID, _, _),
             .awaitingCard(let targetID, _, _),
             .awaitingRetirement(let targetID, _, _):
            targetCooldowns[targetID] = current + targetCooldown
            state = .cooldown(until: cooldownUntil)
        case .returningTo:
            state = .cooldown(until: cooldownUntil)
        case .idle, .cooldown:
            return nil
        }
        return hasBackgroundCandidates ? remainingSeconds(from: current, to: cooldownUntil) : nil
    }

    private mutating func beginReturn(
        originID: String,
        at current: ContinuousClock.Instant,
        logMessage: String
    ) -> SchedulerAction {
        state = .returningTo(originID: originID, startedAt: current)
        return .pressConversation(sessionID: originID, logMessage: logMessage)
    }

    private mutating func enterCooldown(
        at current: ContinuousClock.Instant,
        logMessage: String,
        hasBackgroundCandidates: Bool
    ) -> SchedulerAction {
        let cooldownUntil = current + globalCooldown
        state = .cooldown(until: cooldownUntil)
        if hasBackgroundCandidates {
            return .logAndScheduleCheck(logMessage, after: remainingSeconds(from: current, to: cooldownUntil))
        }
        return .logOnly(logMessage)
    }

    private mutating func recordEmptyCardBackoff(for targetID: String, at current: ContinuousClock.Instant) -> Int {
        let nextStreak = (emptyCardStreak[targetID] ?? 0) + 1
        emptyCardStreak[targetID] = nextStreak
        let schedule = emptyCardBackoffSchedule.isEmpty ? [manualBlockedCooldown] : emptyCardBackoffSchedule
        let index = min(nextStreak - 1, schedule.count - 1)
        let duration = schedule[index]
        targetCooldowns[targetID] = current + duration
        return Int(seconds(of: duration).rounded())
    }

    private mutating func pruneCooldowns(at current: ContinuousClock.Instant) {
        targetCooldowns = targetCooldowns.filter { $0.value > current }
    }

    private func isCoolingDown(_ targetID: String, at current: ContinuousClock.Instant) -> Bool {
        guard let until = targetCooldowns[targetID] else { return false }
        return current < until
    }

    private func earliestCooldownExpiry(
        for candidateIDs: [String],
        at current: ContinuousClock.Instant
    ) -> ContinuousClock.Instant? {
        candidateIDs.compactMap { id -> ContinuousClock.Instant? in
            guard let until = targetCooldowns[id], until > current else { return nil }
            return until
        }.min()
    }

    private func remainingSeconds(from start: ContinuousClock.Instant, to end: ContinuousClock.Instant) -> TimeInterval {
        max(0.05, seconds(of: end - start))
    }

    private func seconds(of duration: Duration) -> TimeInterval {
        let components = duration.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

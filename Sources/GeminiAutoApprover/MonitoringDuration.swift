enum MonitoringDuration: String, CaseIterable {
    case always
    case fifteenMinutes
    case oneHour
    case sixHours
    case twelveHours
    case twentyFourHours

    static let defaultChoice = Self.fifteenMinutes
    static let preferenceKey = "MonitoringDuration"

    init(savedValue: String?) {
        self = savedValue.flatMap(Self.init(rawValue:)) ?? Self.defaultChoice
    }

    var label: String {
        switch self {
        case .always: return "一直开启"
        case .fifteenMinutes: return "15 分钟"
        case .oneHour: return "1 小时"
        case .sixHours: return "6 小时"
        case .twelveHours: return "12 小时"
        case .twentyFourHours: return "24 小时"
        }
    }

    var length: Duration? {
        switch self {
        case .always: return nil
        case .fifteenMinutes: return .seconds(15 * 60)
        case .oneHour: return .seconds(60 * 60)
        case .sixHours: return .seconds(6 * 60 * 60)
        case .twelveHours: return .seconds(12 * 60 * 60)
        case .twentyFourHours: return .seconds(24 * 60 * 60)
        }
    }
}

struct MonitoringSession {
    let deadline: ContinuousClock.Instant?

    init(duration: MonitoringDuration, startedAt start: ContinuousClock.Instant) {
        deadline = duration.length.map { start.advanced(by: $0) }
    }

    func hasExpired(at now: ContinuousClock.Instant) -> Bool {
        deadline.map { now >= $0 } ?? false
    }

    func remainingSeconds(at now: ContinuousClock.Instant) -> Int64? {
        guard let deadline else { return nil }
        let remaining = now.duration(to: deadline)
        guard remaining > .zero else { return 0 }
        let (seconds, attoseconds) = remaining.components
        return seconds + (attoseconds > 0 ? 1 : 0)
    }
}

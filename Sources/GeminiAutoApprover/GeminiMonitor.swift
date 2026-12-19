import AppKit
import ApplicationServices
import GeminiAccessibility

private struct Subscription: Hashable {
    let element: AXUIElement
    let notification: String
}

private final class Observation {
    let pid: pid_t
    let application: AXUIElement
    private let observer: AXObserver
    private var requested = Set<Subscription>()
    private var registered = Set<Subscription>()
    private var retryable = Set<Subscription>()
    private var lastReportedCounts: (Int, Int)?
    private let onEvent: (String) -> Void

    var hasSubscriptions: Bool { !registered.isEmpty }
    var needsRegistrationRetry: Bool { !retryable.isEmpty }

    init?(pid: pid_t, onEvent: @escaping (String) -> Void) {
        var result: AXObserver?
        let status = AXObserverCreate(pid, { _, _, name, context in
            guard let context else { return }
            Unmanaged<Observation>.fromOpaque(context).takeUnretainedValue().onEvent(name as String)
        }, &result)
        guard status == .success, let result else {
            log("AXObserver 创建失败（\(status.rawValue)）")
            return nil
        }
        self.pid = pid
        self.application = AXUIElementCreateApplication(pid)
        self.observer = result
        self.onEvent = onEvent
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(result), .commonModes)
    }

    func rebind(window: AXUIElement?, transcript: Transcript?, sidebarOutline: AXUIElement? = nil) {
        let layout = [kAXCreatedNotification, kAXLayoutChangedNotification]
        let messageChanges = [kAXLayoutChangedNotification, kAXRowCountChangedNotification]
        let sidebarChanges = [
            kAXLayoutChangedNotification,
            kAXRowCountChangedNotification,
            kAXSelectedRowsChangedNotification,
        ]
        var next = Set((layout + [kAXFocusedWindowChangedNotification, kAXFocusedUIElementChangedNotification])
            .map { Subscription(element: application, notification: $0) })
        if let window {
            next.formUnion((layout + [kAXTitleChangedNotification]).map { Subscription(element: window, notification: $0) })
        }
        if let transcript {
            for element in [transcript.scrollArea, transcript.list] {
                next.formUnion(messageChanges.map { Subscription(element: element, notification: $0) })
            }
        }
        if let sidebarOutline {
            next.formUnion(sidebarChanges.map { Subscription(element: sidebarOutline, notification: $0) })
        }
        guard next != requested else { return }
        for entry in registered.subtracting(next) {
            AXObserverRemoveNotification(observer, entry.element, entry.notification as CFString)
            registered.remove(entry)
        }
        retryable.formIntersection(next)
        let added = next.subtracting(requested)
        requested = next
        register(added, reportFailures: true)
        reportSubscriptions()
    }

    func retryRegistrations() -> Bool {
        let previousCount = registered.count
        register(retryable, reportFailures: false)
        guard registered.count > previousCount else { return false }
        reportSubscriptions()
        return true
    }

    private func register(_ entries: Set<Subscription>, reportFailures: Bool) {
        let context = Unmanaged.passUnretained(self).toOpaque()
        for entry in entries {
            retryable.remove(entry)
            let result = AXObserverAddNotification(observer, entry.element, entry.notification as CFString, context)
            if result == .success || result == .notificationAlreadyRegistered {
                registered.insert(entry)
            } else if result == .cannotComplete {
                retryable.insert(entry)
            }
            if reportFailures, result != .success, result != .notificationAlreadyRegistered,
               result != .notificationUnsupported {
                log("订阅 \(entry.notification) 失败（\(result.rawValue)）")
            }
        }
    }

    private func reportSubscriptions() {
        let counts = (registered.count, requested.count)
        guard lastReportedCounts.map({ $0 != counts }) ?? true else { return }
        lastReportedCounts = counts
        log("AXObserver PID \(pid)，订阅 \(counts.0)/\(counts.1)")
    }

    deinit {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}

struct RetryBudget {
    private let delays: [TimeInterval]
    private var attempts = 0

    init(delays: [TimeInterval] = [0.3, 0.6, 1.2]) {
        self.delays = delays
    }

    mutating func nextDelay() -> TimeInterval? {
        guard attempts < delays.count else { return nil }
        defer { attempts += 1 }
        return delays[attempts]
    }

    mutating func reset() {
        attempts = 0
    }
}

enum MonitorIssue: Equatable {
    case accessibilityRevoked
    case pressFailed(Int32)
    case gateCapacityReached

    var summary: String {
        switch self {
        case .accessibilityRevoked:
            return "辅助功能权限已撤销，请重新授权"
        case .pressFailed(let code):
            return "点击返回失败（\(code)），请人工处理"
        case .gateCapacityReached:
            return "未解决会话已达上限（\(AttemptGate.historyLimit)）"
        }
    }
}

// Driven by the health timer only after the short retry sequence finishes.
struct ObserverRecovery {
    private var nextAttempt: ContinuousClock.Instant?
    private var delay = 5

    mutating func shouldAttempt(at now: ContinuousClock.Instant, needed: Bool, retryPending: Bool) -> Bool {
        guard needed else {
            self = Self()
            return false
        }
        guard !retryPending, nextAttempt.map({ now >= $0 }) ?? true else { return false }
        nextAttempt = now + .seconds(delay)
        delay = min(60, delay * 2)
        return true
    }
}

final class GeminiMonitor {
    private static let retryDelays = [1, 2, 4, 8]
    let dryRun: Bool
    private(set) var duration: MonitoringDuration
    private(set) var issue: MonitorIssue?
    var onStateChange: (() -> Void)?
    var enabled: Bool { session != nil }
    var remainingSeconds: Int64? { session?.remainingSeconds(at: clock.now) }
    var schedulerState: SchedulerState { scheduler.state }
    private let clock = ContinuousClock()
    private let isTrusted: () -> Bool
    private let promptForTrust: () -> Bool
    private let idleGate: UserIdleGate
    private var scheduler: ConversationScheduler
    private var session: MonitoringSession?
    private var expirationTask: Task<Void, Never>?
    private var healthTimer: Timer?
    private var schedulerTimer: Timer?
    private let matcher = CardMatcher()
    private let sidebarMatcher = SidebarMatcher()
    private let samples: CardSampleStore
    private let workspace = NSWorkspace.shared
    private var workspaceTokens: [NSObjectProtocol] = []
    private var observation: Observation?
    private var recovery = ObserverRecovery()
    private var launchRetry: DispatchWorkItem?
    private var registrationRetry: DispatchWorkItem?
    private var registrationRetryCount = 0
    private var pendingScan: Timer?
    private var pendingEvents = Set<String>()
    private var lastPID: pid_t?
    private var gate = AttemptGate()
    private var scanRetry = RetryBudget()
    private var lastStatus: String?
    private var lastBackgroundAttentionCount = 0

    init(
        duration: MonitoringDuration = .defaultChoice,
        samples: CardSampleStore,
        dryRun: Bool = false,
        idleGate: UserIdleGate = UserIdleGate(),
        scheduler: ConversationScheduler = ConversationScheduler(),
        isTrusted: @escaping () -> Bool = { AXIsProcessTrusted() },
        promptForTrust: @escaping () -> Bool = {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        }
    ) {
        self.duration = duration
        self.samples = samples
        self.dryRun = dryRun
        self.idleGate = idleGate
        self.scheduler = scheduler
        self.isTrusted = isTrusted
        self.promptForTrust = promptForTrust
    }

    func toggle() {
        if enabled {
            if expireIfNeeded() { return }
            issue = nil
            stop()
            log("已暂停")
            return
        }
        guard promptForTrust() else {
            issue = .accessibilityRevoked
            onStateChange?()
            log("辅助功能权限缺失。请授权启动终端或应用，然后重新开启。")
            return
        }
        issue = nil
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.6)
        startSession()
        startHealthTimer()
        onStateChange?()
        log("开始监听（\(dryRun ? "只读观察" : "自动全量通过")） · \(duration.label)")
        subscribeToWorkspace()
        reconcile(reason: "开启时扫描")
    }

    func selectDuration(_ choice: MonitoringDuration) {
        guard choice != duration else { return }
        expireIfNeeded()
        duration = choice
        if enabled {
            startSession()
            log("监听时长已改为 \(choice.label)")
        }
        onStateChange?()
    }

    private func startSession() {
        expirationTask?.cancel()
        expirationTask = nil
        let next = MonitoringSession(duration: duration, startedAt: clock.now)
        session = next
        guard let deadline = next.deadline else { return }
        let clock = self.clock
        expirationTask = Task { @MainActor [weak self] in
            do {
                try await clock.sleep(until: deadline)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.session?.deadline == deadline else { return }
            self.expireIfNeeded()
        }
    }

    @discardableResult
    func expireIfNeeded() -> Bool {
        guard session?.hasExpired(at: clock.now) == true else { return false }
        stop()
        log("运行时长已到，已自动暂停")
        return true
    }

    private func startHealthTimer() {
        healthTimer?.invalidate()
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            guard let self, self.enabled, self.checkAccessibilityHealth(), !self.expireIfNeeded() else { return }
            if self.recovery.shouldAttempt(
                at: self.clock.now,
                needed: self.observation?.needsRegistrationRetry ?? true,
                retryPending: self.launchRetry != nil || self.registrationRetry != nil
            ) {
                if let observation = self.observation {
                    if observation.retryRegistrations() {
                        self.scan(reason: "巡检恢复订阅")
                        return
                    }
                } else {
                    // A single probe, without starting another burst of launch retries.
                    self.reconcile(reason: "巡检重连", launchAttempt: Self.retryDelays.count)
                    return
                }
            }
            if Self.shouldRunBackgroundPoll(
                enabled: self.enabled,
                dryRun: self.dryRun,
                isFrontmost: self.idleGate.isFrontmost,
                schedulerState: self.scheduler.state,
                hasSchedulerTimer: self.schedulerTimer?.isValid == true
            ) {
                self.scan(reason: "后台定时巡检")
            }
        }
        healthTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @discardableResult
    func checkAccessibilityHealth() -> Bool {
        guard enabled else { return true }
        guard isTrusted() else {
            stop()
            issue = .accessibilityRevoked
            log("辅助功能权限已被撤销，已自动暂停监听，请重新授权后开启")
            onStateChange?()
            return false
        }
        return true
    }

    func stop() {
        let wasEnabled = enabled
        session = nil
        recovery = ObserverRecovery()
        gate = AttemptGate()
        expirationTask?.cancel()
        expirationTask = nil
        healthTimer?.invalidate()
        healthTimer = nil
        schedulerTimer?.invalidate()
        schedulerTimer = nil
        scheduler.reset()
        for token in workspaceTokens { workspace.notificationCenter.removeObserver(token) }
        workspaceTokens.removeAll()
        detach()
        lastStatus = nil
        lastBackgroundAttentionCount = 0
        if wasEnabled { onStateChange?() }
    }

    private func subscribeToWorkspace() {
        let names = [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didDeactivateApplicationNotification]
        workspaceTokens = names.map { name in
            workspace.notificationCenter.addObserver(forName: name, object: workspace, queue: .main) { [weak self] note in
                guard let self, self.enabled,
                      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == geminiBundleID else { return }
                if name == NSWorkspace.didTerminateApplicationNotification,
                   app.processIdentifier == self.observation?.pid {
                    self.detach()
                }
                if name == NSWorkspace.didDeactivateApplicationNotification, !self.dryRun {
                    self.scheduleSchedulerCheck(after: 0.3)
                }
                self.reconcile(reason: "Gemini 生命周期")
            }
        }
    }

    private func detach() {
        launchRetry?.cancel()
        launchRetry = nil
        resetRegistrationRetry()
        pendingScan?.invalidate()
        pendingScan = nil
        schedulerTimer?.invalidate()
        schedulerTimer = nil
        scheduler.reset()
        pendingEvents.removeAll()
        scanRetry.reset()
        lastBackgroundAttentionCount = 0
        if let observation { log("已释放 Gemini PID \(observation.pid) 的 AXObserver") }
        observation = nil
    }

    private func runningGeminiApplications() -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: geminiBundleID)
            .filter { !$0.isTerminated }
    }

    private func reconcile(reason: String, launchAttempt: Int = 0) {
        guard enabled, checkAccessibilityHealth(), !expireIfNeeded() else { return }
        let apps = runningGeminiApplications()
        guard apps.count == 1, let app = apps.first else {
            detach()
            status(apps.isEmpty ? "等待 Gemini 启动" : "有多个 Gemini 主客户端实例，等待唯一实例")
            return
        }
        let pid = app.processIdentifier
        if let observation, observation.pid == pid {
            if registrationRetry == nil, observation.needsRegistrationRetry {
                registrationRetryCount = 0
                scheduleRegistrationRetry(for: observation)
            }
            return
        }
        detach()
        if lastPID != pid {
            gate = AttemptGate()
            lastPID = pid
        }
        guard let next = Observation(pid: pid, onEvent: { [weak self] in
            self?.scanRetry.reset()
            self?.scheduleScan($0)
        }) else {
            guard launchAttempt < Self.retryDelays.count else {
                status("Gemini AXObserver 尚未就绪，等待巡检或应用激活")
                return
            }
            let work = DispatchWorkItem { [weak self] in
                self?.launchRetry = nil
                self?.reconcile(reason: reason, launchAttempt: launchAttempt + 1)
            }
            launchRetry = work
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(Self.retryDelays[launchAttempt]), execute: work)
            return
        }
        observation = next
        lastStatus = nil
        scan(reason: reason)
    }

    private func resetRegistrationRetry() {
        registrationRetry?.cancel()
        registrationRetry = nil
        registrationRetryCount = 0
    }

    private func scheduleRegistrationRetry(for observation: Observation) {
        guard observation.needsRegistrationRetry else {
            resetRegistrationRetry()
            return
        }
        let delays = Self.retryDelays
        guard registrationRetry == nil, registrationRetryCount < delays.count else { return }
        let delay = delays[registrationRetryCount]
        registrationRetryCount += 1
        let work = DispatchWorkItem { [weak self, weak observation] in
            guard let self, let observation, self.enabled, self.observation === observation,
                  !self.expireIfNeeded() else { return }
            self.registrationRetry = nil
            if observation.retryRegistrations() {
                self.scan(reason: "订阅恢复")
            }
            if observation.needsRegistrationRetry, self.registrationRetryCount == delays.count {
                log("Gemini PID \(observation.pid) 仍有通知未就绪，等待巡检或应用激活")
            }
            self.scheduleRegistrationRetry(for: observation)
        }
        registrationRetry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(delay), execute: work)
    }

    private func scheduleScan(_ event: String, delay: TimeInterval = 0.125) {
        guard enabled else { return }
        pendingEvents.insert(event)
        guard pendingScan == nil else { return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.pendingScan = nil
            let events = self.pendingEvents.sorted().joined(separator: ", ")
            self.pendingEvents.removeAll()
            self.scan(reason: events)
        }
        pendingScan = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func allWindows(of app: AXUIElement) -> [AXUIElement]? {
        let (result, value) = readAttribute(app, kAXWindowsAttribute)
        guard result == .success else { return nil }
        return value as? [AXUIElement]
    }

    private func currentWindow(of app: AXUIElement) -> AXUIElement? {
        guard let windows = allWindows(of: app) else { return nil }
        if let focused = AX.element(app, kAXFocusedWindowAttribute), windows.contains(focused) { return focused }
        return windows.count == 1 ? windows.first : nil
    }

    static func shouldRetryTransiently(_ scan: CardScan) -> Bool {
        switch scan {
        case .unavailable:
            return true
        case .manual(_, let sample):
            return sample?.controls == .missing
        case .clear, .pending:
            return false
        }
    }

    static func isAcceptedSidebarPressResult(_ result: AXError) -> Bool {
        result == .success || result == .attributeUnsupported
    }

    static func shouldRunBackgroundPoll(
        enabled: Bool,
        dryRun: Bool,
        isFrontmost: Bool,
        schedulerState: SchedulerState,
        hasSchedulerTimer: Bool = false,
        now: ContinuousClock.Instant = .now
    ) -> Bool {
        guard enabled, !dryRun, !isFrontmost else { return false }
        if case .cooldown(let until) = schedulerState, now >= until { return true }
        return schedulerState == .idle || !hasSchedulerTimer
    }

    static func canProcessCurrentCard(in state: SchedulerState) -> Bool {
        switch state {
        case .switchingTo, .returningTo: return false
        default: return true
        }
    }

    func updateCapacityIssue(for attempts: AttemptGate) {
        if attempts.isAtCapacity {
            guard issue != .gateCapacityReached else { return }
            issue = .gateCapacityReached
        } else {
            guard issue == .gateCapacityReached else { return }
            issue = nil
        }
        onStateChange?()
    }

    func clearPressIssueIfNeeded() {
        guard case .pressFailed = issue else { return }
        issue = nil
        onStateChange?()
    }

    func recordPressOutcome(canPress: Bool, pressAction: () -> AXError) -> (outcome: String, shouldRetry: Bool) {
        if !canPress {
            return ("允许按钮暂不可用，等待重试", true)
        }
        if dryRun {
            return ("允许按钮可用 · 只读观察", false)
        }
        let pressResult = pressAction()
        if pressResult == .success {
            clearPressIssueIfNeeded()
            return ("已触发允许点击", false)
        }
        issue = .pressFailed(pressResult.rawValue)
        onStateChange?()
        return ("点击返回失败（\(pressResult.rawValue)）", false)
    }

    private func scan(reason: String) {
        guard enabled, checkAccessibilityHealth(), !expireIfNeeded(), let observation else { return }
        if let windows = allWindows(of: observation.application) {
            if gate.pruneUnresolved(keepingWindows: Set(windows)) > 0 {
                updateCapacityIssue(for: gate)
            }
        }
        let window = currentWindow(of: observation.application)
        let transcript = window.flatMap { matcher.transcript(in: $0) }
        let sidebar = window.flatMap { sidebarMatcher.snapshot(in: $0) }
        observation.rebind(window: window, transcript: transcript, sidebarOutline: sidebar?.outline)
        scheduleRegistrationRetry(for: observation)
        guard observation.hasSubscriptions else {
            let message = observation.needsRegistrationRetry ? "等待 Gemini 辅助功能通知就绪" : "Gemini 当前没有可用的辅助功能通知"
            status(message, reason: reason)
            return
        }
        let attentionCount = sidebar?.backgroundNeedingAttention.count ?? 0
        if dryRun {
            if attentionCount != lastBackgroundAttentionCount {
                lastBackgroundAttentionCount = attentionCount
                if attentionCount > 0 {
                    log("[\(reason)] 检测到后台待审批会话（数量：\(attentionCount)，仅观察，暂未切换）")
                }
            }
        } else {
            lastBackgroundAttentionCount = attentionCount
        }
        guard let window, let transcript else {
            status("未定位到唯一 Gemini 活动消息列表", reason: reason)
            scheduleTransientRetry("消息列表补扫")
            return
        }
        let conversation = Conversation(
            window: window,
            title: AX.text(window, kAXTitleAttribute),
            sessionID: sidebar?.selected?.sessionID
        )
        let result = matcher.scan(transcript)
        guard enabled, !expireIfNeeded() else { return }

        let hasActiveCard: Bool
        if case .pending = result {
            hasActiveCard = true
        } else {
            hasActiveCard = false
        }
        let schedulerAction = scheduler.tick(
            selectedID: sidebar?.selected?.sessionID,
            backgroundCandidateIDs: sidebar?.backgroundNeedingAttention.map(\.sessionID) ?? [],
            hasActiveCardInCurrentSession: hasActiveCard,
            dryRun: dryRun,
            idleGate: idleGate
        )
        if executeSchedulerAction(schedulerAction, sidebar: sidebar, reason: reason) {
            return
        }
        guard Self.canProcessCurrentCard(in: scheduler.state) else { return }

        switch result {
        case .unavailable:
            status("消息树暂不可读", reason: reason)
            scheduleTransientRetry("消息树补扫")
        case .clear:
            scanRetry.reset()
            if let previous = gate.previous(in: conversation) {
                guard matcher.previousRowIsRetired(previous, in: transcript),
                      currentWindow(of: observation.application) == window,
                      AX.text(window, kAXTitleAttribute) == conversation.title,
                      matcher.transcript(in: window)?.list == transcript.list,
                      enabled, !expireIfNeeded() else {
                    status("原卡片结束状态未确认", reason: reason)
                    return
                }
                gate.clear(in: conversation)
                updateCapacityIssue(for: gate)
                clearPressIssueIfNeeded()
                status(dryRun ? "卡片结束等待确认 · 只读观察" : "卡片结束等待确认", reason: reason)
                if scheduler.isAwaitingRetirement(for: conversation.sessionID) {
                    let returnAction = scheduler.finishTargetAttempt(.succeeded)
                    _ = executeSchedulerAction(returnAction, sidebar: sidebar, reason: reason)
                }
                return
            }
            status("当前消息无待确认卡片", reason: reason)
        case .manual(let message, let sample):
            if let sample { samples.record(sample) }
            status(message, reason: reason)
            if Self.shouldRetryTransiently(result) {
                scheduleTransientRetry("卡片挂载补扫")
            } else {
                scanRetry.reset()
                if scheduler.isAwaitingCard(for: conversation.sessionID) {
                    let returnAction = scheduler.finishTargetAttempt(.needsManualAttention)
                    _ = executeSchedulerAction(returnAction, sidebar: sidebar, reason: reason)
                }
            }
        case .pending(let card, let content, let permission, let sample):
            samples.record(sample)
            report(
                card,
                content: content,
                permission: permission,
                in: conversation,
                app: observation.application,
                sidebar: sidebar,
                reason: reason
            )
        }
    }

    private func scheduleSchedulerCheck(after delay: TimeInterval) {
        guard enabled else { return }
        schedulerTimer?.invalidate()
        let timer = Timer(timeInterval: max(0.05, delay), repeats: false) { [weak self] _ in
            guard let self else { return }
            self.schedulerTimer = nil
            self.scan(reason: "后台调度复查")
        }
        schedulerTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @discardableResult
    private func executeSchedulerAction(
        _ action: SchedulerAction,
        sidebar: SidebarSnapshot?,
        reason: String
    ) -> Bool {
        switch action {
        case .none:
            return false
        case .logOnly(let message):
            log("[\(reason)] \(message)")
            return false
        case .logAndScheduleCheck(let message, let delay):
            log("[\(reason)] \(message)")
            scheduleSchedulerCheck(after: delay)
            return false
        case .scheduleCheck(let delay):
            scheduleSchedulerCheck(after: delay)
            return false
        case .pressConversation(let sessionID, let message):
            guard !dryRun else { return false }
            guard let button = sidebar?.button(for: sessionID), AX.canPress(button) else {
                log("[\(reason)] 侧栏目标会话按钮暂不可用，已中止本轮调度")
                if let retryAfter = scheduler.handlePressFailure() {
                    scheduleSchedulerCheck(after: retryAfter)
                }
                return false
            }
            log("[\(reason)] \(message)")
            let pressResult = AX.press(button)
            if !Self.isAcceptedSidebarPressResult(pressResult) {
                log("[\(reason)] 侧栏切换点击失败（\(pressResult.rawValue)），已中止本轮调度")
                if let retryAfter = scheduler.handlePressFailure() {
                    scheduleSchedulerCheck(after: retryAfter)
                }
                return false
            }
            scheduleSchedulerCheck(after: 0.4)
            return true
        }
    }

    private func scheduleTransientRetry(_ reason: String) {
        guard let delay = scanRetry.nextDelay() else { return }
        scheduleScan(reason, delay: delay)
    }

    private func report(_ card: CardIdentity, content: CardContent, permission: PermissionCard, in conversation: Conversation,
                        app: AXUIElement, sidebar: SidebarSnapshot?, reason: String) {
        if let blockReason = gate.considerationBlockReason(card, in: conversation) {
            switch blockReason {
            case .alreadyAttempted, .sameRowRedraw:
                status("跳过已观察卡片或身份不明确的后续卡片", reason: reason)
            case .capacityReached:
                updateCapacityIssue(for: gate)
                status("未解决会话已达上限（\(AttemptGate.historyLimit)），为防重复点击已暂停处理新会话", reason: reason)
            }
            if scheduler.isAwaitingCard(for: conversation.sessionID) {
                let returnAction = scheduler.finishTargetAttempt(.needsManualAttention)
                _ = executeSchedulerAction(returnAction, sidebar: sidebar, reason: reason)
            }
            return
        }
        let cooldown = gate.cooldownRemaining
        if cooldown > 0 {
            scheduleScan("冷却结束", delay: cooldown + 0.025)
            return
        }
        guard let window = currentWindow(of: app), window == conversation.window,
              AX.text(window, kAXTitleAttribute) == conversation.title,
              let transcript = matcher.transcript(in: window),
              case .pending(let current, let reread, _, _) = matcher.scan(transcript),
              current == card, reread == content else {
            status("卡片二次校验未通过", reason: reason)
            scheduleTransientRetry("二次校验补扫")
            return
        }
        let previousIsRetired = gate.previous(in: conversation).map {
            matcher.previousRowIsRetired($0, before: current, in: transcript)
        } ?? true
        guard gate.permits(current, in: conversation, previousIsRetired: previousIsRetired) else {
            status("上一条消息的确认状态不明，当前卡片需人工确认", reason: reason)
            if scheduler.isAwaitingCard(for: conversation.sessionID) {
                let returnAction = scheduler.finishTargetAttempt(.needsManualAttention)
                _ = executeSchedulerAction(returnAction, sidebar: sidebar, reason: reason)
            }
            return
        }
        guard currentWindow(of: app) == window,
              AX.text(window, kAXTitleAttribute) == conversation.title else {
            status("卡片二次校验未通过", reason: reason)
            scheduleTransientRetry("二次校验补扫")
            return
        }
        let canPress = AX.canPress(current.button)
        // Synchronous AX reads can outlast the session deadline.
        guard enabled, !expireIfNeeded() else { return }
        let result = recordPressOutcome(canPress: canPress) { AX.press(current.button) }
        if result.shouldRetry {
            status(result.outcome, reason: reason)
            scheduleTransientRetry("按钮就绪补扫")
            return
        }
        scanRetry.reset()
        gate.record(current, in: conversation)
        let outcome = result.outcome
        let category = permission.category?.label ?? "未归类"
        let displayCategory = permission.category == .mcp && permission.evidence == .cardText ? "\(category)（候选）" : category
        var fields = ["待确认卡片 · \(displayCategory)"]
        fields.append("依据：\(permission.evidence.rawValue)")
        if let provider = permission.provider {
            fields.append(provider)
        } else if permission.category == .mcp {
            fields.append("来源未核实")
        }
        if let operation = permission.operation { fields.append(operation) }
        fields.append("参数：\(permission.parameters.rawValue)")
        fields.append(outcome)
        status(fields.joined(separator: " · "), reason: reason, alwaysLog: true)
        if scheduler.isAwaitingCard(for: conversation.sessionID) {
            if outcome == "已触发允许点击" {
                let awaitAction = scheduler.markTargetApprovalTriggered()
                _ = executeSchedulerAction(awaitAction, sidebar: sidebar, reason: reason)
            } else {
                let returnAction = scheduler.finishTargetAttempt(.failed)
                _ = executeSchedulerAction(returnAction, sidebar: sidebar, reason: reason)
            }
        }
    }

    private func status(_ message: String, reason: String? = nil, alwaysLog: Bool = false) {
        guard alwaysLog || lastStatus != message else { return }
        lastStatus = message
        log(reason.map { "[\($0)] \(message)" } ?? message)
    }
}

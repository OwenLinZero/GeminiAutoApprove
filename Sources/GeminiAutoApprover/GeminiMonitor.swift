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

    func rebind(window: AXUIElement?, transcript: Transcript?) {
        let layout = [kAXCreatedNotification, kAXLayoutChangedNotification]
        let messageChanges = [kAXLayoutChangedNotification, kAXRowCountChangedNotification]
        var next = Set((layout + [kAXFocusedWindowChangedNotification, kAXFocusedUIElementChangedNotification])
            .map { Subscription(element: application, notification: $0) })
        if let window {
            next.formUnion(layout.map { Subscription(element: window, notification: $0) })
        }
        if let transcript {
            for element in [transcript.scrollArea, transcript.list] {
                next.formUnion(messageChanges.map { Subscription(element: element, notification: $0) })
            }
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
        log("AXObserver PID \(pid)，订阅 \(registered.count)/\(requested.count)")
    }

    deinit {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}

private struct Conversation: Hashable {
    let window: AXUIElement
    let title: String?
}

private struct AttemptGate {
    private var waitingToClear = Set<Conversation>()
    private var recent: [CardIdentity] = []
    private var nextPress = DispatchTime.now()

    mutating func clear(in conversation: Conversation) {
        waitingToClear.remove(conversation)
    }

    func permits(_ card: CardIdentity, in conversation: Conversation) -> Bool {
        !waitingToClear.contains(conversation) && waitingToClear.count < 64 && !recent.contains(card)
    }

    var cooldownRemaining: TimeInterval {
        let now = DispatchTime.now().uptimeNanoseconds
        let next = nextPress.uptimeNanoseconds
        return next > now ? Double(next - now) / 1_000_000_000 : 0
    }

    mutating func record(_ card: CardIdentity, in conversation: Conversation) {
        waitingToClear.insert(conversation)
        recent.append(card)
        if recent.count > 64 { recent.removeFirst() }
        nextPress = .now() + .milliseconds(1_500)
    }
}

final class GeminiMonitor {
    private static let retryDelays = [1, 2, 4, 8]
    let dryRun: Bool
    private(set) var enabled = false
    private let matcher = CardMatcher()
    private let workspace = NSWorkspace.shared
    private var workspaceTokens: [NSObjectProtocol] = []
    private var observation: Observation?
    private var launchRetry: DispatchWorkItem?
    private var registrationRetry: DispatchWorkItem?
    private var registrationRetryCount = 0
    private var pendingScan: Timer?
    private var pendingEvents = Set<String>()
    private var lastPID: pid_t?
    private var gate = AttemptGate()
    private var lastStatus: String?

    init(dryRun: Bool) { self.dryRun = dryRun }

    func toggle() {
        if enabled {
            stop()
            log("已暂停")
            return
        }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        guard AXIsProcessTrustedWithOptions([key: true] as CFDictionary) else {
            log("辅助功能权限缺失。请授权启动终端或应用，然后重新开启。")
            return
        }
        enabled = true
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.6)
        log(dryRun ? "开始监听（只读观察）" : "开始监听（只读 Get Me 自动确认）")
        subscribeToWorkspace()
        reconcile(reason: "开启时扫描")
    }

    func stop() {
        enabled = false
        for token in workspaceTokens { workspace.notificationCenter.removeObserver(token) }
        workspaceTokens.removeAll()
        detach()
        lastStatus = nil
    }

    private func subscribeToWorkspace() {
        let names = [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification]
        workspaceTokens = names.map { name in
            workspace.notificationCenter.addObserver(forName: name, object: workspace, queue: .main) { [weak self] note in
                guard let self, self.enabled,
                      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == geminiBundleID else { return }
                if name == NSWorkspace.didTerminateApplicationNotification,
                   app.processIdentifier == self.observation?.pid {
                    self.detach()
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
        pendingEvents.removeAll()
        if let observation { log("已释放 Gemini PID \(observation.pid) 的 AXObserver") }
        observation = nil
    }

    private func reconcile(reason: String, launchAttempt: Int = 0) {
        guard enabled else { return }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: geminiBundleID)
            .filter { !$0.isTerminated }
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
        guard let next = Observation(pid: pid, onEvent: { [weak self] in self?.scheduleScan($0) }) else {
            guard launchAttempt < Self.retryDelays.count else {
                status("Gemini AXObserver 尚未就绪，等待下次应用激活")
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
            guard let self, let observation, self.enabled, self.observation === observation else { return }
            self.registrationRetry = nil
            if observation.retryRegistrations() {
                self.scan(reason: "订阅恢复")
            }
            if observation.needsRegistrationRetry, self.registrationRetryCount == delays.count {
                log("Gemini PID \(observation.pid) 仍有通知未就绪，等待下次应用激活")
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

    private func currentWindow(of app: AXUIElement) -> AXUIElement? {
        let (result, value) = readAttribute(app, kAXWindowsAttribute)
        guard result == .success, let windows = value as? [AXUIElement] else { return nil }
        if let focused = AX.element(app, kAXFocusedWindowAttribute), windows.contains(focused) { return focused }
        return windows.count == 1 ? windows.first : nil
    }

    private func scan(reason: String) {
        guard enabled, let observation else { return }
        let window = currentWindow(of: observation.application)
        let transcript = window.flatMap { matcher.transcript(in: $0) }
        observation.rebind(window: window, transcript: transcript)
        scheduleRegistrationRetry(for: observation)
        guard observation.hasSubscriptions else {
            let message = observation.needsRegistrationRetry ? "等待 Gemini 辅助功能通知就绪" : "Gemini 当前没有可用的辅助功能通知"
            status(message, reason: reason)
            return
        }
        guard let window, let transcript else {
            status("未定位到唯一 Gemini 活动消息列表", reason: reason)
            return
        }
        let conversation = Conversation(window: window, title: AX.text(window, kAXTitleAttribute))
        switch matcher.scan(transcript) {
        case .unavailable:
            status("消息树暂不可读", reason: reason)
        case .clear:
            gate.clear(in: conversation)
            status("当前消息无待确认卡片", reason: reason)
        case .manual(let message):
            status(message, reason: reason)
        case .match(let card):
            confirm(card, in: conversation, app: observation.application, reason: reason)
        }
    }

    private func confirm(_ card: CardIdentity, in conversation: Conversation, app: AXUIElement, reason: String) {
        guard gate.permits(card, in: conversation) else {
            status("跳过已处理卡片", reason: reason)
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
              case .match(let current) = matcher.scan(transcript),
              current == card,
              currentWindow(of: app) == window,
              AX.text(window, kAXTitleAttribute) == conversation.title,
              AX.canPress(current.button) else {
            status("卡片二次校验未通过", reason: reason)
            return
        }
        gate.record(current, in: conversation)
        if dryRun {
            status("只读命中 Get Me，AXEnabled=true，AXPress 可用", reason: reason)
            return
        }
        let result = AXUIElementPerformAction(current.button, kAXPressAction as CFString)
        status("Get Me AXPress 返回 \(result.rawValue)", reason: reason)
    }

    private func status(_ message: String, reason: String? = nil) {
        guard lastStatus != message else { return }
        lastStatus = message
        log(reason.map { "[\($0)] \(message)" } ?? message)
    }
}

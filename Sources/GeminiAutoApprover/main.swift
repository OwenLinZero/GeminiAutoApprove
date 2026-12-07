import AppKit

final class MenuBarApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults: UserDefaults
    private let monitor: GeminiMonitor
    private var statusItem: NSStatusItem?
    private var issueItem: NSMenuItem?
    private var toggleItem: NSMenuItem?
    private var durationItem: NSMenuItem?
    private var remainingItem: NSMenuItem?
    private var countdownTimer: Timer?
    private var hotKey: GlobalHotKey?
    private var menuHotKey: GlobalHotKey?
    private var hasHotKey = false
    private var isTrackingMenu = false

    init(defaults: UserDefaults = .standard, dryRun: Bool = false) {
        self.defaults = defaults
        let choice = MonitoringDuration(savedValue: defaults.string(forKey: MonitoringDuration.preferenceKey))
        monitor = GeminiMonitor(duration: choice, samples: AppLog.samples, dryRun: dryRun)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let statusItem = NSStatusBar.system.statusItem(withLength: 24)
        statusItem.autosaveName = "GeminiAutoApprover"
        let menu = NSMenu()
        menu.delegate = self
        let issue = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        issue.isHidden = true
        menu.addItem(issue)
        let toggle = NSMenuItem(title: "", action: #selector(toggleMonitoring), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        let remaining = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        menu.addItem(remaining)
        let duration = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let choices = NSMenu()
        for choice in MonitoringDuration.allCases {
            let item = NSMenuItem(title: choice.label, action: #selector(selectDuration(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = choice.rawValue
            choices.addItem(item)
        }
        duration.submenu = choices
        menu.addItem(duration)
        menu.addItem(.separator())
        let logs = NSMenuItem(title: "打开日志", action: #selector(openLog), keyEquivalent: "")
        logs.target = self
        menu.addItem(logs)
        let samples = NSMenuItem(title: "打开卡片样本", action: #selector(openCardSamples), keyEquivalent: "")
        samples.target = self
        menu.addItem(samples)
        let quit = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
        self.statusItem = statusItem
        self.issueItem = issue
        self.toggleItem = toggle
        self.durationItem = duration
        self.remainingItem = remaining
        monitor.onStateChange = { [weak self] in self?.render() }

        let hotKey = GlobalHotKey(.toggle) { [weak self] in self?.toggleMonitoring() }
        let result = hotKey.register()
        self.hotKey = hotKey
        hasHotKey = result == noErr
        let menuHotKey = GlobalHotKey(.menu) { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.showMenu() }
        }
        let menuShortcutResult = menuHotKey.register()
        self.menuHotKey = menuHotKey
        render()
        statusItem.isVisible = true
        log("已启动，默认暂停（\(monitor.dryRun ? "只读观察" : "自动全量通过")）")
        log("菜单栏项目：GeminiAutoApprove。也可在启动终端按 Ctrl-C 退出。")
        let toggleShortcut = GlobalHotKey.Shortcut.toggle.display
        log(hasHotKey ? "全局快捷键 \(toggleShortcut) 已注册" : "监听快捷键 \(toggleShortcut) 注册失败（\(result)）")
        let menuShortcut = GlobalHotKey.Shortcut.menu.display
        log(menuShortcutResult == noErr
            ? "全局快捷键 \(menuShortcut) 可打开菜单"
            : "菜单快捷键 \(menuShortcut) 注册失败（\(menuShortcutResult)）")
    }

    @objc private func toggleMonitoring() {
        monitor.toggle()
    }

    @objc private func selectDuration(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let choice = MonitoringDuration(rawValue: value) else {
            return
        }
        defaults.set(choice.rawValue, forKey: MonitoringDuration.preferenceKey)
        monitor.selectDuration(choice)
    }

    private func render() {
        let issue = monitor.issue
        issueItem?.isHidden = issue == nil
        issueItem?.title = issue.map { "异常：\($0.summary)" } ?? ""
        let state: String
        if let issue {
            state = "异常（\(issue.summary)）"
        } else {
            state = monitor.enabled ? "运行中" : "已暂停"
        }
        let title = monitor.enabled ? "暂停监听" : "开启监听"
        let mode = monitor.dryRun ? " · 只读观察" : " · 自动通过"
        toggleItem?.title = (hasHotKey ? "\(title)  \(GlobalHotKey.Shortcut.toggle.display)" : title) + mode
        durationItem?.title = "运行时长 · \(monitor.duration.label)"
        for item in durationItem?.submenu?.items ?? [] {
            item.state = item.representedObject as? String == monitor.duration.rawValue ? .on : .off
        }
        updateCountdown()
        let description = "GeminiAutoApprove · \(state)\(mode)"
        if let button = statusItem?.button {
            let image = MenuBarIcon.image(isActive: monitor.enabled, hasIssue: issue != nil)
            image.accessibilityDescription = description
            button.image = image
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel(description)
            button.toolTip = description
        }
    }

    private func updateCountdown() {
        let remaining = monitor.remainingSeconds
        remainingItem?.isHidden = remaining == nil
        if let remaining {
            let text = String(format: "%02lld:%02lld:%02lld", remaining / 3600, (remaining / 60) % 60, remaining % 60)
            remainingItem?.title = "剩余 \(text)"
        }
        guard isTrackingMenu, remaining != nil else {
            countdownTimer?.invalidate()
            countdownTimer = nil
            return
        }
        guard countdownTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, !self.monitor.expireIfNeeded() else { return }
            self.updateCountdown()
        }
        countdownTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func showMenu() {
        guard !isTrackingMenu, let menu = statusItem?.menu else { return }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    func menuWillOpen(_ menu: NSMenu) {
        isTrackingMenu = true
        monitor.checkAccessibilityHealth()
        monitor.expireIfNeeded()
        updateCountdown()
        log("已打开控制菜单")
    }

    func menuDidClose(_ menu: NSMenu) {
        isTrackingMenu = false
        countdownTimer?.invalidate()
        countdownTimer = nil
    }

    @objc private func openLog() {
        AppLog.local.flush()
        if NSWorkspace.shared.open(AppLog.local.fileURL) { return }
        let alert = NSAlert()
        alert.messageText = "无法打开本地日志"
        alert.informativeText = AppLog.local.fileURL.path
        alert.runModal()
    }

    @objc private func openCardSamples() {
        AppLog.samples.flush()
        let directory = AppLog.samples.directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                  attributes: [.posixPermissions: 0o700])
        if NSWorkspace.shared.open(directory) { return }
        let alert = NSAlert()
        alert.messageText = "无法打开卡片样本"
        alert.informativeText = directory.path
        alert.runModal()
    }

    @objc private func quit() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        countdownTimer?.invalidate()
        monitor.onStateChange = nil
        monitor.stop()
        hotKey?.unregister()
        menuHotKey?.unregister()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        AppLog.samples.flush()
        log("已退出")
        AppLog.local.flush()
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments == ["--help"] {
    print("swift run GeminiAutoApprover [--dry-run]")
    print("开启监听后自动全量通过待确认的 Gemini 授权卡片；传入 --dry-run 时仅只读观察。")
    exit(EXIT_SUCCESS)
}
guard arguments.isEmpty || arguments == ["--dry-run"] else {
    FileHandle.standardError.write(Data("用法：swift run GeminiAutoApprover [--dry-run]\n".utf8))
    exit(EXIT_FAILURE)
}

let instanceLock: SingleInstanceLock?
do {
    instanceLock = try SingleInstanceLock.acquire(in: AppLog.directory)
} catch {
    FileHandle.standardError.write(Data("GeminiAutoApprove 单实例锁初始化失败：\(error.localizedDescription)\n".utf8))
    exit(EXIT_FAILURE)
}
guard let instanceLock else {
    let message = "已有 GeminiAutoApprove 实例正在运行，本次启动已退出。"
    log(message)
    AppLog.local.flush()
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(EXIT_FAILURE)
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let delegate = MenuBarApp(dryRun: arguments == ["--dry-run"])
application.delegate = delegate
withExtendedLifetime((delegate, instanceLock)) { application.run() }

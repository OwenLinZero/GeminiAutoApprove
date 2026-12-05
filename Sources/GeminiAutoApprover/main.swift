import AppKit

private let timestamp = ISO8601DateFormatter()

func log(_ message: String) {
    print("\(timestamp.string(from: Date())) \(message)")
    fflush(stdout)
}

final class MenuBarApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let monitor: GeminiMonitor
    private var statusItem: NSStatusItem?
    private var toggleItem: NSMenuItem?
    private var hotKey: GlobalHotKey?
    private var menuHotKey: GlobalHotKey?
    private var hasHotKey = false
    private var isTrackingMenu = false

    init(dryRun: Bool) { monitor = GeminiMonitor(dryRun: dryRun) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let statusItem = NSStatusBar.system.statusItem(withLength: 24)
        statusItem.autosaveName = "GeminiAutoApprover"
        let menu = NSMenu()
        menu.delegate = self
        let toggle = NSMenuItem(title: "", action: #selector(toggleMonitoring), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
        self.statusItem = statusItem
        self.toggleItem = toggle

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
        log(monitor.dryRun ? "已启动，默认暂停（只读观察）" : "已启动，默认暂停")
        log("菜单栏项目：GeminiAutoApprover。也可在启动终端按 Ctrl-C 退出。")
        let toggleShortcut = GlobalHotKey.Shortcut.toggle.display
        log(hasHotKey ? "全局快捷键 \(toggleShortcut) 已注册" : "监听快捷键 \(toggleShortcut) 注册失败（\(result)）")
        let menuShortcut = GlobalHotKey.Shortcut.menu.display
        log(menuShortcutResult == noErr
            ? "全局快捷键 \(menuShortcut) 可打开菜单"
            : "菜单快捷键 \(menuShortcut) 注册失败（\(menuShortcutResult)）")
    }

    @objc private func toggleMonitoring() {
        monitor.toggle()
        render()
    }

    private func render() {
        let state = monitor.enabled ? "运行中" : "已暂停"
        let title = monitor.enabled ? "暂停监听" : "开启监听"
        let mode = monitor.dryRun ? " · 只读观察" : ""
        toggleItem?.title = (hasHotKey ? "\(title)  \(GlobalHotKey.Shortcut.toggle.display)" : title) + mode
        let description = "GeminiAutoApprover · \(state)\(mode)"
        if let button = statusItem?.button {
            let image = statusIcon(running: monitor.enabled, description: description)
            button.image = image
            button.title = image == nil ? (monitor.enabled ? "●" : "○") : ""
            button.imagePosition = image == nil ? .noImage : .imageOnly
            button.contentTintColor = monitor.enabled ? .systemGreen : .systemGray
            button.setAccessibilityLabel(description)
            button.toolTip = description
        }
    }

    private func statusIcon(running: Bool, description: String) -> NSImage? {
        let size = NSSize(width: 16, height: 16)
        let pixels = 32
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                            isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap)?.cgContext else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        context.scaleBy(x: 2, y: 2)
        let dot = CGRect(x: 3.5, y: 3.5, width: 9, height: 9)
        if running {
            context.setFillColor(NSColor.systemGreen.cgColor)
            context.fillEllipse(in: dot)
        } else {
            context.setStrokeColor(NSColor.systemGray.cgColor)
            context.setLineWidth(1.5)
            context.strokeEllipse(in: dot)
        }
        bitmap.size = size
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        image.accessibilityDescription = description
        return image
    }

    private func showMenu() {
        guard !isTrackingMenu, let menu = statusItem?.menu else { return }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    func menuWillOpen(_ menu: NSMenu) {
        isTrackingMenu = true
        log("已打开控制菜单")
    }

    func menuDidClose(_ menu: NSMenu) {
        isTrackingMenu = false
    }

    @objc private func quit() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
        hotKey?.unregister()
        menuHotKey?.unregister()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        log("已退出")
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments == ["--help"] {
    print("swift run GeminiAutoApprover [--dry-run]")
    exit(EXIT_SUCCESS)
}
guard arguments.isEmpty || arguments == ["--dry-run"] else {
    FileHandle.standardError.write(Data("用法：swift run GeminiAutoApprover [--dry-run]\n".utf8))
    exit(EXIT_FAILURE)
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let delegate = MenuBarApp(dryRun: arguments == ["--dry-run"])
application.delegate = delegate
withExtendedLifetime(delegate) { application.run() }

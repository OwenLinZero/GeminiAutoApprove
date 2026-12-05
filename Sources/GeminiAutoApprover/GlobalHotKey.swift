import Carbon

final class GlobalHotKey {
    struct Shortcut {
        static let toggle = Shortcut(id: 1, keyCode: UInt32(kVK_ANSI_A), display: "⌃⇧⌘A", onRelease: false)
        static let menu = Shortcut(id: 2, keyCode: UInt32(kVK_ANSI_M), display: "⌃⇧⌘M", onRelease: true)

        let id: UInt32
        let keyCode: UInt32
        let display: String
        let onRelease: Bool
    }

    private let shortcut: Shortcut
    private let action: () -> Void
    private var id: EventHotKeyID { EventHotKeyID(signature: 0x47414150, id: shortcut.id) }
    private var handler: EventHandlerRef?
    private var key: EventHotKeyRef?
    private var held = false

    init(_ shortcut: Shortcut, action: @escaping () -> Void) {
        self.shortcut = shortcut
        self.action = action
    }

    func register() -> OSStatus {
        let target = GetApplicationEventTarget()
        var events = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let context = Unmanaged.passUnretained(self).toOpaque()
        let result = events.withUnsafeMutableBufferPointer { events in
            InstallEventHandler(target, { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                return Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue().handle(event)
            }, events.count, events.baseAddress, context, &handler)
        }
        guard result == noErr else { return result }
        let modifiers = UInt32(controlKey | shiftKey | cmdKey)
        let status = RegisterEventHotKey(shortcut.keyCode, modifiers, id, target, 0, &key)
        if status != noErr { unregister() }
        return status
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var received = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &received)
        guard status == noErr, received.id == id.id, received.signature == id.signature else {
            return OSStatus(eventNotHandledErr)
        }
        if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
            let shouldRun = held && shortcut.onRelease
            held = false
            if shouldRun { action() }
        } else if !held {
            held = true
            if !shortcut.onRelease { action() }
        }
        return noErr
    }

    func unregister() {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
        key = nil
        handler = nil
        held = false
    }

    deinit { unregister() }
}

import AppKit
import Carbon

/// Registers global Carbon hotkeys (Option+L, Option+H, Option+F, Option+R, Option+[, Option+])
/// and tracks Left Option + Shift hold to temporarily unlock media controls.
final class HotkeyService {
    private enum HotkeyID: UInt32 {
        case lockToggle = 9001
        case hideToggle = 9002
        case nudgeBack = 9003
        case nudgeForward = 9004
        case vibeToggle = 9005
        case reconnect = 9006
    }

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []

    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var isHoldingMediaShortcut = false

    private(set) var lockShortcutDisplay: String = "⌥+L"

    var onLockToggle: (() -> Void)?
    var onHideToggle: (() -> Void)?
    var onNudgeBack: (() -> Void)?
    var onNudgeForward: (() -> Void)?
    var onVibeToggle: (() -> Void)?
    var onReconnect: (() -> Void)?
    var onMediaShortcutHoldChanged: ((Bool) -> Void)?

    func registerAll() {
        unregisterAll()

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let userData = userData, let eventRef = eventRef else { return OSStatus(eventNotHandledErr) }
                let service = Unmanaged<HotkeyService>.fromOpaque(userData).takeUnretainedValue()
                var hkID = EventHotKeyID()
                let err = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard err == noErr else { return err }
                DispatchQueue.main.async {
                    service.handleHotkey(id: hkID.id)
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )

        if status == noErr {
            // Option + L (with Ctrl+Opt+L and Opt+Shift+L fallbacks)
            if registerHotKey(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(optionKey), id: .lockToggle) {
                lockShortcutDisplay = "⌥+L"
            } else if registerHotKey(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(controlKey | optionKey), id: .lockToggle) {
                lockShortcutDisplay = "⌃+⌥+L"
            } else if registerHotKey(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(optionKey | shiftKey), id: .lockToggle) {
                lockShortcutDisplay = "⌥+⇧+L"
            } else {
                lockShortcutDisplay = "(None)"
            }

            _ = registerHotKey(keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(optionKey), id: .hideToggle)
            _ = registerHotKey(keyCode: UInt32(kVK_ANSI_LeftBracket), modifiers: UInt32(optionKey), id: .nudgeBack)
            _ = registerHotKey(keyCode: UInt32(kVK_ANSI_RightBracket), modifiers: UInt32(optionKey), id: .nudgeForward)
            _ = registerHotKey(keyCode: UInt32(kVK_ANSI_F), modifiers: UInt32(optionKey), id: .vibeToggle)
            _ = registerHotKey(keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(optionKey), id: .reconnect)
        }

        // Monitor Option + Shift hold to temporarily expose media controls on locked overlay
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.evaluateModifierFlags(event.modifierFlags)
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.evaluateModifierFlags(event.modifierFlags)
            return event
        }
    }

    private func evaluateModifierFlags(_ flags: NSEvent.ModifierFlags) {
        let relevant = flags.intersection([.option, .shift, .command, .control])
        let holding = relevant == [.option, .shift]
        if holding != isHoldingMediaShortcut {
            isHoldingMediaShortcut = holding
            DispatchQueue.main.async { [weak self] in
                self?.onMediaShortcutHoldChanged?(holding)
            }
        }
    }

    private func registerHotKey(keyCode: UInt32, modifiers: UInt32, id: HotkeyID) -> Bool {
        let hkID = EventHotKeyID(signature: FourCharCode(0x4C595243), id: id.rawValue) // 'LYRC'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref = ref {
            hotKeyRefs.append(ref)
            return true
        }
        return false
    }

    private func handleHotkey(id: UInt32) {
        guard let hk = HotkeyID(rawValue: id) else { return }
        switch hk {
        case .lockToggle: onLockToggle?()
        case .hideToggle: onHideToggle?()
        case .nudgeBack: onNudgeBack?()
        case .nudgeForward: onNudgeForward?()
        case .vibeToggle: onVibeToggle?()
        case .reconnect: onReconnect?()
        }
    }

    func unregisterAll() {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()

        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }

        if let gm = globalFlagsMonitor {
            NSEvent.removeMonitor(gm)
            globalFlagsMonitor = nil
        }
        if let lm = localFlagsMonitor {
            NSEvent.removeMonitor(lm)
            localFlagsMonitor = nil
        }
    }

    deinit {
        unregisterAll()
    }
}

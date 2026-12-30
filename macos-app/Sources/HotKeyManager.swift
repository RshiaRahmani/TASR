import Carbon
import Foundation

final class HotKeyManager {
    static let shared = HotKeyManager()

    private var mainHotKeyRef: EventHotKeyRef?
    private var escapeHotKeyRef: EventHotKeyRef?
    private var translateHotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    var onMainHotKey: (() -> Void)?
    var onEscapeHotKey: (() -> Void)?
    var onTranslateHotKey: (() -> Void)?

    private let mainID = EventHotKeyID(signature: OSType(0x54415352), id: 1)       // 'TASR' #1
    private let escapeID = EventHotKeyID(signature: OSType(0x54415352), id: 2)     // 'TASR' #2
    private let translateID = EventHotKeyID(signature: OSType(0x54415352), id: 3)  // 'TASR' #3

    private init() {
        installHandler()
    }

    deinit {
        unregisterMain()
        unregisterEscape()
        unregisterTranslate()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    private func installHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ -> OSStatus in
                guard let event else { return noErr }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr else { return err }

                DispatchQueue.main.async {
                    switch hotKeyID.id {
                    case 1:
                        HotKeyManager.shared.onMainHotKey?()
                    case 2:
                        HotKeyManager.shared.onEscapeHotKey?()
                    case 3:
                        HotKeyManager.shared.onTranslateHotKey?()
                    default:
                        break
                    }
                }
                return noErr
            },
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )

        if status != noErr {
            NSLog("TASR: Failed to install hotkey handler: \(status)")
        }
    }

    func register(shortcut: ShortcutOption) {
        unregisterMain()
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            mainID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            mainHotKeyRef = ref
        } else {
            NSLog("TASR: Failed to register hotkey \(shortcut.label): \(status)")
        }
    }

    func registerTranslate(shortcut: TranslateShortcutOption) {
        unregisterTranslate()
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            translateID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            translateHotKeyRef = ref
        } else {
            NSLog("TASR: Failed to register translate hotkey \(shortcut.label): \(status)")
        }
    }

    func unregisterMain() {
        if let ref = mainHotKeyRef {
            UnregisterEventHotKey(ref)
            mainHotKeyRef = nil
        }
    }

    func unregisterTranslate() {
        if let ref = translateHotKeyRef {
            UnregisterEventHotKey(ref)
            translateHotKeyRef = nil
        }
    }

    func registerEscape() {
        guard escapeHotKeyRef == nil else { return }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(kVK_Escape),
            0,
            escapeID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr {
            escapeHotKeyRef = ref
        }
    }

    func unregisterEscape() {
        if let ref = escapeHotKeyRef {
            UnregisterEventHotKey(ref)
            escapeHotKeyRef = nil
        }
    }
}

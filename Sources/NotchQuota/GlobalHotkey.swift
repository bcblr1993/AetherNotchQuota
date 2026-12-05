import AppKit
import Carbon

/// Supported global hotkey presets for toggling the All-in-One AI Quota Dashboard.
enum GlobalHotkeyPreset: String, CaseIterable {
    case optShiftQ
    case ctrlOptQ
    case cmdShiftK

    static let enabledPreferenceKey = "globalHotkeyEnabled"
    static let presetPreferenceKey = "globalHotkeyPreset"

    var title: String {
        switch self {
        case .optShiftQ: return "⌥⇧Q"
        case .ctrlOptQ: return "⌃⌥Q"
        case .cmdShiftK: return "⌘⇧K"
        }
    }

    var keyCode: UInt32 {
        switch self {
        case .optShiftQ, .ctrlOptQ: return UInt32(kVK_ANSI_Q)
        case .cmdShiftK: return UInt32(kVK_ANSI_K)
        }
    }

    var modifiers: UInt32 {
        switch self {
        case .optShiftQ: return UInt32(optionKey | shiftKey)
        case .ctrlOptQ: return UInt32(controlKey | optionKey)
        case .cmdShiftK: return UInt32(cmdKey | shiftKey)
        }
    }

    static func restored(_ saved: String?) -> Self {
        saved.flatMap(Self.init(rawValue:)) ?? .optShiftQ
    }
}

/// Zero-polling Carbon global hotkey controller (requires zero Accessibility permissions, zero timers).
@MainActor final class GlobalHotkeyController {
    var onTrigger: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private(set) var enabled = false
    private(set) var preset: GlobalHotkeyPreset = .optShiftQ

    private static weak var activeController: GlobalHotkeyController?
    private static let signature: OSType = 0x4E51484B // 'NQHK'

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }

    func configure(enabled: Bool, preset: GlobalHotkeyPreset) {
        self.enabled = enabled
        self.preset = preset
        unregister()
        guard enabled else { return }

        Self.activeController = self
        if handlerRef == nil {
            var eventSpec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(
                GetApplicationEventTarget(),
                { _, _, _ -> OSStatus in
                    Task { @MainActor in
                        GlobalHotkeyController.activeController?.onTrigger?()
                    }
                    return noErr
                },
                1,
                &eventSpec,
                nil,
                &handlerRef
            )
        }
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: 1)
        RegisterEventHotKey(preset.keyCode, preset.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }
}

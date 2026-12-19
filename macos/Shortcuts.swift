import AppKit
import Carbon.HIToolbox

final class Shortcuts {
    private static let signature: OSType = 0x4B4E_454C
    private var handler: EventHandlerRef?
    private var toggleRef: EventHotKeyRef?
    private var stopRef: EventHotKeyRef?
    private var pressed = false
    var onToggle: () -> Void = {}
    var onStop: () -> Void = {}

    init() {
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let callback: EventHandlerUPP = { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            return MainActor.assumeIsolated {
                let keys = Unmanaged<Shortcuts>.fromOpaque(context).takeUnretainedValue()
                return keys.handle(event)
            }
        }
        InstallEventHandler(
            GetApplicationEventTarget(), callback, specs.count, &specs,
            Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var identity = EventHotKeyID()
        let status = GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &identity
        )
        guard status == noErr, identity.signature == Self.signature else {
            return OSStatus(eventNotHandledErr)
        }
        let down = GetEventKind(event) == kEventHotKeyPressed
        if identity.id == 1, toggleRef != nil {
            guard down != pressed else { return noErr }
            pressed = down
            if down { onToggle() }
        } else if identity.id == 2, down, stopRef != nil {
            onStop()
        }
        return noErr
    }

    func set(_ shortcut: Shortcut?) -> Bool {
        if let toggleRef { UnregisterEventHotKey(toggleRef) }
        toggleRef = nil
        pressed = false
        guard let shortcut else { return true }
        guard handler != nil else { return false }
        let (code, flags) = shortcut.binding
        return RegisterEventHotKey(
            UInt32(code), UInt32(flags), EventHotKeyID(signature: Self.signature, id: 1),
            GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &toggleRef
        ) == noErr
    }

    func enableEscape() -> Bool {
        guard handler != nil else { return false }
        if stopRef != nil { return true }
        return RegisterEventHotKey(
            UInt32(kVK_Escape), 0, EventHotKeyID(signature: Self.signature, id: 2),
            GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &stopRef
        ) == noErr
    }

    func releaseEscape() {
        if let stopRef { UnregisterEventHotKey(stopRef) }
        stopRef = nil
    }

    func close() {
        _ = set(nil)
        releaseEscape()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}

import Carbon.HIToolbox
import OSLog

@MainActor
final class OverviewShortcut {
    private nonisolated static let signature: OSType = 0x534E4150
    private nonisolated static let identifier: UInt32 = 1
    private let logger = Logger(subsystem: "local.snaplet.app", category: "LayoutOverview")
    private let toggle: @MainActor () -> Void
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?

    init(toggle: @escaping @MainActor () -> Void) {
        self.toggle = toggle
    }

    @discardableResult
    func start() -> Bool {
        guard hotKey == nil else { return true }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let target = GetApplicationEventTarget()
        let status = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let error = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                          EventParamType(typeEventHotKeyID), nil,
                                          MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard error == noErr, key.signature == OverviewShortcut.signature,
                  key.id == OverviewShortcut.identifier else {
                return OSStatus(eventNotHandledErr)
            }
            let shortcut = Unmanaged<OverviewShortcut>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { shortcut.toggle() }
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler)

        guard status == noErr else {
            logger.error("Could not install the layout overview shortcut handler: \(status)")
            return false
        }
        let key = EventHotKeyID(signature: Self.signature, id: Self.identifier)
        let registration = RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey),
                                               key, target, OptionBits(kEventHotKeyExclusive), &hotKey)
        guard registration == noErr else {
            logger.error("Could not register Control-Option-Space: \(registration)")
            stop()
            return false
        }
        logger.notice("Layout overview shortcut registered")
        return true
    }

    func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }
}

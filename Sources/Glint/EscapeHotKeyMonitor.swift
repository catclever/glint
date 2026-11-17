import AppKit
import Carbon.HIToolbox

private func glintCarbonEscapeHotKeyCallback(
    _ nextHandler: EventHandlerCallRef?,
    _ eventRef: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let eventRef, let userData else {
        return OSStatus(eventNotHandledErr)
    }

    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        eventRef,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )

    guard status == noErr,
          hotKeyID.signature == EscapeHotKeyMonitor.hotKeySignature,
          hotKeyID.id == EscapeHotKeyMonitor.hotKeyIdentifier else {
        return OSStatus(eventNotHandledErr)
    }

    let rawAddress = UInt(bitPattern: userData)
    MainActor.assumeIsolated {
        guard let ptr = UnsafeMutableRawPointer(bitPattern: rawAddress) else { return }
        let monitor = Unmanaged<EscapeHotKeyMonitor>.fromOpaque(ptr).takeUnretainedValue()
        monitor.notifyEscapePressed()
    }
    return noErr
}

/*
 * [Bug Fix — Ephemeral Carbon `Esc` HotKey Scoped Strictly to Visible PeekPanel]
 * 1. Problem Fixed: Because `PeekPanel` floats across all Spaces (`level = .floating`,
 *    `.nonactivatingPanel`, `hidesOnDeactivate = false`), if another app holds active focus or
 *    `WKWebView`'s out-of-process responder intercepts focus, `NSEvent.addLocalMonitorForEvents`
 *    alone does not receive `Esc` keystrokes.
 * 2. Resolution Logic: Dynamically register a zero-permission Carbon hotkey (`RegisterEventHotKey`
 *    for `kVK_Escape` = 53, modifiers = 0) ONLY while `PeekPanel` is visible on screen, and
 *    immediately call `UnregisterEventHotKey` the instant `PeekPanel` dismisses or closes so
 *    normal `Esc` behavior in Vim/Terminal/IDEs is 100% untouched whenever `PeekPanel` is hidden.
 * 3. Caveats for Subsequent Development: Every code path that hides `PeekPanel` (`dismiss`,
 *    `windowWillClose`, `applicationWillTerminate`) MUST call `unregister()` / `teardown()`.
 */
@MainActor
final class EscapeHotKeyMonitor {
    nonisolated static let hotKeySignature: OSType = 0x474C_4E54 // 'GLNT'
    nonisolated static let hotKeyIdentifier: UInt32 = 1

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?
    var onEscapePressed: (@MainActor () -> Void)?

    /// Registers global `Esc` interception while the transient `PeekPanel` is on screen.
    func register() {
        installEventHandlerIfNeeded()
        guard hotKeyRef == nil else { return }

        let hotKeyID = EventHotKeyID(
            signature: Self.hotKeySignature,
            id: Self.hotKeyIdentifier
        )
        var registeredRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(kVK_Escape),
            0,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &registeredRef
        )
        if status == noErr {
            hotKeyRef = registeredRef
        }
    }

    /// Immediately releases global `Esc` interception so host apps receive `Esc` normally.
    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
    }

    /// Releases both the hotkey registration and the Carbon event handler on shutdown.
    func teardown() {
        unregister()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    fileprivate func notifyEscapePressed() {
        onEscapePressed?()
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var installedHandler: EventHandlerRef?
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            glintCarbonEscapeHotKeyCallback,
            1,
            &eventSpec,
            selfPtr,
            &installedHandler
        )
        if status == noErr {
            eventHandlerRef = installedHandler
        }
    }
}

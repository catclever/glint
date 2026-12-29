import AppKit
import ApplicationServices
import Foundation
import GlintCore

private func glintGlobalLinkPickerEventTapCallback(
    _ proxy: CGEventTapProxy,
    _ type: CGEventType,
    _ event: CGEvent,
    _ userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else {
        return Unmanaged.passUnretained(event)
    }

    let rawUserInfo = UInt(bitPattern: userInfo)
    let rawEventAddress = UInt(bitPattern: Unmanaged.passUnretained(event).toOpaque())

    let shouldSwallow = MainActor.assumeIsolated {
        guard let ptr = UnsafeMutableRawPointer(bitPattern: rawUserInfo),
              let eventPtr = UnsafeMutableRawPointer(bitPattern: rawEventAddress) else {
            return false
        }
        let monitor = Unmanaged<GlobalLinkPickerMonitor>.fromOpaque(ptr).takeUnretainedValue()
        let cgEvent = Unmanaged<CGEvent>.fromOpaque(eventPtr).takeUnretainedValue()
        return monitor.handleEventTap(type: type, event: cgEvent)
    }

    return shouldSwallow ? nil : Unmanaged.passUnretained(event)
}

/// Global system-wide link picker (`Fn + Left Click` by default) powered by `CGEventTap` + Accessibility (`AXUIElement`).
///
/// When enabled and trusted for Accessibility, intercepts matching modifier clicks across non-Glint, non-Velja
/// applications, resolves an underlying `http`/`https` link via Accessibility, swallows both `.leftMouseDown` and
/// its paired `.leftMouseUp`, and invokes `BrowserHandoff.shared.openInVeljaPrompt(_:)`.
///
/// For external apps whose cards do not expose `AXURL` and instead trigger an asynchronous SSO redirect via
/// LaunchServices shortly after click (e.g. WeCom), records a one-shot `pendingClickIntentInstant` bounded by
/// `config.intentGraceSeconds` so the next arriving URL can be routed into Velja's picker without looping.
@MainActor
final class GlobalLinkPickerMonitor {
    private static let axPrewarmTimeoutSeconds: Float = 0.15
    private static let axQueryTimeoutSeconds: Float = 0.12
    private static let maxAncestorDepth = 12
    private static let maxLinkChildrenInspectCount = 12
    private static let mouseUpPairTimeout: Duration = .seconds(3)
    private static let trustRetryIntervalSeconds: TimeInterval = 1.5
    private static let maxTrustRetryTicks = 40

    private var config = GlobalLinkPickerConfig()
    private var requiredModifierFlags: CGEventFlags = .maskSecondaryFn
    private let selfPID: Int32 = ProcessInfo.processInfo.processIdentifier
    private let systemWideElement: AXUIElement = {
        let element = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(element, GlobalLinkPickerMonitor.axQueryTimeoutSeconds)
        return element
    }()

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var trustRetryTimer: Timer?
    private var trustRetryTicks = 0
    private var hasPromptedAccessibilityThisLaunch = false

    private var prewarmedPIDs = Set<pid_t>()
    private var swallowNextLeftMouseUp = false
    private var swallowedMouseDownInstant: ContinuousClock.Instant?
    private var pendingClickIntentInstant: ContinuousClock.Instant?

    /// Starts global link picker monitoring with `config`.
    func start(config: GlobalLinkPickerConfig) {
        self.config = config
        self.requiredModifierFlags = GlobalLinkPickerPolicy.parseModifierSpec(config.modifier)

        guard config.enabled else {
            stopMonitoringResources()
            return
        }

        if config.intentGraceSeconds <= 0.0 {
            pendingClickIntentInstant = nil
        }

        installWorkspaceObserversIfNeeded()
        activateTapOrAwaitAccessibilityTrust(allowPrompt: config.promptAccessibilityOnLaunch)
    }

    /// Reloads runtime configuration, tearing down or activating the event tap as needed.
    func reload(config: GlobalLinkPickerConfig) {
        let previousConfig = self.config
        self.config = config
        self.requiredModifierFlags = GlobalLinkPickerPolicy.parseModifierSpec(config.modifier)

        guard config.enabled else {
            stopMonitoringResources()
            return
        }

        if config.intentGraceSeconds <= 0.0 {
            pendingClickIntentInstant = nil
        }

        installWorkspaceObserversIfNeeded()

        if eventTap != nil {
            if previousConfig.modifier != config.modifier || previousConfig.sanitizeURL != config.sanitizeURL {
                swallowNextLeftMouseUp = false
                swallowedMouseDownInstant = nil
            }
            return
        }

        activateTapOrAwaitAccessibilityTrust(allowPrompt: config.promptAccessibilityOnLaunch)
    }

    /// Stops the `CGEventTap`, timers, and `NSWorkspace` observers cleanly on app termination or disablement.
    func stop() {
        stopMonitoringResources()
    }

    /// Consumes any recorded unmatched `Fn+Click` intent in a strict one-shot manner.
    /// Always clears `pendingClickIntentInstant` so a subsequent URL delivery (such as choosing Glint
    /// inside Velja's picker) opens normally in Mode A / Mode B with zero loop risk.
    func consumeActiveClickIntent(now: ContinuousClock.Instant = .now) -> Bool {
        let recordedAt = pendingClickIntentInstant
        pendingClickIntentInstant = nil

        guard config.enabled, let recordedAt else {
            return false
        }

        return GlobalLinkPickerPolicy.isClickIntentActive(
            elapsed: recordedAt.duration(to: now),
            graceSeconds: config.intentGraceSeconds
        )
    }

    // MARK: - Event Tap Callback Dispatch

    fileprivate func handleEventTap(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            resetMouseUpPairState()
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return false
        }

        guard config.enabled else {
            resetMouseUpPairState()
            pendingClickIntentInstant = nil
            return false
        }

        switch type {
        case .leftMouseDown:
            return handleLeftMouseDown(event)
        case .leftMouseUp:
            return handleLeftMouseUp()
        default:
            return false
        }
    }

    private func handleLeftMouseDown(_ event: CGEvent) -> Bool {
        guard GlobalLinkPickerPolicy.matchesModifierFlags(event.flags, required: requiredModifierFlags) else {
            resetMouseUpPairState()
            return false
        }

        resetMouseUpPairState()

        let location = event.location
        var rawHitElement: AXUIElement?
        let hitStatus = AXUIElementCopyElementAtPosition(
            systemWideElement,
            Float(location.x),
            Float(location.y),
            &rawHitElement
        )
        guard hitStatus == .success, let initialHitElement = rawHitElement else {
            if let frontApp = NSWorkspace.shared.frontmostApplication,
               GlobalLinkPickerPolicy.isEligibleTargetProcess(
                   pid: frontApp.processIdentifier,
                   selfPID: selfPID,
                   bundleIdentifier: frontApp.bundleIdentifier
               ) {
                recordPendingClickIntentIfEnabled()
            } else {
                pendingClickIntentInstant = nil
            }
            return false
        }

        var pid: pid_t = 0
        guard AXUIElementGetPid(initialHitElement, &pid) == .success else {
            pendingClickIntentInstant = nil
            return false
        }

        let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        guard GlobalLinkPickerPolicy.isEligibleTargetProcess(
            pid: pid,
            selfPID: selfPID,
            bundleIdentifier: bundleID
        ) else {
            pendingClickIntentInstant = nil
            return false
        }

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, Self.axQueryTimeoutSeconds)

        var resolvedURL = extractLinkURL(from: initialHitElement, sanitize: config.sanitizeURL)

        if resolvedURL == nil, !prewarmedPIDs.contains(pid) {
            AXUIElementSetMessagingTimeout(initialHitElement, Self.axQueryTimeoutSeconds)
            let hitRole = Self.copyStringAttribute(kAXRoleAttribute, from: initialHitElement)
            let prewarmMode = GlobalLinkPickerPolicy.axPrewarmMode(for: bundleID)
            if prewarmMode.enablesEnhancedUserInterface
                || hitRole == "AXWebArea"
                || hitRole == (kAXUnknownRole as String)
                || hitRole == (kAXGroupRole as String) {
                AXUIElementSetAttributeValue(
                    appElement,
                    "AXEnhancedUserInterface" as CFString,
                    true as CFBoolean
                )
                if prewarmMode.enablesManualAccessibility {
                    AXUIElementSetAttributeValue(
                        appElement,
                        "AXManualAccessibility" as CFString,
                        true as CFBoolean
                    )
                }
                prewarmedPIDs.insert(pid)

                var refreshedElement: AXUIElement?
                if AXUIElementCopyElementAtPosition(
                    systemWideElement,
                    Float(location.x),
                    Float(location.y),
                    &refreshedElement
                ) == .success, let refreshedElement {
                    resolvedURL = extractLinkURL(from: refreshedElement, sanitize: config.sanitizeURL)
                }
            }
        }

        guard let targetURL = resolvedURL else {
            recordPendingClickIntentIfEnabled()
            return false
        }

        pendingClickIntentInstant = nil
        swallowNextLeftMouseUp = true
        swallowedMouseDownInstant = ContinuousClock.now

        Task { @MainActor in
            _ = BrowserHandoff.shared.openInVeljaPrompt(targetURL)
        }

        return true
    }

    private func handleLeftMouseUp() -> Bool {
        guard swallowNextLeftMouseUp else {
            return false
        }

        let downInstant = swallowedMouseDownInstant
        resetMouseUpPairState()

        guard let downInstant,
              downInstant.duration(to: ContinuousClock.now) <= Self.mouseUpPairTimeout else {
            return false
        }
        return true
    }

    private func recordPendingClickIntentIfEnabled() {
        pendingClickIntentInstant = config.intentGraceSeconds > 0.0 ? ContinuousClock.now : nil
    }

    private func resetMouseUpPairState() {
        swallowNextLeftMouseUp = false
        swallowedMouseDownInstant = nil
    }

    // MARK: - Accessibility Link Extraction

    private func extractLinkURL(from hitElement: AXUIElement, sanitize: Bool) -> URL? {
        var visited: [AXUIElement] = []
        visited.reserveCapacity(Self.maxAncestorDepth)

        var current: AXUIElement? = hitElement
        var fallbackURL: URL?

        for _ in 0 ..< Self.maxAncestorDepth {
            guard let element = current else { break }
            if visited.contains(where: { CFEqual($0, element) }) {
                break
            }
            visited.append(element)

            AXUIElementSetMessagingTimeout(element, Self.axQueryTimeoutSeconds)
            let role = Self.copyStringAttribute(kAXRoleAttribute, from: element)

            if role == "AXLink" {
                if let directLinkURL = Self.extractURLAttribute(from: element, sanitize: sanitize) {
                    return directLinkURL
                }
                if let childLinkURL = Self.extractURLFromLinkChildren(of: element, sanitize: sanitize) {
                    return childLinkURL
                }
            }

            if GlobalLinkPickerPolicy.shouldStopAncestorWalk(atRole: role) {
                break
            }

            if fallbackURL == nil,
               GlobalLinkPickerPolicy.canUseDirectURLFallback(forRole: role),
               let directURL = Self.extractURLAttribute(from: element, sanitize: sanitize) {
                fallbackURL = directURL
            }

            current = Self.copyParentElement(of: element)
        }

        return fallbackURL
    }

    private static func extractURLFromLinkChildren(of linkElement: AXUIElement, sanitize: Bool) -> URL? {
        var rawChildren: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(linkElement, kAXChildrenAttribute as CFString, &rawChildren)
        guard status == .success, let children = rawChildren as? [AXUIElement] else {
            return nil
        }

        for child in children.prefix(maxLinkChildrenInspectCount) {
            AXUIElementSetMessagingTimeout(child, axQueryTimeoutSeconds)
            let childRole = copyStringAttribute(kAXRoleAttribute, from: child)
            guard childRole != (kAXImageRole as String),
                  !GlobalLinkPickerPolicy.shouldStopAncestorWalk(atRole: childRole) else {
                continue
            }
            if let url = extractURLAttribute(from: child, sanitize: sanitize) {
                return url
            }
        }
        return nil
    }

    private static func extractURLAttribute(from element: AXUIElement, sanitize: Bool) -> URL? {
        var rawValue: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXURLAttribute as CFString, &rawValue)
        guard status == .success, let rawValue else {
            return nil
        }
        return GlobalLinkPickerPolicy.extractEligibleWebURL(from: rawValue, sanitize: sanitize)
    }

    private static func copyStringAttribute(_ attribute: String, from element: AXUIElement) -> String? {
        var rawValue: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &rawValue)
        guard status == .success else {
            return nil
        }
        return rawValue as? String
    }

    private static func copyParentElement(of element: AXUIElement) -> AXUIElement? {
        var rawParent: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &rawParent)
        guard status == .success,
              let rawParent,
              CFGetTypeID(rawParent) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeDowncast(rawParent, to: AXUIElement.self)
    }

    // MARK: - Trust, Event Tap & Pre-Warm Lifecycle

    private func activateTapOrAwaitAccessibilityTrust(allowPrompt: Bool) {
        if AXIsProcessTrusted() {
            stopTrustRetryTimer()
            installEventTapIfNeeded()
            prewarmApplicationIfNeeded(NSWorkspace.shared.frontmostApplication)
            return
        }

        if allowPrompt && !hasPromptedAccessibilityThisLaunch {
            hasPromptedAccessibilityThisLaunch = true
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }

        startTrustRetryTimerIfNeeded()
    }

    private func installEventTapIfNeeded() {
        guard eventTap == nil, config.enabled, AXIsProcessTrusted() else {
            return
        }

        let eventMask = CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
            | CGEventMask(1 << CGEventType.leftMouseUp.rawValue)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: glintGlobalLinkPickerEventTapCallback,
            userInfo: selfPtr
        ) else {
            return
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.eventTap = tap
        self.runLoopSource = source
    }

    private func startTrustRetryTimerIfNeeded() {
        guard trustRetryTimer == nil else {
            return
        }
        trustRetryTicks = 0
        let timer = Timer.scheduledTimer(withTimeInterval: Self.trustRetryIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.trustRetryTicks += 1

                if !self.config.enabled {
                    self.stopTrustRetryTimer()
                    return
                }

                if AXIsProcessTrusted() {
                    self.stopTrustRetryTimer()
                    self.installEventTapIfNeeded()
                    self.prewarmApplicationIfNeeded(NSWorkspace.shared.frontmostApplication)
                    return
                }

                if self.trustRetryTicks >= Self.maxTrustRetryTicks {
                    self.stopTrustRetryTimer()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        trustRetryTimer = timer
    }

    private func stopTrustRetryTimer() {
        trustRetryTimer?.invalidate()
        trustRetryTimer = nil
        trustRetryTicks = 0
    }

    private func installWorkspaceObserversIfNeeded() {
        guard workspaceObservers.isEmpty else {
            return
        }

        let center = NSWorkspace.shared.notificationCenter

        let activateObserver = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let activatedApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = activatedApp?.processIdentifier
            let bundleID = activatedApp?.bundleIdentifier
            Task { @MainActor [weak self] in
                self?.handleWorkspaceApplicationActivated(pid: pid, bundleIdentifier: bundleID)
            }
        }

        let terminateObserver = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let terminatedApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = terminatedApp?.processIdentifier
            Task { @MainActor [weak self] in
                if let pid {
                    self?.prewarmedPIDs.remove(pid)
                }
            }
        }

        workspaceObservers = [activateObserver, terminateObserver]
    }

    private func handleWorkspaceApplicationActivated(pid: pid_t?, bundleIdentifier: String?) {
        guard config.enabled else { return }

        if eventTap == nil, AXIsProcessTrusted() {
            stopTrustRetryTimer()
            installEventTapIfNeeded()
        }

        if let pid {
            prewarmApplicationIfNeeded(pid: pid, bundleIdentifier: bundleIdentifier)
        }
    }

    private func prewarmApplicationIfNeeded(_ app: NSRunningApplication?) {
        guard let app else { return }
        prewarmApplicationIfNeeded(pid: app.processIdentifier, bundleIdentifier: app.bundleIdentifier)
    }

    private func prewarmApplicationIfNeeded(pid: pid_t, bundleIdentifier: String?) {
        guard config.enabled,
              AXIsProcessTrusted(),
              GlobalLinkPickerPolicy.isEligibleTargetProcess(
                  pid: pid,
                  selfPID: selfPID,
                  bundleIdentifier: bundleIdentifier
              ) else {
            return
        }

        let mode = GlobalLinkPickerPolicy.axPrewarmMode(for: bundleIdentifier)
        guard mode != .none else {
            return
        }

        let timeout = Self.axPrewarmTimeoutSeconds
        Task.detached(priority: .utility) { [weak self] in
            let appElement = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appElement, timeout)

            var didApply = false
            if mode.enablesEnhancedUserInterface {
                let status = AXUIElementSetAttributeValue(
                    appElement,
                    "AXEnhancedUserInterface" as CFString,
                    true as CFBoolean
                )
                didApply = didApply || (status == .success)
            }
            if mode.enablesManualAccessibility {
                let status = AXUIElementSetAttributeValue(
                    appElement,
                    "AXManualAccessibility" as CFString,
                    true as CFBoolean
                )
                didApply = didApply || (status == .success)
            }

            if didApply {
                await MainActor.run { [weak self] in
                    _ = self?.prewarmedPIDs.insert(pid)
                }
            }
        }
    }

    private func stopMonitoringResources() {
        stopTrustRetryTimer()
        resetMouseUpPairState()
        pendingClickIntentInstant = nil

        if !workspaceObservers.isEmpty {
            let center = NSWorkspace.shared.notificationCenter
            for observer in workspaceObservers {
                center.removeObserver(observer)
            }
            workspaceObservers.removeAll()
        }

        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            }
            CFMachPortInvalidate(tap)
            runLoopSource = nil
            eventTap = nil
        }

        prewarmedPIDs.removeAll()
    }
}

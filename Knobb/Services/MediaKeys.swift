import AppKit
import ApplicationServices
import Observation

/// The three Mac volume keys.
enum MediaKey {
    case volumeUp, volumeDown, mute
}

/// Takes over the Mac's volume keys while "Keep system volume at 100%" is on. That setting pins the
/// system volume, so the keys would otherwise do nothing; instead they control an app (see
/// `ShortcutController.handleVolumeKey`). Needs Accessibility access, the only way to see and swallow
/// media keys. Without it, or with the setting off, the keys are left alone.
@Observable
final class MediaKeyController {
    /// True while the keys are actually being taken over. Shown in Settings.
    private(set) var isActive = false
    /// Whether macOS has allowed Knobb under Accessibility. Shown in the welcome checklist and Settings.
    private(set) var hasAccessibility = AXIsProcessTrusted()

    @ObservationIgnored private let onKey: (MediaKey) -> Bool
    @ObservationIgnored private var wanted = false
    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var source: CFRunLoopSource?
    /// Keys whose press was handled, so the matching release is swallowed too.
    @ObservationIgnored private var swallowed: Set<Int> = []
    @ObservationIgnored private var trustObserver: NSObjectProtocol?
    @ObservationIgnored private var activeObserver: NSObjectProtocol?
    /// Whether the system Accessibility prompt has been shown. The prompt is also what adds Knobb to the
    /// Accessibility list, so after that the button opens System Settings instead.
    @ObservationIgnored private var hasPrompted = UserDefaults.standard.bool(forKey: "hasPromptedAccessibility")

    /// `onKey` returns true when it handled the key. Returning false lets macOS have it.
    init(onKey: @escaping (MediaKey) -> Bool) {
        self.onKey = onKey
        // macOS posts this when an Accessibility permission changes, so the keys start working as soon
        // as the user allows Knobb, with no relaunch.
        trustObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            // The new permission can take a moment to be readable.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                self?.refresh()
            }
        }
        // Also look again when the user comes back from System Settings, in case that notification was missed.
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    deinit {
        if let trustObserver { DistributedNotificationCenter.default().removeObserver(trustObserver) }
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
    }

    /// `prompt` shows the system Accessibility prompt if access is missing. Only pass true when the
    /// user has just turned the setting on, never at launch.
    func setEnabled(_ enabled: Bool, prompt: Bool) {
        wanted = enabled
        if enabled, prompt, !AXIsProcessTrusted() { showPrompt() }
        refresh()
    }

    /// For the checklist and Settings button. The first time it shows the system prompt (which also puts
    /// Knobb in the Accessibility list); after that it opens the Accessibility page of System Settings.
    func requestAccessibility() {
        guard !AXIsProcessTrusted() else { refresh(); return }
        if hasPrompted { Self.openAccessibilitySettings() } else { showPrompt() }
    }

    private func showPrompt() {
        hasPrompted = true
        UserDefaults.standard.set(true, forKey: "hasPromptedAccessibility")
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func refresh() {
        hasAccessibility = AXIsProcessTrusted()
        if wanted && hasAccessibility { start() } else { stop() }
    }

    private func start() {
        guard tap == nil else { return }
        // Media keys arrive as "system defined" events (type 14).
        let mask: CGEventMask = 1 << 14
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                           place: .headInsertEventTap,
                                           options: .defaultTap,
                                           eventsOfInterest: mask,
                                           callback: mediaKeyCallback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            return
        }
        tap = port
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        self.source = source
        // The main run loop, so the callback runs on the main thread.
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        isActive = true
    }

    private func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        swallowed = []
        isActive = false
    }

    /// macOS turns a tap off if the callback is slow; turn it back on.
    fileprivate func reenable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// Returns true to swallow the event so the system doesn't also act on it.
    fileprivate func handle(code: Int, isDown: Bool) -> Bool {
        let key: MediaKey
        switch code {
        case 0: key = .volumeUp      // NX_KEYTYPE_SOUND_UP
        case 1: key = .volumeDown    // NX_KEYTYPE_SOUND_DOWN
        case 7: key = .mute          // NX_KEYTYPE_MUTE
        default: return false
        }
        if isDown {
            guard onKey(key) else { return false }
            swallowed.insert(code)
            return true
        }
        return swallowed.remove(code) != nil
    }
}

/// The event tap callback. A plain function, as C requires. It runs on the main thread.
private nonisolated func mediaKeyCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                          info: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    let passThrough = Unmanaged.passUnretained(event)
    guard let info else { return passThrough }
    let controller = Unmanaged<MediaKeyController>.fromOpaque(info).takeUnretainedValue()

    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated { controller.reenable() }
        return passThrough
    }
    // Media key events carry the key in the top half of data1 and up/down in the next byte.
    guard type.rawValue == 14, let system = NSEvent(cgEvent: event), system.subtype.rawValue == 8 else {
        return passThrough
    }
    // Leave Option/Shift/Command/Control combinations to macOS (e.g. Option + volume opens Sound settings).
    guard event.flags.intersection([.maskAlternate, .maskShift, .maskCommand, .maskControl]).isEmpty else {
        return passThrough
    }
    let code = (system.data1 & 0xFFFF0000) >> 16
    let isDown = ((system.data1 & 0x0000FF00) >> 8) == 0xA
    let swallow = MainActor.assumeIsolated { controller.handle(code: code, isDown: isDown) }
    return swallow ? nil : passThrough
}

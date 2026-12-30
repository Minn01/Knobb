import AppKit
import KeyboardShortcuts

/// Shortcut names. The four app-wide ones start with an uncommon ⌃⌥⌘ combination so they rarely
/// clash with other apps; the user can re-record or clear them in Settings. Scene shortcuts start blank.
extension KeyboardShortcuts.Name {
    private static let base: NSEvent.ModifierFlags = [.control, .option, .command]

    static let openPanel = Self("openPanel", default: .init(.k, modifiers: base))
    static let frontAppVolumeUp = Self("frontAppVolumeUp", default: .init(.upArrow, modifiers: base))
    static let frontAppVolumeDown = Self("frontAppVolumeDown", default: .init(.downArrow, modifiers: base))
    static let frontAppMute = Self("frontAppMute", default: .init(.m, modifiers: base))

    /// One shortcut per scene.
    static func scene(_ id: UUID) -> Self { Self("scene-\(id.uuidString)") }
}

/// How a level moves by a step: clamped to the range, and landing exactly on 100% when it would cross it.
enum VolumeStep {
    static func next(from level: Double, delta: Double, maxLevel: Double) -> Double {
        var value = min(max(level + delta, 0), maxLevel)
        if (level - 1) * (value - 1) < 0 { value = 1 }
        return (value * 100).rounded() / 100
    }
}

/// Reads a typed percentage: "12.5", "12,5" and "50%" all work. Nil for anything that isn't a number from 0 up.
nonisolated enum PercentInput {
    static func parse(_ text: String) -> Double? {
        let cleaned = text.filter { !$0.isWhitespace && $0 != "%" }.replacingOccurrences(of: ",", with: ".")
        guard cleaned.allSatisfy({ $0.isNumber || $0 == "." }), let value = Double(cleaned) else { return nil }
        return value
    }
}

/// Listens for the global shortcuts and acts on the store.
final class ShortcutController {
    private unowned let store: AppVolumeStore
    private static let step = 0.1

    init(store: AppVolumeStore) {
        self.store = store
        KeyboardShortcuts.onKeyDown(for: .openPanel) { [weak self] in self?.openPanel() }
        KeyboardShortcuts.onKeyDown(for: .frontAppVolumeUp) { [weak self] in self?.nudgeFrontApp(by: Self.step) }
        KeyboardShortcuts.onKeyDown(for: .frontAppVolumeDown) { [weak self] in self?.nudgeFrontApp(by: -Self.step) }
        KeyboardShortcuts.onKeyDown(for: .frontAppMute) { [weak self] in self?.toggleFrontAppMute() }
        registerSceneShortcuts()
    }

    /// Safe to call again whenever scenes change: old handlers are removed first.
    func registerSceneShortcuts() {
        for scene in store.scenes {
            let name = KeyboardShortcuts.Name.scene(scene.id)
            KeyboardShortcuts.removeHandler(for: name)
            KeyboardShortcuts.onKeyDown(for: name) { [weak self] in self?.applyScene(scene.id) }
        }
    }

    // MARK: Actions

    private func applyScene(_ id: UUID) {
        guard let scene = store.scenes.first(where: { $0.id == id }) else { return }
        store.applyScene(id)
        VolumeHUD.shared.show(symbol: "square.stack.3d.up", title: "Scene: \(scene.name)")
    }

    /// The frontmost app, unless it's Knobb itself.
    private var frontApp: NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != nil,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        return app
    }

    /// Storage key for the frontmost app. FaceTime controls the "FaceTime & Calls" daemon row.
    private func target(for app: NSRunningApplication) -> (id: String, daemon: KnownAudioDaemon?)? {
        guard let bundleID = app.bundleIdentifier else { return nil }
        let daemon = KnownAudioDaemons.match(frontApp: bundleID)
        return (daemon?.bundleID ?? bundleID, daemon)
    }

    private func nudgeFrontApp(by delta: Double) {
        guard let app = frontApp, let target = target(for: app) else { return }
        let maxLevel = store.allowBoost ? 2.0 : 1.0
        // Saved even if the app isn't playing, so it applies when it starts.
        store.setLevel(VolumeStep.next(from: store.level(for: target.id), delta: delta, maxLevel: maxLevel),
                       for: target.id)
        showHUD(for: app, target: target)
    }

    private func toggleFrontAppMute() {
        guard let app = frontApp, let target = target(for: app) else { return }
        store.toggleMute(target.id)
        showHUD(for: app, target: target)
    }

    private func showHUD(for app: NSRunningApplication, target: (id: String, daemon: KnownAudioDaemon?)) {
        showHUD(id: target.id,
                title: target.daemon?.name ?? app.localizedName ?? store.appName(for: target.id),
                icon: target.daemon.flatMap(KnownAudioDaemons.icon(for:)) ?? app.icon)
    }

    private func showHUD(id: String, title: String, icon: NSImage?) {
        let muted = store.muted.contains(id)
        let level = store.level(for: id)
        VolumeHUD.shared.show(icon: icon,
                              title: title,
                              level: muted ? 0 : level,
                              maxLevel: store.allowBoost ? 2 : 1,
                              valueText: muted ? "Muted" : "\(Int((level * 100).rounded()))%")
    }

    // MARK: Mac volume keys

    private static let keyStep = 0.05

    /// The Mac's volume keys, while "Keep system volume at 100%" is on. They control the front app if it is
    /// making sound, otherwise the only app that is, otherwise the front app (saved for when it plays).
    /// Returns false when there is nothing to control, so macOS keeps the key.
    func handleVolumeKey(_ key: MediaKey) -> Bool {
        guard store.keepSystemVolumeAt100, let target = keyTarget() else { return false }
        switch key {
        case .volumeUp, .volumeDown:
            let delta = key == .volumeUp ? Self.keyStep : -Self.keyStep
            let maxLevel = store.allowBoost ? 2.0 : 1.0
            store.setLevel(VolumeStep.next(from: store.level(for: target.id), delta: delta, maxLevel: maxLevel),
                           for: target.id)
        case .mute:
            store.toggleMute(target.id)
        }
        showHUD(id: target.id, title: target.title, icon: target.icon)
        return true
    }

    private func keyTarget() -> (id: String, title: String, icon: NSImage?)? {
        let front: (id: String, title: String, icon: NSImage?)? = frontApp.flatMap { app in
            target(for: app).map { target in
                (target.id,
                 target.daemon?.name ?? app.localizedName ?? store.appName(for: target.id),
                 target.daemon.flatMap(KnownAudioDaemons.icon(for:)) ?? app.icon)
            }
        }
        if let front, store.playing.contains(where: { $0.id == front.id }) { return front }
        if store.playing.count == 1, let only = store.playing.first {
            return (only.id, only.name, hudIcon(for: only.id))
        }
        return front
    }

    private func hudIcon(for id: String) -> NSImage? {
        if let daemon = KnownAudioDaemons.match(id) { return KnownAudioDaemons.icon(for: daemon) }
        if id.hasPrefix("pid."), let pid = pid_t(id.dropFirst(4)) {
            return NSRunningApplication(processIdentifier: pid)?.icon
        }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.icon
    }

    /// Clicks the menu bar item. MenuExtra has no public API to open it; if the item can't be found
    /// (or is hidden in Settings), opens and focuses the main window on App volume instead.
    private func openPanel() {
        if store.showInMenuBar, let button = Self.statusItemButton() {
            button.performClick(nil)
            return
        }
        store.requestedScreen = .appVolume
        if let window = NSApp.windows.first(where: { $0.title == "Knobb" && $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
        } else {
            // No window yet: reopening the app makes SwiftUI create it.
            NSWorkspace.shared.open(Bundle.main.bundleURL)
        }
    }

    private static func statusItemButton() -> NSStatusBarButton? {
        func find(in view: NSView?) -> NSStatusBarButton? {
            guard let view else { return nil }
            if let button = view as? NSStatusBarButton { return button }
            for sub in view.subviews { if let found = find(in: sub) { return found } }
            return nil
        }
        for window in NSApp.windows where String(describing: type(of: window)).contains("StatusBar") {
            if let button = find(in: window.contentView) { return button }
        }
        return nil
    }
}

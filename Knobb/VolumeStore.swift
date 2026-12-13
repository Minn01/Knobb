import SwiftUI
import AppKit
import Observation
import ServiceManagement
import os

/// All saved state. UserDefaults only; every change is saved immediately.
@Observable
final class AppVolumeStore {
    private let defaults = UserDefaults.standard
    private static let log = Logger(subsystem: "com.knobb.Knobb", category: "store")

    /// Apps making sound right now, from the audio monitor (or fake data in previews).
    var playing: [AppAudioItem] { didSet { tapManager?.sync() } }

    /// Playing apps, plus pinned apps that are not playing (shown dimmed). Pinned apps sort first in `visibleApps`.
    var apps: [AppAudioItem] {
        let playingIDs = Set(playing.map(\.id))
        let offline = pinned.subtracting(playingIDs).sorted().compactMap(offlineItem(for:))
        return playing + offline
    }

    @ObservationIgnored private let monitor: AudioProcessMonitor?
    @ObservationIgnored private var tapManager: TapManager?
    @ObservationIgnored private var offlineCache: [String: AppAudioItem?] = [:]

    /// Level per bundle ID, 0...2 (1 = 100%). Missing means 100%.
    var levels: [String: Double] {
        didSet {
            defaults.set(levels, forKey: "levels")
            tapManager?.sync()
        }
    }
    var pinned: Set<String> { didSet { defaults.set(Array(pinned), forKey: "pinned") } }
    var hidden: Set<String> { didSet { defaults.set(Array(hidden), forKey: "hidden") } }
    /// Muted state is session-only on purpose: a muted app should not stay silent after a relaunch.
    var muted: Set<String> = [] { didSet { tapManager?.sync() } }

    /// True when a tap heard nothing from a playing app, which means macOS audio access was not granted.
    var audioAccessDenied = false

    /// Set by the menu bar item to ask the main window to open on a given screen.
    var requestedScreen: AppScreen?

    var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    var keepSystemVolumeAt100: Bool {
        didSet {
            defaults.set(keepSystemVolumeAt100, forKey: "keepSystemVolumeAt100")
            tapManager?.applyKeepSystemVolume()
        }
    }
    var showPercentages: Bool { didSet { defaults.set(showPercentages, forKey: "showPercentages") } }
    var showInMenuBar: Bool { didSet { defaults.set(showInMenuBar, forKey: "showInMenuBar") } }
    var allowBoost: Bool {
        didSet {
            defaults.set(allowBoost, forKey: "allowBoost")
            // Turning boost off pulls any saved level above 100% back down to 100%.
            if !allowBoost { levels = levels.mapValues { min($0, 1) } }
            tapManager?.sync()
        }
    }

    /// Not saved in UserDefaults: the truth lives in `SMAppService`.
    var launchAtLogin: Bool {
        didSet {
            let isRegistered = SMAppService.mainApp.status == .enabled
            guard launchAtLogin != isRegistered else { return }
            do {
                if launchAtLogin {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                Self.log.error("Launch at login change failed: \(error.localizedDescription)")
                launchAtLogin = isRegistered
            }
        }
    }

    /// The real store: apps come from Core Audio.
    static func live() -> AppVolumeStore {
        AppVolumeStore(apps: [], monitor: AudioProcessMonitor())
    }

    /// Previews and tests use the fake list and no monitor.
    init(apps: [AppAudioItem] = FakeData.apps, monitor: AudioProcessMonitor? = nil) {
        self.playing = apps
        self.monitor = monitor
        let d = UserDefaults.standard
        levels = d.dictionary(forKey: "levels") as? [String: Double] ?? [:]
        pinned = (d.array(forKey: "pinned") as? [String]).map(Set.init) ?? []
        hidden = (d.array(forKey: "hidden") as? [String]).map(Set.init) ?? []
        appearance = d.string(forKey: "appearance").flatMap(AppearanceMode.init(rawValue:)) ?? .system
        keepSystemVolumeAt100 = d.bool(forKey: "keepSystemVolumeAt100")
        showPercentages = d.bool(forKey: "showPercentages")
        showInMenuBar = d.object(forKey: "showInMenuBar") as? Bool ?? true
        allowBoost = d.bool(forKey: "allowBoost")
        launchAtLogin = SMAppService.mainApp.status == .enabled

        // The tap manager exists before the monitor starts, so the first app list is not missed.
        if monitor != nil {
            tapManager = TapManager(store: self)
            tapManager?.applyKeepSystemVolume()
        }
        monitor?.onChange = { [weak self] items in self?.playing = items }
        monitor?.start()
    }

    /// A pinned app that is not playing: name and icon come from the installed app. Nil if it isn't installed.
    private func offlineItem(for id: String) -> AppAudioItem? {
        if let cached = offlineCache[id] { return cached }
        var item: AppAudioItem?
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            let name = FileManager.default.displayName(atPath: url.path)
                .replacingOccurrences(of: ".app", with: "")
            item = AppAudioItem(id: id, name: name,
                                icon: Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)),
                                isPlaying: false)
        }
        offlineCache[id] = .some(item)
        return item
    }

    // MARK: Lists

    /// Pinned apps first, then the rest in their original order. Hidden apps excluded.
    var visibleApps: [AppAudioItem] {
        let shown = apps.filter { !hidden.contains($0.id) }
        return shown.filter { pinned.contains($0.id) } + shown.filter { !pinned.contains($0.id) }
    }

    var hiddenApps: [AppAudioItem] { apps.filter { hidden.contains($0.id) } }

    // MARK: Per-app actions

    func level(for id: String) -> Double {
        min(levels[id] ?? 1, allowBoost ? 2 : 1)
    }
    func setLevel(_ value: Double, for id: String) {
        levels[id] = value
        if value > 0 { muted.remove(id) }
    }
    func reset(_ id: String) { levels[id] = nil; muted.remove(id) }
    func toggleMute(_ id: String) {
        if muted.contains(id) { muted.remove(id) } else { muted.insert(id) }
    }
    func togglePin(_ id: String) {
        if pinned.contains(id) { pinned.remove(id) } else { pinned.insert(id) }
    }
    /// Hiding also resets the app to 100%.
    func hide(_ id: String) { hidden.insert(id); reset(id) }
    func unhide(_ id: String) { hidden.remove(id) }

    func resetAll() { levels = [:]; muted = [] }
}

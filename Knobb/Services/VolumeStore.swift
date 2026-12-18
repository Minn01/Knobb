import SwiftUI
import AppKit
import Observation
import ServiceManagement
import os
import KeyboardShortcuts

/// All saved state. UserDefaults only; every change is saved immediately.
@Observable
final class AppVolumeStore {
    private let defaults = UserDefaults.standard
    private static let log = Logger(subsystem: "com.knobb.Knobb", category: "store")

    /// Apps making sound right now, from the audio monitor (or fake data in previews).
    var playing: [AppAudioItem] { didSet { syncTaps() } }

    /// Playing apps, plus pinned apps that are not playing (shown dimmed). Pinned apps sort first in `visibleApps`.
    var apps: [AppAudioItem] {
        let playingIDs = Set(playing.map(\.id))
        let offline = pinned.subtracting(playingIDs).sorted().compactMap(offlineItem(for:))
        return playing + offline
    }

    @ObservationIgnored private let monitor: AudioProcessMonitor?
    @ObservationIgnored private var tapManager: TapManager?
    @ObservationIgnored let outputMonitor = OutputDeviceMonitor()
    @ObservationIgnored private var offlineCache: [String: AppAudioItem] = [:]

    /// Level per bundle ID, 0...2 (1 = 100%). Missing means 100%.
    var levels: [String: Double] {
        didSet {
            defaults.set(levels, forKey: "levels")
            userChangedSettings()
            syncTaps()
        }
    }
    /// Output device UID per bundle ID. Missing means Default (follows the system output).
    var outputs: [String: String] {
        didSet {
            defaults.set(outputs, forKey: "outputs")
            userChangedSettings()
            syncTaps()
        }
    }
    /// Last known name per device UID, so a disconnected device can still be listed by name.
    private(set) var outputNames: [String: String] {
        didSet { defaults.set(outputNames, forKey: "outputNames") }
    }
    /// Last known transport type per device UID, so a disconnected device keeps its icon.
    private(set) var outputTransports: [String: Int] {
        didSet { defaults.set(outputTransports, forKey: "outputTransports") }
    }
    /// Call boost in dB per bundle ID, only for apps that differ from the default. Not part of scenes:
    /// it is a calibration for how much macOS lowers that app's audio during a call, not a level.
    private(set) var callBoostOverrides: [String: Double] {
        didSet {
            defaults.set(callBoostOverrides, forKey: "callBoostOverrides")
            syncTaps()
        }
    }
    /// Starting guess, to be tuned by ear: macOS lowers non-voice audio during a call by an amount that
    /// depends on the call app, so each app can be adjusted.
    static let defaultCallBoostDB = 6.0
    static let callBoostChoices: [Double] = [0, 3, 6, 9, 12]

    func callBoostDB(for id: String) -> Double { callBoostOverrides[id] ?? Self.defaultCallBoostDB }
    func setCallBoost(_ db: Double, for id: String) {
        callBoostOverrides[id] = db == Self.defaultCallBoostDB ? nil : db
    }

    /// Saved scenes, stored as JSON in UserDefaults.
    private(set) var scenes: [KnobbScene] {
        didSet {
            // Only write when encoding works; never wipe the saved scenes on a failure.
            do {
                defaults.set(try JSONEncoder().encode(scenes), forKey: "scenes")
            } catch {
                Self.log.error("Saving scenes failed: \(error.localizedDescription)")
            }
            shortcuts?.registerSceneShortcuts()
        }
    }
    @ObservationIgnored var shortcuts: ShortcutController?
    /// The Mac's volume keys, taken over while "Keep system volume at 100%" is on.
    @ObservationIgnored var mediaKeys: MediaKeyController?
    /// The scene that was applied and not changed since. Saved, so it survives a relaunch.
    private(set) var activeSceneID: UUID? {
        didSet { defaults.set(activeSceneID?.uuidString, forKey: "activeSceneID") }
    }
    @ObservationIgnored private var isApplyingScene = false
    /// While true, changes don't sync taps one by one; `batch` syncs once at the end.
    @ObservationIgnored private var isBatching = false
    var pinned: Set<String> { didSet { defaults.set(Array(pinned), forKey: "pinned") } }
    var hidden: Set<String> { didSet { defaults.set(Array(hidden), forKey: "hidden") } }
    /// Muted state is session-only on purpose: a muted app should not stay silent after a relaunch.
    var muted: Set<String> = [] { didSet { userChangedSettings(); syncTaps() } }

    /// Whether macOS lets Knobb receive app audio, found by a self-test (see `AudioAccessChecker`).
    @ObservationIgnored let accessChecker = AudioAccessChecker()

    var hasSeenWelcome: Bool { didSet { defaults.set(hasSeenWelcome, forKey: "hasSeenWelcome") } }

    /// Set by the menu bar item to ask the main window to open on a given screen.
    var requestedScreen: AppScreen?

    var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    var keepSystemVolumeAt100: Bool {
        didSet {
            defaults.set(keepSystemVolumeAt100, forKey: "keepSystemVolumeAt100")
            tapManager?.applyKeepSystemVolume()
            // Turning it on asks for Accessibility access, which the volume keys need.
            mediaKeys?.setEnabled(keepSystemVolumeAt100, prompt: true)
        }
    }
    var showPercentages: Bool { didSet { defaults.set(showPercentages, forKey: "showPercentages") } }
    var showInMenuBar: Bool { didSet { defaults.set(showInMenuBar, forKey: "showInMenuBar") } }
    var allowBoost: Bool {
        didSet {
            defaults.set(allowBoost, forKey: "allowBoost")
            // Turning boost off pulls any saved level above 100% back down to 100%.
            if !allowBoost { levels = levels.mapValues { min($0, 1) } }
            syncTaps()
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
        let store = AppVolumeStore(apps: [], monitor: AudioProcessMonitor())
        let shortcuts = ShortcutController(store: store)
        store.shortcuts = shortcuts
        store.mediaKeys = MediaKeyController { [unowned shortcuts] key in shortcuts.handleVolumeKey(key) }
        // No prompt at launch: it only asks when the user turns the setting on.
        store.mediaKeys?.setEnabled(store.keepSystemVolumeAt100, prompt: false)
        return store
    }

    /// Previews and tests use the fake list and no monitor.
    init(apps: [AppAudioItem] = FakeData.apps, monitor: AudioProcessMonitor? = nil) {
        self.playing = apps
        self.monitor = monitor
        let d = UserDefaults.standard
        // "pid.N" IDs belong to apps without a bundle ID and mean nothing after that process exits.
        levels = (d.dictionary(forKey: "levels") as? [String: Double] ?? [:]).filter { !$0.key.hasPrefix("pid.") }
        outputs = (d.dictionary(forKey: "outputs") as? [String: String] ?? [:]).filter { !$0.key.hasPrefix("pid.") }
        outputNames = d.dictionary(forKey: "outputNames") as? [String: String] ?? [:]
        outputTransports = d.dictionary(forKey: "outputTransports") as? [String: Int] ?? [:]
        callBoostOverrides = (d.dictionary(forKey: "callBoostOverrides") as? [String: Double] ?? [:])
            .filter { !$0.key.hasPrefix("pid.") }
        scenes = Self.loadScenes(from: d)
        activeSceneID = d.string(forKey: "activeSceneID").flatMap(UUID.init(uuidString:))
        pinned = Set((d.array(forKey: "pinned") as? [String] ?? []).filter { !$0.hasPrefix("pid.") })
        hidden = Set((d.array(forKey: "hidden") as? [String] ?? []).filter { !$0.hasPrefix("pid.") })
        appearance = d.string(forKey: "appearance").flatMap(AppearanceMode.init(rawValue:)) ?? .system
        keepSystemVolumeAt100 = d.bool(forKey: "keepSystemVolumeAt100")
        showPercentages = d.bool(forKey: "showPercentages")
        hasSeenWelcome = d.bool(forKey: "hasSeenWelcome")
        showInMenuBar = d.object(forKey: "showInMenuBar") as? Bool ?? true
        allowBoost = d.bool(forKey: "allowBoost")
        launchAtLogin = SMAppService.mainApp.status == .enabled

        // Mutes are session-only, so a restored scene that includes mutes is no longer what's actually applied.
        if let scene = activeScene, scene.entries.values.contains(where: \.muted) { activeSceneID = nil }

        // The tap manager exists before the monitor starts, so the first app list is not missed.
        if monitor != nil {
            tapManager = TapManager(store: self)
            tapManager?.applyKeepSystemVolume()
        }
        outputMonitor.onChange = { [weak self] in self?.tapManager?.devicesChanged() }
        monitor?.onChange = { [weak self] items in self?.playing = items }
        monitor?.start()

        // The first change that needs a tap asks for access (see `requestAccessIfNeeded`); nothing runs
        // here until access has been requested once.
        accessChecker.onStatusChange = { [weak self] in self?.syncTaps() }
        if monitor != nil { accessChecker.start() }
    }

    private func syncTaps() {
        if !isBatching { tapManager?.sync() }
    }

    /// Runs several changes as one: taps sync once at the end, so no half-applied state is ever heard.
    private func batch(_ changes: () -> Void) {
        let wasBatching = isBatching
        isBatching = true
        changes()
        isBatching = wasBatching
        syncTaps()
    }

    /// Loads saved scenes. If the data can't be read it is kept under another key instead of being
    /// overwritten by the next save.
    private static func loadScenes(from d: UserDefaults) -> [KnobbScene] {
        guard let data = d.data(forKey: "scenes") else { return [] }
        do {
            return try JSONDecoder().decode([KnobbScene].self, from: data)
        } catch {
            log.error("Saved scenes could not be read, keeping a backup: \(error.localizedDescription)")
            d.set(data, forKey: "scenes.unreadableBackup")
            return []
        }
    }

    /// The first time a change needs a tap, ask macOS (by running the self-test) so the prompt appears
    /// when the user does something, not at launch.
    private func requestAccessIfNeeded(for ids: [String]) {
        guard accessChecker.status == .notAsked else { return }
        if ids.contains(where: { level(for: $0) != 1 || muted.contains($0) || outputs[$0] != nil }) {
            accessChecker.requestFirstTime()
        }
    }

    /// A pinned app that is not playing: name and icon come from the installed app, or a plain placeholder
    /// if it isn't installed. Only found apps are cached, so a later install is picked up.
    private func offlineItem(for id: String) -> AppAudioItem? {
        if let cached = offlineCache[id] { return cached }
        var item: AppAudioItem
        if let daemon = KnownAudioDaemons.match(id) {
            item = KnownAudioDaemons.item(for: daemon, isPlaying: false)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            var name = FileManager.default.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name.removeLast(4) }
            item = AppAudioItem(id: id, name: name,
                                icon: Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)),
                                isPlaying: false)
        } else {
            // Not installed (any more). Still listed, so a pinned or hidden entry can be removed.
            let last = id.split(separator: ".").last.map(String.init) ?? id
            return AppAudioItem(id: id, name: last, icon: nil, isPlaying: false)
        }
        offlineCache[id] = item
        return item
    }

    // MARK: Lists

    /// Pinned apps first, then the rest in their original order. Hidden apps excluded.
    var visibleApps: [AppAudioItem] {
        let shown = apps.filter { !hidden.contains($0.id) }
        return shown.filter { pinned.contains($0.id) } + shown.filter { !pinned.contains($0.id) }
    }

    var hiddenApps: [AppAudioItem] { apps.filter { hidden.contains($0.id) } }

    /// Display info for a routed device, whether or not it is connected.
    func outputInfo(for uid: String) -> (name: String, symbol: String, connected: Bool) {
        if let device = outputMonitor.devices.first(where: { $0.uid == uid }) {
            return (device.name, device.symbolName, true)
        }
        let name = outputNames[uid] ?? "Unknown output"
        let symbol = outputTransports[uid].map { OutputDevice.symbol(transport: UInt32($0), name: name) }
            ?? "speaker.wave.2"
        return (name, symbol, false)
    }

    // MARK: Scenes

    var activeScene: KnobbScene? { scenes.first { $0.id == activeSceneID } }

    private func userChangedSettings() {
        if !isApplyingScene { activeSceneID = nil }
    }

    /// Every app with a non-default level, mute or output, including pinned apps that aren't playing.
    private func currentEntries() -> [String: SceneEntry] {
        var entries: [String: SceneEntry] = [:]
        for id in Set(levels.keys).union(muted).union(outputs.keys) {
            let entry = SceneEntry(level: level(for: id), muted: muted.contains(id), output: outputs[id])
            if entry.level != 1 || entry.muted || entry.output != nil { entries[id] = entry }
        }
        return entries
    }

    @discardableResult
    func saveScene(named name: String) -> KnobbScene {
        let scene = KnobbScene(name: name, entries: currentEntries())
        scenes.append(scene)
        activeSceneID = scene.id
        return scene
    }

    func updateScene(_ id: UUID) {
        guard let index = scenes.firstIndex(where: { $0.id == id }) else { return }
        scenes[index].entries = currentEntries()
        activeSceneID = id
    }

    func renameScene(_ id: UUID, to name: String) {
        guard let index = scenes.firstIndex(where: { $0.id == id }) else { return }
        scenes[index].name = name
    }

    func deleteScene(_ id: UUID) {
        scenes.removeAll { $0.id == id }
        KeyboardShortcuts.reset(.scene(id))
        if activeSceneID == id { activeSceneID = nil }
    }

    /// Sets the saved apps to their saved values and resets every other app to 100%, unmuted, Default.
    func applyScene(_ id: UUID) {
        guard let scene = scenes.first(where: { $0.id == id }) else { return }
        isApplyingScene = true
        batch {
            levels = scene.entries.compactMapValues { $0.level == 1 ? nil : $0.level }
            muted = Set(scene.entries.filter(\.value.muted).keys)
            outputs = scene.entries.compactMapValues(\.output)
        }
        isApplyingScene = false
        activeSceneID = id
        requestAccessIfNeeded(for: Array(scene.entries.keys))
    }

    /// App name for a bundle ID: playing app, installed app, or the last part of the ID.
    func appName(for id: String) -> String {
        playing.first { $0.id == id }?.name
            ?? offlineItem(for: id)?.name
            ?? id.split(separator: ".").last.map(String.init) ?? id
    }

    /// One-line summary like "Zoom 70% → AirPods, Spotify 20% +1".
    func summary(of scene: KnobbScene) -> String {
        guard !scene.entries.isEmpty else { return "Everything at 100%" }
        let sorted = scene.entries.map { (appName(for: $0.key), $0.value) }
            .sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
        let parts = sorted.prefix(2).map { name, entry -> String in
            var text = name
            if entry.muted { text += " muted" }
            else if entry.level != 1 { text += " \(Int((entry.level * 100).rounded()))%" }
            if let uid = entry.output { text += " → \(outputInfo(for: uid).name)" }
            return text
        }
        let extra = sorted.count - 2
        return parts.joined(separator: ", ") + (extra > 0 ? " +\(extra)" : "")
    }

    // MARK: Per-app actions

    func level(for id: String) -> Double {
        min(levels[id] ?? 1, allowBoost ? 2 : 1)
    }
    func setLevel(_ value: Double, for id: String) {
        batch {
            levels[id] = value
            if value > 0 { muted.remove(id) }
        }
        requestAccessIfNeeded(for: [id])
    }
    /// Back to 100%, unmuted, Default output.
    func reset(_ id: String) { batch { levels[id] = nil; muted.remove(id); outputs[id] = nil } }
    /// Routes an app to a device (nil = Default).
    func setOutput(_ device: OutputDevice?, for id: String) {
        if let device {
            outputNames[device.uid] = device.name
            outputTransports[device.uid] = Int(device.transport)
        }
        outputs[id] = device?.uid
        requestAccessIfNeeded(for: [id])
    }
    func toggleMute(_ id: String) {
        if muted.contains(id) { muted.remove(id) } else { muted.insert(id) }
        requestAccessIfNeeded(for: [id])
    }
    func togglePin(_ id: String) {
        if pinned.contains(id) { pinned.remove(id) } else { pinned.insert(id) }
    }
    /// Hiding also resets the app to 100%.
    func hide(_ id: String) { hidden.insert(id); reset(id) }
    func unhide(_ id: String) { hidden.remove(id) }

    func resetAll() { batch { levels = [:]; muted = []; outputs = [:] } }
}

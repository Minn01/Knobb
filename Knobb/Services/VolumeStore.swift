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
    var playing: [AppAudioItem] {
        didSet {
            syncTaps()
            updateCallScene()
        }
    }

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
            for id in Set(oldValue.keys).union(levels.keys) where oldValue[id] != levels[id] {
                levelsToRemember.insert(id)
            }
            if !isBatching { rememberLevels() }
            syncTaps()
        }
    }
    /// Output device UID per bundle ID. Missing means Default (follows the system output).
    var outputs: [String: String] {
        didSet {
            defaults.set(outputs, forKey: "outputs")
            userChangedSettings()
            // A single change (the output menu) brings back the level remembered for the new device.
            // Scenes and resets set levels themselves, so they only note where each app now plays.
            if !isBatching { followOutputs(applyRemembered: true) }
            syncTaps()
        }
    }

    // MARK: Levels per output

    /// When an app plays somewhere else (AirPods connected, output switched), use the level it last had there.
    var rememberLevelsPerOutput: Bool {
        didSet {
            defaults.set(rememberLevelsPerOutput, forKey: "rememberLevelsPerOutput")
            if rememberLevelsPerOutput { followOutputs(applyRemembered: false) }
        }
    }
    /// Device UID → bundle ID → level, as last set while the app played on that device.
    private(set) var outputLevels: [String: [String: Double]] {
        didSet { defaults.set(outputLevels, forKey: "outputLevels") }
    }
    /// The device each remembered app played on at the last check. Session-only.
    @ObservationIgnored private var lastEffectiveOutput: [String: String] = [:]
    /// Apps whose level changed and hasn't been remembered yet (waits for the end of a batch, so a
    /// scene that also changes outputs is remembered for the new output).
    @ObservationIgnored private var levelsToRemember: Set<String> = []
    /// Last known name per device UID, so a disconnected device can still be listed by name.
    private(set) var outputNames: [String: String] {
        didSet { defaults.set(outputNames, forKey: "outputNames") }
    }
    /// Last known transport type per device UID, so a disconnected device keeps its icon.
    private(set) var outputTransports: [String: Int] {
        didSet { defaults.set(outputTransports, forKey: "outputTransports") }
    }
    // MARK: Call boost
    //
    // macOS lowers non-voice audio during a call, including the copy Knobb plays once it taps the call
    // app. By default Knobb measures that and makes up for it (see `DuckMonitor`); the slider adds an
    // offset on top. With Auto off the slider is the whole boost. None of this is part of scenes: it is a
    // calibration for the call, not a level.

    /// Apps with Auto turned off. Everything else is Auto.
    private(set) var callBoostManualApps: Set<String> {
        didSet {
            defaults.set(Array(callBoostManualApps), forKey: "callBoostManualApps")
            syncTaps()
        }
    }
    /// Whole boost in dB while Auto is off, only for apps that differ from the default. These are absolute
    /// boosts (from before Auto existed, too), never offsets, so Auto can't double-boost with them.
    private(set) var callBoostOverrides: [String: Double] {
        didSet {
            defaults.set(callBoostOverrides, forKey: "callBoostOverrides")
            syncTaps()
        }
    }
    /// Offset in dB on top of the measured boost while Auto is on, only for apps that aren't at 0.
    private(set) var callBoostOffsets: [String: Double] {
        didSet {
            defaults.set(callBoostOffsets, forKey: "callBoostOffsets")
            syncTaps()
        }
    }
    /// Last measured duck per app: what Auto uses at the start of a call, before there's a fresh reading,
    /// or when measuring doesn't work.
    private(set) var learnedCallDuck: [String: Double] {
        didSet { defaults.set(learnedCallDuck, forKey: "learnedCallDuck") }
    }
    /// The duck being made up for right now, per app on a call. Session-only, for display.
    private(set) var liveCallDuck: [String: Double] = [:]
    /// The whole call boost applied right now (Auto or manual), per tapped app on a call. Session-only,
    /// for the indicator on the app's row.
    private(set) var appliedCallBoost: [String: Double] = [:]

    func setAppliedCallBoost(_ db: Double?, for id: String) {
        if let db {
            if appliedCallBoost[id].map({ abs($0 - db) >= 0.5 }) ?? true { appliedCallBoost[id] = db }
        } else if appliedCallBoost[id] != nil {
            appliedCallBoost[id] = nil
        }
    }

    /// The manual boost, and Auto's guess before it has ever measured an app.
    static let defaultCallBoostDB = 6.0
    static let callBoostRange: ClosedRange<Double> = -6...18

    func isCallBoostAuto(_ id: String) -> Bool { !callBoostManualApps.contains(id) }
    func setCallBoostAuto(_ isAuto: Bool, for id: String) {
        if isAuto { callBoostManualApps.remove(id) } else { callBoostManualApps.insert(id) }
    }

    /// What the slider shows: the offset while Auto is on, the whole boost while it's off.
    func callBoostSliderDB(for id: String) -> Double {
        isCallBoostAuto(id) ? callBoostOffsets[id] ?? 0 : callBoostOverrides[id] ?? Self.defaultCallBoostDB
    }
    func setCallBoostSlider(_ db: Double, for id: String) {
        let value = min(max(db, Self.callBoostRange.lowerBound), Self.callBoostRange.upperBound)
        if isCallBoostAuto(id) {
            callBoostOffsets[id] = value == 0 ? nil : value
        } else {
            callBoostOverrides[id] = value == Self.defaultCallBoostDB ? nil : value
        }
    }

    func manualCallBoostDB(for id: String) -> Double { callBoostOverrides[id] ?? Self.defaultCallBoostDB }
    func callBoostOffsetDB(for id: String) -> Double { callBoostOffsets[id] ?? 0 }
    func learnedCallDuckDB(for id: String) -> Double { learnedCallDuck[id] ?? Self.defaultCallBoostDB }

    /// Called by the tap manager with each measured duck. Saved only when it moved by 1 dB or more.
    func recordCallDuck(_ db: Double?, for id: String) {
        if let db {
            if learnedCallDuck[id].map({ abs($0 - db) >= 1 }) ?? true { learnedCallDuck[id] = db.rounded() }
            if liveCallDuck[id].map({ abs($0 - db) >= 0.5 }) ?? true { liveCallDuck[id] = db }
        } else if liveCallDuck[id] != nil {
            liveCallDuck[id] = nil
        }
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
            // Only when scenes were added or removed, not on every slider step in the scene editor.
            if oldValue.map(\.id) != scenes.map(\.id) { shortcuts?.registerSceneShortcuts() }
            if oldValue.map(\.id) != scenes.map(\.id) || oldValue.map(\.websites) != scenes.map(\.websites) {
                followWebsites()
            }
            publishScenes()
        }
    }
    @ObservationIgnored var shortcuts: ShortcutController?
    /// The Mac's volume keys, taken over while "Keep system volume at 100%" is on.
    @ObservationIgnored var mediaKeys: MediaKeyController?
    /// The scene that was applied and not changed since. Saved, so it survives a relaunch.
    private(set) var activeSceneID: UUID? {
        didSet {
            defaults.set(activeSceneID?.uuidString, forKey: "activeSceneID")
            publishScenes()
        }
    }
    @ObservationIgnored private var isApplyingScene = false

    /// Applied on top of the current volumes while any app is on a call, then everything is put back.
    var callSceneID: UUID? { didSet { defaults.set(callSceneID?.uuidString, forKey: "callSceneID") } }
    var callScene: KnobbScene? { scenes.first { $0.id == callSceneID } }
    /// The website in front in Safari, for scenes that follow a website.
    @ObservationIgnored let siteMonitor = SafariSiteMonitor()
    /// The Safari extension: noisy tabs and the toolbar button.
    @ObservationIgnored let safari = SafariLink()
    /// The scene that is on because of a call or a website, on top of `preCallState`.
    @ObservationIgnored private var temporarySceneID: UUID?
    @ObservationIgnored private var isCallSceneOn = false
    /// A website's scene the user replaced by hand. It stays off until another website is in front.
    @ObservationIgnored private var dismissedWebsiteSceneID: UUID?
    /// What was in place before the call or website scene. Nil when neither is applied. Saved, so quitting
    /// (or crashing) meanwhile doesn't make that scene permanent: the next launch puts this back.
    @ObservationIgnored private var preCallState: PreCallState? {
        didSet { defaults.set(preCallState.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.preCallKey) }
    }
    private static let preCallKey = "preCallState"
    /// Waits a moment after the call seems to end, so a flicker in the app list doesn't restore early.
    @ObservationIgnored private var callEndTask: Task<Void, Never>?
    /// When a browser or unknown app started looking like a call, and the re-check after the delay.
    @ObservationIgnored private var likelyCallSince: Date?
    @ObservationIgnored private var likelyCallCheck: Task<Void, Never>?
    private static let likelyCallDelay: TimeInterval = 5
    private struct PreCallState: Codable {
        var levels: [String: Double]
        var muted: Set<String>
        var outputs: [String: String]
        var activeSceneID: UUID?
    }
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
    /// Opt-in: when an app's sound and microphone are on different devices, switch the Mac's default
    /// microphone to match (and switch it back after the call).
    var echoAutoSwitchInput: Bool { didSet { defaults.set(echoAutoSwitchInput, forKey: "echoAutoSwitchInput") } }
    /// Apps the user chose "Stay like this" for: no echo warning for them.
    var echoIgnored: Set<String> { didSet { defaults.set(Array(echoIgnored), forKey: "echoIgnored") } }
    @ObservationIgnored var echoMonitor: EchoMonitor?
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
        // Only the real store restores: a preview must not use up the saved state.
        if monitor != nil { Self.restorePreCallState(in: d) }
        // "pid.N" IDs belong to apps without a bundle ID and mean nothing after that process exits.
        levels = (d.dictionary(forKey: "levels") as? [String: Double] ?? [:]).filter { !$0.key.hasPrefix("pid.") }
        outputs = (d.dictionary(forKey: "outputs") as? [String: String] ?? [:]).filter { !$0.key.hasPrefix("pid.") }
        outputNames = d.dictionary(forKey: "outputNames") as? [String: String] ?? [:]
        outputTransports = d.dictionary(forKey: "outputTransports") as? [String: Int] ?? [:]
        callBoostManualApps = Set((d.array(forKey: "callBoostManualApps") as? [String] ?? [])
            .filter { !$0.hasPrefix("pid.") })
        callBoostOverrides = (d.dictionary(forKey: "callBoostOverrides") as? [String: Double] ?? [:])
            .filter { !$0.key.hasPrefix("pid.") }
        callBoostOffsets = (d.dictionary(forKey: "callBoostOffsets") as? [String: Double] ?? [:])
            .filter { !$0.key.hasPrefix("pid.") }
        learnedCallDuck = (d.dictionary(forKey: "learnedCallDuck") as? [String: Double] ?? [:])
            .filter { !$0.key.hasPrefix("pid.") }
        scenes = Self.loadScenes(from: d)
        activeSceneID = d.string(forKey: "activeSceneID").flatMap(UUID.init(uuidString:))
        callSceneID = d.string(forKey: "callSceneID").flatMap(UUID.init(uuidString:))
        rememberLevelsPerOutput = d.object(forKey: "rememberLevelsPerOutput") as? Bool ?? true
        outputLevels = (d.dictionary(forKey: "outputLevels") as? [String: [String: Double]] ?? [:])
            .mapValues { $0.filter { !$0.key.hasPrefix("pid.") } }
        pinned = Set((d.array(forKey: "pinned") as? [String] ?? []).filter { !$0.hasPrefix("pid.") })
        hidden = Set((d.array(forKey: "hidden") as? [String] ?? []).filter { !$0.hasPrefix("pid.") })
        appearance = d.string(forKey: "appearance").flatMap(AppearanceMode.init(rawValue:)) ?? .system
        keepSystemVolumeAt100 = d.bool(forKey: "keepSystemVolumeAt100")
        showPercentages = d.bool(forKey: "showPercentages")
        echoAutoSwitchInput = d.bool(forKey: "echoAutoSwitchInput")
        echoIgnored = Set((d.array(forKey: "echoIgnored") as? [String] ?? []).filter { !$0.hasPrefix("pid.") })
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
            echoMonitor = EchoMonitor(store: self)
        }
        outputMonitor.onChange = { [weak self] in
            self?.followOutputs(applyRemembered: true)
            self?.tapManager?.devicesChanged()
            self?.accessChecker.outputChanged()
        }
        monitor?.onChange = { [weak self] items in self?.playing = items }
        monitor?.start()

        // The first change that needs a tap asks for access (see `requestAccessIfNeeded`); nothing runs
        // here until access has been requested once.
        accessChecker.onStatusChange = { [weak self] in self?.syncTaps() }
        if monitor != nil { accessChecker.start() }

        // The output may have changed while Knobb wasn't running: use the levels remembered for it.
        if monitor != nil { followOutputs(applyRemembered: true) }

        if monitor != nil {
            siteMonitor.onChange = { [weak self] in self?.updateTemporaryScene() }
            safari.onApplyScene = { [weak self] id in self?.applyScene(id) }
            safari.start()
            publishScenes()
            followWebsites()
        }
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
        if !isBatching {
            // Levels are remembered for the outputs as they are now, after the whole batch.
            rememberLevels()
            followOutputs(applyRemembered: false)
        }
        syncTaps()
    }

    // MARK: Levels per output (internals)

    /// The device an app plays on right now: its chosen device if connected, otherwise the default output.
    private func effectiveOutputUID(for id: String, defaultUID: String?) -> String? {
        if let uid = outputs[id], outputMonitor.devices.contains(where: { $0.uid == uid }) { return uid }
        return defaultUID
    }

    private static func defaultOutputUID() -> String? {
        AudioHelper.defaultOutputDevice().flatMap { AudioHelper.deviceUID($0) }
    }

    /// Saves the changed levels under the device each app plays on now.
    private func rememberLevels() {
        let ids = levelsToRemember
        levelsToRemember = []
        // The call scene is temporary: what's remembered is what gets put back after the call.
        guard rememberLevelsPerOutput, preCallState == nil, !ids.isEmpty, let defaultUID = Self.defaultOutputUID() else { return }
        var memory = outputLevels
        for id in ids where !id.hasPrefix("pid.") {
            guard let uid = effectiveOutputUID(for: id, defaultUID: defaultUID) else { continue }
            memory[uid, default: [:]][id] = levels[id] ?? 1
            lastEffectiveOutput[id] = uid
        }
        if memory != outputLevels { outputLevels = memory }
    }

    /// Notes where each remembered app plays now. With `applyRemembered`, an app that moved to another
    /// device gets the level it last had there (if any); without it, only the note is updated.
    private func followOutputs(applyRemembered: Bool) {
        // Frozen during the call scene, so the scene wins. `endCallScene` catches up.
        guard rememberLevelsPerOutput, preCallState == nil, let defaultUID = Self.defaultOutputUID() else { return }
        var changes: [String: Double] = [:]
        for id in Set(outputLevels.values.flatMap(\.keys)) {
            guard let uid = effectiveOutputUID(for: id, defaultUID: defaultUID) else { continue }
            let previous = lastEffectiveOutput[id]
            lastEffectiveOutput[id] = uid
            guard applyRemembered, previous != uid, let remembered = outputLevels[uid]?[id],
                  abs(remembered - (levels[id] ?? 1)) > 0.0005 else { continue }
            changes[id] = remembered
        }
        guard !changes.isEmpty else { return }
        batch {
            for (id, level) in changes { levels[id] = level == 1 ? nil : level }
        }
    }

    /// Knobb quit while the call scene was on: put the settings from before the call back before they are
    /// loaded. Mutes are left out, because they never survive a relaunch. If the call is still going, the
    /// call scene starts again as usual.
    private static func restorePreCallState(in d: UserDefaults) {
        guard let data = d.data(forKey: preCallKey) else { return }
        if let state = try? JSONDecoder().decode(PreCallState.self, from: data) {
            d.set(state.levels, forKey: "levels")
            d.set(state.outputs, forKey: "outputs")
            d.set(state.activeSceneID?.uuidString, forKey: "activeSceneID")
        }
        d.removeObject(forKey: preCallKey)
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

    /// A saved scene that would set exactly what's in place now, if there is one. An app at 100%,
    /// unmuted, on Default counts the same as an app that isn't listed, and levels within half a
    /// percent count as equal (sliders don't land on exact values).
    func sceneMatchingCurrentSettings() -> KnobbScene? {
        let current = currentEntries()
        return scenes.first { scene in
            let saved = scene.entries.filter { $0.value.level != 1 || $0.value.muted || $0.value.output != nil }
            guard Set(saved.keys) == Set(current.keys) else { return false }
            return saved.allSatisfy { id, entry in
                guard let now = current[id] else { return false }
                return abs(now.level - entry.level) < 0.005 && now.muted == entry.muted && now.output == entry.output
            }
        }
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

    // MARK: Editing a scene without applying it

    /// Changes one app's saved settings in a scene (nil removes the app). Works for apps that aren't
    /// playing. An entry at 100% stays in the scene on purpose: for the call scene, "set to 100%" and
    /// "leave alone" are different.
    ///
    /// Editing the active scene also changes the live volume, so the scene stays active and what you
    /// hear matches the slider. Any other scene changes only on disk.
    func setSceneEntry(_ entry: SceneEntry?, for appID: String, in sceneID: UUID) {
        guard let index = scenes.firstIndex(where: { $0.id == sceneID }),
              scenes[index].entries[appID] != entry else { return }
        scenes[index].entries[appID] = entry
        guard activeSceneID == sceneID else { return }
        // Removing an app from the active scene puts it back to 100%, as applying the scene would.
        let live = entry ?? SceneEntry(level: 1, muted: false, output: nil)
        isApplyingScene = true
        batch {
            levels[appID] = live.level == 1 ? nil : live.level
            if live.muted { muted.insert(appID) } else { muted.remove(appID) }
            outputs[appID] = live.output
        }
        isApplyingScene = false
        requestAccessIfNeeded(for: [appID])
    }

    func setSceneIcon(_ symbol: String, for sceneID: UUID) {
        guard let index = scenes.firstIndex(where: { $0.id == sceneID }) else { return }
        scenes[index].icon = symbol
    }

    /// Keeps a device's name and icon, so a scene that uses it can still show it while it's unplugged.
    func noteDevice(_ device: OutputDevice) {
        outputNames[device.uid] = device.name
        outputTransports[device.uid] = Int(device.transport)
    }

    /// Name and icon for any app ID: playing, installed, or a placeholder.
    func displayItem(for id: String) -> AppAudioItem {
        playing.first { $0.id == id } ?? offlineItem(for: id)
            ?? AppAudioItem(id: id, name: appName(for: id), icon: nil, isPlaying: false)
    }

    /// Apps that can be added to a scene: playing or pinned, any with saved settings, and any used in
    /// another scene. Hidden apps are left out. Sorted by name.
    func sceneCandidates(excluding sceneID: UUID) -> [AppAudioItem] {
        let inScene = Set(scenes.first { $0.id == sceneID }?.entries.keys.map { $0 } ?? [])
        var ids = Set(apps.map(\.id)).union(levels.keys).union(outputs.keys)
        for scene in scenes { ids.formUnion(scene.entries.keys) }
        return ids.subtracting(inScene).subtracting(hidden)
            .filter { !$0.hasPrefix("pid.") }
            .map(displayItem(for:))
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func renameScene(_ id: UUID, to name: String) {
        guard let index = scenes.firstIndex(where: { $0.id == id }) else { return }
        scenes[index].name = name
    }

    func deleteScene(_ id: UUID) {
        scenes.removeAll { $0.id == id }
        KeyboardShortcuts.reset(.scene(id))
        if activeSceneID == id { activeSceneID = nil }
        if callSceneID == id { callSceneID = nil }
    }

    // MARK: Websites

    /// Adds a website that turns the scene on. A website belongs to one scene, so it leaves any other.
    /// Returns false if the text isn't a website.
    func addWebsite(_ text: String, to sceneID: UUID) -> Bool {
        guard let site = WebsiteRule.normalize(text), scenes.contains(where: { $0.id == sceneID }) else { return false }
        var new = scenes
        for index in new.indices {
            var sites = (new[index].websites ?? []).filter { $0 != site }
            if new[index].id == sceneID { sites.append(site) }
            new[index].websites = sites.isEmpty ? nil : sites
        }
        scenes = new
        siteMonitor.checkAccess()
        return true
    }

    func removeWebsite(_ site: String, from sceneID: UUID) {
        guard let index = scenes.firstIndex(where: { $0.id == sceneID }) else { return }
        let sites = (scenes[index].websites ?? []).filter { $0 != site }
        scenes[index].websites = sites.isEmpty ? nil : sites
    }

    /// Safari is only asked for its website while a scene needs it.
    private func followWebsites() {
        guard monitor != nil else { return }
        siteMonitor.setEnabled(scenes.contains { $0.websites != nil })
        updateTemporaryScene()
    }

    /// Lets the Safari toolbar button list the scenes.
    private func publishScenes() {
        guard monitor != nil else { return }
        safari.publish(scenes.map { SafariScene(id: $0.id.uuidString, name: $0.name, isActive: $0.id == activeSceneID) })
    }

    // MARK: Call scene

    /// Starts the call scene when an app goes on a call, and puts everything back a few seconds after
    /// the last call ends.
    private func updateCallScene() {
        // A known call app counts at once. A browser or unknown app with the microphone open only counts
        // after a few seconds, so dictation or Siri doesn't turn the music down. Once the scene is on,
        // any likely call keeps it on.
        let likelihoods = playing.map(\.callLikelihood)
        if likelihoods.contains(.likely) {
            if likelyCallSince == nil {
                likelyCallSince = Date()
                likelyCallCheck = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(Self.likelyCallDelay))
                    guard !Task.isCancelled else { return }
                    self?.updateCallScene()
                }
            }
        } else {
            likelyCallSince = nil
            likelyCallCheck?.cancel()
            likelyCallCheck = nil
        }
        let likelyConfirmed = likelyCallSince.map {
            isCallSceneOn || Date().timeIntervalSince($0) >= Self.likelyCallDelay
        } ?? false

        if likelihoods.contains(.certain) || likelyConfirmed {
            callEndTask?.cancel()
            callEndTask = nil
            isCallSceneOn = true
            updateTemporaryScene()
        } else if isCallSceneOn, callEndTask == nil {
            callEndTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                self?.endCallScene()
            }
        }
    }

    /// Unlike `applyScene`, only the apps in the scene change: a "Call" scene with music at 20% leaves the
    /// call app and everything else where it was.
    private func startTemporaryScene(_ scene: KnobbScene) {
        // Going straight from one temporary scene to another starts from the user's own settings again.
        let base = preCallState
        if base == nil {
            preCallState = PreCallState(levels: levels, muted: muted, outputs: outputs, activeSceneID: activeSceneID)
        }
        isApplyingScene = true
        batch {
            if let base {
                levels = base.levels
                muted = base.muted
                outputs = base.outputs
            }
            for (id, entry) in scene.entries {
                levels[id] = entry.level == 1 ? nil : entry.level
                if entry.muted { muted.insert(id) } else { muted.remove(id) }
                outputs[id] = entry.output
            }
        }
        isApplyingScene = false
        activeSceneID = scene.id
        requestAccessIfNeeded(for: Array(scene.entries.keys))
    }

    private func endCallScene() {
        callEndTask = nil
        isCallSceneOn = false
        updateTemporaryScene()
    }

    /// Turns the call scene or the website's scene on or off. A call wins over a website.
    private func updateTemporaryScene() {
        let site = siteMonitor.host.flatMap { WebsiteRule.scene(for: $0, in: scenes) }
        if site?.id != dismissedWebsiteSceneID { dismissedWebsiteSceneID = nil }
        let wanted = (isCallSceneOn ? callScene : nil) ?? (dismissedWebsiteSceneID == nil ? site : nil)
        guard wanted?.id != temporarySceneID else { return }
        temporarySceneID = wanted?.id
        if let wanted { startTemporaryScene(wanted) } else { endTemporaryScene() }
    }

    /// The user picked other settings while a website's scene was on: theirs stay, also after leaving.
    private func dismissWebsiteScene() {
        guard let id = temporarySceneID, !(isCallSceneOn && callSceneID == id) else { return }
        dismissedWebsiteSceneID = id
        temporarySceneID = nil
        preCallState = nil
    }

    /// Puts back exactly what was there before. Changes made during the call or on the website are undone too.
    private func endTemporaryScene() {
        guard let state = preCallState else { return }
        // `preCallState` stays set during the restore, so nothing is remembered and the output notes
        // stay as they were before the call.
        isApplyingScene = true
        batch {
            levels = state.levels
            muted = state.muted
            outputs = state.outputs
        }
        isApplyingScene = false
        preCallState = nil
        levelsToRemember = []
        activeSceneID = state.activeSceneID
        // If the output changed during the call, the levels remembered for the new output apply now.
        followOutputs(applyRemembered: true)
    }

    /// Sets the saved apps to their saved values and resets every other app to 100%, unmuted, Default.
    func applyScene(_ id: UUID) {
        guard let scene = scenes.first(where: { $0.id == id }) else { return }
        dismissWebsiteScene()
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

    func resetAll() { dismissWebsiteScene(); batch { levels = [:]; muted = []; outputs = [:] } }
}

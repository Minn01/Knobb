import AppKit
import CoreAudio
import os

/// Decides when taps exist. An app is only tapped while its gain is not exactly 100%
/// (slider moved, or muted) or it is routed to a specific output. At 100% on Default
/// Knobb does not touch the app at all.
final class TapManager {
    private unowned let store: AppVolumeStore
    private var taps: [String: AppTap] = [:]
    /// When a tapped app dropped off the playing list. It keeps its tap briefly in case the
    /// list flickers, so the app doesn't get un-muted and re-muted.
    private var missingSince: [String: Date] = [:]
    private let keeper = SystemVolumeKeeper()

    private var timer: Timer?
    private var terminateObserver: NSObjectProtocol?

    private let missingGrace: TimeInterval = 3

    init(store: AppVolumeStore) {
        self.store = store

        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Never leave an app muted when Knobb quits.
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopAll() }
        }
    }

    deinit {
        timer?.invalidate()
        if let terminateObserver { NotificationCenter.default.removeObserver(terminateObserver) }
        for tap in taps.values { tap.stop() }
    }

    // MARK: Sync with the store

    /// Call whenever levels, mute, boost, outputs, the device list or the playing list change.
    func sync() {
        let playingIDs = Set(store.playing.map(\.id))
        let defaultUID = Self.defaultOutputUID()

        // Taps need working audio access. Without it nothing is tapped (so nothing gets muted). While the
        // check runs, existing taps stay but no new ones are made; the saved levels apply once it works.
        let access = store.accessChecker.status
        if access == .notWorking {
            for id in Array(taps.keys) { removeTap(id) }
            return
        }
        let canCreate = access == .works

        for app in store.playing {
            missingSince[app.id] = nil
            let gain = effectiveGain(for: app)
            if !needsTap(app.id) {
                removeTap(app.id)
            } else if let tap = taps[app.id] {
                if Set(tap.processObjectIDs) == Set(app.processObjectIDs),
                   tap.outputUID == outputUID(for: app.id, defaultUID: defaultUID) {
                    tap.setGain(gain)
                } else {
                    // New helper process (e.g. a new browser tab) or a different output: rebuild.
                    replaceTap(for: app)
                }
            } else if canCreate {
                createTap(for: app)
            }
        }

        for id in taps.keys where !playingIDs.contains(id) {
            if !needsTap(id) {
                removeTap(id)
            } else if missingSince[id] == nil {
                missingSince[id] = Date()
            }
        }
    }

    /// The device list or the default output changed. Routed apps follow their device when it
    /// comes back, and fall back to the default while it is gone.
    func devicesChanged() {
        keeper.update(enabled: store.keepSystemVolumeAt100)
        sync()
    }

    func applyKeepSystemVolume() {
        keeper.update(enabled: store.keepSystemVolumeAt100)
    }

    /// The slider level, plus the call boost while the app is on a call. macOS lowers non-voice audio
    /// during a call, and Knobb's copy of the app's audio counts as non-voice, so without the boost
    /// the first step below 100% would drop the volume far more than the slider says.
    private func effectiveGain(for app: AppAudioItem) -> Float {
        if store.muted.contains(app.id) { return 0 }
        var gain = store.level(for: app.id)
        if app.isOnCall { gain *= pow(10, store.callBoostDB(for: app.id) / 20) }
        // The limiter in the tap handles peaks; this just keeps a boosted level times a boost sane.
        return Float(min(gain, Self.maxGain))
    }

    private static let maxGain = 4.0

    /// Tapped when the level isn't 100% (or the app is muted), or the app is routed away from Default.
    /// Based on the level alone, not the call boost, so an app at 100% on a call is still left untouched.
    private func needsTap(_ id: String) -> Bool {
        store.muted.contains(id) || store.level(for: id) != 1 || store.outputs[id] != nil
    }

    private static func defaultOutputUID() -> String? {
        AudioHelper.defaultOutputDevice().flatMap { AudioHelper.deviceUID($0) }
    }

    /// The chosen device if it is connected, otherwise the current default output.
    private func outputUID(for id: String, defaultUID: String?) -> String? {
        if let uid = store.outputs[id], store.outputMonitor.devices.contains(where: { $0.uid == uid }) {
            return uid
        }
        return defaultUID
    }

    // MARK: Taps

    private func makeTap(for app: AppAudioItem) -> AppTap? {
        guard !app.processObjectIDs.isEmpty,
              let uid = outputUID(for: app.id, defaultUID: Self.defaultOutputUID()) else { return nil }
        return AppTap(appID: app.id, name: app.name, processObjectIDs: app.processObjectIDs,
                      gain: effectiveGain(for: app), outputUID: uid)
    }

    private func createTap(for app: AppAudioItem) {
        taps[app.id] = makeTap(for: app)
    }

    /// Builds the new tap before stopping the old one, so the app is never left muted without a tap.
    private func replaceTap(for app: AppAudioItem) {
        // If the new tap can't be built, keep the old one rather than leaving the app untapped.
        guard let new = makeTap(for: app) else { return }
        let old = taps[app.id]
        taps[app.id] = new
        old?.stop()
    }

    private func removeTap(_ id: String) {
        taps.removeValue(forKey: id)?.stop()
        missingSince[id] = nil
    }

    private func stopAll() {
        for tap in taps.values { tap.stop() }
        taps = [:]
        // Put the system volume back where it was.
        keeper.update(enabled: false)
    }

    // MARK: Housekeeping

    private func tick() {
        let now = Date()
        for (id, since) in missingSince where now.timeIntervalSince(since) > missingGrace {
            removeTap(id)
        }
        // Retry taps that failed to build (device busy, mid device-switch...), so a slider never silently does nothing.
        if store.accessChecker.status == .works,
           store.playing.contains(where: { needsTap($0.id) && taps[$0.id] == nil }) {
            sync()
        }
    }
}

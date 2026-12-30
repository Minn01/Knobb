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
    /// Taps that couldn't be built. Building one touches the device list, which calls `sync` again, so
    /// without a pause a tap that keeps failing would be retried nonstop.
    private struct BuildFailure {
        let processObjectIDs: Set<AudioObjectID>
        let outputUID: String
        var count: Int
        var retryAt: Date
    }
    private var buildFailures: [String: BuildFailure] = [:]
    private static let maxRetryDelay: TimeInterval = 30
    private let keeper = SystemVolumeKeeper()
    private let duckMonitor = DuckMonitor()

    private var timer: Timer?
    /// Faster timer for following the call duck, which changes within a fraction of a second.
    private var duckTimer: Timer?
    private var terminateObserver: NSObjectProtocol?

    private let missingGrace: TimeInterval = 3

    init(store: AppVolumeStore) {
        self.store = store

        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        duckTimer = Timer.scheduledTimer(withTimeInterval: DuckMonitor.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.duckTick() }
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
        duckTimer?.invalidate()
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
                tap.setGain(gain)
                // New helper process (e.g. a new browser tab) or a different output: rebuild. Also when a
                // tap that was suspended while the app was paused can't be started again.
                if isOutdated(tap, for: app, defaultUID: defaultUID) || !tap.resume() {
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
        if app.isOnCall { gain *= pow(10, callBoostDB(for: app) / 20) }
        // The limiter in the tap keeps peaks clean; this just keeps a boosted level times a boost sane.
        return Float(min(gain, Self.maxGain))
    }

    /// +24 dB. Room for the default duck (about 22 dB) at 100%; loud audio is held down by the limiter.
    private static let maxGain = 16.0

    /// Auto: the duck measured on the app's output, or the last one measured for the app while there is
    /// no reading yet. Plus the user's offset. Manual: exactly the user's value.
    private func callBoostDB(for app: AppAudioItem) -> Double {
        guard store.isCallBoostAuto(app.id) else { return store.manualCallBoostDB(for: app.id) }
        let duck = measuredDuckDB(for: app) ?? store.learnedCallDuckDB(for: app.id)
        return duck + store.callBoostOffsetDB(for: app.id)
    }

    private func measuredDuckDB(for app: AppAudioItem) -> Double? {
        taps[app.id].flatMap { duckMonitor.duckDB(forDevice: $0.outputUID) }
    }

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

    /// True when the tap was built for other processes or another output than the app uses now.
    private func isOutdated(_ tap: AppTap, for app: AppAudioItem, defaultUID: String?) -> Bool {
        Set(tap.processObjectIDs) != Set(app.processObjectIDs)
            || tap.outputUID != outputUID(for: app.id, defaultUID: defaultUID)
    }

    private func makeTap(for app: AppAudioItem) -> AppTap? {
        guard !app.processObjectIDs.isEmpty,
              let uid = outputUID(for: app.id, defaultUID: Self.defaultOutputUID()) else { return nil }
        let processes = Set(app.processObjectIDs)
        var failures = 0
        // The pause only applies to the same attempt: another output or process is tried at once.
        if let last = buildFailures[app.id], last.processObjectIDs == processes, last.outputUID == uid {
            guard Date() >= last.retryAt else { return nil }
            failures = last.count
        }
        if let tap = AppTap(appID: app.id, name: app.name, processObjectIDs: app.processObjectIDs,
                            gain: effectiveGain(for: app), outputUID: uid) {
            buildFailures[app.id] = nil
            return tap
        }
        // 1, 2, 4... seconds, up to `maxRetryDelay`.
        let delay = min(pow(2, Double(min(failures, 10))), Self.maxRetryDelay)
        buildFailures[app.id] = BuildFailure(processObjectIDs: processes, outputUID: uid, count: failures + 1,
                                             retryAt: Date().addingTimeInterval(delay))
        return nil
    }

    private func createTap(for app: AppAudioItem) {
        taps[app.id] = makeTap(for: app)
    }

    /// Builds the new tap before stopping the old one, so the app is never left muted without a tap.
    private func replaceTap(for app: AppAudioItem) {
        guard let new = makeTap(for: app) else {
            // Keep the old one rather than leaving the app untapped, and make sure it plays. If it can't, an
            // app that should be heard is better off untouched than silent. `tick` retries.
            if let old = taps[app.id], !old.resume(), effectiveGain(for: app) > 0 {
                old.stop()
                taps[app.id] = nil
            }
            return
        }
        let old = taps[app.id]
        taps[app.id] = new
        old?.stop()
    }

    private func removeTap(_ id: String) {
        taps.removeValue(forKey: id)?.stop()
        missingSince[id] = nil
        buildFailures[id] = nil
    }

    private func stopAll() {
        duckMonitor.stopAll()
        for tap in taps.values { tap.stop() }
        taps = [:]
        // Put the system volume back where it was.
        keeper.update(enabled: false)
    }

    // MARK: Call duck

    /// Measures the duck and re-applies the gain of every tapped app on a call. `AppTap` ramps each
    /// change across one buffer, so these small steps are smooth.
    private func duckTick() {
        let onCall = store.playing.filter { $0.isOnCall && taps[$0.id] != nil }
        // Suspended taps play nothing, and measuring them would keep their output device running.
        duckMonitor.update(taps: taps.values.filter { !$0.isSuspended }, anyAppOnCall: !onCall.isEmpty)
        for app in onCall {
            guard let tap = taps[app.id] else { continue }
            tap.setGain(effectiveGain(for: app))
            // Only Auto apps learn: the reading is the same either way, but a manual app doesn't use it.
            if store.isCallBoostAuto(app.id) { store.recordCallDuck(measuredDuckDB(for: app), for: app.id) }
            store.setAppliedCallBoost(store.muted.contains(app.id) ? nil : callBoostDB(for: app), for: app.id)
        }
        // Clear the readings for apps that left the call or lost their tap.
        for id in store.liveCallDuck.keys where !onCall.contains(where: { $0.id == id }) {
            store.recordCallDuck(nil, for: id)
        }
        for id in store.appliedCallBoost.keys where !onCall.contains(where: { $0.id == id }) {
            store.setAppliedCallBoost(nil, for: id)
        }
    }

    // MARK: Housekeeping

    private func tick() {
        let now = Date()
        let paused = missingSince.filter { now.timeIntervalSince($0.value) > missingGrace }.keys
        if !paused.isEmpty {
            // A paused app keeps its tap for as long as its process lives, so it can't resume at full volume.
            let alive = Set(AudioHelper.processObjectIDs())
            for id in Array(paused) {
                guard let tap = taps[id], !alive.isDisjoint(with: tap.processObjectIDs), tap.suspend() else {
                    removeTap(id)
                    continue
                }
            }
        }
        let playingIDs = Set(store.playing.map(\.id))
        buildFailures = buildFailures.filter { playingIDs.contains($0.key) }

        // Retry taps that failed to build or rebuild (device busy, mid device-switch...), so a slider never
        // silently does nothing and an app never stays on an old output.
        guard store.accessChecker.status == .works else { return }
        let defaultUID = Self.defaultOutputUID()
        let needsRetry = store.playing.contains { app in
            guard needsTap(app.id) else { return false }
            guard let tap = taps[app.id] else { return true }
            return tap.isSuspended || isOutdated(tap, for: app, defaultUID: defaultUID)
        }
        if needsRetry { sync() }
    }
}

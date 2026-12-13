import AppKit
import CoreAudio
import os

/// Decides when taps exist. An app is only tapped while its gain is not exactly 100%
/// (slider moved, or muted). At 100% Knobb does not touch the app at all.
final class TapManager {
    private unowned let store: AppVolumeStore
    private var taps: [String: AppTap] = [:]
    /// When a tapped app dropped off the playing list. It keeps its tap briefly in case the
    /// list flickers, so the app doesn't get un-muted and re-muted.
    private var missingSince: [String: Date] = [:]
    private var deniedAt: [String: Date] = [:]
    private let keeper = SystemVolumeKeeper()

    private var timer: Timer?
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var terminateObserver: NSObjectProtocol?

    private let missingGrace: TimeInterval = 3
    private let silenceBeforeDenied: TimeInterval = 2
    private let retryAfterDenied: TimeInterval = 10

    init(store: AppVolumeStore) {
        self.store = store

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.defaultDeviceChanged() }
        deviceListener = block
        AudioHelper.addListener(AudioObjectID(kAudioObjectSystemObject),
                                selector: kAudioHardwarePropertyDefaultOutputDevice,
                                block: block)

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
        if let deviceListener {
            AudioHelper.removeListener(AudioObjectID(kAudioObjectSystemObject),
                                       selector: kAudioHardwarePropertyDefaultOutputDevice,
                                       block: deviceListener)
        }
        for tap in taps.values { tap.stop() }
    }

    // MARK: Sync with the store

    /// Call whenever levels, mute, boost or the playing list change.
    func sync() {
        let playingIDs = Set(store.playing.map(\.id))

        for app in store.playing {
            missingSince[app.id] = nil
            let gain = effectiveGain(app.id)
            if gain == 1 {
                removeTap(app.id)
            } else if let tap = taps[app.id] {
                if Set(tap.processObjectIDs) == Set(app.processObjectIDs) {
                    tap.setGain(gain)
                } else {
                    // New helper process (e.g. a new browser tab): rebuild with the full list.
                    replaceTap(for: app)
                }
            } else {
                createTap(for: app)
            }
        }

        for id in taps.keys where !playingIDs.contains(id) {
            if effectiveGain(id) == 1 {
                removeTap(id)
            } else if missingSince[id] == nil {
                missingSince[id] = Date()
            }
        }
    }

    func applyKeepSystemVolume() {
        keeper.update(enabled: store.keepSystemVolumeAt100)
    }

    private func effectiveGain(_ id: String) -> Float {
        store.muted.contains(id) ? 0 : Float(store.level(for: id))
    }

    // MARK: Taps

    private func makeTap(for app: AppAudioItem) -> AppTap? {
        guard !app.processObjectIDs.isEmpty, let device = AudioHelper.defaultOutputDevice() else { return nil }
        return AppTap(appID: app.id, name: app.name, processObjectIDs: app.processObjectIDs,
                      gain: effectiveGain(app.id), outputDevice: device)
    }

    private func createTap(for app: AppAudioItem) {
        // After a suspected permission denial, wait before trying that app again.
        if let denied = deniedAt[app.id], Date().timeIntervalSince(denied) < retryAfterDenied { return }
        taps[app.id] = makeTap(for: app)
    }

    /// Builds the new tap before stopping the old one, so the app is never left muted without a tap.
    private func replaceTap(for app: AppAudioItem) {
        let old = taps[app.id]
        taps[app.id] = makeTap(for: app)
        old?.stop()
    }

    private func removeTap(_ id: String) {
        taps.removeValue(forKey: id)?.stop()
        missingSince[id] = nil
    }

    private func stopAll() {
        for tap in taps.values { tap.stop() }
        taps = [:]
    }

    private func defaultDeviceChanged() {
        keeper.update(enabled: store.keepSystemVolumeAt100)
        // One at a time; each app gets its new tap before its old one goes away.
        for id in Array(taps.keys) {
            guard let app = store.playing.first(where: { $0.id == id }) else {
                removeTap(id)
                continue
            }
            replaceTap(for: app)
        }
    }

    // MARK: Housekeeping

    private func tick() {
        let now = Date()

        for (id, since) in missingSince where now.timeIntervalSince(since) > missingGrace {
            removeTap(id)
        }

        // A denied permission doesn't fail; the tap just delivers silence, which would mute the app.
        // If a tap has heard nothing for a while while its app is playing, assume that and let the app go.
        for (id, tap) in taps {
            if tap.hasSignal {
                if store.audioAccessDenied { store.audioAccessDenied = false }
            } else if now.timeIntervalSince(tap.createdAt) > silenceBeforeDenied,
                      store.playing.contains(where: { $0.id == id }) {
                AudioHelper.log.notice("No audio from tap for \(id), assuming audio access is denied")
                removeTap(id)
                deniedAt[id] = now
                store.audioAccessDenied = true
            }
        }
    }
}

import CoreAudio
import Foundation

/// "Keep system volume at 100%": sets the default output device to full volume and puts it back
/// if something changes it. Does nothing on devices with no settable volume.
final class SystemVolumeKeeper {
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var deviceUID: String?
    private var listeners: [(element: UInt32, block: AudioObjectPropertyListenerBlock)] = []
    /// The volume before Knobb raised it: device UID → element → volume. Kept until it has really been put
    /// back, and saved, so neither unplugging the device nor a crash leaves it at 100% for good.
    private var original: [String: [String: Double]] {
        didSet { UserDefaults.standard.set(original, forKey: Self.key) }
    }
    private static let key = "systemVolumeOriginals"

    init() {
        original = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: [String: Double]] ?? [:]
    }

    /// Call when the setting changes, and when the output devices or the default one change.
    /// Turning it off, or moving to another device, restores the volume Knobb changed. A device that isn't
    /// connected is restored when it comes back.
    func update(enabled: Bool) {
        let current = enabled ? AudioHelper.defaultOutputDevice() : nil
        let currentUID = current.flatMap { AudioHelper.deviceUID($0) }
        // Already keeping this device at 100%: only others may need restoring.
        if let current, current == device, currentUID == deviceUID, !listeners.isEmpty {
            restoreConnected(except: currentUID)
            return
        }
        stopListening()
        restoreConnected(except: currentUID)
        guard let current, let currentUID else { return }
        device = current
        deviceUID = currentUID
        for element in AudioHelper.settableVolumeElements(of: current) {
            // Already at 100% can mean Knobb left it there (it came back, or Knobb crashed), so an
            // earlier saved volume stays.
            if let value = AudioHelper.volume(of: current, element: element), value < 0.999 {
                original[currentUID, default: [:]][String(element)] = Double(value)
            }
            apply(element)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.apply(element) }
            if AudioHelper.addVolumeListener(current, element: element, block: block) {
                listeners.append((element, block))
            }
        }
    }

    private func apply(_ element: UInt32) {
        // Only write when it differs, so our own change doesn't set off the listener again.
        if let value = AudioHelper.volume(of: device, element: element), value < 0.999 {
            AudioHelper.setVolume(1, of: device, element: element)
        }
    }

    private func stopListening() {
        for (element, block) in listeners {
            AudioHelper.removeVolumeListener(device, element: element, block: block)
        }
        listeners = []
        device = AudioObjectID(kAudioObjectUnknown)
        deviceUID = nil
    }

    /// Puts back the volume of every connected device Knobb raised, apart from the one being kept at 100%.
    private func restoreConnected(except keptUID: String?) {
        for (uid, volumes) in original where uid != keptUID {
            guard let info = AudioHelper.deviceInfo(forUID: uid) else { continue }
            var left = volumes
            for (key, value) in volumes {
                guard let element = UInt32(key) else { left[key] = nil; continue }
                guard let now = AudioHelper.volume(of: info.id, element: element) else { continue }
                // Below 100% means someone has changed it since; that choice stays.
                if now < 0.999 || AudioHelper.setVolume(Float(value), of: info.id, element: element) { left[key] = nil }
            }
            original[uid] = left.isEmpty ? nil : left
        }
    }
}

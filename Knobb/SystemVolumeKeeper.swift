import CoreAudio

/// "Keep system volume at 100%": sets the default output device to full volume and puts it back
/// if something changes it. Does nothing on devices with no settable volume.
final class SystemVolumeKeeper {
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var listeners: [(element: UInt32, block: AudioObjectPropertyListenerBlock)] = []
    /// The volume each element had before Knobb raised it, so it can be put back.
    private var original: [UInt32: Float] = [:]

    /// Call when the setting changes, and when the default output device changes.
    /// Turning it off, or moving to another device, restores the volume Knobb changed.
    func update(enabled: Bool) {
        let current = AudioHelper.defaultOutputDevice()
        // Already keeping this device at 100%: nothing to do.
        if enabled, let current, current == device, !listeners.isEmpty { return }
        stop()
        guard enabled, let current else { return }
        device = current
        for element in AudioHelper.settableVolumeElements(of: current) {
            if let value = AudioHelper.volume(of: current, element: element), value < 0.999 {
                original[element] = value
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

    private func stop() {
        for (element, block) in listeners {
            AudioHelper.removeVolumeListener(device, element: element, block: block)
        }
        listeners = []
        // Listeners are gone, so restoring won't trigger them.
        for (element, value) in original {
            AudioHelper.setVolume(value, of: device, element: element)
        }
        original = [:]
        device = AudioObjectID(kAudioObjectUnknown)
    }
}

import CoreAudio

/// "Keep system volume at 100%": sets the default output device to full volume and puts it back
/// if something changes it. Does nothing on devices with no settable volume.
final class SystemVolumeKeeper {
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var listeners: [(element: UInt32, block: AudioObjectPropertyListenerBlock)] = []

    /// Call when the setting changes, and when the default output device changes.
    func update(enabled: Bool) {
        stop()
        guard enabled, let current = AudioHelper.defaultOutputDevice() else { return }
        device = current
        for element in AudioHelper.settableVolumeElements(of: current) {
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
    }
}

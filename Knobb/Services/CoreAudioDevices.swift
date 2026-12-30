import AppKit
import CoreAudio
import os

/// Device, tap and volume helpers. Same rules as the rest of `AudioHelper`: return values, log errors.
nonisolated extension AudioHelper {
    static func defaultOutputDevice() -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device)
        guard status == noErr, device != kAudioObjectUnknown else {
            log.error("Default output device read failed: \(status)")
            return nil
        }
        return device
    }

    /// Knobb's own audio process object (or any process's), if it has one. Nil when there isn't one yet.
    static func processObject(forPID pid: pid_t) -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var qualifier = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                                UInt32(MemoryLayout<pid_t>.size), &qualifier, &size, &object)
        guard status == noErr, object != kAudioObjectUnknown else { return nil }
        return object
    }

    static func deviceUID(_ device: AudioObjectID) -> String? {
        var addr = address(kAudioDevicePropertyDeviceUID)
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(device, &addr, 0, nil, &size, $0)
        }
        guard status == noErr, let value else {
            log.error("Device UID read failed for \(device): \(status)")
            return nil
        }
        return value as String
    }

    static func tapFormat(_ tap: AudioObjectID) -> AudioStreamBasicDescription? {
        var addr = address(kAudioTapPropertyFormat)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &format)
        guard status == noErr else {
            log.error("Tap format read failed for \(tap): \(status)")
            return nil
        }
        return format
    }

    /// Logs a failed Core Audio call and returns whether it succeeded.
    @discardableResult
    static func check(_ status: OSStatus, _ call: String) -> Bool {
        if status != noErr { log.error("\(call) failed: \(status)") }
        return status == noErr
    }

    // MARK: Taps and aggregates

    private static func inputStreamCount(of device: AudioObjectID) -> Int {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                              mScope: kAudioObjectPropertyScopeInput,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr else { return 0 }
        return Int(size) / MemoryLayout<AudioObjectID>.size
    }

    /// An aggregate around a device that also has a microphone (e.g. a USB headset) includes that microphone.
    /// Knobb only reads the tap, so turn off every other input stream before starting. The tap's streams come
    /// last, and turned-off streams keep their place in the IOProc's buffer list.
    static func disableNonTapInputs(of aggregate: AudioObjectID, ioProc: AudioDeviceIOProcID?, tapStreams: Int) {
        let total = inputStreamCount(of: aggregate)
        guard let ioProc, total > tapStreams else { return }
        let onOffset = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)!
        let size = onOffset + total * MemoryLayout<UInt32>.stride
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: max(size, MemoryLayout<AudioHardwareIOProcStreamUsage>.size),
            alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment)
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(ioProc, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        raw.storeBytes(of: UInt32(total),
                       toByteOffset: MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mNumberStreams)!,
                       as: UInt32.self)
        for i in 0..<total {
            raw.storeBytes(of: i >= total - tapStreams ? 1 : 0,
                           toByteOffset: onOffset + i * MemoryLayout<UInt32>.stride, as: UInt32.self)
        }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyIOProcStreamUsage,
                                              mScope: kAudioObjectPropertyScopeInput,
                                              mElement: kAudioObjectPropertyElementMain)
        check(AudioObjectSetPropertyData(aggregate, &addr, 0, nil, UInt32(size), raw), "Turn off device inputs")
    }

    // MARK: Output volume

    private static func volumeAddress(_ element: UInt32) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                   mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: element)
    }

    /// The elements to set to change the device volume: the main element if it can be set,
    /// otherwise channels 1 and 2. Empty if the device has no settable volume (some HDMI/USB outputs).
    static func settableVolumeElements(of device: AudioObjectID) -> [UInt32] {
        func isSettable(_ element: UInt32) -> Bool {
            var addr = volumeAddress(element)
            guard AudioObjectHasProperty(device, &addr) else { return false }
            var settable: DarwinBoolean = false
            return AudioObjectIsPropertySettable(device, &addr, &settable) == noErr && settable.boolValue
        }
        if isSettable(kAudioObjectPropertyElementMain) { return [kAudioObjectPropertyElementMain] }
        return [1, 2].filter(isSettable)
    }

    static func volume(of device: AudioObjectID, element: UInt32) -> Float? {
        var addr = volumeAddress(element)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    @discardableResult
    static func setVolume(_ value: Float, of device: AudioObjectID, element: UInt32) -> Bool {
        var addr = volumeAddress(element)
        var v = value
        return check(AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v),
              "Set output volume")
    }

    @discardableResult
    static func addVolumeListener(_ device: AudioObjectID, element: UInt32,
                                  block: @escaping AudioObjectPropertyListenerBlock) -> Bool {
        var addr = volumeAddress(element)
        return check(AudioObjectAddPropertyListenerBlock(device, &addr, DispatchQueue.main, block),
                     "Add volume listener")
    }

    static func removeVolumeListener(_ device: AudioObjectID, element: UInt32,
                                     block: @escaping AudioObjectPropertyListenerBlock) {
        var addr = volumeAddress(element)
        AudioObjectRemovePropertyListenerBlock(device, &addr, DispatchQueue.main, block)
    }

    // MARK: Permission

    /// Opens the System Settings audio capture list, or the Privacy & Security pane if that link fails.
    @MainActor
    static func openAccessSettings() {
        let audio = "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture"
        let privacy = "x-apple.systempreferences:com.apple.preference.security?Privacy"
        for string in [audio, privacy] {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }
}

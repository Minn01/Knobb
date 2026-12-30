import CoreAudio
import os

/// A device as the echo check sees it.
nonisolated struct AudioDeviceInfo: Equatable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let transport: UInt32
}

/// Input-device helpers for the echo warning. Same rules as the rest of `AudioHelper`: return values, log errors.
nonisolated extension AudioHelper {
    // MARK: Default input

    static func defaultInputDevice() -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device)
        guard status == noErr, device != kAudioObjectUnknown else { return nil }
        return device
    }

    @discardableResult
    static func setDefaultInputDevice(_ device: AudioObjectID) -> Bool {
        var addr = address(kAudioHardwarePropertyDefaultInputDevice)
        var value = device
        return check(AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil,
                                                UInt32(MemoryLayout<AudioObjectID>.size), &value),
                     "Set default input device")
    }

    // MARK: Devices

    static func allDeviceIDs() -> [AudioObjectID] {
        readIDs(of: AudioObjectID(kAudioObjectSystemObject), address: address(kAudioHardwarePropertyDevices))
    }

    static func hasStreams(_ device: AudioObjectID, scope: AudioObjectPropertyScope) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: scope,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr && size > 0
    }

    static func deviceInfo(_ device: AudioObjectID) -> AudioDeviceInfo? {
        var transportAddr = address(kAudioDevicePropertyTransportType)
        var transport: UInt32 = 0
        var transportSize = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &transportAddr, 0, nil, &transportSize, &transport) == noErr,
              let uid = deviceUID(device) else { return nil }

        var nameAddr = address(kAudioObjectPropertyName)
        var name: CFString?
        var nameSize = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &name) {
            AudioObjectGetPropertyData(device, &nameAddr, 0, nil, &nameSize, $0)
        }
        guard status == noErr, let name else { return nil }
        return AudioDeviceInfo(id: device, uid: uid, name: name as String, transport: transport)
    }

    static func deviceInfo(forUID uid: String) -> AudioDeviceInfo? {
        allDeviceIDs().lazy.compactMap { deviceInfo($0) }.first { $0.uid == uid }
    }

    /// Real hardware only: aggregate devices (including Knobb's own tap devices) are left out.
    private static func isPhysical(_ info: AudioDeviceInfo) -> Bool {
        info.transport != kAudioDeviceTransportTypeAggregate
            && info.transport != kAudioDeviceTransportTypeAutoAggregate
            && info.transport != kAudioDeviceTransportTypeVirtual
            && !info.uid.hasPrefix("com.knobb.")
    }

    // MARK: Matching

    /// True when a microphone and a speaker are the same piece of hardware: the same device (AirPods,
    /// a USB headset), devices macOS links together, or the Mac's built-in mic and built-in speakers.
    static func sameHardware(_ a: AudioDeviceInfo, _ b: AudioDeviceInfo) -> Bool {
        if a.uid == b.uid { return true }
        if relatedDevices(of: a.id).contains(b.id) || relatedDevices(of: b.id).contains(a.id) { return true }
        return a.transport == kAudioDeviceTransportTypeBuiltIn && b.transport == kAudioDeviceTransportTypeBuiltIn
    }

    /// The microphone that belongs with this output device, if there is one.
    static func inputDevice(matching output: AudioDeviceInfo) -> AudioDeviceInfo? {
        counterpart(of: output, scope: kAudioObjectPropertyScopeInput)
    }

    /// The output device that belongs with this microphone, if there is one.
    static func outputDevice(matching input: AudioDeviceInfo) -> AudioDeviceInfo? {
        counterpart(of: input, scope: kAudioObjectPropertyScopeOutput)
    }

    private static func counterpart(of device: AudioDeviceInfo, scope: AudioObjectPropertyScope) -> AudioDeviceInfo? {
        let candidates = allDeviceIDs()
            .filter { hasStreams($0, scope: scope) }
            .compactMap { deviceInfo($0) }
            .filter { isPhysical($0) && sameHardware($0, device) }
        // Prefer the very same device over a merely related one.
        return candidates.first { $0.uid == device.uid } ?? candidates.first
    }

    private static func relatedDevices(of device: AudioObjectID) -> [AudioObjectID] {
        readIDs(of: device, address: address(kAudioDevicePropertyRelatedDevices))
    }

    // MARK: Per process

    /// The microphones this process is using. May be empty: macOS documents this property for output
    /// devices, so it isn't guaranteed to report inputs. Callers fall back to the default input.
    static func inputDevices(ofProcess object: AudioObjectID) -> [AudioObjectID] {
        let addr = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyDevices,
                                              mScope: kAudioObjectPropertyScopeInput,
                                              mElement: kAudioObjectPropertyElementMain)
        return readIDs(of: object, address: addr).filter { hasStreams($0, scope: kAudioObjectPropertyScopeInput) }
    }

    // MARK: Reading

    private static func readIDs(of object: AudioObjectID, address: AudioObjectPropertyAddress) -> [AudioObjectID] {
        var addr = address
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }
}

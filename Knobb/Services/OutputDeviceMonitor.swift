import CoreAudio
import IOKit.ps
import Observation
import os

/// One connected output device.
struct OutputDevice: Identifiable, Equatable {
    let uid: String
    let name: String
    let transport: UInt32
    var id: String { uid }

    /// SF Symbol that hints at the kind of device.
    var symbolName: String { OutputDevice.symbol(transport: transport, name: name) }

    /// True on MacBooks (they have an internal battery); false on desktop Macs.
    static let isPortableMac: Bool = {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return false }
        return list.contains { source in
            let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            return description?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
    }()

    static func symbol(transport: UInt32, name: String) -> String {
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return name.localizedCaseInsensitiveContains("airpods") ? "airpods" : "headphones"
        case kAudioDeviceTransportTypeBuiltIn:
            return isPortableMac ? "laptopcomputer" : "desktopcomputer"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return "display"
        case kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeAirPlay,
             kAudioDeviceTransportTypeThunderbolt, kAudioDeviceTransportTypeFireWire:
            return "hifispeaker"
        default:
            return "speaker.wave.2"
        }
    }
}

/// Lists the connected output devices and keeps the list current.
/// Aggregate and private devices (including Knobb's own tap devices) are left out.
@Observable
final class OutputDeviceMonitor {
    private(set) var devices: [OutputDevice] = []

    /// Called after the device list or the default output changed.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private var listener: AudioObjectPropertyListenerBlock?
    /// What was last reported. Object IDs are included because a device that was unplugged and came back
    /// quickly has the same UID but is a new object.
    private struct Snapshot: Equatable {
        var deviceIDs: [AudioObjectID] = []
        var defaultOutput: AudioObjectID?
    }
    @ObservationIgnored private var lastSnapshot = Snapshot()
    private static let selectors = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice]

    init() {
        let found = Self.readDevices()
        devices = found.map(\.device)
        lastSnapshot = Snapshot(deviceIDs: found.map(\.id), defaultOutput: AudioHelper.defaultOutputDevice())
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
        listener = block
        for selector in Self.selectors {
            AudioHelper.addListener(AudioObjectID(kAudioObjectSystemObject), selector: selector, block: block)
        }
    }

    deinit {
        guard let listener else { return }
        for selector in Self.selectors {
            AudioHelper.removeListener(AudioObjectID(kAudioObjectSystemObject), selector: selector, block: listener)
        }
    }

    private func refresh() {
        let found = Self.readDevices()
        let fresh = found.map(\.device)
        let snapshot = Snapshot(deviceIDs: found.map(\.id), defaultOutput: AudioHelper.defaultOutputDevice())
        // Knobb's own tap devices also set off the listener. They aren't in the list, so nothing changed.
        guard fresh != devices || snapshot != lastSnapshot else { return }
        lastSnapshot = snapshot
        if fresh != devices { devices = fresh }
        onChange?()
    }

    // MARK: Reading

    private static func readDevices() -> [(id: AudioObjectID, device: OutputDevice)] {
        var addr = AudioHelper.address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioHelper.check(AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size), "Device list size")
        else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioHelper.check(AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids), "Device list read")
        else { return [] }

        return ids.compactMap { id in
            guard hasOutputStreams(id),
                  let transport = transportType(id),
                  transport != kAudioDeviceTransportTypeAggregate,
                  transport != kAudioDeviceTransportTypeAutoAggregate,
                  let uid = AudioHelper.deviceUID(id),
                  !uid.hasPrefix("com.knobb."),
                  let name = deviceName(id) else { return nil }
            return (id, OutputDevice(uid: uid, name: name, transport: transport))
        }
    }

    private static func hasOutputStreams(_ device: AudioObjectID) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                              mScope: kAudioDevicePropertyScopeOutput,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr && size > 0
    }

    private static func transportType(_ device: AudioObjectID) -> UInt32? {
        var addr = AudioHelper.address(kAudioDevicePropertyTransportType)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func deviceName(_ device: AudioObjectID) -> String? {
        var addr = AudioHelper.address(kAudioObjectPropertyName)
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(device, &addr, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return nil }
        return value as String
    }
}

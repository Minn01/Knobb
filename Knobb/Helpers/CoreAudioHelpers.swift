import CoreAudio
import Darwin
import os

/// Small Core Audio wrappers that return Swift values and log `OSStatus` errors instead of crashing.
nonisolated enum AudioHelper {
    static let log = Logger(subsystem: "com.knobb.Knobb", category: "coreaudio")

    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    /// Every audio process object the system knows about.
    static func processObjectIDs() -> [AudioObjectID] {
        var addr = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size)
        guard status == noErr else {
            log.error("Process list size failed: \(status)")
            return []
        }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids)
        guard status == noErr else {
            log.error("Process list read failed: \(status)")
            return []
        }
        // The list may have shrunk between the two calls; keep only what was actually returned.
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func pid(of object: AudioObjectID) -> pid_t? {
        var addr = address(kAudioProcessPropertyPID)
        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        let status = AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value)
        guard status == noErr else {
            log.error("PID read failed for \(object): \(status)")
            return nil
        }
        return value
    }

    static func bundleID(of object: AudioObjectID) -> String? {
        var addr = address(kAudioProcessPropertyBundleID)
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return nil }
        let string = value as String
        return string.isEmpty ? nil : string
    }

    static func isRunningOutput(_ object: AudioObjectID) -> Bool {
        var addr = address(kAudioProcessPropertyIsRunningOutput)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value)
        guard status == noErr else {
            log.error("IsRunningOutput read failed for \(object): \(status)")
            return false
        }
        return value != 0
    }

    /// True while the process has an input (microphone) stream running. A call app does.
    static func isRunningInput(_ object: AudioObjectID) -> Bool {
        var addr = address(kAudioProcessPropertyIsRunningInput)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value)
        guard status == noErr else {
            log.error("IsRunningInput read failed for \(object): \(status)")
            return false
        }
        return value != 0
    }

    /// The Core Audio process object for a PID. Nil (no error logged) if there is none yet, which is
    /// normal for Knobb itself until it has started audio.
    static func processObject(for pid: pid_t) -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var input = pid
        var value = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                                UInt32(MemoryLayout<pid_t>.size), &input, &size, &value)
        guard status == noErr, value != kAudioObjectUnknown else { return nil }
        return value
    }

    // MARK: Listeners

    /// Selector for the process list on the system object.
    static let processListSelector = kAudioHardwarePropertyProcessObjectList
    static let isRunningOutputSelector = kAudioProcessPropertyIsRunningOutput

    /// Calls `block` on the main queue when the property changes. Keep the block to remove it later.
    @discardableResult
    static func addListener(_ object: AudioObjectID,
                            selector: AudioObjectPropertySelector,
                            block: @escaping AudioObjectPropertyListenerBlock) -> Bool {
        var addr = address(selector)
        let status = AudioObjectAddPropertyListenerBlock(object, &addr, DispatchQueue.main, block)
        if status != noErr { log.error("Add listener failed for \(object): \(status)") }
        return status == noErr
    }

    /// The block must be the same one passed to `addListener`. Failure is expected if the object is already gone.
    static func removeListener(_ object: AudioObjectID,
                               selector: AudioObjectPropertySelector,
                               block: @escaping AudioObjectPropertyListenerBlock) {
        var addr = address(selector)
        let status = AudioObjectRemovePropertyListenerBlock(object, &addr, DispatchQueue.main, block)
        if status != noErr { log.debug("Remove listener failed for \(object): \(status)") }
    }

    // MARK: Processes

    /// Parent process ID, or nil if the process is gone.
    static func parentPID(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
}

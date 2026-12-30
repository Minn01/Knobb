import CoreAudio
import Foundation
import os

/// Running totals from a meter's IOProc. Same rules as `TapState`: plain numbers, written only by the
/// callback, read (and diffed) by the main thread.
nonisolated struct OutputMeterState {
    var sumSquares: Double = 0
    var frames: UInt64 = 0
}

/// Listens to Knobb's own audio on one output device *after* macOS has lowered it for a call.
/// Unmuted and private, and read by an aggregate that holds only the tap, so nothing is played back.
nonisolated final class OwnOutputMeter {
    let deviceUID: String

    private let state = UnsafeMutablePointer<OutputMeterState>.allocate(capacity: 1)
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?

    /// Fails (and leaves nothing behind) if any step fails.
    init?(ownProcess: AudioObjectID, deviceUID: String) {
        self.deviceUID = deviceUID
        state.initialize(to: OutputMeterState())

        let description = CATapDescription(processes: [ownProcess], deviceUID: deviceUID, stream: 0)
        description.name = "Knobb – call level meter"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        guard AudioHelper.check(AudioHardwareCreateProcessTap(description, &tapID), "Create meter tap") else {
            return nil
        }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Knobb – call level meter",
            kAudioAggregateDeviceUIDKey: "com.knobb.meter.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ]]
        ]
        guard AudioHelper.check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID),
                                "Create meter aggregate"),
              AudioHelper.check(AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, nil,
                                                                   Self.makeIOBlock(state: state)),
                                "Create meter IOProc"),
              AudioHelper.check(AudioDeviceStart(aggregateID, ioProcID), "Start meter") else {
            stop()
            return nil
        }
    }

    deinit {
        stop()
        state.deallocate()
    }

    /// Energy (sum of squared samples, all channels) and frames received so far. Both only grow.
    var totals: (sumSquares: Double, frames: UInt64) {
        (state.pointee.sumSquares, state.pointee.frames)
    }

    /// Safe to call more than once, and after a partly failed init.
    func stop() {
        if let proc = ioProcID, aggregateID != kAudioObjectUnknown {
            AudioHelper.check(AudioDeviceStop(aggregateID, proc), "Stop meter")
            AudioHelper.check(AudioDeviceDestroyIOProcID(aggregateID, proc), "Destroy meter IOProc")
        }
        ioProcID = nil
        if aggregateID != kAudioObjectUnknown {
            AudioHelper.check(AudioHardwareDestroyAggregateDevice(aggregateID), "Destroy meter aggregate")
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHelper.check(AudioHardwareDestroyProcessTap(tapID), "Destroy meter tap")
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    /// Runs on the audio thread. No allocation, locks, logging or main-actor access in here.
    private static func makeIOBlock(state: UnsafeMutablePointer<OutputMeterState>) -> AudioDeviceIOBlock {
        { _, input, _, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            var sum: Float = 0
            var frames = 0
            for buffer in list {
                guard let data = buffer.mData else { continue }
                let samples = Int(buffer.mDataByteSize) / 4
                let base = data.assumingMemoryBound(to: Float.self)
                for i in 0..<samples { sum += base[i] * base[i] }
                frames = max(frames, samples / max(Int(buffer.mNumberChannels), 1))
            }
            state.pointee.sumSquares += Double(sum)
            state.pointee.frames += UInt64(frames)
        }
    }
}

/// Measures how much macOS is lowering ("ducking") Knobb's audio during a call, per output device.
///
/// It compares what Knobb's taps wrote with what arrived after macOS applied the duck (`OwnOutputMeter`).
/// With no call the two still differ by a constant amount (about 8 dB on the Mac it was tested on,
/// cause unknown), learned per device as the offset. During a call, anything beyond the offset is the duck.
/// A boost raises both sides equally, so it can never feed back into the reading.
final class DuckMonitor {
    static let interval: TimeInterval = 0.1

    /// Windows compared at once: 5 × 100 ms, long enough that the tap's small delay doesn't matter.
    private static let windowCount = 5
    /// About -50 dBFS. Quieter audio isn't measured; the boost holds.
    private static let minSentPower = 1e-5
    /// About -100 dBFS. Silence from the meter is a dropout (seen at the start and end of every duck).
    private static let silentPower = 1e-10
    /// The boost rises at most this fast, and drops at once.
    private static let riseDBPerSecond = 10.0
    /// The latest window must be this far below the boost to count as the duck easing.
    private static let releaseMarginDB = 3.0
    /// Recent windows must agree within this much before the boost goes up.
    private static let stableSpreadDB = 6.0
    /// After a call starts, macOS fades, drops out and overshoots for about half a second. Wait this long.
    private static let settleSeconds = 1.0
    /// After a call ends, macOS takes a moment to raise the audio again. No offset is learned until then.
    private static let learnDelay: TimeInterval = 3
    private static let maxDuckDB = 40.0
    /// A measured offset outside this range is treated as a bad reading.
    private static let offsetRange = -6.0...20.0
    private static let micCheckInterval: TimeInterval = 1
    private static let retryInterval: TimeInterval = 5
    private static let offsetsKey = "duckOffsets"
    private static let log = Logger(subsystem: "com.knobb.Knobb", category: "duck")

    private struct Window {
        var sent: Double
        var arrived: Double
        var isValid: Bool { sent > DuckMonitor.minSentPower && arrived > DuckMonitor.silentPower }
        var ratioDB: Double { DuckMonitor.db(sent / arrived) }
    }

    private final class Device {
        let meter: OwnOutputMeter
        var lastArrived: (sumSquares: Double, frames: UInt64)
        var windows: [Window] = []
        /// Offset readings since the last microphone check. Only used once the next check confirms there
        /// was no call, because a call can be up to a second old before it's noticed.
        var pendingOffsets: [Double] = []
        /// The duck being made up for right now.
        var boostDB = 0.0
        /// False until a settled reading arrives in this call.
        var hasReading = false

        init(meter: OwnOutputMeter) {
            self.meter = meter
            lastArrived = meter.totals
        }
    }

    private var devices: [String: Device] = [:]
    private var lastSent: [ObjectIdentifier: (sumSquares: Double, frames: UInt64)] = [:]
    private var failedAt: [String: Date] = [:]
    private var ownProcess: AudioObjectID?
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    /// Offset in dB per device UID. Saved, because a call app often only starts playing once the call
    /// (and the duck) has begun, so there is no clean reading to learn from in that session.
    private var offsets: [String: Double]
    private var savedOffsets: [String: Double]

    /// Some process (not Knobb) has the microphone open. macOS only ducks during voice processing,
    /// which needs the microphone, so without this nothing is ducked.
    private var micInUse = false
    private var micInUseSince: Date?
    private var micIdleSince: Date?
    private var scannedMicInUse = false
    private var lastMicCheck = Date.distantPast

    init() {
        offsets = UserDefaults.standard.dictionary(forKey: Self.offsetsKey) as? [String: Double] ?? [:]
        savedOffsets = offsets
    }

    deinit {
        for device in devices.values { device.meter.stop() }
    }

    /// The duck in dB to make up for on this device. 0 when there is no call. Nil when there is a call
    /// but no trustworthy reading (no meter, no known offset, or still settling): use the fallback.
    func duckDB(forDevice uid: String) -> Double? {
        guard micInUse else { return 0 }
        guard let device = devices[uid], device.hasReading, offsets[uid] != nil else { return nil }
        return device.boostDB
    }

    /// Call every `interval` with all current taps.
    func update(taps: [AppTap], anyAppOnCall: Bool) {
        let now = Date()
        let byDevice = Dictionary(grouping: taps, by: \.outputUID)

        // Meters follow the devices that taps play to.
        for uid in Array(devices.keys) where byDevice[uid] == nil {
            devices.removeValue(forKey: uid)?.meter.stop()
        }
        guard !byDevice.isEmpty else {
            lastSent = [:]
            if micInUse { micIdleSince = Date() }
            micInUse = false
            micInUseSince = nil
            saveOffsetsIfNeeded()
            return
        }
        for uid in byDevice.keys where devices[uid] == nil { startMeter(for: uid, now: now) }
        updateMicInUse(now: now, anyAppOnCall: anyAppOnCall)

        var seen = Set<ObjectIdentifier>()
        for (uid, deviceTaps) in byDevice {
            // Sent power: the power sum over every tap on the device, a fair estimate for unrelated audio.
            var sent = 0.0
            var complete = true
            for tap in deviceTaps {
                let id = ObjectIdentifier(tap)
                seen.insert(id)
                let totals = tap.sentTotals
                if let last = lastSent[id] {
                    if totals.frames > last.frames {
                        sent += (totals.sumSquares - last.sumSquares) / Double(totals.frames - last.frames)
                    }
                } else {
                    complete = false // A new tap: no baseline yet, so this window would under-count.
                }
                lastSent[id] = totals
            }
            guard let device = devices[uid] else { continue }
            let totals = device.meter.totals
            let last = device.lastArrived
            let arrived = totals.frames > last.frames
                ? (totals.sumSquares - last.sumSquares) / Double(totals.frames - last.frames) : 0
            device.lastArrived = totals

            device.windows.append(Window(sent: complete ? sent : 0, arrived: arrived))
            if device.windows.count > Self.windowCount { device.windows.removeFirst() }
            process(device, uid: uid, now: now)
        }
        lastSent = lastSent.filter { seen.contains($0.key) }
        saveOffsetsIfNeeded()
    }

    func stopAll() {
        for device in devices.values { device.meter.stop() }
        devices = [:]
        lastSent = [:]
        saveOffsetsIfNeeded()
    }

    // MARK: Measuring

    private func process(_ device: Device, uid: String, now: Date) {
        let windows = device.windows
        guard let latest = windows.last else { return }
        let isFull = windows.count == Self.windowCount && windows.allSatisfy(\.isValid)
        // sent ÷ arrived in dB: over the whole half second, and over the latest window alone.
        let longDB = isFull
            ? Self.db(windows.reduce(0) { $0 + $1.sent } / windows.reduce(0) { $0 + $1.arrived }) : nil
        let shortDB = latest.isValid ? latest.ratioDB : nil

        guard micInUse else {
            // No call, so nothing is ducked: the whole difference is the device's constant offset.
            device.boostDB = 0
            device.hasReading = false
            let isClear = micIdleSince.map { now.timeIntervalSince($0) >= Self.learnDelay } ?? true
            if isClear, let longDB, Self.offsetRange.contains(longDB) { device.pendingOffsets.append(longDB) }
            return
        }
        guard let offset = offsets[uid] else { return }
        let toDuck = { (ratio: Double) in min(max(0, ratio - offset), Self.maxDuckDB) }

        // The duck eased (call ended, or macOS let go between phrases): drop at once, so it isn't too loud.
        if device.hasReading, let shortDB, toDuck(shortDB) < device.boostDB - Self.releaseMarginDB {
            device.boostDB = toDuck(shortDB)
            return
        }

        let isSettled = micInUseSince.map { now.timeIntervalSince($0) >= Self.settleSeconds } ?? false
        let recent = windows.suffix(3).map(\.ratioDB)
        let isStable = (recent.max() ?? 0) - (recent.min() ?? 0) <= Self.stableSpreadDB
        guard isSettled, let longDB else { return }
        let duck = toDuck(longDB)

        if !device.hasReading {
            // First settled reading in this call: trust it straight away (the fallback covered the wait).
            guard isStable else { return }
            device.boostDB = duck
            device.hasReading = true
            Self.log.debug("Call duck on \(uid, privacy: .public): \(duck, format: .fixed(precision: 1)) dB")
        } else if duck < device.boostDB {
            device.boostDB = duck
        } else if isStable {
            device.boostDB = min(duck, device.boostDB + Self.riseDBPerSecond * Self.interval)
        }
    }

    private func updateMicInUse(now: Date, anyAppOnCall: Bool) {
        if now.timeIntervalSince(lastMicCheck) >= Self.micCheckInterval {
            lastMicCheck = now
            scannedMicInUse = AudioHelper.processObjectIDs().contains { object in
                AudioHelper.isRunningInput(object) && AudioHelper.pid(of: object) != ownPID
            }
            if !scannedMicInUse, !anyAppOnCall { learnPendingOffsets() }
        }
        // An app Knobb already knows is on a call counts at once, without waiting for the next scan.
        let inUse = scannedMicInUse || anyAppOnCall
        if inUse != micInUse {
            micInUse = inUse
            micInUseSince = inUse ? now : nil
            micIdleSince = inUse ? nil : now
            for device in devices.values {
                // Readings from before the change would mix ducked and normal audio.
                device.windows = []
                device.pendingOffsets = []
                device.hasReading = false
                device.boostDB = 0
            }
        }
    }

    private func learnPendingOffsets() {
        for (uid, device) in devices {
            for reading in device.pendingOffsets {
                offsets[uid] = offsets[uid].map { $0 + (reading - $0) * 0.1 } ?? reading
            }
            device.pendingOffsets = []
        }
    }

    private func startMeter(for uid: String, now: Date) {
        if let failed = failedAt[uid], now.timeIntervalSince(failed) < Self.retryInterval { return }
        // Knobb's own process object only exists once it has started audio, which it has if it has taps.
        if ownProcess == nil { ownProcess = AudioHelper.processObject(for: ownPID) }
        guard let ownProcess, let meter = OwnOutputMeter(ownProcess: ownProcess, deviceUID: uid) else {
            failedAt[uid] = now
            return
        }
        failedAt[uid] = nil
        devices[uid] = Device(meter: meter)
    }

    private func saveOffsetsIfNeeded() {
        let changed = offsets.contains { uid, value in
            savedOffsets[uid].map { abs($0 - value) >= 0.25 } ?? true
        }
        guard changed else { return }
        UserDefaults.standard.set(offsets, forKey: Self.offsetsKey)
        savedOffsets = offsets
    }

    private static func db(_ powerRatio: Double) -> Double { 10 * log10(max(powerRatio, 1e-12)) }
}

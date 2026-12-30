import CoreAudio
import os
import Foundation

/// Values shared with the real-time IOProc. Plain numbers only: the callback must not allocate,
/// lock, log or touch anything main-actor. The main thread writes `targetGain`; the callback reads it.
nonisolated struct TapState {
    var targetGain: Float
    var currentGain: Float
    var tapChannels: Int32 = 2
    var tapInterleaved: UInt32 = 1
    /// Peak limiter gain, 1 = not limiting. Only the callback touches it.
    var limiterGain: Float = 1
    /// Per-sample step back toward 1 after limiting (set from the sample rate).
    var limiterRelease: Float = 0.0001
    /// Running totals of what was written (after gain and limiting), for measuring the call duck.
    /// Only ever grow; the main thread reads them and diffs against its last reading.
    var sentSumSquares: Double = 0
    var sentFrames: UInt64 = 0
}

/// One process tap for one app: tap (mutes the original) -> private aggregate device -> IOProc that
/// copies the tap's audio to an output device, multiplied by a gain.
nonisolated final class AppTap {
    let appID: String
    /// UID of the device this tap plays to.
    let outputUID: String
    let processObjectIDs: [AudioObjectID]

    private let state = UnsafeMutablePointer<TapState>.allocate(capacity: 1)
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    /// Silences the app while this tap is suspended. The main tap only mutes while it is being read.
    private var holdTapID = AudioObjectID(kAudioObjectUnknown)
    /// True while the app is paused: it stays silenced, but no audio device is kept running (which would
    /// stop the Mac from sleeping).
    var isSuspended: Bool { holdTapID != kAudioObjectUnknown }

    /// Fails (and leaves nothing behind) if any step fails, so an app is never left muted without a tap.
    init?(appID: String, name: String, processObjectIDs: [AudioObjectID], gain: Float, outputUID: String) {
        self.appID = appID
        self.outputUID = outputUID
        self.processObjectIDs = processObjectIDs
        // Start from 100% so the first buffers ramp smoothly to the target.
        state.initialize(to: TapState(targetGain: gain, currentGain: 1))

        let description = CATapDescription(stereoMixdownOfProcesses: processObjectIDs)
        description.name = "Knobb – \(name)"
        description.muteBehavior = .mutedWhenTapped
        description.isPrivate = true
        guard AudioHelper.check(AudioHardwareCreateProcessTap(description, &tapID), "Create process tap") else {
            return nil
        }

        // The IOProc only handles 32-bit float. Anything else: give up rather than play noise.
        guard let format = AudioHelper.tapFormat(tapID),
              format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32, format.mChannelsPerFrame > 0 else {
            AudioHelper.log.error("Unsupported tap format for \(appID)")
            stop()
            return nil
        }
        state.pointee.tapChannels = Int32(format.mChannelsPerFrame)
        state.pointee.tapInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0 ? 1 : 0
        let sampleRate = format.mSampleRate > 0 ? format.mSampleRate : 48_000
        state.pointee.limiterRelease = Float(1 - exp(-1 / (Self.limiterReleaseSeconds * sampleRate)))

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Knobb – \(name)",
            kAudioAggregateDeviceUIDKey: "com.knobb.tap.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ]]
        ]
        guard AudioHelper.check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID),
                                "Create aggregate device"),
              AudioHelper.check(AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, nil,
                                                                   Self.makeIOBlock(state: state)),
                                "Create IOProc") else {
            stop()
            return nil
        }
        AudioHelper.disableNonTapInputs(of: aggregateID, ioProc: ioProcID,
                                        tapStreams: state.pointee.tapInterleaved != 0 ? 1 : Int(state.pointee.tapChannels))
        guard AudioHelper.check(AudioDeviceStart(aggregateID, ioProcID), "Start aggregate device") else {
            stop()
            return nil
        }
    }

    deinit {
        stop()
        state.deallocate()
    }

    /// Smoothly moves to a new gain. 0 is muted.
    func setGain(_ gain: Float) {
        state.pointee.targetGain = gain
    }

    /// Energy (sum of squared samples, all channels) and frames written so far. Both only grow.
    /// Read without a lock: a reading can be one buffer stale, which the duck monitor smooths out.
    var sentTotals: (sumSquares: Double, frames: UInt64) {
        (state.pointee.sentSumSquares, state.pointee.sentFrames)
    }

    /// For an app that paused: keeps it silenced without playing anything, so it can't come back at full
    /// volume before Knobb notices. Returns false (and changes nothing) if that isn't possible.
    func suspend() -> Bool {
        guard !isSuspended else { return true }
        // Silence the app with a second tap first, then stop reading the main one. The other way round
        // would let the app through.
        let description = CATapDescription(stereoMixdownOfProcesses: processObjectIDs)
        description.name = "Knobb – paused"
        description.muteBehavior = .muted
        description.isPrivate = true
        guard AudioHelper.check(AudioHardwareCreateProcessTap(description, &holdTapID), "Create hold tap") else {
            holdTapID = AudioObjectID(kAudioObjectUnknown)
            return false
        }
        guard AudioHelper.check(AudioDeviceStop(aggregateID, ioProcID), "Suspend aggregate device") else {
            releaseHold()
            return false
        }
        return true
    }

    /// Starts playing again after `suspend`. If it returns false the tap is still silent and must be replaced.
    func resume() -> Bool {
        guard isSuspended else { return true }
        guard AudioHelper.check(AudioDeviceStart(aggregateID, ioProcID), "Resume aggregate device") else {
            return false
        }
        releaseHold()
        return true
    }

    private func releaseHold() {
        guard holdTapID != kAudioObjectUnknown else { return }
        AudioHelper.check(AudioHardwareDestroyProcessTap(holdTapID), "Destroy hold tap")
        holdTapID = AudioObjectID(kAudioObjectUnknown)
    }

    /// Safe to call more than once, and after a partly failed init.
    func stop() {
        if let proc = ioProcID, aggregateID != kAudioObjectUnknown {
            AudioHelper.check(AudioDeviceStop(aggregateID, proc), "Stop aggregate device")
            AudioHelper.check(AudioDeviceDestroyIOProcID(aggregateID, proc), "Destroy IOProc")
        }
        ioProcID = nil
        if aggregateID != kAudioObjectUnknown {
            AudioHelper.check(AudioHardwareDestroyAggregateDevice(aggregateID), "Destroy aggregate device")
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHelper.check(AudioHardwareDestroyProcessTap(tapID), "Destroy process tap")
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        releaseHold()
    }

    // MARK: Real-time rendering

    private static func makeIOBlock(state: UnsafeMutablePointer<TapState>) -> AudioDeviceIOBlock {
        { _, input, _, output, _ in render(state: state, input: input, output: output) }
    }

    /// Runs on the audio thread. No allocation, locks, logging or main-actor access in here.
    private static func render(state: UnsafeMutablePointer<TapState>,
                               input: UnsafePointer<AudioBufferList>,
                               output: UnsafeMutablePointer<AudioBufferList>) {
        let outList = UnsafeMutableAudioBufferListPointer(output)
        let inList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))

        // Silence first, so any path that returns early leaves silence rather than stale data.
        for i in 0..<outList.count {
            if let data = outList[i].mData { memset(data, 0, Int(outList[i].mDataByteSize)) }
        }

        let tapChannels = Int(state.pointee.tapChannels)
        let inInterleaved = state.pointee.tapInterleaved != 0
        // The tap's buffers come last in the aggregate's input list (after any sub-device inputs).
        let inBuffers = inInterleaved ? 1 : tapChannels
        let inStart = inList.count - inBuffers
        guard outList.count > 0, inStart >= 0, tapChannels > 0 else { return }

        let outInterleaved = outList.count == 1 || outList[0].mNumberChannels > 1
        let outChannels = outInterleaved ? Int(outList[0].mNumberChannels) : outList.count
        guard outChannels > 0 else { return }

        let inFrames = inInterleaved
            ? Int(inList[inStart].mDataByteSize) / (4 * tapChannels)
            : Int(inList[inStart].mDataByteSize) / 4
        let outFrames = outInterleaved
            ? Int(outList[0].mDataByteSize) / (4 * outChannels)
            : Int(outList[0].mDataByteSize) / 4
        let frames = min(inFrames, outFrames)
        guard frames > 0 else { return }

        let startGain = state.pointee.currentGain
        let targetGain = state.pointee.targetGain
        let step = (targetGain - startGain) / Float(frames)
        let release = state.pointee.limiterRelease
        var limiter = state.pointee.limiterGain
        var sumSquares: Float = 0
        var gain = startGain

        // Stereo out: channel 0 and 1 get left and right. A mono tap feeds both. Extra output channels stay silent.
        // Mono out: average every tap channel into the single output channel instead of dropping the right one.
        if outChannels == 1 && tapChannels > 1 {
            guard let outData = outList[0].mData else { return }
            let outBase = outData.assumingMemoryBound(to: Float.self)
            let scale = 1 / Float(tapChannels)
            for f in 0..<frames {
                var sum: Float = 0
                for ch in 0..<tapChannels {
                    guard let inData = inList[inInterleaved ? inStart : inStart + ch].mData else { continue }
                    let inBase = inData.assumingMemoryBound(to: Float.self)
                    sum += inInterleaved ? inBase[f * tapChannels + ch] : inBase[f]
                }
                let x = sum * scale * gain
                limiter = nextLimiterGain(limiter, peak: abs(x), release: release)
                let y = softClip(x * limiter)
                outBase[f] = y
                sumSquares += y * y
                gain += step
            }
        } else {
            let mapped = min(outChannels, max(tapChannels, 2))
            let inStride = inInterleaved ? tapChannels : 1
            let outStride = outInterleaved ? outChannels : 1
            for f in 0..<frames {
                // First pass: the frame's peak across channels, so every channel is limited by the same amount
                // and the stereo image doesn't shift.
                var peak: Float = 0
                for c in 0..<mapped {
                    let src = tapChannels == 1 ? 0 : min(c, tapChannels - 1)
                    guard let inData = inList[inInterleaved ? inStart : inStart + src].mData else { continue }
                    let x = inData.assumingMemoryBound(to: Float.self)[(inInterleaved ? src : 0) + f * inStride]
                    peak = max(peak, abs(x * gain))
                }
                limiter = nextLimiterGain(limiter, peak: peak, release: release)
                let frameGain = gain * limiter
                for c in 0..<mapped {
                    let src = tapChannels == 1 ? 0 : min(c, tapChannels - 1)
                    guard let inData = inList[inInterleaved ? inStart : inStart + src].mData,
                          let outData = outList[outInterleaved ? 0 : c].mData else { continue }
                    let x = inData.assumingMemoryBound(to: Float.self)[(inInterleaved ? src : 0) + f * inStride]
                    let y = softClip(x * frameGain)
                    outData.assumingMemoryBound(to: Float.self)[(outInterleaved ? c : 0) + f * outStride] = y
                    sumSquares += y * y
                }
                gain += step
            }
        }
        state.pointee.currentGain = targetGain
        state.pointee.limiterGain = limiter
        state.pointee.sentSumSquares += Double(sumSquares)
        state.pointee.sentFrames += UInt64(frames)
    }

    /// Limits peaks to just under full scale. Clamps down at once on a peak that would be too loud, then
    /// recovers over `limiterReleaseSeconds`. Lowering the whole signal briefly keeps loud boosted audio
    /// clean, where clipping each sample would distort it.
    private static let limiterThreshold: Float = 0.89 // about -1 dBFS
    private static let limiterReleaseSeconds = 0.15

    @inline(__always)
    private static func nextLimiterGain(_ current: Float, peak: Float, release: Float) -> Float {
        let wanted = peak > limiterThreshold ? limiterThreshold / peak : 1
        return wanted < current ? wanted : current + (wanted - current) * release
    }

    /// Safety net after the limiter: leaves samples up to 0.9 alone and bends louder ones smoothly toward 1.0.
    @inline(__always)
    private static func softClip(_ x: Float) -> Float {
        let a = abs(x)
        if a <= 0.9 { return x }
        let y = 0.9 + 0.1 * tanhf((a - 0.9) / 0.1)
        return x < 0 ? -y : y
    }
}

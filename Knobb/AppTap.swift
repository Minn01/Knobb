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
                                "Create IOProc"),
              AudioHelper.check(AudioDeviceStart(aggregateID, ioProcID), "Start aggregate device") else {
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

        // Stereo out: channel 0 and 1 get left and right. A mono tap feeds both. Extra output channels stay silent.
        // Mono out: average every tap channel into the single output channel instead of dropping the right one.
        if outChannels == 1 && tapChannels > 1 {
            guard let outData = outList[0].mData else { return }
            let outBase = outData.assumingMemoryBound(to: Float.self)
            let scale = 1 / Float(tapChannels)
            var gain = startGain
            for f in 0..<frames {
                var sum: Float = 0
                for ch in 0..<tapChannels {
                    guard let inData = inList[inInterleaved ? inStart : inStart + ch].mData else { continue }
                    let inBase = inData.assumingMemoryBound(to: Float.self)
                    sum += inInterleaved ? inBase[f * tapChannels + ch] : inBase[f]
                }
                outBase[f] = softClip(sum * scale * gain)
                gain += step
            }
            state.pointee.currentGain = targetGain
            return
        }

        let mapped = min(outChannels, max(tapChannels, 2))
        for c in 0..<mapped {
            let src = tapChannels == 1 ? 0 : min(c, tapChannels - 1)
            guard let inData = inList[inInterleaved ? inStart : inStart + src].mData,
                  let outData = outList[outInterleaved ? 0 : c].mData else { continue }
            let inBase = inData.assumingMemoryBound(to: Float.self)
            let outBase = outData.assumingMemoryBound(to: Float.self)
            let inOffset = inInterleaved ? src : 0
            let inStride = inInterleaved ? tapChannels : 1
            let outOffset = outInterleaved ? c : 0
            let outStride = outInterleaved ? outChannels : 1

            var gain = startGain
            for f in 0..<frames {
                let x = inBase[inOffset + f * inStride]
                outBase[outOffset + f * outStride] = softClip(x * gain)
                gain += step
            }
        }
        state.pointee.currentGain = targetGain
    }

    /// Leaves samples up to 0.9 alone and bends louder ones smoothly toward 1.0, so boost never exceeds full scale.
    @inline(__always)
    private static func softClip(_ x: Float) -> Float {
        let a = abs(x)
        if a <= 0.9 { return x }
        let y = 0.9 + 0.1 * tanhf((a - 0.9) / 0.1)
        return x < 0 ? -y : y
    }
}

import AVFoundation
import AppKit
import CoreAudio
import Observation
import os

enum AudioAccessStatus {
    /// Knobb hasn't asked macOS yet. No test runs, so no prompt appears.
    case notAsked
    case checking
    case works
    case notWorking
}

/// Knows whether macOS lets Knobb receive other apps' audio, by testing it: Knobb plays a very quiet tone
/// from its own process and taps its own process. If the tap hears the tone, access works. Silence from
/// apps is never treated as a denial.
@Observable
final class AudioAccessChecker {
    private(set) var status: AudioAccessStatus
    /// The last finished result, so the banner stays up while "Test again" is running.
    private(set) var lastResult: AudioAccessStatus?
    private(set) var hasRequestedAudioAccess: Bool {
        didSet { UserDefaults.standard.set(hasRequestedAudioAccess, forKey: "hasRequestedAudioAccess") }
    }

    /// True when the "can't adjust audio" banner should show.
    var showsProblem: Bool { status == .notWorking || (status == .checking && lastResult == .notWorking) }

    /// Called whenever `status` changes.
    @ObservationIgnored var onStatusChange: (() -> Void)?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var activeObserver: NSObjectProtocol?
    /// After the very first request, a failed test is retried a few times: the macOS prompt may still
    /// have been open (or answered late) when the first test ran.
    @ObservationIgnored private var retriesLeft = 0
    /// When access last tested fine. Quiet re-tests on app activation are skipped for a while after that.
    @ObservationIgnored private var lastSuccess: Date?
    private static let retestInterval: TimeInterval = 60
    /// Extra tries when the launch test or a re-check fails: right after login or while the output device
    /// is changing, one failure says nothing about access.
    private static let quietRetries = 4
    /// Whether the test now running was started by the user / first request (as opposed to a quiet re-check).
    @ObservationIgnored private var runIsExplicit = false
    @ObservationIgnored private static let log = Logger(subsystem: "com.knobb.Knobb", category: "access")

    init() {
        let requested = UserDefaults.standard.bool(forKey: "hasRequestedAudioAccess")
        hasRequestedAudioAccess = requested
        // Until the launch test finishes, nothing creates taps.
        status = requested ? .checking : .notAsked
    }

    deinit {
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
    }

    /// Runs the launch test and re-tests whenever the app becomes active (e.g. back from System Settings).
    /// Does nothing until access has been requested once.
    func start() {
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.hasRequestedAudioAccess else { return }
                // Don't re-run the whole test on every activation while access is known to work.
                if self.status == .works, let last = self.lastSuccess,
                   Date().timeIntervalSince(last) < Self.retestInterval { return }
                self.run(explicit: false)
            }
        }
        if hasRequestedAudioAccess {
            retriesLeft = Self.quietRetries
            run(explicit: false)
        }
    }

    /// The output device changed. If the last test failed, that may have been the reason: try again.
    func outputChanged() {
        guard status == .notWorking else { return }
        run(explicit: false)
    }

    /// The first time something needs a tap: marks access as requested and runs the test.
    /// Creating the test tap is what makes macOS show its prompt.
    func requestFirstTime() {
        guard status == .notAsked else { return }
        hasRequestedAudioAccess = true
        retriesLeft = 6
        run(explicit: true)
    }

    /// The Test / Test again button.
    func test() {
        if hasRequestedAudioAccess { run(explicit: true) } else { requestFirstTime() }
    }

    // MARK: Running a test

    private func setStatus(_ new: AudioAccessStatus) {
        guard status != new else { return }
        status = new
        onStatusChange?()
    }

    private func run(explicit: Bool) {
        guard task == nil else { return }
        // A quiet re-check while access is known to work doesn't flip the UI to "Checking…".
        runIsExplicit = explicit
        if explicit || status != .works { setStatus(.checking) }
        task = Task { [weak self] in
            let ok = await Self.performTest()
            self?.finish(ok)
        }
    }

    private func finish(_ ok: Bool) {
        task = nil
        if ok {
            lastSuccess = Date()
        } else if !runIsExplicit, status == .works {
            // A quiet re-check failed while access was working (e.g. mid device switch). Don't tear down
            // every tap, which would un-mute apps; look again shortly and only believe a repeated failure.
            Self.log.notice("Quiet access re-check failed; retrying before reporting a problem")
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard let self, self.status == .works else { return }
                self.retriesLeft = Self.quietRetries
                self.run(explicit: true)
            }
            return
        }
        lastResult = ok ? .works : .notWorking
        setStatus(ok ? .works : .notWorking)
        if ok {
            retriesLeft = 0
        } else if retriesLeft > 0 {
            retriesLeft -= 1
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.run(explicit: false)
            }
        }
    }

    /// Plays the tone and listens for it. Tears everything down afterwards, whatever the result.
    private static func performTest() async -> Bool {
        let probe = AccessProbe()
        defer { probe.stop() }

        guard probe.startEngine() else { log.error("Access test: audio engine failed to start"); return false }

        // Knobb's own audio process object appears once its engine is running.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var object: AudioObjectID?
        for _ in 0..<20 {
            object = AudioHelper.processObject(forPID: ownPID)
            if object != nil { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard let object else { log.error("Access test: no audio process object for Knobb itself"); return false }
        guard let device = AudioHelper.defaultOutputDevice(), let uid = AudioHelper.deviceUID(device),
              probe.startTap(of: object, outputUID: uid) else {
            log.error("Access test: tap setup failed")
            return false
        }

        // Tone for 0.3 s, then wait up to 1.5 s in total for the tap to hear it.
        probe.setTone(true)
        let start = Date()
        while Date().timeIntervalSince(start) < 1.5 {
            if probe.sawSignal { return true }
            if Date().timeIntervalSince(start) > 0.3 { probe.setTone(false) }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return probe.sawSignal
    }
}

// MARK: - Probe

nonisolated private struct ProbeState {
    var sawSignal: UInt32 = 0
    var toneOn: UInt32 = 0
    var tapChannels: Int32 = 2
    var tapInterleaved: UInt32 = 1
}

/// One test run: a quiet tone engine, plus an unmuted tap of Knobb's own process feeding a private
/// aggregate device. `stop()` removes everything and is safe to call more than once.
nonisolated private final class AccessProbe {
    private let state = UnsafeMutablePointer<ProbeState>.allocate(capacity: 1)
    private var engine: AVAudioEngine?
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?

    init() { state.initialize(to: ProbeState()) }

    deinit {
        stop()
        state.deallocate()
    }

    var sawSignal: Bool { state.pointee.sawSignal != 0 }

    func setTone(_ on: Bool) { state.pointee.toneOn = on ? 1 : 0 }

    /// Starts an engine that outputs silence until `setTone(true)`, then a 440 Hz tone at amplitude 0.001.
    func startEngine() -> Bool {
        let engine = AVAudioEngine()
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        guard rate > 0, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else {
            return false
        }
        let state = self.state
        var phase: Float = 0
        let step = 2 * Float.pi * 440 / Float(rate)
        let source = AVAudioSourceNode(format: format) { _, _, frames, list in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            let on = state.pointee.toneOn != 0
            for frame in 0..<Int(frames) {
                let value: Float = on ? 0.001 * sinf(phase) : 0
                phase += step
                if phase > 2 * Float.pi { phase -= 2 * Float.pi }
                for buffer in buffers {
                    buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = value
                }
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        do {
            try engine.start()
        } catch {
            AudioHelper.log.error("Access test engine failed: \(error.localizedDescription)")
            return false
        }
        self.engine = engine
        return true
    }

    /// Creating the tap is what triggers the macOS audio-access prompt the first time.
    func startTap(of processObject: AudioObjectID, outputUID: String) -> Bool {
        let description = CATapDescription(stereoMixdownOfProcesses: [processObject])
        description.name = "Knobb access test"
        description.muteBehavior = .unmuted
        description.isPrivate = true
        guard AudioHelper.check(AudioHardwareCreateProcessTap(description, &tapID), "Create test tap") else {
            return false
        }
        guard let format = AudioHelper.tapFormat(tapID),
              format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32, format.mChannelsPerFrame > 0 else {
            stop()
            return false
        }
        state.pointee.tapChannels = Int32(format.mChannelsPerFrame)
        state.pointee.tapInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0 ? 1 : 0

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Knobb access test",
            kAudioAggregateDeviceUIDKey: "com.knobb.accesstest.\(UUID().uuidString)",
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
                                "Create test aggregate"),
              AudioHelper.check(AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, nil,
                                                                   Self.makeIOBlock(state: state)),
                                "Create test IOProc") else {
            stop()
            return false
        }
        AudioHelper.disableNonTapInputs(of: aggregateID, ioProc: ioProcID,
                                        tapStreams: state.pointee.tapInterleaved != 0 ? 1 : Int(state.pointee.tapChannels))
        guard AudioHelper.check(AudioDeviceStart(aggregateID, ioProcID), "Start test aggregate") else {
            stop()
            return false
        }
        return true
    }

    func stop() {
        if let proc = ioProcID, aggregateID != kAudioObjectUnknown {
            AudioHelper.check(AudioDeviceStop(aggregateID, proc), "Stop test aggregate")
            AudioHelper.check(AudioDeviceDestroyIOProcID(aggregateID, proc), "Destroy test IOProc")
        }
        ioProcID = nil
        if aggregateID != kAudioObjectUnknown {
            AudioHelper.check(AudioHardwareDestroyAggregateDevice(aggregateID), "Destroy test aggregate")
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHelper.check(AudioHardwareDestroyProcessTap(tapID), "Destroy test tap")
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        engine?.stop()
        engine = nil
    }

    /// Runs on the audio thread: only looks at the tap's buffers (the last ones) for any non-zero sample.
    private static func makeIOBlock(state: UnsafeMutablePointer<ProbeState>) -> AudioDeviceIOBlock {
        { _, input, _, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            let count = state.pointee.tapInterleaved != 0 ? 1 : Int(state.pointee.tapChannels)
            let start = list.count - count
            guard start >= 0 else { return }
            for index in start..<list.count {
                guard let data = list[index].mData else { continue }
                let samples = data.assumingMemoryBound(to: Float.self)
                for i in 0..<Int(list[index].mDataByteSize) / 4 where abs(samples[i]) > 1e-6 {
                    state.pointee.sawSignal = 1
                    return
                }
            }
        }
    }
}

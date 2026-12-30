import AppKit
import CoreAudio
import Observation
import SwiftUI

/// What happened after Knobb switched the Mac's default microphone.
enum InputSwitchResult: Equatable {
    /// The app is now on the new microphone.
    case switched
    /// The app is still on its old microphone: it has its own setting and ignores the Mac's.
    case appDidNotFollow
    /// Switched, but Knobb can't see which microphone the app uses.
    case unverified
    /// There is no microphone on the output device.
    case noMatchingMic
    case failed
}

/// What the warning window shows. Only names and flags; the actions live on `EchoMonitor`.
struct EchoWarning: Equatable {
    let appID: String
    let appName: String
    let micName: String
    /// True when Knobb couldn't see the app's own microphone and used the Mac's default one instead.
    let micIsGuess: Bool
    let outputName: String
    /// The output device that belongs with the microphone, for "play on ...". Nil if there isn't one.
    let matchingOutputName: String?
    /// The microphone that belongs with the output device, for "use ... as my microphone".
    let matchingInputName: String?
    var inputResult: InputSwitchResult?
}

/// Watches for an app that is on a call (microphone and sound at the same time) while Knobb is changing
/// its sound and the microphone and speaker are different devices. That setup can make the other person
/// hear an echo. It only ever shows a warning window; it never blocks anything. Detection can be wrong,
/// so the wording is "may".
@Observable
final class EchoMonitor {
    private(set) var warning: EchoWarning?

    @ObservationIgnored private unowned let store: AppVolumeStore
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var closeObserver: NSObjectProtocol?
    @ObservationIgnored private var terminateObserver: NSObjectProtocol?

    /// Apps already warned about during the current mismatch. Cleared when the mismatch ends, so the
    /// next call can warn again.
    @ObservationIgnored private var shownThisCall: Set<String> = []
    @ObservationIgnored private var autoSwitched: Set<String> = []

    /// UID of the microphone to put back after Knobb switched the default. Saved, so a crash or quit
    /// can't leave the Mac on the wrong microphone.
    @ObservationIgnored private var restoreInputUID: String? {
        didSet { UserDefaults.standard.set(restoreInputUID, forKey: "echoRestoreInputUID") }
    }
    /// UID of the microphone Knobb switched to. If the Mac is on another one by the time the call ends, the
    /// user (or macOS) picked it since, and it is left alone.
    @ObservationIgnored private var switchedInputUID: String? {
        didSet { UserDefaults.standard.set(switchedInputUID, forKey: "echoSwitchedInputUID") }
    }
    @ObservationIgnored private var switchedForApp: String?
    @ObservationIgnored private var idleSince: Date?
    private let restoreDelay: TimeInterval = 10

    init(store: AppVolumeStore) {
        self.store = store
        restoreInputUID = UserDefaults.standard.string(forKey: "echoRestoreInputUID")
        switchedInputUID = UserDefaults.standard.string(forKey: "echoSwitchedInputUID")

        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Never leave the Mac on a microphone Knobb switched to.
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restoreInputNow() }
        }
    }

    // MARK: Detection

    private struct Mismatch {
        let app: AppAudioItem
        let mic: AudioDeviceInfo
        let micIsGuess: Bool
        let output: AudioDeviceInfo
    }

    /// Knobb is only in the way when it changes the app's sound: a level other than 100%, or a routed output.
    private func isTouched(_ app: AppAudioItem) -> Bool {
        guard !store.muted.contains(app.id), store.level(for: app.id) > 0 else { return false }
        return store.level(for: app.id) != 1 || store.outputs[app.id] != nil
    }

    private func tick() {
        restoreInputIfFinished()

        var mismatches: [Mismatch] = []
        for app in store.playing where app.isUsingMic && isTouched(app) {
            guard let output = outputDevice(for: app), let mic = micDevice(for: app) else { continue }
            if !AudioHelper.sameHardware(mic.device, output) {
                mismatches.append(Mismatch(app: app, mic: mic.device, micIsGuess: mic.isGuess, output: output))
            }
        }

        // A mismatch that ended can warn again next time.
        let ids = Set(mismatches.map(\.app.id))
        shownThisCall.formIntersection(ids)
        autoSwitched.formIntersection(ids)

        // The window closes once its app is fine again, unless it is showing the result of a microphone switch.
        if let current = warning, current.inputResult == nil, !ids.contains(current.appID) { dismiss() }
        guard warning == nil else { return }

        for m in mismatches where !store.echoIgnored.contains(m.app.id) && !shownThisCall.contains(m.app.id) {
            shownThisCall.insert(m.app.id)
            if store.echoAutoSwitchInput, !autoSwitched.contains(m.app.id) {
                autoSwitched.insert(m.app.id)
                autoSwitch(m)
            } else {
                show(m)
            }
            return
        }
    }

    /// The microphone the app is using. macOS may not report it (see `inputDevices(ofProcess:)`), then the
    /// Mac's default microphone is the best guess.
    private func micDevice(for app: AppAudioItem) -> (device: AudioDeviceInfo, isGuess: Bool)? {
        for object in app.processObjectIDs {
            if let id = AudioHelper.inputDevices(ofProcess: object).first, let info = AudioHelper.deviceInfo(id) {
                return (info, false)
            }
        }
        guard let id = AudioHelper.defaultInputDevice(), let info = AudioHelper.deviceInfo(id) else { return nil }
        return (info, true)
    }

    /// Where the app's sound goes: its chosen device if connected, otherwise the Mac's default output.
    private func outputDevice(for app: AppAudioItem) -> AudioDeviceInfo? {
        if let uid = store.outputs[app.id], store.outputMonitor.devices.contains(where: { $0.uid == uid }),
           let info = AudioHelper.deviceInfo(forUID: uid) {
            return info
        }
        return AudioHelper.defaultOutputDevice().flatMap { AudioHelper.deviceInfo($0) }
    }

    // MARK: Showing

    private func show(_ m: Mismatch) {
        warning = EchoWarning(appID: m.app.id, appName: m.app.name, micName: m.mic.name, micIsGuess: m.micIsGuess,
                              outputName: m.output.name,
                              matchingOutputName: AudioHelper.outputDevice(matching: m.mic)?.name,
                              matchingInputName: AudioHelper.inputDevice(matching: m.output)?.name)
        present()
    }

    /// With the setting on, switch the microphone without asking. The window only appears if the app
    /// turned out not to follow the Mac's microphone, because then the user has to do something.
    private func autoSwitch(_ m: Mismatch) {
        Task {
            let result = await switchInput(appID: m.app.id)
            if result == .appDidNotFollow || result == .failed {
                show(m)
                warning?.inputResult = result
            }
        }
    }

    private func present() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.center()
        // Doesn't take focus, so it never interrupts a call.
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
                            styleMask: [.titled, .closable, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Possible audio echo"
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentViewController = NSHostingController(rootView: EchoWarningView(monitor: self))
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.warning = nil }
        }
        return panel
    }

    /// Closes the window. The app is not warned about again until its call ends.
    func dismiss() {
        warning = nil
        panel?.close()
    }

    // MARK: Actions (from the window)

    /// Play the app on the output that belongs with its microphone. Level, mute and boost are untouched.
    func matchOutputToMic() {
        guard let w = warning, let app = store.playing.first(where: { $0.id == w.appID }),
              let mic = micDevice(for: app)?.device,
              let match = AudioHelper.outputDevice(matching: mic),
              let device = store.outputMonitor.devices.first(where: { $0.uid == match.uid }) else {
            dismiss()
            return
        }
        let defaultUID = AudioHelper.defaultOutputDevice().flatMap { AudioHelper.deviceUID($0) }
        // The default needs no routing at all: clearing it lets the app follow the Mac's output again.
        store.setOutput(device.uid == defaultUID ? nil : device, for: app.id)
        dismiss()
    }

    /// Use the microphone that belongs with the app's output, and say what happened in the window.
    func switchInputToMatchOutput() {
        guard let appID = warning?.appID else { return }
        Task {
            let result = await switchInput(appID: appID)
            warning?.inputResult = result
        }
    }

    /// "Stay like this": remembered for this app until the user resets it in Settings.
    func stayLikeThis() {
        if let id = warning?.appID { store.echoIgnored.insert(id) }
        dismiss()
    }

    // MARK: Microphone switching

    private func switchInput(appID: String) async -> InputSwitchResult {
        guard let app = store.playing.first(where: { $0.id == appID }),
              let output = outputDevice(for: app),
              let target = AudioHelper.inputDevice(matching: output) else { return .noMatchingMic }

        let currentUID = AudioHelper.defaultInputDevice().flatMap { AudioHelper.deviceUID($0) }
        guard AudioHelper.setDefaultInputDevice(target.id) else { return .failed }
        if let currentUID, currentUID != target.uid {
            // Remember what to put back. A second switch by Knobb must not overwrite it, but a microphone
            // the user picked in between does.
            if restoreInputUID == nil || currentUID != switchedInputUID { restoreInputUID = currentUID }
            switchedInputUID = target.uid
        }
        switchedForApp = appID
        idleSince = nil

        // Give the app a moment to move, then see whether it did.
        try? await Task.sleep(for: .seconds(1.5))
        guard let fresh = store.playing.first(where: { $0.id == appID }) else { return .switched }
        for object in fresh.processObjectIDs {
            let inputs = AudioHelper.inputDevices(ofProcess: object)
            if !inputs.isEmpty { return inputs.contains(target.id) ? .switched : .appDidNotFollow }
        }
        return .unverified
    }

    /// Puts the microphone back once the call that triggered the switch is over.
    private func restoreInputIfFinished() {
        guard restoreInputUID != nil else { return }
        let stillOnCall = switchedForApp.flatMap { id in store.playing.first { $0.id == id }?.isUsingMic } ?? false
        if stillOnCall {
            idleSince = nil
            return
        }
        let since = idleSince ?? Date()
        idleSince = since
        if Date().timeIntervalSince(since) > restoreDelay { restoreInputNow() }
    }

    private func restoreInputNow() {
        guard let uid = restoreInputUID else { return }
        let currentUID = AudioHelper.defaultInputDevice().flatMap { AudioHelper.deviceUID($0) }
        // Nil only for a switch saved by an older version, which didn't record it.
        let isStillKnobbs = switchedInputUID == nil || currentUID == switchedInputUID
        if isStillKnobbs, let info = AudioHelper.deviceInfo(forUID: uid) {
            AudioHelper.setDefaultInputDevice(info.id)
        }
        restoreInputUID = nil
        switchedInputUID = nil
        switchedForApp = nil
        idleSince = nil
    }
}

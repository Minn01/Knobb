import SwiftUI
import AppKit
import CoreAudio

/// An app that is making sound. Per-app state (level, pinned, hidden) lives in `AppVolumeStore`.
struct AppAudioItem: Identifiable {
    /// Bundle ID.
    let id: String
    let name: String
    /// App icon. Nil shows a plain grey rounded square.
    var icon: Image? = nil
    /// False for a pinned app that is not making sound right now.
    var isPlaying = true
    /// Every process (and its Core Audio object) that belongs to this app. Needed for taps later.
    var pids: [pid_t] = []
    var processObjectIDs: [AudioObjectID] = []
    /// True while any of the app's processes has the microphone open.
    var isUsingMic = false
}

extension AppAudioItem {
    /// How sure Knobb is that this app is on a call (see `KnownCallApps`).
    var callLikelihood: CallLikelihood {
        if KnownAudioDaemons.match(id) != nil { return .certain }
        guard isUsingMic else { return .notCall }
        switch KnownCallApps.kind(of: id) {
        case .callApp: return .certain
        case .notCall: return .notCall
        case .browser, .unknown: return .likely
        }
    }

    /// Possibly on a call. macOS lowers other audio during a call, which includes the copy Knobb plays
    /// once it taps the app, so these apps get a call boost. The boost measures the actual duck, so a
    /// wrong guess here only costs a moment of the default boost before the first reading.
    var isOnCall: Bool { callLikelihood != .notCall }
}

extension AppAudioItem {
    /// Brings the app forward if it is already running. Never launches anything, so a pinned app that
    /// isn't running does nothing. Switching to a running app needs no permission.
    func bringToFront() {
        let running: NSRunningApplication?
        if let daemon = KnownAudioDaemons.match(id) {
            // A system daemon row (e.g. FaceTime & Calls) opens the app it stands for.
            running = NSRunningApplication.runningApplications(withBundleIdentifier: daemon.iconAppBundleID).first
        } else if id.hasPrefix("pid."), let pid = pid_t(id.dropFirst(4)) {
            running = NSRunningApplication(processIdentifier: pid)
        } else {
            running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first
        }
        guard let running else { return }
        if running.isHidden { running.unhide() }
        NSApp.yieldActivation(to: running)
        running.activate()
    }
}

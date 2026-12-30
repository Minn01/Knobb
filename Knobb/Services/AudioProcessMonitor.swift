import AppKit
import CoreAudio
import SwiftUI

/// A system audio daemon that plays sound on behalf of an app but has no app of its own.
struct KnownAudioDaemon {
    /// The daemon's Core Audio bundle ID. Also the storage key for its levels, mute, outputs, scenes.
    let bundleID: String
    let name: String
    /// An installed app whose icon represents the daemon.
    let iconAppBundleID: String
    /// When this app is frontmost, the front-app shortcuts control the daemon's row.
    let frontAppBundleID: String
}

/// Daemons Knobb shows as rows, so their audio can be controlled. Add more entries here later.
/// Any other process that can't be mapped to an app is still dropped.
enum KnownAudioDaemons {
    static let all = [
        KnownAudioDaemon(bundleID: "com.apple.avconferenced", name: "FaceTime & Calls",
                         iconAppBundleID: "com.apple.FaceTime", frontAppBundleID: "com.apple.FaceTime")
    ]

    static func match(_ bundleID: String?) -> KnownAudioDaemon? {
        guard let bundleID else { return nil }
        return all.first { $0.bundleID == bundleID }
    }

    /// The daemon row to control when this app is frontmost (nil for ordinary apps).
    static func match(frontApp bundleID: String?) -> KnownAudioDaemon? {
        guard let bundleID else { return nil }
        return all.first { $0.frontAppBundleID == bundleID }
    }

    private static var iconCache: [String: NSImage] = [:]

    static func icon(for daemon: KnownAudioDaemon) -> NSImage? {
        if let cached = iconCache[daemon.bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: daemon.iconAppBundleID) else {
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        iconCache[daemon.bundleID] = icon
        return icon
    }

    static func item(for daemon: KnownAudioDaemon, isPlaying: Bool = true) -> AppAudioItem {
        AppAudioItem(id: daemon.bundleID, name: daemon.name,
                     icon: icon(for: daemon).map { Image(nsImage: $0) }, isPlaying: isPlaying)
    }
}

/// Watches Core Audio for apps that are playing sound. Read-only: it never changes any audio.
final class AudioProcessMonitor {
    /// Called on the main queue with the current list of playing apps, sorted by name.
    var onChange: (([AppAudioItem]) -> Void)?

    private var listListener: AudioObjectPropertyListenerBlock?
    /// One "is running output" listener per audio process object.
    private var outputListeners: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    /// Re-checks once a second. Core Audio's change notifications can arrive before the new value
    /// is readable (or not at all), so this keeps the list correct if one is missed.
    private var pollTimer: Timer?
    /// What was last reported, so an unchanged list doesn't re-trigger the UI and taps.
    private var lastReported: [String] = []

    func start() {
        guard listListener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
        listListener = block
        AudioHelper.addListener(AudioObjectID(kAudioObjectSystemObject),
                              selector: AudioHelper.processListSelector,
                              block: block)
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        if let listListener {
            AudioHelper.removeListener(AudioObjectID(kAudioObjectSystemObject),
                                     selector: AudioHelper.processListSelector,
                                     block: listListener)
        }
        listListener = nil
        for (object, block) in outputListeners {
            AudioHelper.removeListener(object, selector: AudioHelper.isRunningOutputSelector, block: block)
        }
        outputListeners = [:]
    }

    // MARK: Refresh

    private func refresh() {
        let ids = AudioHelper.processObjectIDs()
        syncListeners(with: ids)

        // Group the playing processes by the app they belong to. A process that only has the
        // microphone open (e.g. a browser's separate audio helper) still marks its app as on a call.
        var groups: [String: AppAudioItem] = [:]
        var micApps: Set<String> = []
        for object in ids {
            let isPlaying = AudioHelper.isRunningOutput(object)
            let isRecording = AudioHelper.isRunningInput(object)
            guard isPlaying || isRecording else { continue }
            guard let pid = AudioHelper.pid(of: object), pid != ownPID else { continue }
            let bundleID = AudioHelper.bundleID(of: object)
            let id: String
            let base: AppAudioItem
            if let app = owningApp(of: pid, bundleID: bundleID) {
                id = app.bundleIdentifier ?? "pid.\(app.processIdentifier)"
                base = AppAudioItem(id: id, name: app.localizedName ?? id,
                                    icon: app.icon.map { Image(nsImage: $0) })
            } else if let daemon = KnownAudioDaemons.match(bundleID) {
                // No app owns this process, but it's a known system daemon (e.g. FaceTime calls).
                id = daemon.bundleID
                base = KnownAudioDaemons.item(for: daemon)
            } else {
                continue
            }
            if isRecording { micApps.insert(id) }
            guard isPlaying else { continue }
            var item = groups[id] ?? base
            item.pids.append(pid)
            item.processObjectIDs.append(object)
            groups[id] = item
        }
        for id in micApps where groups[id] != nil { groups[id]?.isUsingMic = true }
        let items = groups.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        // The mic state is part of the signature, so starting or ending a call updates the taps.
        let signature = items.map { "\($0.id):\($0.processObjectIDs.sorted()):\($0.isUsingMic)" }
        guard signature != lastReported else { return }
        lastReported = signature
        onChange?(items)
    }

    /// Adds listeners for new processes and removes them for processes that went away.
    private func syncListeners(with ids: [AudioObjectID]) {
        let current = Set(ids)
        // A process that left the list is already gone from Core Audio, along with its listeners.
        // Removing them would only log "no object with given ID", so just forget them.
        for object in outputListeners.keys where !current.contains(object) {
            outputListeners[object] = nil
        }
        for object in ids where outputListeners[object] == nil {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.refresh() }
            if AudioHelper.addListener(object, selector: AudioHelper.isRunningOutputSelector, block: block) {
                outputListeners[object] = block
            }
        }
    }

    // MARK: Process to app

    /// The regular app a process belongs to. Audio often comes from a helper process
    /// (Chrome, WebKit, Electron), so this falls back to a bundle ID prefix match,
    /// then walks up the parent processes.
    private func owningApp(of pid: pid_t, bundleID: String?) -> NSRunningApplication? {
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular {
            return app
        }

        let regularApps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        if let bundleID {
            let match = regularApps
                .filter { app in app.bundleIdentifier.map { bundleID.hasPrefix($0 + ".") } ?? false }
                .max { ($0.bundleIdentifier?.count ?? 0) < ($1.bundleIdentifier?.count ?? 0) }
            if let match { return match }
        }

        // Safari (and any app using WebKit) plays page audio from a WebKit XPC helper, e.g.
        // com.apple.WebKit.GPU. Its parent is launchd and its bundle ID doesn't start with the app's,
        // so neither check above finds the app. WebKit names the helper after the app it serves
        // ("Safari Graphics and Media"), so match on that, preferring the longest app name.
        if bundleID?.hasPrefix("com.apple.WebKit.") == true,
           let helperName = NSRunningApplication(processIdentifier: pid)?.localizedName {
            let match = regularApps
                .filter { app in app.localizedName.map { helperName.hasPrefix($0 + " ") } ?? false }
                .max { ($0.localizedName?.count ?? 0) < ($1.localizedName?.count ?? 0) }
            if let match { return match }
        }

        var current = pid
        for _ in 0..<12 {
            guard let parent = AudioHelper.parentPID(of: current), parent > 1 else { break }
            if let app = NSRunningApplication(processIdentifier: parent), app.activationPolicy == .regular {
                return app
            }
            current = parent
        }
        return nil
    }
}

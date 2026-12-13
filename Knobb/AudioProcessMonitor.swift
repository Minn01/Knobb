import AppKit
import CoreAudio
import SwiftUI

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

        // Group the playing processes by the app they belong to.
        var groups: [String: AppAudioItem] = [:]
        for object in ids where AudioHelper.isRunningOutput(object) {
            guard let pid = AudioHelper.pid(of: object), pid != ownPID,
                  let app = owningApp(of: pid, bundleID: AudioHelper.bundleID(of: object)) else { continue }
            let id = app.bundleIdentifier ?? "pid.\(app.processIdentifier)"
            var item = groups[id] ?? AppAudioItem(id: id,
                                                  name: app.localizedName ?? id,
                                                  icon: app.icon.map { Image(nsImage: $0) })
            item.pids.append(pid)
            item.processObjectIDs.append(object)
            groups[id] = item
        }
        let items = groups.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        let signature = items.map { "\($0.id):\($0.processObjectIDs.sorted())" }
        guard signature != lastReported else { return }
        lastReported = signature
        onChange?(items)
    }

    /// Adds listeners for new processes and removes them for processes that went away.
    private func syncListeners(with ids: [AudioObjectID]) {
        let current = Set(ids)
        for (object, block) in outputListeners where !current.contains(object) {
            AudioHelper.removeListener(object, selector: AudioHelper.isRunningOutputSelector, block: block)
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

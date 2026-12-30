import AppKit
import Observation
import SafariServices
import notify

/// Knobb's side of the Safari extension: which tabs are playing, and what to do with them.
@Observable
final class SafariLink {
    /// Tabs that are playing or muted, from every Safari profile.
    private(set) var tabs: [SafariTab] = []
    /// Nil until Safari has answered, or if it doesn't know the extension (yet).
    private(set) var isEnabled: Bool?

    @ObservationIgnored var onApplyScene: ((UUID) -> Void)?
    @ObservationIgnored private let bridge = SafariBridge()
    @ObservationIgnored private var published: [SafariScene]?
    @ObservationIgnored private var token: Int32 = NOTIFY_TOKEN_INVALID
    @ObservationIgnored private var expiryTimer: Timer?

    func start() {
        guard token == NOTIFY_TOKEN_INVALID else { return }
        notify_register_dispatch(SafariBridge.changedNotification, &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        checkEnabled()
        // The extension may have been playing along since before Knobb opened.
        poke()
    }

    func publish(_ scenes: [SafariScene]) {
        guard scenes != published else { return }
        published = scenes
        bridge?.writeScenes(scenes)
    }

    /// Brings Safari forward with this tab in front.
    func show(_ tab: SafariTab) {
        send(.show, to: tab)
        AppAudioItem(id: SafariSiteMonitor.safariID, name: "Safari").bringToFront()
    }

    func toggleMute(_ tab: SafariTab) {
        send(tab.isMuted ? .unmute : .mute, to: tab)
    }

    // MARK: Turning the extension on

    func checkEnabled() {
        SFSafariExtensionManager.getStateOfSafariExtension(withIdentifier: SafariBridge.extensionID) { [weak self] state, _ in
            self?.isEnabled = state?.isEnabled
        }
    }

    func openSafariSettings() {
        SFSafariApplication.showPreferencesForExtension(withIdentifier: SafariBridge.extensionID) { @Sendable _ in }
    }

    // MARK: Internals

    private var isSafariRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: SafariSiteMonitor.safariID).isEmpty
    }

    private func send(_ kind: SafariCommand.Kind, to tab: SafariTab) {
        bridge?.send(SafariCommand(kind: kind, tabID: tab.tabID), profile: tab.profile)
        poke()
    }

    /// Asks the extension to report and to pick up its commands. Never opens Safari.
    private func poke() {
        guard isSafariRunning else { return }
        SFSafariApplication.dispatchMessage(withName: "sync", toExtensionWithIdentifier: SafariBridge.extensionID,
                                            userInfo: nil) { @Sendable _ in }
    }

    private func refresh() {
        guard let bridge else { return }
        let new = isSafariRunning ? bridge.readTabs() : []
        if new != tabs { tabs = new }
        for id in bridge.takeSceneRequests().compactMap(UUID.init(uuidString:)) { onApplyScene?(id) }

        // Reports stop coming when Safari quits, so look again until the list is empty.
        if tabs.isEmpty {
            expiryTimer?.invalidate()
            expiryTimer = nil
        } else if expiryTimer == nil {
            expiryTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }
}

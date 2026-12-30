import AppKit
import Observation

/// Knows which website is in Safari's front tab, for scenes that follow a website. It asks Safari with an
/// Apple event (macOS asks the user for permission once), and only while Safari is the front app and a
/// scene has websites. The address is reduced to its host right away and never saved or logged.
@Observable
final class SafariSiteMonitor {
    enum Access { case unknown, allowed, denied }

    nonisolated static let safariID = "com.apple.Safari"

    private(set) var access = Access.unknown
    /// The website in front, or the last one seen: switching to another app keeps it, so a movie's scene
    /// stays on while you check something else.
    @ObservationIgnored private(set) var host: String?
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var isReading = false
    /// A new host counts once it's seen twice in a row, so flicking through tabs changes nothing.
    @ObservationIgnored private var candidate: String?
    @ObservationIgnored private let queue = DispatchQueue(label: "com.knobb.safari-site", qos: .utility)

    func setEnabled(_ isEnabled: Bool) {
        if isEnabled, timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        } else if !isEnabled, timer != nil {
            timer?.invalidate()
            timer = nil
            candidate = nil
            host = nil
        }
    }

    /// Asks for permission right away if Safari is open, so the prompt follows the user's click.
    /// Otherwise macOS asks the next time Safari is in front.
    func checkAccess() { read(applying: false) }

    static func openAccessSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }

    private func tick() {
        guard Self.safari != nil else {
            candidate = nil
            return setHost(nil)
        }
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.safariID else { return }
        read(applying: true)
    }

    private static var safari: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: safariID).first
    }

    /// Off the main thread: the permission prompt and a busy Safari both block the caller.
    private func read(applying: Bool) {
        guard !isReading, let pid = Self.safari?.processIdentifier else { return }
        isReading = true
        queue.async { [weak self] in
            let result = SafariScripting.frontHost(pid: pid)
            DispatchQueue.main.async { self?.finish(result, applying: applying) }
        }
    }

    private func finish(_ result: SafariScripting.Result, applying: Bool) {
        isReading = false
        switch result {
        case .denied: access = .denied
        case .failed: break // Busy or quitting: keep what's known and try again.
        case .host(let new):
            access = .allowed
            guard applying, timer != nil else { return }
            if new == candidate { setHost(new) } else { candidate = new }
        }
    }

    private func setHost(_ new: String?) {
        guard new != host else { return }
        host = new
        onChange?()
    }
}

/// The Apple event behind `URL of current tab of front window`.
nonisolated enum SafariScripting {
    enum Result { case host(String?), denied, failed }

    static func frontHost(pid: pid_t) -> Result {
        let app = NSAppleEventDescriptor(bundleIdentifier: SafariSiteMonitor.safariID)
        guard let target = app.aeDesc else { return .failed }
        // Shows the system prompt the first time; after that it answers at once.
        let permission = AEDeterminePermissionToAutomateTarget(target, typeWildCard, typeWildCard, true)
        if permission == OSStatus(errAEEventNotPermitted) { return .denied }
        guard permission == noErr else { return .failed }

        let window = specifier(want: "cwin", form: "indx", data: NSAppleEventDescriptor(int32: 1), from: .null())
        let tab = specifier(want: "prop", form: "prop", data: NSAppleEventDescriptor(typeCode: code("cTab")), from: window)
        let url = specifier(want: "prop", form: "prop", data: NSAppleEventDescriptor(typeCode: code("pURL")), from: tab)
        guard let url else { return .failed }
        let event = NSAppleEventDescriptor(eventClass: code("core"), eventID: code("getd"),
                                           targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(url, forKeyword: code("----"))
        do {
            let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 1)
            if let error = reply.paramDescriptor(forKeyword: code("errn"))?.int32Value, error != 0 {
                return outcome(ofError: Int(error))
            }
            let text = reply.paramDescriptor(forKeyword: code("----"))?.stringValue
            return .host(text.flatMap(WebsiteRule.host(of:)))
        } catch {
            return outcome(ofError: (error as NSError).code)
        }
    }

    /// No window or no tab means there's no website in front; anything else is a failed read.
    private static func outcome(ofError error: Int) -> Result {
        switch error {
        case Int(errAENoSuchObject), Int(errAEIllegalIndex): .host(nil)
        case Int(errAEEventNotPermitted): .denied
        default: .failed
        }
    }

    private static func specifier(want: String, form: String, data: NSAppleEventDescriptor,
                                  from container: NSAppleEventDescriptor?) -> NSAppleEventDescriptor? {
        guard let container else { return nil }
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(want)), forKeyword: code("want"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code(form)), forKeyword: code("form"))
        record.setDescriptor(data, forKeyword: code("seld"))
        record.setDescriptor(container, forKeyword: code("from"))
        return record.coerce(toDescriptorType: typeObjectSpecifier)
    }

    private static func code(_ text: String) -> FourCharCode {
        text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
    }
}

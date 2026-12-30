import AppKit
import SafariServices

/// Where Safari delivers `browser.runtime.sendNativeMessage`.
class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let request = context.inputItems.first as? NSExtensionItem
        let message = request?.userInfo?[SFExtensionMessageKey] as? [String: Any] ?? [:]
        let profile = (request?.userInfo?[SFExtensionProfileKey] as? UUID)?.uuidString ?? "default"

        if message["type"] as? String == "openKnobb" {
            // Knobb.app/Contents/PlugIns/KnobbSafari.appex
            let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                Self.finish(context, with: ["opened": error == nil])
            }
            return
        }

        let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: SafariBridge.appID).isEmpty
        let reply = SafariBridge().map {
            SafariMessages(bridge: $0, profile: profile, isKnobbRunning: isRunning).reply(to: message)
        }
        Self.finish(context, with: reply ?? [:])
    }

    private static func finish(_ context: NSExtensionContext, with reply: [String: Any]) {
        let response = NSExtensionItem()
        response.userInfo = [SFExtensionMessageKey: reply]
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }
}

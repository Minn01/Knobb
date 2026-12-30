import Foundation

/// Answers messages from the extension's JavaScript.
struct SafariMessages {
    let bridge: SafariBridge
    let profile: String
    var isKnobbRunning: Bool

    func reply(to message: [String: Any]) -> [String: Any] {
        switch message["type"] as? String {
        case "tabs":
            // The background page's report. The answer carries whatever Knobb wants done.
            let tabs = (message["tabs"] as? [[String: Any]] ?? []).compactMap { tab -> SafariTab? in
                guard let id = tab["id"] as? Int else { return nil }
                return SafariTab(profile: profile, tabID: id, title: tab["title"] as? String ?? "",
                                 host: tab["host"] as? String ?? "", isMuted: tab["muted"] as? Bool ?? false)
            }
            bridge.writeTabs(tabs, profile: profile)
            SafariBridge.notifyKnobb()
            return ["commands": bridge.takeCommands(profile: profile).map {
                ["kind": $0.kind.rawValue, "tabID": $0.tabID] as [String: Any]
            }]
        case "scenes":
            guard isKnobbRunning else { return ["running": false, "scenes": [Any]()] }
            return ["running": true, "scenes": bridge.readScenes().map {
                ["id": $0.id, "name": $0.name, "active": $0.isActive] as [String: Any]
            }]
        case "applyScene":
            if isKnobbRunning, let id = message["id"] as? String {
                bridge.requestScene(id)
                SafariBridge.notifyKnobb()
            }
            return [:]
        default:
            return [:]
        }
    }
}

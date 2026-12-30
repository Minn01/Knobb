import Foundation
import notify

/// A Safari tab that is playing sound, or that is muted.
nonisolated struct SafariTab: Codable, Identifiable, Equatable {
    /// Each Safari profile runs its own copy of the extension, and tab numbers are only unique within one.
    var profile: String
    var tabID: Int
    /// Empty until the user allows Knobb on that website.
    var title: String
    var host: String
    var isMuted: Bool
    var id: String { "\(profile):\(tabID)" }
}

/// A scene as the toolbar button lists it.
nonisolated struct SafariScene: Codable, Equatable {
    var id: String
    var name: String
    var isActive: Bool
}

/// Something Knobb asks the extension to do with a tab.
nonisolated struct SafariCommand: Codable {
    enum Kind: String, Codable { case show, mute, unmute }
    var kind: Kind
    var tabID: Int
}

/// Files in the app group folder that Knobb and its Safari extension share, plus a notification to say
/// that something changed. The extension is sandboxed, so this is how the two can talk on this Mac.
nonisolated struct SafariBridge {
    static let extensionID = "com.knobb.Knobb.Safari"
    static let appID = "com.knobb.Knobb"
    /// Posted by the extension when Knobb should look.
    static var changedNotification: String { (groupID ?? "com.knobb") + ".changed" }
    private static var groupID: String? { Bundle.main.object(forInfoDictionaryKey: "KnobbAppGroup") as? String }

    /// Requests older than this are dropped, so a click can't take effect long after it was made.
    private static let requestLifetime: TimeInterval = 10
    /// The extension repeats its report while tabs are playing, so an older one is from a closed Safari.
    private static let reportLifetime: TimeInterval = 15

    let folder: URL

    init?() {
        guard let group = Self.groupID,
              let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        self.init(folder: folder.appendingPathComponent("Safari", isDirectory: true))
    }

    init(folder: URL) { self.folder = folder }

    static func notifyKnobb() { notify_post(changedNotification) }

    // MARK: Scenes (Knobb writes, extension reads)

    func writeScenes(_ scenes: [SafariScene]) { write(scenes, to: folder.appendingPathComponent("scenes.json")) }
    func readScenes() -> [SafariScene] { read(folder.appendingPathComponent("scenes.json")) ?? [] }

    // MARK: Tabs (extension writes, Knobb reads)

    func writeTabs(_ tabs: [SafariTab], profile: String) {
        write(tabs, to: tabsFolder.appendingPathComponent(Self.safe(profile) + ".json"))
    }

    func readTabs(now: Date = Date()) -> [SafariTab] {
        files(in: tabsFolder)
            .filter { now.timeIntervalSince($0.date) < Self.reportLifetime }
            .flatMap { read($0.url) as [SafariTab]? ?? [] }
    }

    func clearTabs() { try? FileManager.default.removeItem(at: tabsFolder) }

    private var tabsFolder: URL { folder.appendingPathComponent("Tabs", isDirectory: true) }

    // MARK: Requests, each read once

    func send(_ command: SafariCommand, profile: String) { enqueue(command, in: "ToSafari-" + Self.safe(profile)) }
    func takeCommands(profile: String) -> [SafariCommand] { dequeue("ToSafari-" + Self.safe(profile)) }

    func requestScene(_ id: String) { enqueue(id, in: "ToKnobb") }
    func takeSceneRequests() -> [String] { dequeue("ToKnobb") }

    private func enqueue(_ value: some Encodable, in name: String) {
        // The time comes first, so sorting by name gives the order they were sent in.
        let file = String(format: "%017.6f-", Date().timeIntervalSince1970) + UUID().uuidString + ".json"
        write([value], to: folder.appendingPathComponent(name, isDirectory: true).appendingPathComponent(file))
    }

    private func dequeue<T: Decodable>(_ name: String) -> [T] {
        files(in: folder.appendingPathComponent(name, isDirectory: true)).flatMap { file -> [T] in
            let value: [T]? = read(file.url)
            // Only whoever removes the file acts on it.
            guard (try? FileManager.default.removeItem(at: file.url)) != nil,
                  Date().timeIntervalSince(file.date) < Self.requestLifetime else { return [] }
            return value ?? []
        }
    }

    // MARK: Files

    private static func safe(_ name: String) -> String { name.filter { $0.isLetter || $0.isNumber || $0 == "-" } }

    private func files(in folder: URL) -> [(url: URL, date: Date)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                return (attributes?[.modificationDate] as? Date).map { (url, $0) }
            }
    }

    private func write(_ value: some Encodable, to url: URL) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    private func read<T: Decodable>(_ url: URL) -> T? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}

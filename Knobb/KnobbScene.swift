import Foundation

/// One app's settings inside a scene.
struct SceneEntry: Codable, Equatable {
    var level: Double
    var muted: Bool
    /// Output device UID. Nil means Default.
    var output: String?
}

/// A saved snapshot of app volumes, mutes and outputs. (Named `KnobbScene` to avoid SwiftUI's `Scene`.)
struct KnobbScene: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var entries: [String: SceneEntry]
}

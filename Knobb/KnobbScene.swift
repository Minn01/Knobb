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
    /// SF Symbol chosen for the scene. Optional so scenes saved before icons existed still load;
    /// `symbol` picks one from the name for those.
    var icon: String? = nil
    /// Websites that turn this scene on while they're in front in Safari (see `WebsiteRule`).
    var websites: [String]? = nil

    var symbol: String { icon ?? Self.guessSymbol(for: name) }

    /// The icons offered in the picker.
    static let symbols = [
        "phone.fill", "moon.fill", "gamecontroller.fill", "film.fill", "headphones", "music.note",
        "book.fill", "briefcase.fill", "cup.and.saucer.fill", "mic.fill", "house.fill", "star.fill",
        "bolt.fill", "heart.fill", "graduationcap.fill", "chevron.left.forwardslash.chevron.right",
        "airplane", "bed.double.fill",
    ]

    private static func guessSymbol(for name: String) -> String {
        let lower = name.lowercased()
        let guesses: [(String, String)] = [
            ("call", "phone.fill"), ("meet", "phone.fill"), ("focus", "moon.fill"), ("night", "moon.fill"),
            ("sleep", "bed.double.fill"), ("gam", "gamecontroller.fill"), ("movie", "film.fill"),
            ("film", "film.fill"), ("music", "music.note"), ("work", "briefcase.fill"),
            ("study", "book.fill"), ("read", "book.fill"), ("code", "chevron.left.forwardslash.chevron.right"),
            ("record", "mic.fill"), ("podcast", "mic.fill"), ("home", "house.fill"), ("travel", "airplane"),
        ]
        return guesses.first { lower.contains($0.0) }?.1 ?? "star.fill"
    }
}

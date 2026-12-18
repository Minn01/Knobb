import Foundation

/// Fake app list. Used until the real audio monitor is wired in, and for SwiftUI previews.
enum FakeData {
    static let apps: [AppAudioItem] = [
        AppAudioItem(id: "us.zoom.xos", name: "Zoom"),
        AppAudioItem(id: "com.google.Chrome", name: "Chrome"),
        AppAudioItem(id: "com.spotify.client", name: "Spotify"),
        AppAudioItem(id: "com.apple.FaceTime", name: "FaceTime"),
        AppAudioItem(id: "com.hnc.Discord", name: "Discord"),
        AppAudioItem(id: "com.apple.Music", name: "Music"),
        AppAudioItem(id: "com.tinyspeck.slackmacgap", name: "Slack")
    ]
}

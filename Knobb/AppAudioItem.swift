import SwiftUI
import CoreAudio

/// An app that is making sound. Per-app state (level, pinned, hidden) lives in `AppVolumeStore`.
struct AppAudioItem: Identifiable {
    /// Bundle ID.
    let id: String
    let name: String
    /// App icon. Nil shows a plain grey rounded square.
    var icon: Image? = nil
    /// False for a pinned app that is not making sound right now.
    var isPlaying = true
    /// Every process (and its Core Audio object) that belongs to this app. Needed for taps later.
    var pids: [pid_t] = []
    var processObjectIDs: [AudioObjectID] = []
}

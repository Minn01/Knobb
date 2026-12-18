import Foundation

/// All copy for the Help screen, kept in one place so it's easy to edit.
enum HelpContent {
    static let title = "What is Knobb?"

    static let intro = "Knobb gives every app its own volume slider. Turn the call down without turning your music down. That's all it does."

    static let steps = [
        "Play sound in any app.",
        "Open Knobb and tap App volume.",
        "Drag that app's slider up or down."
    ]

    struct Question: Identifiable {
        let question: String
        let answer: String
        var id: String { question }
    }

    // The two items marked [verify] in knobb-help-content.md (echo in calls,
    // Bluetooth headphones) are left out until they've been tested in a real call.
    static let questions = [
        Question(question: "Why does Knobb ask for audio access?",
                 answer: "To change an app's volume, Knobb has to receive that app's sound, adjust it, and play it back. macOS asks you first. Knobb never records or saves audio."),
        Question(question: "Can it change my microphone?",
                 answer: "No. Knobb only changes the sound apps play, like the other person's voice in a call. It can't change how loud you sound to others, and it doesn't need to."),
        Question(question: "Why does my whole browser change?",
                 answer: "Web apps like Google Meet or Teams in a browser share one audio source with every other tab. When you move the browser's slider, everything playing in that browser moves with it. Desktop apps like Zoom get their own slider."),
        Question(question: "An app is missing from the list",
                 answer: "Knobb only lists apps that are making sound right now. Start playing something in the app, and it will appear."),
        Question(question: "Why can't I change the volume on my monitor or speaker?",
                 answer: "Some outputs, such as certain HDMI monitors and USB speakers, don't have a software volume control. \"Keep system volume at 100%\" won't work on those, but the app sliders still do."),
        Question(question: "Why can people on my call hear my music?",
                 answer: "Knobb can send music to your speakers and the call to your headphones, but your microphone still hears the room. Turn the music down, or use your call app's noise suppression.")
    ]

    static let footerRight = "No drivers. No installer."

    /// App version from the bundle (falls back to 0.1 in previews).
    static var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return "Knobb v\(version ?? "0.1")"
    }
}

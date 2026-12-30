import SwiftUI

/// Content of the echo warning window. A guide, not a gate: every button is optional and the window can
/// be closed at any time.
struct EchoWarningView: View {
    var monitor: EchoMonitor
    @State private var showGuide = false

    var body: some View {
        Group {
            if let warning = monitor.warning {
                content(warning)
            } else {
                Color.clear.frame(width: 1, height: 1)
            }
        }
        .frame(width: 400)
        .background(Theme.background)
    }

    private func content(_ w: EchoWarning) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(Theme.accent)
                Text("\(w.appName) may echo for the other person")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
            }

            Text(explanation(w))
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            if let result = w.inputResult {
                Text(resultText(result, w))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                if let name = w.matchingOutputName {
                    PillButton(title: "Play \(w.appName) on \(name)",
                               label: "Play \(w.appName) on \(name), the same device as its microphone",
                               action: monitor.matchOutputToMic)
                }
                if let name = w.matchingInputName, w.inputResult == nil {
                    PillButton(title: "Use \(name) as my microphone",
                               label: "Use \(name) as the Mac's microphone",
                               action: monitor.switchInputToMatchOutput)
                    Text("Changes your Mac's microphone for every app that follows it, then switches it back after the call.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                PillButton(title: "Stay like this",
                           label: "Keep it as it is and don't warn about \(w.appName) again",
                           action: monitor.stayLikeThis)
            }

            guide(w)
        }
        .padding(20)
        .onChange(of: w.inputResult) { _, result in
            // The app has its own setting, so the steps are what the user needs next.
            if result == .appDidNotFollow || result == .unverified { showGuide = true }
        }
    }

    // MARK: Text

    private func explanation(_ w: EchoWarning) -> String {
        let mic = w.micIsGuess
            ? "Your Mac's microphone is \(w.micName)"
            : "\(w.appName) is using \(w.micName) as its microphone"
        return "\(mic), but its sound is playing on \(w.outputName). When these are different devices the other "
            + "person can hear an echo. This is only a guess, so ignore it if everything sounds fine."
    }

    private func resultText(_ result: InputSwitchResult, _ w: EchoWarning) -> String {
        let target = w.matchingInputName ?? "the matching microphone"
        switch result {
        case .switched:
            return "Your Mac's microphone is now \(target). It switches back after the call."
        case .appDidNotFollow:
            return "\(w.appName) is still using \(w.micName): it has its own microphone setting and ignores the Mac's. "
                + "Set it yourself using the steps below."
        case .unverified:
            return "Your Mac's microphone is now \(target). Knobb can't see which microphone \(w.appName) uses, "
                + "so if the echo continues, set it in the app using the steps below."
        case .noMatchingMic:
            return "There is no microphone on \(w.outputName)."
        case .failed:
            return "macOS wouldn't switch the microphone. You can set it in \(w.appName) using the steps below."
        }
    }

    // MARK: Guide

    private func guide(_ w: EchoWarning) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showGuide.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showGuide ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                    Text("How to set the microphone in \(w.appName)")
                }
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showGuide {
                let target = w.matchingInputName ?? w.outputName
                Text("Open \(w.appName)'s audio settings and set its microphone to \(target), the same device its sound plays on. "
                     + "Or set its speaker to \(w.micName) instead. \(Self.hint(for: w.appID))")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Where the setting lives in a few common apps. Any other app gets only the general advice.
    private static func hint(for appID: String) -> String {
        let hints: [(prefix: String, text: String)] = [
            ("us.zoom", "In Zoom: Settings → Audio → Microphone."),
            ("com.microsoft.teams", "In Teams: Settings → Devices → Microphone."),
            ("com.hnc.Discord", "In Discord: User Settings → Voice & Video → Input Device."),
            ("com.tinyspeck.slackmacgap", "In Slack: during a huddle, the settings gear → Audio."),
            ("com.cisco.webexmeetingsapp", "In Webex: Settings → Audio → Microphone."),
            ("com.apple.FaceTime", "FaceTime uses the Mac's microphone: System Settings → Sound → Input."),
            ("com.apple.avconferenced", "FaceTime uses the Mac's microphone: System Settings → Sound → Input."),
            ("com.google.Chrome", "In the browser, open the call page's audio settings, or the microphone icon in the address bar."),
            ("com.operasoftware", "In the browser, open the call page's audio settings, or the microphone icon in the address bar."),
            ("com.microsoft.edgemac", "In the browser, open the call page's audio settings, or the microphone icon in the address bar."),
            ("org.mozilla.firefox", "In the browser, open the call page's audio settings, or the microphone icon in the address bar."),
            ("com.apple.Safari", "In Safari, use Safari → Settings for This Website, or the call page's audio settings.")
        ]
        return hints.first { appID.hasPrefix($0.prefix) }?.text ?? ""
    }
}

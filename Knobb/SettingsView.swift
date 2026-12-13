import SwiftUI
import AppKit

/// Settings screen: appearance, toggles, audio access, reset.
struct SettingsView: View {
    @Bindable var store: AppVolumeStore
    var onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BackButton(action: onBack)

            Text("Settings")
                .font(.system(size: 26, weight: .bold))
                .tracking(-0.6)
                .foregroundStyle(Theme.primaryText)
                .padding(.top, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Appearance")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.top, 18)

                    AppearancePicker(selection: $store.appearance)
                        .padding(.top, 6)

                    VStack(spacing: 0) {
                        SettingsRow(title: "Launch at login") {
                            AccentToggle(title: "Launch at login", isOn: $store.launchAtLogin)
                        }
                        SettingsRow(title: "Show in menu bar",
                                    subtitle: "Quick volume controls in the menu bar.") {
                            AccentToggle(title: "Show in menu bar", isOn: $store.showInMenuBar)
                        }
                        SettingsRow(title: "Keep system volume at 100%",
                                    subtitle: "Use the app sliders instead of the master volume.") {
                            AccentToggle(title: "Keep system volume at 100%", isOn: $store.keepSystemVolumeAt100)
                        }
                        SettingsRow(title: "Show percentages",
                                    subtitle: "A small number next to each slider.") {
                            AccentToggle(title: "Show percentages", isOn: $store.showPercentages)
                        }
                        SettingsRow(title: "Allow boost above 100%",
                                    subtitle: "Adds a limiter so loud audio doesn't clip.") {
                            AccentToggle(title: "Allow boost above 100%", isOn: $store.allowBoost)
                        }
                        SettingsRow(title: "Audio access",
                                    subtitle: "Needed to adjust other apps.",
                                    showsDivider: false) {
                            Button("Open", action: openAudioAccessSettings)
                                .buttonStyle(.plain)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.primaryText)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Theme.segmentBackground, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 1))
                                .accessibilityLabel("Open audio access settings")
                        }
                    }
                    .padding(.top, 14)
                }
            }
            .scrollIndicators(.hidden)

            Divider().overlay(Theme.divider)

            HStack {
                Button("Reset all volumes") {
                    withAnimation { store.resetAll() }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reset all volumes")
                Spacer()
                Text(HelpContent.versionText)
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.secondaryText)
            .padding(.top, 12)
        }
        .padding(20)
    }

    /// Opens the System Settings audio capture list, or the Privacy & Security pane if that link fails.
    private func openAudioAccessSettings() {
        let audio = "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture"
        let privacy = "x-apple.systempreferences:com.apple.preference.security?Privacy"
        for string in [audio, privacy] {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }
}

/// Label + optional caption on the left, control on the right.
private struct SettingsRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    var showsDivider = true
    @ViewBuilder var control: Control

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.primaryText)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                control
            }
            .padding(.vertical, 12)

            if showsDivider {
                Divider().overlay(Theme.divider)
            }
        }
    }
}

/// System / Light / Dark segmented control.
private struct AppearancePicker: View {
    @Binding var selection: AppearanceMode

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppearanceMode.allCases) { mode in
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { selection = mode }
                } label: {
                    Text(mode.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(selection == mode ? Theme.primaryText : Theme.secondaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background {
                            if selection == mode {
                                RoundedRectangle(cornerRadius: 9).fill(Theme.segmentSelected)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Theme.segmentBackground, in: RoundedRectangle(cornerRadius: Theme.segmentRadius))
    }
}

/// Real switch, orange when on.
private struct AccentToggle: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(title, isOn: $isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(Theme.accent)
    }
}

#Preview {
    SettingsView(store: AppVolumeStore()) {}
        .frame(width: 360, height: 560)
        .background(Theme.background)
}

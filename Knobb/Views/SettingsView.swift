import SwiftUI
import AppKit
import KeyboardShortcuts

/// Settings screen: appearance, toggles, audio access, reset.
struct SettingsView: View {
    @Bindable var store: AppVolumeStore
    var onBack: () -> Void

    private var accessSubtitle: String {
        switch store.accessChecker.status {
        case .notAsked: "macOS will ask the first time you move a slider."
        case .checking: "Checking…"
        case .works: "Working."
        case .notWorking: "Not working. Open Settings to turn it on."
        }
    }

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
                        if store.keepSystemVolumeAt100 {
                            let keysActive = store.mediaKeys?.isActive == true
                            SettingsRow(title: "Volume keys",
                                        subtitle: keysActive
                                            ? "The Mac's volume keys change the front app's volume."
                                            : "Allow Knobb in Accessibility so the volume keys can change the front app's volume.") {
                                if !keysActive {
                                    PillButton(title: "Open", label: "Open Accessibility settings",
                                               action: { store.mediaKeys?.requestAccessibility() })
                                }
                            }
                        }
                        SettingsRow(title: "Show percentages",
                                    subtitle: "A small number next to each slider.") {
                            AccentToggle(title: "Show percentages", isOn: $store.showPercentages)
                        }
                        SettingsRow(title: "Allow boost above 100%",
                                    subtitle: "Adds a limiter so loud audio doesn't clip.") {
                            AccentToggle(title: "Allow boost above 100%", isOn: $store.allowBoost)
                        }
                        SettingsRow(title: "Remember volume per output",
                                    subtitle: "Each app keeps its own volume for speakers, headphones and other outputs.") {
                            AccentToggle(title: "Remember volume per output", isOn: $store.rememberLevelsPerOutput)
                        }
                        SettingsRow(title: "Scene during calls",
                                    subtitle: store.scenes.isEmpty
                                        ? "Save a scene first, for example with your music at 20%."
                                        : "Applied when a call starts, to the apps in the scene only. Everything goes back when the call ends.") {
                            if !store.scenes.isEmpty {
                                Picker("Scene during calls", selection: $store.callSceneID) {
                                    Text("None").tag(UUID?.none)
                                    ForEach(store.scenes) { scene in
                                        Text(scene.name).tag(UUID?.some(scene.id))
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .fixedSize()
                            }
                        }
                        SettingsRow(title: "Match microphone to output",
                                    subtitle: "When an app's sound and microphone are on different devices, switch your Mac's microphone to match, then back after the call. This changes the microphone for every app that follows the Mac's setting.") {
                            AccentToggle(title: "Match microphone to output", isOn: $store.echoAutoSwitchInput)
                        }
                        SettingsRow(title: "Echo warnings",
                                    subtitle: store.echoIgnored.isEmpty
                                        ? "Knobb warns when a call may echo."
                                        : "Turned off for \(store.echoIgnored.count) app\(store.echoIgnored.count == 1 ? "" : "s").") {
                            if !store.echoIgnored.isEmpty {
                                PillButton(title: "Reset", label: "Turn echo warnings back on for every app",
                                           action: { store.echoIgnored = [] })
                            }
                        }
                        SettingsRow(title: "Safari extension",
                                    subtitle: store.safari.isEnabled == true
                                        ? "On. Volume per website, scenes in Safari's toolbar, and the tabs making sound."
                                        : "Volume per website, scenes in Safari's toolbar, and the tabs making sound. Turn it on in Safari.") {
                            PillButton(title: "Open", label: "Open Safari extension settings",
                                       action: store.safari.openSafariSettings)
                        }
                        .onAppear { store.safari.checkEnabled() }
                        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                            store.safari.checkEnabled()
                        }
                        SettingsRow(title: "Audio access", subtitle: accessSubtitle, showsDivider: false) {
                            HStack(spacing: 8) {
                                PillButton(title: "Open", label: "Open audio access settings",
                                           action: AudioHelper.openAccessSettings)
                                PillButton(title: "Test", label: "Test audio access",
                                           isDisabled: store.accessChecker.status == .notAsked
                                                || store.accessChecker.status == .checking,
                                           action: store.accessChecker.test)
                            }
                        }
                    }
                    .padding(.top, 14)

                    Text("Shortcuts")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.top, 18)

                    VStack(spacing: 0) {
                        ShortcutRow(title: "Open Knobb panel", name: .openPanel)
                        ShortcutRow(title: "Front app volume up", name: .frontAppVolumeUp)
                        ShortcutRow(title: "Front app volume down", name: .frontAppVolumeDown)
                        ShortcutRow(title: "Front app mute", name: .frontAppMute,
                                    showsDivider: !store.scenes.isEmpty)
                        if !store.scenes.isEmpty {
                            Text("Scenes")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.secondaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 12)
                            ForEach(store.scenes) { scene in
                                ShortcutRow(title: "Switch to \(scene.name)", name: .scene(scene.id),
                                            showsDivider: scene.id != store.scenes.last?.id)
                            }
                        }
                    }
                    .padding(.top, 6)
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

/// A shortcut label with its recorder. The recorder is a native control inside the themed screen.
private struct ShortcutRow: View {
    let title: String
    let name: KeyboardShortcuts.Name
    var showsDivider = true

    var body: some View {
        SettingsRow(title: title, showsDivider: showsDivider) {
            ShortcutField(name: name, label: title)
        }
    }
}

/// Flat shortcut box: the keys in bold between two thin vertical lines. Click it, then press the keys.
/// Esc cancels, Delete clears. Replaces the rounded native recorder; storage is still KeyboardShortcuts'.
private struct ShortcutField: View {
    let name: KeyboardShortcuts.Name
    let label: String

    @State private var shortcut: KeyboardShortcuts.Shortcut?
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        Button(action: toggleRecording) {
            Text(isRecording ? "Press keys…" : (shortcut?.description ?? "Not set"))
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(shortcut == nil && !isRecording ? Theme.secondaryText : Theme.primaryText)
                .lineLimit(1)
                .frame(minWidth: 84)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(Theme.surface)
                .overlay(alignment: .leading) { edge }
                .overlay(alignment: .trailing) { edge }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) shortcut")
        .accessibilityValue(shortcut?.description ?? "Not set")
        .onAppear { shortcut = KeyboardShortcuts.getShortcut(for: name) }
        .onDisappear(perform: stopRecording)
        // Recording pauses every Knobb shortcut, so it must not outlive the user's attention.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            stopRecording()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            stopRecording()
        }
    }

    private var edge: some View {
        Rectangle()
            .fill(isRecording ? Theme.accent : Theme.primaryText.opacity(0.7))
            .frame(width: 1)
    }

    private func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    /// Stops the field that is recording now, so only one records at a time.
    private static var stopCurrent: (() -> Void)?

    private func startRecording() {
        Self.stopCurrent?()
        Self.stopCurrent = stopRecording
        isRecording = true
        // Pause every global shortcut so the keys being recorded don't trigger anything.
        KeyboardShortcuts.isEnabled = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch event.keyCode {
            case 53: // Esc
                stopRecording()
            case 51, 117: // Delete, forward delete
                KeyboardShortcuts.setShortcut(nil, for: name)
                shortcut = nil
                stopRecording()
            default:
                // A shortcut needs Command, Control or Option, so typing can't be hijacked: Shift alone is
                // just a capital letter. Function keys type nothing, so for those Shift is enough.
                let isFunctionKey = event.specialKey.map {
                    (NSEvent.SpecialKey.f1.rawValue...NSEvent.SpecialKey.f35.rawValue).contains($0.rawValue)
                } ?? false
                let allowed: NSEvent.ModifierFlags = isFunctionKey
                    ? [.command, .control, .option, .shift] : [.command, .control, .option]
                if let new = KeyboardShortcuts.Shortcut(event: event),
                   !new.modifiers.isDisjoint(with: allowed) {
                    KeyboardShortcuts.setShortcut(new, for: name)
                    shortcut = new
                    stopRecording()
                }
            }
            return nil
        }
    }

    private func stopRecording() {
        guard isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        KeyboardShortcuts.isEnabled = true
        isRecording = false
        Self.stopCurrent = nil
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

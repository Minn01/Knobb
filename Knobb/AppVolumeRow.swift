import SwiftUI

/// One row: icon + name, divider, slider, optional percentage, mute button.
struct AppVolumeRow: View {
    var store: AppVolumeStore
    let app: AppAudioItem
    /// Hidden apps are shown dimmed, with a "Show this app" menu.
    var isHiddenRow = false

    /// True while the percentage is being typed in. Clicking the number starts it.
    @State private var isEditingPercent = false

    private var isMuted: Bool { store.muted.contains(app.id) }
    private var isPinned: Bool { store.pinned.contains(app.id) }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                AppIconView(icon: app.icon)
                Text(app.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(Theme.secondaryText)
                        .accessibilityLabel("Pinned")
                }
                if let uid = store.outputs[app.id] {
                    let info = store.outputInfo(for: uid)
                    Image(systemName: info.symbol)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.secondaryText)
                        .help(info.name)
                        .accessibilityLabel("Plays on \(info.name)")
                }
                Spacer(minLength: 0)
            }
            .frame(width: 98, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { app.bringToFront() }
            .help("Show \(app.name)")
            .accessibilityAction(named: "Show \(app.name)") { app.bringToFront() }

            Rectangle()
                .fill(Theme.divider)
                .frame(width: 1, height: 28)

            VolumeSlider(value: Binding(get: { store.level(for: app.id) },
                                        set: { store.setLevel($0, for: app.id) }),
                         maxValue: store.allowBoost ? 2 : 1,
                         label: "\(app.name) volume")
                .opacity(isMuted ? 0.4 : 1)

            if store.showPercentages { percentage }

            Button {
                store.toggleMute(app.id)
            } label: {
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .frame(width: 22)
                    .foregroundStyle(isMuted ? Theme.accent : Theme.primaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isMuted ? "Unmute \(app.name)" : "Mute \(app.name)")

            Menu {
                outputMenu
                Divider()
                callBoostMenu
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(Theme.secondaryText)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("\(app.name) output and call boost")
        }
        .font(.system(size: 13))
        .frame(height: 56)
        .opacity(isHiddenRow ? 0.5 : (app.isPlaying ? 1 : 0.55))
        .contextMenu { actions }
    }

    private var percentValue: Int { Int((store.level(for: app.id) * 100).rounded()) }

    /// The percentage looks like plain text. Click it to type an exact value; Return or clicking
    /// elsewhere applies it, Esc cancels.
    @ViewBuilder private var percentage: some View {
        if isEditingPercent {
            HStack(spacing: 0) {
                InlineNameField(text: "\(percentValue)",
                                font: .monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                                alignment: .right,
                                onCommit: commitPercent,
                                onCancel: { isEditingPercent = false })
                    .frame(width: 26, height: 18)
                Text("%")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(width: 36, alignment: .trailing)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.accent).frame(height: 1) }
        } else {
            Text("\(percentValue)%")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 36, alignment: .trailing)
                .contentShape(Rectangle())
                .onTapGesture { isEditingPercent = true }
                .help("Click to type a percentage")
                .accessibilityLabel("\(app.name) volume percentage")
                .accessibilityValue("\(percentValue) percent")
                .accessibilityAddTraits(.isButton)
        }
    }

    private func commitPercent(_ text: String) {
        isEditingPercent = false
        let digits = text.filter(\.isNumber)
        guard let typed = Int(digits) else { return }
        let limit = store.allowBoost ? 200 : 100
        store.setLevel(Double(min(typed, limit)) / 100, for: app.id)
    }

    /// Output choices: Default, every connected device, and a saved device that is unplugged (disabled).
    @ViewBuilder private var outputMenu: some View {
        let current = store.outputs[app.id]
        let devices = store.outputMonitor.devices
        Button { store.setOutput(nil, for: app.id) } label: {
            if current == nil { Label("Default (follows system)", systemImage: "checkmark") }
            else { Text("Default (follows system)") }
        }
        Divider()
        ForEach(devices) { device in
            Button { store.setOutput(device, for: app.id) } label: {
                if current == device.uid { Label(device.name, systemImage: "checkmark") }
                else { Text(device.name) }
            }
        }
        if let current, !devices.contains(where: { $0.uid == current }) {
            Button {} label: {
                Label("\(store.outputInfo(for: current).name) (not connected)",
                      systemImage: "checkmark")
            }
            .disabled(true)
        }
    }

    /// Extra gain while the app is on a call (using the microphone). macOS lowers other audio during a
    /// call, so a tapped call would otherwise sound much quieter than its slider says.
    @ViewBuilder private var callBoostMenu: some View {
        let current = store.callBoostDB(for: app.id)
        Menu("Call boost") {
            ForEach(AppVolumeStore.callBoostChoices, id: \.self) { db in
                Button {
                    store.setCallBoost(db, for: app.id)
                } label: {
                    let text = db == 0 ? "Off" : "+\(Int(db)) dB"
                    if db == current { Label(text, systemImage: "checkmark") } else { Text(text) }
                }
            }
        }
    }

    /// The right-click menu.
    @ViewBuilder private var actions: some View {
        if isHiddenRow {
            Button("Show this app") { store.unhide(app.id) }
        } else {
            Button(isPinned ? "Unpin" : "Pin to top") { store.togglePin(app.id) }
            Button("Hide this app") { store.hide(app.id) }
        }
        Divider()
        Button("Reset to 100%") { store.reset(app.id) }
    }
}

/// App icon tile: a plain grey rounded square for now.
struct AppIconView: View {
    var icon: Image?

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Theme.iconTile)
            .frame(width: 22, height: 22)
            .overlay {
                if let icon { icon.resizable().scaledToFit().padding(2) }
            }
            .accessibilityHidden(true)
    }
}

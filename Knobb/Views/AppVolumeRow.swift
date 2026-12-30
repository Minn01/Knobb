import SwiftUI

/// One row: icon + name, divider, slider, optional percentage, mute button.
struct AppVolumeRow: View {
    var store: AppVolumeStore
    let app: AppAudioItem
    /// Hidden apps are shown dimmed, with a "Show this app" menu.
    var isHiddenRow = false

    /// True while the percentage is being typed in. Clicking the number starts it.
    @State private var isEditingPercent = false
    @State private var isShowingCallBoost = false
    @State private var isShowingTabs = false

    private var isMuted: Bool { store.muted.contains(app.id) }
    private var isPinned: Bool { store.pinned.contains(app.id) }

    /// Tabs playing in Safari, from the Safari extension. Empty for every other app.
    private var tabs: [SafariTab] { app.id == SafariSiteMonitor.safariID ? store.safari.tabs : [] }

    var body: some View {
        VStack(spacing: 0) {
            strip
            if isShowingTabs, !tabs.isEmpty {
                VStack(spacing: 0) {
                    ForEach(tabs) { SafariTabRow(link: store.safari, tab: $0) }
                }
                .padding(.leading, 28)
                .padding(.bottom, 8)
            }
        }
    }

    private var strip: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                AppIconView(icon: app.icon)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                    callBoostIndicator
                    tabsIndicator
                }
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
                Button("Call boost…") { isShowingCallBoost = true }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(Theme.secondaryText)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("\(app.name) output and call boost")
            .popover(isPresented: $isShowingCallBoost, arrowEdge: .trailing) {
                CallBoostPanel(store: store, app: app)
            }
        }
        .font(.system(size: 13))
        .frame(height: 56)
        .opacity(isHiddenRow ? 0.5 : (app.isPlaying ? 1 : 0.55))
        .contextMenu { actions }
    }

    /// "2 tabs" under Safari's name. Click it to see which ones.
    @ViewBuilder private var tabsIndicator: some View {
        if !tabs.isEmpty {
            let text = tabs.count == 1 ? "1 tab" : "\(tabs.count) tabs"
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isShowingTabs.toggle() }
            } label: {
                HStack(spacing: 3) {
                    Text(text)
                    Image(systemName: isShowingTabs ? "chevron.down" : "chevron.right")
                        .font(.system(size: 7, weight: .bold))
                }
                .font(.system(size: 10))
                .foregroundStyle(Theme.secondaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show the tabs making sound")
            .accessibilityLabel("\(text) making sound")
            .accessibilityValue(isShowingTabs ? "Shown" : "Hidden")
        }
    }

    /// "Auto +14 dB" while a call boost is applied, so a volume change during a call has a visible reason.
    @ViewBuilder private var callBoostIndicator: some View {
        if let db = store.appliedCallBoost[app.id], abs(db) >= 0.5 {
            let value = Int(db.rounded())
            let amount = value > 0 ? "+\(value) dB" : "\(value) dB"
            let text = store.isCallBoostAuto(app.id) ? "Auto \(amount)" : "Boost \(amount)"
            Button { isShowingCallBoost = true } label: {
                Text(text)
                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .help("Call boost: macOS turns audio down during calls, and Knobb makes up for it. Click to adjust.")
            .accessibilityLabel("\(app.name) call boost \(amount)")
        }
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
        // Clicking away without typing commits the rounded number that was shown; that isn't a change.
        guard let typed = PercentInput.parse(text), typed != Double(percentValue) else { return }
        store.setLevel(min(typed, store.allowBoost ? 200 : 100) / 100, for: app.id)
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

/// A Safari tab that's playing or muted. Click it to jump to the tab.
private struct SafariTabRow: View {
    let link: SafariLink
    let tab: SafariTab
    @State private var isHovered = false

    private var title: String { [tab.title, tab.host].first { !$0.isEmpty } ?? "Tab in Safari" }

    var body: some View {
        HStack(spacing: 8) {
            Button { link.show(tab) } label: {
                HStack(spacing: 8) {
                    Text(title)
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if !tab.host.isEmpty, title != tab.host {
                        Text(tab.host)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .help("Go to this tab")
            .accessibilityLabel("Go to \(title)")

            Button { link.toggleMute(tab) } label: {
                Image(systemName: tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(tab.isMuted ? Theme.accent : Theme.secondaryText)
                    .frame(width: 22, height: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(tab.isMuted ? "Unmute \(title)" : "Mute \(title)")
        }
        .buttonStyle(.plain)
        .font(.system(size: 12))
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(isHovered ? Theme.line : .clear, in: RoundedRectangle(cornerRadius: 7))
        .onHover { isHovered = $0 }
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

import SwiftUI

/// One row: icon + name, divider, slider, optional percentage, mute button.
struct AppVolumeRow: View {
    var store: AppVolumeStore
    let app: AppAudioItem
    /// Hidden apps are shown dimmed, with a "Show this app" menu.
    var isHiddenRow = false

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
                Spacer(minLength: 0)
            }
            .frame(width: 98, alignment: .leading)

            Rectangle()
                .fill(Theme.divider)
                .frame(width: 1, height: 28)

            VolumeSlider(value: Binding(get: { store.level(for: app.id) },
                                        set: { store.setLevel($0, for: app.id) }),
                         maxValue: store.allowBoost ? 2 : 1,
                         label: "\(app.name) volume")
                .opacity(isMuted ? 0.4 : 1)

            if store.showPercentages {
                Text("\(Int((store.level(for: app.id) * 100).rounded()))%")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 36, alignment: .trailing)
            }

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
                actions
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(Theme.secondaryText)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("\(app.name) options")
        }
        .font(.system(size: 13))
        .frame(height: 56)
        .opacity(isHiddenRow ? 0.5 : (app.isPlaying ? 1 : 0.55))
        .contextMenu { actions }
    }

    /// Shared by the options dropdown and the right-click menu.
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

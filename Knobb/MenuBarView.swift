import SwiftUI
import AppKit

/// Menu bar content. Deliberately plain and native: system colors, system Slider, SF Symbols.
struct MenuBarView: View {
    var store: AppVolumeStore
    @Environment(\.openWindow) private var openWindow

    private let rowHeight: CGFloat = 32
    private let maxListHeight: CGFloat = 320

    var body: some View {
        VStack(spacing: 0) {
            if store.visibleApps.isEmpty {
                Text(store.apps.isEmpty ? "Nothing is playing" : "All apps are hidden")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 56)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(store.visibleApps) { app in
                            MenuBarRow(store: store, app: app)
                                .frame(height: rowHeight)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                }
                .scrollIndicators(.never)
                .frame(height: min(CGFloat(store.visibleApps.count) * rowHeight + 12, maxListHeight))
            }

            Divider()

            if !store.scenes.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Scenes")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 2)
                    ForEach(store.scenes) { scene in
                        MenuBarButton(title: scene.name, isChecked: store.activeSceneID == scene.id) {
                            store.applyScene(scene.id)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.top, 8)
                .padding(.bottom, 2)
                Divider().padding(.top, 4)
            }

            VStack(alignment: .leading, spacing: 0) {
                MenuBarButton(title: "Open Knobb…") { show(nil) }
                MenuBarButton(title: "Settings…") { show(.settings) }
                MenuBarButton(title: "Quit Knobb") { NSApplication.shared.terminate(nil) }
            }
            .padding(6)
        }
        .frame(width: 280)
    }

    /// Opens or focuses the main window, optionally on a given screen.
    private func show(_ screen: AppScreen?) {
        store.requestedScreen = screen
        openWindow(id: "main")
        NSApplication.shared.activate()
    }
}

private struct MenuBarRow: View {
    var store: AppVolumeStore
    let app: AppAudioItem

    private var isMuted: Bool { store.muted.contains(app.id) }

    var body: some View {
        HStack(spacing: 8) {
            // Clicking the icon or name brings a running app to the front.
            HStack(spacing: 8) {
                Group {
                    if let icon = app.icon {
                        icon.resizable().scaledToFit()
                    } else {
                        Image(systemName: "app.dashed").foregroundStyle(.secondary)
                    }
                }
                .frame(width: 16, height: 16)

                Text(app.name)
                    .lineLimit(1)
                    .frame(width: 68, alignment: .leading)
            }
            .contentShape(Rectangle())
            .onTapGesture { app.bringToFront() }
            .help("Show \(app.name)")

            Slider(value: Binding(get: { store.level(for: app.id) },
                                  set: { store.setLevel($0, for: app.id) }),
                   in: 0...(store.allowBoost ? 2 : 1))
                .controlSize(.small)
                .disabled(isMuted)
                .accessibilityLabel("\(app.name) volume")

            if store.showPercentages {
                Text("\(Int((store.level(for: app.id) * 100).rounded()))%")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
            }

            Button {
                store.toggleMute(app.id)
            } label: {
                Image(systemName: isMuted ? "speaker.slash" : "speaker.wave.2")
                    .frame(width: 18)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isMuted ? "Unmute \(app.name)" : "Mute \(app.name)")
        }
        .opacity(app.isPlaying ? 1 : 0.55)
    }
}

/// Full-width plain button with a hover highlight, like a menu item.
private struct MenuBarButton: View {
    let title: String
    var isChecked = false
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                if isChecked { Image(systemName: "checkmark") }
            }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(isHovering ? Color.primary.opacity(0.1) : .clear,
                            in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

#Preview {
    MenuBarView(store: AppVolumeStore())
}

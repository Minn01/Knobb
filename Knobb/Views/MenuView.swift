import SwiftUI

/// Main menu screen.
struct MenuView: View {
    var activeSceneName: String?
    var onShowAppVolume: () -> Void
    var onShowScenes: () -> Void
    var onShowSettings: () -> Void
    var onShowHelp: () -> Void

    var body: some View {
        // The knob, title and App volume button sit centered in the window;
        // the corner buttons and footer are pinned to the edges.
        VStack(spacing: 0) {
            KnobView()

            Text("Knobb")
                .font(.system(size: 38, weight: .bold))
                .tracking(-1.2)
                .foregroundStyle(Theme.primaryText)
                .padding(.top, 4)

            Text("Every app gets its own volume. Nothing else.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)
                .padding(.top, 6)

            Button(action: onShowAppVolume) {
                HStack(spacing: 12) {
                    Image(systemName: "speaker.wave.1")
                    Text("App volumes").fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "chevron.right").fontWeight(.semibold)
                }
                .font(.system(size: 15))
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .frame(maxWidth: 280)
                .frame(height: 58)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.buttonRadius))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("App volume")
            .padding(.top, 26)

            // Same size and colours as App volume.
            Button(action: onShowScenes) {
                HStack(spacing: 12) {
                    Image(systemName: "square.stack.3d.up")
                    Text("Scenes").fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "chevron.right").fontWeight(.semibold)
                }
                .font(.system(size: 15))
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .frame(maxWidth: 280)
                .frame(height: 58)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.buttonRadius))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Scenes")
            .padding(.top, 10)

            Text(activeSceneName.map { "Active: \($0)" } ?? " ")
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .padding(.top, 8)
                .opacity(activeSceneName == nil ? 0 : 1)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            VStack(spacing: 10) {
                CircleIconButton(systemName: "slider.horizontal.3", label: "Settings", action: onShowSettings)
                CircleIconButton(systemName: "questionmark", label: "Help", action: onShowHelp)
            }
            .padding(20)
        }
        .overlay(alignment: .bottom) {
            HStack {
                Text(HelpContent.versionText)
                Spacer()
                Button("Quit Knobb") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.plain)
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.secondaryText)
            .padding(20)
        }
    }
}

private struct CircleIconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14))
                .foregroundStyle(Theme.primaryText)
                .frame(width: 40, height: 40)
                .background(Theme.circleButton, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

#Preview {
    MenuView(activeSceneName: "Call", onShowAppVolume: {}, onShowScenes: {}, onShowSettings: {}, onShowHelp: {})
        .frame(width: 360, height: 560)
        .background(Theme.background)
}

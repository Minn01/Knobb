import SwiftUI

/// One-screen welcome, shown on the very first launch (and from Help).
struct WelcomeView: View {
    @Bindable var store: AppVolumeStore
    var onStart: () -> Void

    @State private var showAccessInfo = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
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
                        .padding(.top, 6)

                    VStack(alignment: .leading, spacing: 14) {
                        FeatureLine(symbol: "speaker.wave.2", text: "Turn any app up or down")
                        FeatureLine(symbol: "headphones", text: "Send apps to different speakers or headphones")
                        FeatureLine(symbol: "square.stack.3d.up", text: "Save setups as scenes")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.top, 26)

                    Text("macOS will ask for audio access the first time you move a slider.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 24)
                        .padding(.top, 22)

                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) { showAccessInfo.toggle() }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: showAccessInfo ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                Text("What does Knobb access?")
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.primaryText)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if showAccessInfo {
                            Text("Knobb receives the sound other apps play so it can change their volume or send it to another device. It never records, saves or sends audio anywhere. It can't hear your microphone.")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.top, 14)
                }
                .padding(.top, 8)
            }
            .scrollIndicators(.hidden)

            Toggle(isOn: $store.launchAtLogin) {
                Text("Open Knobb at login")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.primaryText)
            }
            .toggleStyle(.checkbox)
            .padding(.top, 12)

            Button(action: onStart) {
                Text("Get started")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: 280)
                    .frame(height: 52)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.buttonRadius))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Get started")
            .padding(.top, 14)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FeatureLine: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(Theme.accent)
                .frame(width: 30, height: 30)
                .background(Theme.circleButton, in: Circle())
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Theme.primaryText)
        }
    }
}

#Preview {
    WelcomeView(store: AppVolumeStore()) {}
        .frame(width: 360, height: 560)
        .background(Theme.background)
}

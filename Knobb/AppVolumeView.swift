import SwiftUI

/// "Adjust the volume" screen listing apps making sound.
struct AppVolumeView: View {
    var store: AppVolumeStore
    var onBack: () -> Void

    @State private var showHidden = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BackButton(action: onBack)

            Text("Adjust the volume")
                .font(.system(size: 26, weight: .bold))
                .tracking(-0.6)
                .foregroundStyle(Theme.primaryText)
                .padding(.top, 14)

            Text("Apps making sound right now")
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 2)

            if store.audioAccessDenied {
                AccessNotice()
                    .padding(.top, 14)
            }

            if store.apps.isEmpty {
                EmptyAppsView()
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        if store.visibleApps.isEmpty {
                            Text("All apps are hidden")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.secondaryText)
                                .frame(maxWidth: .infinity, minHeight: 56)
                        }
                        ForEach(store.visibleApps) { app in
                            AppVolumeRow(store: store, app: app)
                        }
                        if !store.hiddenApps.isEmpty {
                            hiddenHeader
                            if showHidden {
                                ForEach(store.hiddenApps) { app in
                                    AppVolumeRow(store: store, app: app, isHiddenRow: true)
                                }
                            }
                        }
                    }
                    .padding(.top, 16)
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(20)
    }

    private var hiddenHeader: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { showHidden.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: showHidden ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                Text("Hidden (\(store.hiddenApps.count))")
                Spacer()
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.secondaryText)
            .frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Hidden apps, \(store.hiddenApps.count)")
    }
}

/// Shown when macOS audio access seems to be off.
private struct AccessNotice: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Theme.accent)
            Text("Audio access needed")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.primaryText)
            Spacer()
            Button("Open", action: AudioHelper.openAccessSettings)
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.primaryText)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Theme.segmentBackground, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 1))
                .accessibilityLabel("Open audio access settings")
        }
        .padding(12)
        .background(Theme.circleButton, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Shown when no app is making sound.
struct EmptyAppsView: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "speaker.slash")
                .font(.system(size: 20))
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 56, height: 56)
                .background(Theme.circleButton, in: Circle())

            Text("Nothing is playing")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.primaryText)
                .padding(.top, 6)

            Text("Play sound in any app and it will show up here.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// "← Menu" link shared by sub-screens.
struct BackButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left")
                Text("Menu")
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.primaryText)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back to menu")
    }
}

#Preview("With apps") {
    AppVolumeView(store: AppVolumeStore()) {}
        .frame(width: 360, height: 560)
        .background(Theme.background)
}

#Preview("Nothing playing") {
    AppVolumeView(store: AppVolumeStore(apps: [])) {}
        .frame(width: 360, height: 560)
        .background(Theme.background)
}

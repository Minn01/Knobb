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

            if store.accessChecker.showsProblem {
                AccessNotice(checker: store.accessChecker)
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

            if hasChanges {
                HStack {
                    Spacer()
                    PillButton(title: "Reset all to default",
                               label: "Reset every app to 100%, unmuted, default output") {
                        withAnimation { store.resetAll() }
                    }
                    Spacer()
                }
                .padding(.top, 12)
            }
        }
        .padding(20)
    }

    /// True when any app is off 100%, muted or routed away from Default, i.e. when Knobb is touching it.
    private var hasChanges: Bool {
        store.levels.values.contains { $0 != 1 } || !store.muted.isEmpty || !store.outputs.isEmpty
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

/// Shown when the audio access self-test fails.
private struct AccessNotice: View {
    var checker: AudioAccessChecker
    @State private var showWhy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(Theme.accent)
                Text("Knobb can't adjust audio yet")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
            }

            HStack(spacing: 8) {
                PillButton(title: "Open Settings", label: "Open audio access settings",
                           action: AudioHelper.openAccessSettings)
                PillButton(title: "Test again", label: "Test audio access again",
                           showsSpinner: checker.status == .checking,
                           isDisabled: checker.status == .checking,
                           action: checker.test)
            }

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showWhy.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showWhy ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Why?")
                }
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showWhy {
                Text("macOS needs to let Knobb receive each app's sound so it can change the volume. Turn on Knobb under System Audio Recording Only. If it's already on, turn it off and on again, then press Test again.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.circleButton, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Small outlined button used for the access actions.
struct PillButton: View {
    let title: String
    var label: String? = nil
    var showsSpinner = false
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if showsSpinner { ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 12, height: 12) }
                Text(title)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Theme.primaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Theme.segmentBackground, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 1))
            .opacity(isDisabled ? 0.5 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(label ?? title)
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
    /// Where the button goes back to.
    var title: String = "Menu"
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left")
                Text(title)
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.primaryText)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back to \(title.lowercased())")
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

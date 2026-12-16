import SwiftUI

/// One-screen welcome, shown on the very first launch (and from Help).
struct WelcomeView: View {
    @Bindable var store: AppVolumeStore
    var onStart: () -> Void

    @State private var showAccessInfo = false

    private var audioStatus: PermissionRow.Status {
        switch store.accessChecker.status {
        case .works: .done
        case .checking: .checking
        case .notAsked, .notWorking: .todo
        }
    }

    /// The first click makes macOS show its audio prompt. If that was already answered or dismissed,
    /// it opens the right page of System Settings.
    private func requestAudioAccess() {
        switch store.accessChecker.status {
        case .notAsked: store.accessChecker.requestFirstTime()
        case .notWorking: AudioHelper.openAccessSettings()
        case .checking, .works: break
        }
    }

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

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Allow access")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondaryText)
                        PermissionRow(title: "Audio access",
                                      detail: "Needed to change other apps' volume.",
                                      hint: "Privacy & Security → Screen & System Audio Recording → turn on Knobb",
                                      status: audioStatus,
                                      action: requestAudioAccess)
                        PermissionRow(title: "Accessibility (optional)",
                                      detail: "Lets the Mac's volume keys change the front app's volume, with “Keep system volume at 100%” on.",
                                      hint: "Privacy & Security → Accessibility → turn on Knobb",
                                      status: store.mediaKeys?.hasAccessibility == true ? .done : .todo,
                                      action: { store.mediaKeys?.requestAccessibility() })
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                            Text("Knobb receives the sound other apps play so it can change their volume or send it to another device. It never records, saves or sends audio anywhere. It can't hear your microphone. Accessibility is only used to catch the Mac's volume keys; Knobb doesn't read anything you type.")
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

/// One step of the checklist. Click it to allow it; while it isn't done it also says where it lives in
/// System Settings, and it ticks itself once macOS has allowed it.
private struct PermissionRow: View {
    enum Status { case todo, checking, done }

    let title: String
    let detail: String
    /// Where to find it in System Settings.
    let hint: String
    let status: Status
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                icon
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.primaryText)
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if status == .todo {
                        Text(hint)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(status != .todo)
        .accessibilityLabel(title)
        .accessibilityValue(status == .done ? "Allowed" : (status == .checking ? "Checking" : "Not allowed yet"))
        .accessibilityHint(status == .todo ? "Opens the permission. \(hint)" : "")
    }

    @ViewBuilder private var icon: some View {
        switch status {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(Theme.accent)
        case .checking:
            ProgressView().controlSize(.small)
        case .todo:
            Image(systemName: "circle")
                .font(.system(size: 18))
                .foregroundStyle(Theme.secondaryText)
        }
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

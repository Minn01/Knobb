import SwiftUI

/// Per-app call boost. macOS turns other audio down during a call, including the copy Knobb plays once
/// it taps the call app. Auto (the default) measures that and makes up for it; the slider fine-tunes on
/// top. With Auto off, the slider is the whole boost.
struct CallBoostPanel: View {
    var store: AppVolumeStore
    let app: AppAudioItem

    private var isAuto: Bool { store.isCallBoostAuto(app.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Call boost")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.primaryText)
            Text("macOS turns other audio down during calls, including \(app.name) once Knobb changes its volume. This brings it back up.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text("Adjust automatically")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.primaryText)
                Spacer()
                Toggle("Adjust automatically", isOn: Binding(get: { isAuto },
                                                             set: { store.setCallBoostAuto($0, for: app.id) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(Theme.accent)
            }

            if isAuto {
                Text(statusText)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(isAuto ? "Fine-tune" : "Boost")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.primaryText)
                    Spacer()
                    Text(Self.format(sliderValue))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                }
                Slider(value: Binding(get: { sliderValue },
                                      set: { store.setCallBoostSlider($0.rounded(), for: app.id) }),
                       in: AppVolumeStore.callBoostRange, step: 1)
                    .tint(Theme.accent)
                    .controlSize(.small)
                    .accessibilityLabel(isAuto ? "\(app.name) call boost fine-tune" : "\(app.name) call boost")
                    .accessibilityValue(Self.format(sliderValue))
            }

            HStack {
                Spacer()
                Button("Reset") { store.setCallBoostSlider(isAuto ? 0 : AppVolumeStore.defaultCallBoostDB, for: app.id) }
                    .controlSize(.small)
                    .disabled(sliderValue == (isAuto ? 0 : AppVolumeStore.defaultCallBoostDB))
            }
        }
        .padding(16)
        .frame(width: 260)
    }

    private var sliderValue: Double { store.callBoostSliderDB(for: app.id) }

    private var statusText: String {
        if let duck = store.liveCallDuck[app.id] {
            return duck < 0.5 ? "On a call: macOS isn't lowering it right now."
                : "On a call: macOS is lowering it by \(Int(duck.rounded())) dB. Knobb is making up for that."
        }
        return "Measured during each call. Until the first reading: \(Self.format(store.learnedCallDuckDB(for: app.id)))."
    }

    private static func format(_ db: Double) -> String {
        let value = Int(db.rounded())
        return value > 0 ? "+\(value) dB" : "\(value) dB"
    }
}

#Preview {
    CallBoostPanel(store: AppVolumeStore(), app: FakeData.apps[0])
        .background(Theme.background)
}

import SwiftUI

/// Dial logo: a ring of tick marks, a round knob and one orange notch.
struct KnobView: View {
    private let tickCount = 36

    var body: some View {
        ZStack {
            ForEach(0..<tickCount, id: \.self) { index in
                Capsule()
                    .fill(Theme.primaryText.opacity(0.22))
                    .frame(width: 1.5, height: 5)
                    .offset(y: -47)
                    .rotationEffect(.degrees(Double(index) / Double(tickCount) * 360))
            }
            Circle()
                .fill(Theme.surface)
                .overlay(Circle().stroke(Theme.line, lineWidth: 1))
                .frame(width: 66, height: 66)
            Capsule()
                .fill(Theme.accent)
                .frame(width: 3.5, height: 12)
                .offset(y: -20)
                .rotationEffect(.degrees(38))
        }
        .frame(width: 104, height: 104)
        .accessibilityHidden(true)
    }
}

#Preview {
    KnobView().padding().background(Theme.background)
}

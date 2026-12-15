import SwiftUI
import AppKit

/// Thin custom slider with a round thumb. 1.0 is 100%.
/// Orange when off 100%, grey at exactly 100%, lighter orange past 100%.
struct VolumeSlider: View {
    @Binding var value: Double
    /// 1 normally, 2 when boost is allowed.
    var maxValue: Double = 1
    var label: String = "Volume"

    @State private var isSnapped = false
    @FocusState private var isFocused: Bool

    private let thumbSize: CGFloat = 14
    private let snapRange = 0.03

    private var isAtUnity: Bool { abs(value - 1) < 0.0005 }

    var body: some View {
        GeometryReader { proxy in
            let usable = proxy.size.width - thumbSize
            let shown = min(max(value, 0), maxValue)
            let x = { (v: Double) -> CGFloat in CGFloat(v / maxValue) * usable + thumbSize / 2 }
            let tint = isAtUnity ? Theme.neutralFill : Theme.accent

            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track).frame(height: 6)
                Capsule().fill(tint).frame(width: x(min(shown, 1)), height: 6)
                if shown > 1 {
                    Rectangle()
                        .fill(Theme.accentLight)
                        .frame(width: x(shown) - x(1), height: 6)
                        .offset(x: x(1))
                }
                if maxValue > 1 {
                    Rectangle()
                        .fill(Theme.secondaryText)
                        .frame(width: 1.5, height: 12)
                        .offset(x: x(1) - 0.75)
                }
                Circle()
                    .fill(tint)
                    .frame(width: thumbSize, height: thumbSize)
                    .offset(x: x(shown) - thumbSize / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        isFocused = true
                        let ratio = (drag.location.x - thumbSize / 2) / usable
                        var raw = min(max(Double(ratio) * maxValue, 0), maxValue)
                        if abs(raw - 1) <= snapRange {
                            raw = 1
                            if !isSnapped {
                                isSnapped = true
                                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
                            }
                        } else {
                            isSnapped = false
                        }
                        value = raw
                    }
                    .onEnded { _ in isSnapped = false }
            )
        }
        .frame(height: 20)
        // A clicked slider takes the keyboard focus: left/right arrows move it in 5% steps.
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { value = VolumeStep.next(from: value, delta: -0.05, maxLevel: maxValue); return .handled }
        .onKeyPress(.rightArrow) { value = VolumeStep.next(from: value, delta: 0.05, maxLevel: maxValue); return .handled }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int((min(max(value, 0), maxValue) * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 0.05 : -0.05
            value = min(max(value + step, 0), maxValue)
        }
    }
}

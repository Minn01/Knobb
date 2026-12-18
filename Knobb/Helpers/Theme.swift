import SwiftUI
import AppKit

extension Color {
    /// A color that resolves differently in light and dark appearance.
    init(light: Color, dark: Color) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(isDark ? dark : light)
        })
    }

    /// 0xRRGGBB
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }

    init(light: UInt32, dark: UInt32) {
        self.init(light: Color(hex: light), dark: Color(hex: dark))
    }
}

/// Shared adaptive colors and sizes for the Knobb UI.
enum Theme {
    static let background = Color(light: 0xF6F5F2, dark: 0x131417)
    /// Buttons, segmented control.
    static let surface = Color(light: 0xFFFFFF, dark: 0x1B1C21)
    static let primaryText = Color(light: 0x17181B, dark: 0xECECF0)
    static let secondaryText = Color(light: 0x6B6D76, dark: 0x8B8D97)
    static let line = Color(light: 0xE4E2DC, dark: 0x2A2C33)
    static let track = Color(light: 0xE4E2DC, dark: 0x26282E)
    static let accent = Color(light: 0xEE4A22, dark: 0xFF5A36)
    /// Part of the slider past 100%.
    static let accentLight = accent.opacity(0.55)
    static let onAccent = Color(hex: 0x170A05)

    // Aliases used by the views.
    static let neutralFill = secondaryText
    static let iconTile = Color(light: 0xD0CEC8, dark: 0x3A3C44)
    static let circleButton = surface
    static let border = line
    static let divider = line
    static let segmentBackground = surface
    static let segmentSelected = line

    static let popoverRadius: CGFloat = 16
    static let buttonRadius: CGFloat = 14
    static let segmentRadius: CGFloat = 12
}

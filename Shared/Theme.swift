import AppKit
import HealthyPawsKit
import SwiftUI

/// HealthyPaws' colours, each with a light and a dark version. The windows are standard macOS windows; these are what
/// HealthyPaws adds: its green, the panels things sit on, and a colour for how the Mac stands.
enum Theme {
    nonisolated static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: dynamicNS(light: light, dark: dark))
    }

    /// Nonisolated, like the colours it makes: SwiftUI resolves colours on its own threads too.
    nonisolated static func dynamicNS(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? hex(dark) : hex(light)
        }
    }

    nonisolated static func hex(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    static let canvas = dynamic(light: 0xF4F7F3, dark: 0x1B1D1B)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x242724)
    static let divider = dynamic(light: 0xDEE5DC, dark: 0x3A3F39)

    static let textPrimary = dynamic(light: 0x1D1F1D, dark: 0xE5E8E4)
    static let textSecondary = dynamic(light: 0x50584E, dark: 0xB0B8AD)

    /// HealthyPaws' green, from the logo.
    static let accent = dynamic(light: 0x1B9202, dark: 0x6FD655)
    /// The green for words and filled buttons: dark enough to read in light, light enough in dark.
    static let accentText = dynamic(light: 0x136609, dark: 0x8FE07A)
    static let caution = dynamic(light: 0x945300, dark: 0xF6C26B)
    static let alarm = dynamic(light: 0xBC201E, dark: 0xF28B82)
    static let alarmNS = dynamicNS(light: 0xBC201E, dark: 0xF28B82)
    /// A scan well past due: orange, between caution and alarm.
    static let overdue = dynamic(light: 0xC2470A, dark: 0xFF9F43)

    static func colour(_ mood: Health.Mood) -> Color {
        switch mood {
        case .good: accent
        case .caution: caution
        case .overdue: overdue
        case .alarm: alarm
        }
    }
}

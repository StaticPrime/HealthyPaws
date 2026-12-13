import AppKit
import HealthyPawsKit
import SwiftUI

/// HealthyPaws' colours, each with a light and a dark version. Settings and the sheets are standard macOS windows; these
/// are what HealthyPaws adds: its green, the panels things sit on, a colour for how the Mac stands, and the deep
/// backdrops the window's pages sit on.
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

    nonisolated static func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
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
    /// The window's tint, which its controls are filled with and white words and ticks are written on: 7.2:1 in light,
    /// 4.7:1 in dark, and 3.2:1 against a dark panel.
    static let tint = dynamic(light: 0x136609, dark: 0x23861A)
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

    // MARK: The window's backdrops

    // The window sits on a deep gradient, the same in light and dark: the one chosen in Settings (BackdropColor), or
    // with Rotating colors on, each page's own, below. On the lightest parts, the
    // top corner and the middle of the glow, and on a card there (white at 0.08 over it), white words read at 5.6:1 or
    // better and the softer white at 4.8:1.

    /// Home: a deep green.
    static let homeTop = Color(nsColor: hex(0x2E5A2A))
    static let homeBottom = Color(nsColor: hex(0x0C1F0B))
    /// Scan: a deep teal.
    static let scanTop = Color(nsColor: hex(0x0F6452))
    static let scanBottom = Color(nsColor: hex(0x052620))
    /// Mac Health: a deep berry.
    static let macHealthTop = Color(nsColor: hex(0x7A1E45))
    static let macHealthBottom = Color(nsColor: hex(0x290818))
    /// Profiles: a deep slate.
    static let profilesTop = Color(nsColor: hex(0x34485C))
    static let profilesBottom = Color(nsColor: hex(0x101820))
    /// Dog House: a deep amber-brown.
    static let dogHouseTop = Color(nsColor: hex(0x7A3E12))
    static let dogHouseBottom = Color(nsColor: hex(0x2B1205))
    /// History: a deep blue-teal.
    static let historyTop = Color(nsColor: hex(0x0E5566))
    static let historyBottom = Color(nsColor: hex(0x06232B))
    /// Statistics: a deep indigo.
    static let statisticsTop = Color(nsColor: hex(0x2F3F8F))
    static let statisticsBottom = Color(nsColor: hex(0x0C1233))
    /// Definitions: a deep violet.
    static let definitionsTop = Color(nsColor: hex(0x41307E))
    static let definitionsBottom = Color(nsColor: hex(0x140D2B))
    /// The light behind the pictures: HealthyPaws' green.
    static let glow = Color(nsColor: hex(0x6FD655))

    /// What a white paw button's words are written in (17:1 on it), and its paw (7.2:1).
    static let pawInk = Color(nsColor: hex(0x0C1F0B))
    static let pawPrint = Color(nsColor: hex(0x136609))
    /// A green paw button, top to bottom: white words on it read at 4.7:1 or better.
    static let buttonTop = Color(nsColor: hex(0x23861A))
    static let buttonBottom = Color(nsColor: hex(0x136609))
    /// An orange paw button, for the System Scan: white words on it read at 4.6:1 or better.
    static let orangeButtonTop = Color(nsColor: hex(0xC2530A))
    static let orangeButtonBottom = Color(nsColor: hex(0x9A3F05))
    /// A red paw button, for the Deep Scan: white words on it read at 5.6:1 or better.
    static let redButtonTop = Color(nsColor: hex(0xC8262A))
    static let redButtonBottom = Color(nsColor: hex(0x9E1A1D))

    /// Words on a backdrop.
    static let onBackdrop = Color.white
    static let onBackdropSecondary = Color.white.opacity(0.88)
    /// What cards on a backdrop are filled with.
    static let cardFill = Color.white.opacity(0.08)
    /// HealthyPaws' green for words on any backdrop or a card on it (4.6:1 or better).
    static let onBackdropAccent = Color(nsColor: hex(0xC0F7AC))
    /// Something that needs attention, on any backdrop (4.8:1 or better) or a dark note (5.9:1). On a card on every
    /// colour to choose from (4.6:1 or better), but with Rotating colors only on Mac Health's, Profiles', Dog House's,
    /// Statistics' and Definitions': Home's, Scan's and History's are too light.
    static let onBackdropCaution = Color(nsColor: hex(0xFFD48A))
    /// The symbol beside something that needs putting right soon, on a backdrop or a card on it (3:1 or better). Never
    /// for words: they stay white.
    static let onBackdropAlarm = Color(nsColor: hex(0xFFA99E))
}

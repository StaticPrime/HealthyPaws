import AppKit
import HealthyPawsKit
import SwiftUI

/// How the Mac stands, as a symbol in a tinted circle.
struct HealthBadge: View {
    let health: Health
    var size: CGFloat = 56

    var body: some View {
        Image(systemName: health.symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(Theme.colour(health.mood))
            .frame(width: size, height: size)
            .background(Circle().fill(Theme.colour(health.mood).opacity(0.14)))
            .accessibilityHidden(true)
    }
}

extension Health {
    /// The symbol for how the Mac stands, for a badge or an icon tile.
    var symbol: String {
        switch self {
        case .threats: "exclamationmark.triangle.fill"
        case .scanning: "pawprint.fill"
        case .needsDefinitions, .updatingDefinitions, .appUpdate: "arrow.down.circle.fill"
        case .needsFullDiskAccess: "lock.fill"
        case .oldDefinitions, .scanDue: "clock.fill"
        case .protectionOff: "shield.slash.fill"
        case .healthy: "checkmark"
        }
    }
}

enum Words {
    /// "Just now", "5 minutes ago", "yesterday"…
    static func ago(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "Never" }
        if now.timeIntervalSince(date) < 60 { return "Just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: now).capitalizedFirst
    }

    static func count(_ number: Int, _ noun: String) -> String {
        "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")"
    }

    /// "42 s", "3 min", "1 h 5 min".
    static func duration(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds.rounded())
        if whole < 60 { return "\(whole) s" }
        if whole < 3600 { return "\(whole / 60) min" }
        return "\(whole / 3600) h \(whole % 3600 / 60) min"
    }

    /// "Every Monday at 12:00 PM".
    static func timing(_ timing: ScanTiming) -> String {
        let time = Calendar.current.date(bySettingHour: timing.hour, minute: timing.minute, second: 0, of: Date())?
            .formatted(date: .omitted, time: .shortened) ?? "\(timing.hour):00"
        return switch timing.every {
        case .day: "Every day at \(time)"
        case .week: "Every \(Calendar.current.weekdaySymbols[(timing.weekday + 6) % 7]) at \(time)"
        case .month: "On the \(ordinal(timing.day)) of each month at \(time)"
        }
    }

    static func ordinal(_ number: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter.string(from: NSNumber(value: number)) ?? "\(number)"
    }

    /// "every day", "every week" or "every month".
    static func every(_ frequency: ScanTiming.Frequency) -> String { "every \(frequency.rawValue)" }

    /// A path with the home folder shortened.
    static func path(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

    /// The line saying what a scan is up to.
    static func doing(_ scan: ScanProgress) -> String {
        if scan.stopping { return "Stopping…" }
        if let pause = scan.pause { return pause.title }
        if let note = scan.note { return note }
        return scan.current.isEmpty ? "Sniffing around…" : path(scan.current)
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

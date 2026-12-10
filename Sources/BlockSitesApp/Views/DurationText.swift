import Foundation
import NullModeCore

/// User-facing duration and time strings shared by the window and the menu bar.
enum TimeFormatterBridge {
    static func countdown(_ seconds: TimeInterval) -> String {
        TimeFormatter.formatCountdown(seconds)
    }

    /// "25 min", "1 h", "1 h 30 min".
    static func short(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        switch (h, m) {
        case (0, _): return "\(m) min"
        case (_, 0): return "\(h) h"
        default: return "\(h) h \(m) min"
        }
    }

    /// "18:00" in the 24-hour clock, matching the design.
    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    /// "1 sitio", "4 sitios".
    static func sites(_ count: Int) -> String {
        count == 1 ? "1 sitio" : "\(count) sitios"
    }

    /// "1 app", "3 apps".
    static func apps(_ count: Int) -> String {
        count == 1 ? "1 app" : "\(count) apps"
    }

    /// "4 sitios y 2 apps", "4 sitios", "2 apps".
    static func targets(sites: Int, apps: Int) -> String {
        switch (sites, apps) {
        case (_, 0): return self.sites(sites)
        case (0, _): return self.apps(apps)
        default: return "\(self.sites(sites)) y \(self.apps(apps))"
        }
    }
}

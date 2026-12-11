import ActivityKit
import Foundation

/// Attributes for the optional lock-screen / Dynamic Island Live Activity.
///
/// There is deliberately no "is working now" flag: iOS has no way to see
/// whether anyone is at the Mac, and the detailed record this app reads is
/// the Mac's mirrored file, refreshed only when Sundial is opened here. The
/// activity therefore shows today's classified work *as last read*, with
/// `updatedAt` saying when that was. It never ticks, counts up, or claims
/// live presence the phone cannot know about.
///
/// Compiled into both the app and the widget extension targets.
struct WorkActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Classified work seconds for `day`, as last read from the record.
        var workSecondsToday: Double
        /// When the app last read that total. Shown on the activity so a
        /// stale number never dresses up as a live one.
        var updatedAt: Date
    }

    /// The day the total belongs to, `yyyy-MM-dd`. An activity whose day is
    /// not today is ended, never carried over.
    var day: String

    /// End of the current day in the local calendar: the stale date every
    /// update carries, so the system dims the activity at midnight instead
    /// of leaving yesterday's total up as if it were today's.
    static func endOfToday(_ now: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: 1,
                      to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
    }
}

import Foundation

/// Today's classified work seconds for displays that must not guess: the iOS
/// companion's Live Activity.
///
/// iOS only ever sees the record the Mac mirrored to the shared folder, so
/// there are exactly two honest sources, in order:
///
/// 1. The totals the companion classified itself from today's detailed
///    record. Zero here is a real zero — work has been looked for and none
///    was found yet.
/// 2. Today's row of `daily.csv`, when there is no detailed record (or the
///    detailed record in hand is for an earlier day).
///
/// Anything else is unknown, not zero: a day with no record loaded must not
/// be shown as 0s of work. Callers keep their last known value instead.
public enum TodayWork {
    public static func seconds(today: String, totalsDay: String, totals: Totals,
                               hasDetail: Bool, daily: [DailySummary]) -> TimeInterval? {
        if hasDetail, totalsDay == today {
            return max(0, totals.work)
        }
        guard let row = daily.first(where: { $0.date == today }) else { return nil }
        return max(0, row.work)
    }

    /// A Live Activity started for one day must never carry that day's total
    /// into the next: it ends on rollover rather than showing yesterday's
    /// number as today's.
    public static func shouldEnd(activityDay: String, today: String) -> Bool {
        activityDay != today
    }
}

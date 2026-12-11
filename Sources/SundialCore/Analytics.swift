import Foundation

/// Splits classified time into hour-of-day buckets and derives day and range
/// statistics.
///
/// Everything here is computed from segments, which are themselves derived from
/// the raw record, so statistics move when the rules move. A rule fixed today
/// corrects last month's charts as well.
public enum Analytics {
    /// Divides a span across the local hours it covers.
    ///
    /// Hour boundaries come from the calendar rather than from arithmetic, so a
    /// daylight-saving change produces a 23- or 25-hour day rather than a
    /// silently shifted one.
    public static func splitByHour(start: Date, end: Date,
                                   calendar: Calendar = .current) -> [(hour: Int, seconds: TimeInterval)] {
        hourPieces(start: start, end: end, calendar: calendar)
            .map { ($0.hour, $0.end.timeIntervalSince($0.start)) }
    }

    static func hourPieces(start: Date, end: Date,
                           calendar: Calendar) -> [(start: Date, end: Date, hour: Int)] {
        guard end > start else { return [] }
        var out: [(Date, Date, Int)] = []
        var cursor = start
        var guardrail = 0
        while cursor < end, guardrail < 48 {
            guardrail += 1
            let hour = calendar.component(.hour, from: cursor)
            let next = calendar.nextDate(after: cursor,
                                         matching: DateComponents(minute: 0, second: 0),
                                         matchingPolicy: .nextTime) ?? end
            let stop = min(next, end)
            out.append((cursor, stop, hour))
            cursor = stop
        }
        return out
    }

    /// Seconds per hour of the day, index 0...23, for segments in one state.
    public static func hourBuckets(_ segments: [Segment], state: TimeCategory,
                                   calendar: Calendar = .current) -> [TimeInterval] {
        var buckets = [TimeInterval](repeating: 0, count: 24)
        let chosen = segments.filter { $0.state == state && $0.end > $0.start }
        guard let first = chosen.map(\.start).min(), let last = chosen.map(\.end).max()
        else { return buckets }

        // Hour edges come from the calendar once for the whole range rather
        // than once per segment: calendar arithmetic is slow, takes a lock,
        // and per segment it dominated reading a year of history.
        let edges = hourPieces(start: first, end: last, calendar: calendar)
        guard edges.last?.end == last else {
            // Longer than splitByHour walks; fall back to the plain way.
            for s in chosen {
                for piece in splitByHour(start: s.start, end: s.end, calendar: calendar) {
                    buckets[piece.hour] += piece.seconds
                }
            }
            return buckets
        }

        for s in chosen {
            var lo = 0, hi = edges.count - 1
            while lo < hi {
                let mid = (lo + hi + 1) / 2
                if edges[mid].start <= s.start { lo = mid } else { hi = mid - 1 }
            }
            var i = lo, at = s.start
            while at < s.end, i < edges.count {
                let stop = min(edges[i].end, s.end)
                buckets[edges[i].hour] += stop.timeIntervalSince(at)
                at = stop
                i += 1
            }
        }
        return buckets
    }
}

/// One day, summarised.
public struct DayStats: Sendable, Equatable, Identifiable {
    public var id: String { day }
    public var day: String
    public var date: Date
    public var totals: Totals
    public var workByHour: [TimeInterval]
    public var personalByHour: [TimeInterval]
    /// First and last non-away moment: the outer edges of the working day.
    public var firstActivity: Date?
    public var lastActivity: Date?
    /// Observed work time in the longest focus block, excluding brief pauses
    /// and time entered by hand.
    public var longestFocus: TimeInterval
    public var focusBlocks: Int
    /// Observed work time in all focus blocks, excluding brief pauses and
    /// time entered by hand. What `averageFocusBlockLength` divides by.
    public var focusWork: TimeInterval
    /// Observed work time in focus blocks at least
    /// `DeepWorkStats.deepBlockMinimum` long.
    public var deepWork: TimeInterval
    /// Focus blocks at least `DeepWorkStats.deepBlockMinimum` long.
    public var deepWorkBlocks: Int
    /// How often the thing being worked on changed. High numbers mean a
    /// fragmented day even when the total looks healthy.
    public var contextSwitches: Int
    /// Time with a microphone or camera live, i.e. in a call.
    public var callSeconds: TimeInterval

    public var work: TimeInterval { totals.work }

    /// Wall-clock time between starting and stopping, including every break.
    public var span: TimeInterval {
        guard let f = firstActivity, let l = lastActivity else { return 0 }
        return max(0, l.timeIntervalSince(f))
    }

    /// What share of the working day was actually work.
    public var density: Double { span > 0 ? min(1, totals.work / span) : 0 }

    /// Mean focus block length. Nil when the day had no observed work to
    /// form a block from, rather than a zero-length average.
    public var averageFocusBlockLength: TimeInterval? {
        focusBlocks > 0 ? focusWork / Double(focusBlocks) : nil
    }

    /// Deep work as a share of all work, hand-entered time included in the
    /// denominator. Nil when the day had no work.
    public var deepWorkShare: Double? {
        totals.work > 0 ? deepWork / totals.work : nil
    }

    /// Decided with the same calendar the day was computed in. Using the
    /// process default here would let a timezone offset move a Saturday.
    public var isWeekend: Bool

    /// Marked as paid time off. Work on it still counts; the day itself is
    /// never treated as one you were meant to work.
    public var isTimeOff: Bool

    public static func compute(day: String, segments: [Segment], presence: PresenceLog,
                               calendar: Calendar = .current,
                               focusTolerance: TimeInterval =
                                   DeepWorkStats.blockGapTolerance) -> DayStats {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        let date = f.date(from: day) ?? segments.first?.start ?? Date()

        let active = segments.filter { $0.state == .work || $0.state == .personal }
        let deep = DeepWorkStats(segments: segments, gapTolerance: focusTolerance)

        return DayStats(
            day: day, date: date,
            totals: Totals.compute(segments),
            workByHour: Analytics.hourBuckets(segments, state: .work, calendar: calendar),
            personalByHour: Analytics.hourBuckets(segments, state: .personal, calendar: calendar),
            firstActivity: active.map(\.start).min(),
            lastActivity: active.map(\.end).max(),
            longestFocus: deep.longestBlock, focusBlocks: deep.blockCount,
            focusWork: deep.focusWork, deepWork: deep.deepWork,
            deepWorkBlocks: deep.deepBlockCount,
            contextSwitches: deep.contextSwitches,
            callSeconds: presence.call.reduce(0) { $0 + $1.duration },
            isWeekend: [1, 7].contains(calendar.component(.weekday, from: date)))
    }

    /// The work time in each focus block, in the order the blocks occurred.
    ///
    /// A focus block allows pauses of at most `tolerance`, but counts only
    /// work time. Measure the whole gap between work segments: one break can
    /// contain many short personal/away segments or gaps in the record.
    /// Manual entries contribute to totals, but cannot establish or bridge
    /// observed focus, since a daily total may be entered as a single span.
    static func focusBlockLengths(_ segments: [Segment],
                                  tolerance: TimeInterval) -> [TimeInterval] {
        var lengths: [TimeInterval] = []
        var workInRun: TimeInterval = 0
        var lastWorkEnd: Date?

        func closeRun() {
            guard workInRun > 0 else { return }
            lengths.append(workInRun)
            workInRun = 0
        }

        for s in segments where s.duration > 0 {
            if s.manual {
                closeRun()
                lastWorkEnd = nil
                continue
            }
            guard s.state == .work else { continue }
            if let lastWorkEnd, s.start.timeIntervalSince(lastWorkEnd) > max(0, tolerance) {
                closeRun()
            }
            workInRun += s.duration
            lastWorkEnd = s.end
        }
        closeRun()
        return lengths
    }

    static func focusRuns(_ segments: [Segment],
                          tolerance: TimeInterval) -> (longest: TimeInterval, count: Int) {
        let lengths = focusBlockLengths(segments, tolerance: tolerance)
        return (lengths.max() ?? 0, lengths.count)
    }

    public init(day: String, date: Date, totals: Totals, workByHour: [TimeInterval],
                personalByHour: [TimeInterval], firstActivity: Date?, lastActivity: Date?,
                longestFocus: TimeInterval, focusBlocks: Int,
                focusWork: TimeInterval = 0, deepWork: TimeInterval = 0,
                deepWorkBlocks: Int = 0, contextSwitches: Int,
                callSeconds: TimeInterval, isWeekend: Bool = false, isTimeOff: Bool = false) {
        self.day = day; self.date = date; self.totals = totals
        self.workByHour = workByHour; self.personalByHour = personalByHour
        self.firstActivity = firstActivity; self.lastActivity = lastActivity
        self.longestFocus = longestFocus; self.focusBlocks = focusBlocks
        self.focusWork = focusWork; self.deepWork = deepWork
        self.deepWorkBlocks = deepWorkBlocks
        self.contextSwitches = contextSwitches; self.callSeconds = callSeconds
        self.isWeekend = isWeekend; self.isTimeOff = isTimeOff
    }
}

/// Several days, summarised together.
public struct RangeStats: Sendable, Equatable {
    public var days: [DayStats]
    /// Where work time went, biggest first.
    public var contexts: [(key: String, detail: String, seconds: TimeInterval)]
    /// The day still in progress. Excluded from anything describing a typical
    /// day, since a partial day would drag every average down.
    public var today: String?
    /// Every day marked as time off, recorded or not. A day off with nothing
    /// on it has no entry in `days`, yet still shortens the week it falls in.
    public var timeOff: Set<String>

    public static func == (a: RangeStats, b: RangeStats) -> Bool {
        a.days == b.days && a.contexts.map(\.key) == b.contexts.map(\.key)
            && a.timeOff == b.timeOff
    }

    public var totalWork: TimeInterval { days.reduce(0) { $0 + $1.totals.work } }
    public var totalPersonal: TimeInterval { days.reduce(0) { $0 + $1.totals.personal } }
    public var totalUnclassified: TimeInterval { days.reduce(0) { $0 + $1.totals.unclassified } }

    /// Days with real work on them. Averaging over untracked days would make
    /// every holiday look like a slow week.
    public var activeDays: [DayStats] { days.filter { $0.totals.work > 60 } }

    /// Active days that have actually finished.
    public var completedActiveDays: [DayStats] { activeDays.filter { $0.day != today } }

    /// Finished days you were meant to work: the days an average divides by.
    /// Days off are left out, so a quick check-in on holiday is not counted as
    /// a short workday.
    public var countedDays: [DayStats] { completedActiveDays.filter { !$0.isTimeOff } }

    /// Work done on days off, today included.
    public var timeOffWork: TimeInterval {
        days.filter(\.isTimeOff).reduce(0) { $0 + $1.totals.work }
    }

    /// Averages describe a finished day, so today is left out. Zero means there
    /// is not a complete day in the range yet, which the UI says rather than
    /// printing a misleading number.
    ///
    /// Work on finished days off is added in as a bonus while those days stay
    /// out of the count: working on one lifts the average, and taking one
    /// without working leaves it where it was.
    public var averageWorkPerActiveDay: TimeInterval {
        let counted = countedDays
        guard !counted.isEmpty else { return 0 }
        return completedActiveDays.reduce(0) { $0 + $1.totals.work } / Double(counted.count)
    }

    /// Work per hour of the day, summed across the range.
    public var workByHour: [TimeInterval] {
        var out = [TimeInterval](repeating: 0, count: 24)
        for d in days { for h in 0..<24 { out[h] += d.workByHour[h] } }
        return out
    }

    public var busiestHour: Int? {
        let b = workByHour
        guard let m = b.max(), m > 0 else { return nil }
        return b.firstIndex(of: m)
    }

    /// The window most work happens in: the shortest run of hours holding 80%
    /// of it. More honest than "9 to 5" guesses.
    public var coreHours: ClosedRange<Int>? {
        let b = workByHour
        let total = b.reduce(0, +)
        guard total > 0 else { return nil }
        var best: ClosedRange<Int>?
        for start in 0..<24 {
            var sum: TimeInterval = 0
            for end in start..<24 {
                sum += b[end]
                if sum >= total * 0.8 {
                    let candidate = start...end
                    if best == nil || candidate.count < best!.count { best = candidate }
                    break
                }
            }
        }
        return best
    }

    public var longestFocus: TimeInterval { days.map(\.longestFocus).max() ?? 0 }

    /// Deep work across the range: observed work in blocks at least
    /// `DeepWorkStats.deepBlockMinimum` long. Like `totalWork`, every day in
    /// the range counts — today and days off included.
    public var totalDeepWork: TimeInterval { days.reduce(0) { $0 + $1.deepWork } }
    /// Deep-work sessions across the range.
    public var deepWorkBlocks: Int { days.reduce(0) { $0 + $1.deepWorkBlocks } }
    public var totalFocusBlocks: Int { days.reduce(0) { $0 + $1.focusBlocks } }
    public var totalFocusWork: TimeInterval { days.reduce(0) { $0 + $1.focusWork } }

    /// Mean focus block length across the range. Nil when the range held no
    /// observed work to form a block from.
    public var averageFocusBlockLength: TimeInterval? {
        totalFocusBlocks > 0 ? totalFocusWork / Double(totalFocusBlocks) : nil
    }

    /// Deep work as a share of all work in the range, hand-entered included
    /// in the denominator. Nil when the range held no work.
    public var deepWorkShare: Double? {
        totalWork > 0 ? totalDeepWork / totalWork : nil
    }

    /// The range's deep-work shape as one value, for callers that want the
    /// totals together rather than piece by piece.
    public var deepWorkStats: DeepWorkStats { DeepWorkStats(days: days) }

    /// Context switches per finished workday, with the same time-off
    /// convention as `averageWorkPerActiveDay`: days off stay out of the
    /// count while switches on them are added in, so working on a day off
    /// can only raise the figure. Worked on completed days only — today is
    /// still being fragmented. Nil when there is no finished workday yet.
    public var averageSwitchesPerDay: Double? {
        let counted = countedDays
        guard !counted.isEmpty else { return nil }
        return Double(completedActiveDays.reduce(0) { $0 + $1.contextSwitches })
            / Double(counted.count)
    }

    public var totalCallSeconds: TimeInterval { days.reduce(0) { $0 + $1.callSeconds } }

    public var weekendWork: TimeInterval {
        days.filter(\.isWeekend).reduce(0) { $0 + $1.totals.work }
    }

    /// Work outside the core hours - a plain read on how much spills into
    /// evenings and early mornings.
    public func workOutside(_ range: ClosedRange<Int>) -> TimeInterval {
        let b = workByHour
        return (0..<24).filter { !range.contains($0) }.reduce(0) { $0 + b[$1] }
    }

    public var averageSwitchesPerWorkHour: Double {
        let hours = totalWork / 3600
        guard hours > 0.1 else { return 0 }
        return Double(days.reduce(0) { $0 + $1.contextSwitches }) / hours
    }

    public static func compute(days: [DayStats],
                               contexts: [(key: String, detail: String, seconds: TimeInterval)],
                               today: String? = nil, timeOff: Set<String> = []) -> RangeStats {
        RangeStats(days: days.sorted { $0.day < $1.day }, contexts: contexts, today: today,
                   timeOff: timeOff)
    }

    /// Rolls up where work time went across many days.
    public static func contexts(from segmentsByDay: [[Segment]], limit: Int = 12)
        -> [(key: String, detail: String, seconds: TimeInterval)] {
        var acc: [String: (String, TimeInterval)] = [:]
        for segments in segmentsByDay {
            for s in segments where s.state == .work {
                guard let snap = s.snapshot else { continue }
                let key = snap.groupingKey
                let prev = acc[key]
                acc[key] = (prev?.0 ?? snap.summary, (prev?.1 ?? 0) + s.duration)
            }
        }
        return acc.map { (key: $0.key, detail: $0.value.0, seconds: $0.value.1) }
            .sorted { $0.seconds > $1.seconds }
            .prefix(limit).map { $0 }
    }

    /// A day is time off if it says so or `timeOff` lists it, so the set is
    /// the one place that has to be right.
    public init(days: [DayStats],
                contexts: [(key: String, detail: String, seconds: TimeInterval)],
                today: String? = nil, timeOff: Set<String> = []) {
        self.days = days.map { d in
            var d = d
            d.isTimeOff = d.isTimeOff || timeOff.contains(d.day)
            return d
        }
        self.contexts = contexts; self.today = today
        self.timeOff = timeOff.union(days.filter(\.isTimeOff).map(\.day))
    }
}

public extension Store {
    /// Classifies this calendar period through now under the current rules.
    /// Days with no record are skipped rather than counted as zero. A live day
    /// replaces its saved record so unflushed work is included exactly once.
    func stats(period: StatsPeriod = .week, rules: RuleSet, settings: Settings,
               calendar: Calendar = StatsPeriod.calendar, now: Date = Date(),
               currentDay: DayData? = nil) -> RangeStats {
        let classifier = Classifier(rules: rules, settings: settings)
        let interval = period.interval(containing: now, calendar: calendar)
        let firstDay = Format.day(interval.start, calendar: calendar)
        let today = Format.day(now, calendar: calendar)
        var available = Set(availableDays())
        if let currentDay { available.insert(currentDay.day) }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let days: [(day: String, start: Date, end: Date)] = available.sorted().compactMap { day in
            guard day >= firstDay, day <= today,
                  let dayStart = formatter.date(from: day),
                  let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)
            else { return nil }
            return (day, dayStart, dayEnd)
        }

        // Days are independent, and a year of them is too slow to read and
        // classify one after another, so they are done in parallel.
        var results = [(DayStats, [Segment])?](repeating: nil, count: days.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: days.count) { i in
            let (day, dayStart, dayEnd) = days[i]
            let d = currentDay?.day == day ? currentDay! : load(day: day)
            guard !d.isEmpty else { return }
            let bounds = Span(max(interval.start, dayStart), min(now, dayEnd))
            guard bounds.duration > 0 else { return }

            // Classify the recorded timeline before clipping: input just before
            // a boundary can still explain whether the user was present after it.
            let segs = Manual.apply(d.manual,
                                    to: classifier.classify(observations: d.observations,
                                                            presence: d.presence))
                .compactMap { segment -> Segment? in
                    guard let overlap = Span(segment.start, segment.end).intersection(bounds)
                    else { return nil }
                    var clipped = segment
                    clipped.start = overlap.start
                    clipped.end = overlap.end
                    return clipped
                }
            var presence = d.presence
            presence.call = PresenceLog.merge(presence.call, tolerance: 0)
                .compactMap { $0.intersection(bounds) }
            guard !segs.isEmpty || !presence.call.isEmpty else { return }
            let result = (DayStats.compute(day: day, segments: segs, presence: presence,
                                           calendar: calendar), segs)
            lock.lock()
            results[i] = result
            lock.unlock()
        }
        let done = results.compactMap { $0 }
        let stats = done.map(\.0)
        let segmentsByDay = done.map(\.1)
        return RangeStats.compute(days: stats,
                                  contexts: RangeStats.contexts(from: segmentsByDay),
                                  today: today, timeOff: loadTimeOff())
    }
}

import Foundation

/// How much of the work was deep work, and how fragmented it was.
///
/// Derived from classified segments, never stored as a verdict of its own:
/// a focus block is a run of observed work segments (see
/// `DayStats.focusBlockLengths`), and deep work is the work that fell inside
/// blocks long enough to count. Personal, away and unclassified time never
/// counts, and neither does time entered by hand — it is work nobody observed,
/// so it contributes to the work total a share is taken of, but cannot
/// establish or extend a block.
///
/// A day with no observed work produces zeros and nil averages rather than a
/// guess dressed up as a small number.
public struct DeepWorkStats: Sendable, Equatable {
    /// The shortest focus block that counts as deep work: twenty-five
    /// minutes, the length of one Pomodoro. Shorter blocks are still focus
    /// blocks — they count towards the average block length — they just do
    /// not count as deep.
    public static let deepBlockMinimum: TimeInterval = 25 * 60

    /// The longest pause between work segments that does not end a focus
    /// block. Two minutes, the tolerance Longest focus has always used: deep
    /// work is the length of those same blocks, so the two numbers must not
    /// disagree about what a block is. The gap is measured whole, between one
    /// work segment ending and the next beginning, so two minutes is two
    /// minutes away from work however many short records the pause was split
    /// into — long enough to glance at a message, short enough that making
    /// coffee still ends the block.
    public static let blockGapTolerance: TimeInterval = 120

    /// Observed work time in the longest focus block, pauses excluded.
    public var longestBlock: TimeInterval
    /// Every focus block, at any length, including ones too short for deep work.
    public var blockCount: Int
    /// Blocks at least `deepBlockMinimum` long: the deep-work sessions.
    public var deepBlockCount: Int
    /// Observed work time in deep blocks, pauses excluded.
    public var deepWork: TimeInterval
    /// Observed work time in all focus blocks. Pauses and hand-entered work
    /// are excluded, so this is never more than the day's work total.
    public var focusWork: TimeInterval
    /// All work, hand-entered included: what `deepWorkShare` divides by.
    public var work: TimeInterval
    /// Times the subject changed between one work segment and the next,
    /// breaks in between notwithstanding.
    public var contextSwitches: Int

    /// Mean block length. Nil when there were no blocks to average.
    public var averageBlockLength: TimeInterval? {
        blockCount > 0 ? focusWork / Double(blockCount) : nil
    }

    /// Deep work as a share of all work, hand-entered included — that time
    /// was never observed as focus, so it cannot raise the share. Nil when
    /// there was no work to take a share of.
    public var deepWorkShare: Double? {
        work > 0 ? deepWork / work : nil
    }

    public init(longestBlock: TimeInterval = 0, blockCount: Int = 0,
                deepBlockCount: Int = 0, deepWork: TimeInterval = 0,
                focusWork: TimeInterval = 0, work: TimeInterval = 0,
                contextSwitches: Int = 0) {
        self.longestBlock = longestBlock
        self.blockCount = blockCount
        self.deepBlockCount = deepBlockCount
        self.deepWork = deepWork
        self.focusWork = focusWork
        self.work = work
        self.contextSwitches = contextSwitches
    }

    /// Derives the day's deep-work shape from its segments, in the order the
    /// classifier produced them.
    public init(segments: [Segment],
                gapTolerance: TimeInterval = DeepWorkStats.blockGapTolerance,
                deepMinimum: TimeInterval = DeepWorkStats.deepBlockMinimum) {
        let lengths = DayStats.focusBlockLengths(segments, tolerance: gapTolerance)
        let deep = lengths.filter { $0 >= deepMinimum }

        var switches = 0
        var lastKey: String?
        for s in segments where s.state == .work {
            let key = s.snapshot?.groupingKey ?? "-"
            if let lastKey, lastKey != key { switches += 1 }
            lastKey = key
        }

        self.init(longestBlock: lengths.max() ?? 0,
                  blockCount: lengths.count,
                  deepBlockCount: deep.count,
                  deepWork: deep.reduce(0, +),
                  focusWork: lengths.reduce(0, +),
                  work: Totals.compute(segments).work,
                  contextSwitches: switches)
    }

    /// Rolls per-day numbers up into period totals, the way `RangeStats`
    /// totals work: every day given counts, today and days off included.
    public init(days: [DayStats]) {
        self.init(longestBlock: days.map(\.longestFocus).max() ?? 0,
                  blockCount: days.reduce(0) { $0 + $1.focusBlocks },
                  deepBlockCount: days.reduce(0) { $0 + $1.deepWorkBlocks },
                  deepWork: days.reduce(0) { $0 + $1.deepWork },
                  focusWork: days.reduce(0) { $0 + $1.focusWork },
                  work: days.reduce(0) { $0 + $1.totals.work },
                  contextSwitches: days.reduce(0) { $0 + $1.contextSwitches })
    }
}

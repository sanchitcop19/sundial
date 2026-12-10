import XCTest
@testable import SundialCore

final class DeepWorkStatsTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1_800_000_000)

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }

    private func segment(_ start: TimeInterval, _ end: TimeInterval,
                         _ state: TimeCategory = .work, key: String = "k",
                         manual: Bool = false) -> Segment {
        Segment(start: origin.addingTimeInterval(start),
                end: origin.addingTimeInterval(end), state: state,
                snapshot: Snapshot(bundleId: key, appName: key),
                reason: "", manual: manual)
    }

    private func dayStats(_ segments: [Segment]) -> DayStats {
        DayStats.compute(day: Format.day(origin, calendar: calendar),
                         segments: segments, presence: PresenceLog(), calendar: calendar)
    }

    // MARK: blocks and gap merging

    func testBriefPauseMergesBlocksButContributesNoFocusTime() {
        let segments = [
            segment(0, 1800),
            segment(1800, 1860, .personal),   // 60s glance away from work
            segment(1860, 3660),              // 30 more minutes of work
        ]

        let deep = DeepWorkStats(segments: segments)

        XCTAssertEqual(deep.blockCount, 1)
        XCTAssertEqual(deep.longestBlock, 3600)
        XCTAssertEqual(deep.focusWork, 3600, "the pause itself never counts as focus")
        XCTAssertEqual(deep.deepBlockCount, 1)
        XCTAssertEqual(deep.deepWork, 3600)
    }

    func testGapAtToleranceMergesAndBeyondItSplits() {
        let atTolerance = DeepWorkStats(segments: [
            segment(0, 1800), segment(1920, 3720),
        ])
        XCTAssertEqual(atTolerance.blockCount, 1)
        XCTAssertEqual(atTolerance.focusWork, 3600)

        let beyondTolerance = DeepWorkStats(segments: [
            segment(0, 1800), segment(1921, 3721),
        ])
        XCTAssertEqual(beyondTolerance.blockCount, 2)
        XCTAssertEqual(beyondTolerance.longestBlock, 1800)
        XCTAssertEqual(beyondTolerance.focusWork, 3600)
    }

    func testGapToleranceIsConfigurable() {
        let segments = [segment(0, 1800), segment(2040, 3840)] // 4-minute gap

        XCTAssertEqual(DeepWorkStats(segments: segments).blockCount, 2,
                       "the default tolerance is two minutes")
        XCTAssertEqual(DeepWorkStats(segments: segments, gapTolerance: 300).blockCount, 1,
                       "a caller can allow the longer pause")
    }

    // MARK: the deep-work threshold

    func testExactlyTwentyFiveMinutesIsDeepAndJustBelowIsNot() {
        let segments = [
            segment(0, 1500),               // exactly the deep minimum
            segment(1500, 3600, .away),     // a real break
            segment(3600, 5099),            // one second short
        ]

        let deep = DeepWorkStats(segments: segments)

        XCTAssertEqual(DeepWorkStats.deepBlockMinimum, 25 * 60)
        XCTAssertEqual(deep.blockCount, 2)
        XCTAssertEqual(deep.deepBlockCount, 1)
        XCTAssertEqual(deep.deepWork, 1500)
        XCTAssertEqual(deep.longestBlock, 1500)
        XCTAssertEqual(deep.work, 2999)
        XCTAssertEqual(deep.deepWorkShare ?? -1, 1500.0 / 2999.0, accuracy: 0.0001)
    }

    func testDeepMinimumIsConfigurable() {
        let segments = [segment(0, 600)]

        XCTAssertEqual(DeepWorkStats(segments: segments, deepMinimum: 600).deepWork, 600)
        XCTAssertEqual(DeepWorkStats(segments: segments, deepMinimum: 601).deepWork, 0)
    }

    // MARK: what never counts

    func testPersonalAwayAndUnclassifiedNeverFormBlocks() {
        let segments = [
            segment(0, 3600, .personal),
            segment(3600, 7200, .away),
            segment(7200, 10800, .unclassified),
        ]

        let deep = DeepWorkStats(segments: segments)

        XCTAssertEqual(deep.blockCount, 0)
        XCTAssertEqual(deep.deepBlockCount, 0)
        XCTAssertEqual(deep.deepWork, 0)
        XCTAssertEqual(deep.focusWork, 0)
        XCTAssertEqual(deep.work, 0)
        XCTAssertNil(deep.deepWorkShare)
        XCTAssertNil(deep.averageBlockLength)
    }

    func testHandEnteredWorkCountsTowardWorkButNeverTowardDeepWork() {
        let segments = [
            segment(0, 1800),
            segment(1800, 5400, manual: true),
            segment(5400, 7200),
        ]

        let deep = DeepWorkStats(segments: segments)

        XCTAssertEqual(deep.work, 7200, "hand-entered work is still work")
        XCTAssertEqual(deep.blockCount, 2, "a manual span cannot bridge observed blocks")
        XCTAssertEqual(deep.deepWork, 3600, "only the observed halves, 30m each, are deep")
        XCTAssertEqual(deep.focusWork, 3600)
        XCTAssertEqual(deep.deepWorkShare ?? -1, 0.5, accuracy: 0.0001,
                       "unobserved work lowers the share rather than raising it")
    }

    func testNonWorkBetweenWorkDoesNotAddUpAcrossABreak() {
        // Two 20-minute stretches either side of lunch are not one deep block.
        let segments = [
            segment(0, 1200),
            segment(1200, 3600, .personal),
            segment(3600, 4800),
        ]

        let deep = DeepWorkStats(segments: segments)

        XCTAssertEqual(deep.blockCount, 2)
        XCTAssertEqual(deep.deepBlockCount, 0)
        XCTAssertEqual(deep.deepWork, 0)
        XCTAssertEqual(deep.longestBlock, 1200)
    }

    // MARK: fragmentation

    func testSwitchesCountSubjectChangesBetweenWorkSegments() {
        let segments = [
            segment(0, 1800, key: "k"),
            segment(1800, 2400, key: "k"),
            segment(2400, 4200, key: "other"),
            segment(4200, 5400, .personal),
            segment(5400, 7200, key: "k"),
        ]

        let deep = DeepWorkStats(segments: segments)

        XCTAssertEqual(deep.contextSwitches, 2, "k -> other -> k, lunch notwithstanding")
    }

    func testAverageBlockLengthIsFocusWorkPerBlock() {
        let segments = [
            segment(0, 3600),
            segment(3600, 7200, .away),
            segment(7200, 9000),
        ]

        let deep = DeepWorkStats(segments: segments)

        XCTAssertEqual(deep.averageBlockLength ?? -1, 2700, accuracy: 1)
    }

    // MARK: empty days

    func testEmptySegmentListIsAllZerosAndNils() {
        let deep = DeepWorkStats(segments: [])

        XCTAssertEqual(deep, DeepWorkStats())
        XCTAssertEqual(deep.longestBlock, 0)
        XCTAssertEqual(deep.blockCount, 0)
        XCTAssertEqual(deep.deepWork, 0)
        XCTAssertNil(deep.averageBlockLength)
        XCTAssertNil(deep.deepWorkShare)

        let day = dayStats([])
        XCTAssertEqual(day.longestFocus, 0)
        XCTAssertEqual(day.focusBlocks, 0)
        XCTAssertEqual(day.deepWork, 0)
        XCTAssertEqual(day.deepWorkBlocks, 0)
        XCTAssertNil(day.averageFocusBlockLength)
        XCTAssertNil(day.deepWorkShare)
        XCTAssertEqual(day.contextSwitches, 0)
    }

    // MARK: day and range rollups

    func testDayStatsCarryTheDerivedDeepWorkFields() {
        let day = dayStats([
            segment(0, 3600),
            segment(3600, 3660, .personal),
            segment(3660, 5460),
            segment(5460, 9060, .away),
            segment(9060, 9660),
        ])

        XCTAssertEqual(day.longestFocus, 5400)
        XCTAssertEqual(day.focusBlocks, 2)
        XCTAssertEqual(day.focusWork, 6000)
        XCTAssertEqual(day.deepWork, 5400, "only the 90-minute block reaches 25 minutes")
        XCTAssertEqual(day.deepWorkBlocks, 1)
        XCTAssertEqual(day.averageFocusBlockLength ?? -1, 3000, accuracy: 1)
        XCTAssertEqual(day.totals.work, 6000)
        XCTAssertEqual(day.deepWorkShare ?? -1, 0.9, accuracy: 0.0001)
    }

    private func manualDay(_ day: String, work: TimeInterval, switches: Int,
                           focusWork: TimeInterval = 0, deepWork: TimeInterval = 0,
                           deepWorkBlocks: Int = 0, focusBlocks: Int = 0,
                           longestFocus: TimeInterval = 0) -> DayStats {
        var totals = Totals()
        totals.byState[.work] = work
        let date = calendar.date(from: DateComponents(
            year: 2026, month: 9,
            day: Int(day.suffix(2)) ?? 1))!
        return DayStats(day: day, date: date, totals: totals,
                        workByHour: Array(repeating: 0, count: 24),
                        personalByHour: Array(repeating: 0, count: 24),
                        firstActivity: nil, lastActivity: nil,
                        longestFocus: longestFocus, focusBlocks: focusBlocks,
                        focusWork: focusWork, deepWork: deepWork,
                        deepWorkBlocks: deepWorkBlocks, contextSwitches: switches,
                        callSeconds: 0)
    }

    func testRangeRollupTotalsDeepWorkAverageBlockAndShare() {
        let days = [
            manualDay("2026-09-01", work: 7200, switches: 4,
                      focusWork: 5400, deepWork: 3600, deepWorkBlocks: 1,
                      focusBlocks: 2, longestFocus: 3600),
            manualDay("2026-09-02", work: 3600, switches: 1,
                      focusWork: 1800, deepWork: 1800, deepWorkBlocks: 1,
                      focusBlocks: 1, longestFocus: 1800),
        ]
        let range = RangeStats.compute(days: days, contexts: [])

        XCTAssertEqual(range.totalDeepWork, 5400)
        XCTAssertEqual(range.deepWorkBlocks, 2)
        XCTAssertEqual(range.totalFocusBlocks, 3)
        XCTAssertEqual(range.totalFocusWork, 7200)
        XCTAssertEqual(range.averageFocusBlockLength ?? -1, 2400, accuracy: 1)
        XCTAssertEqual(range.deepWorkShare ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(range.deepWorkStats.work, 10800)
        XCTAssertEqual(range.deepWorkStats.contextSwitches, 5)
        XCTAssertEqual(range.deepWorkStats.longestBlock, 3600)
    }

    func testRangeWithNoWorkHasNilDeepWorkFigures() {
        let range = RangeStats.compute(days: [], contexts: [])

        XCTAssertEqual(range.totalDeepWork, 0)
        XCTAssertEqual(range.deepWorkBlocks, 0)
        XCTAssertNil(range.averageFocusBlockLength)
        XCTAssertNil(range.deepWorkShare)
        XCTAssertNil(range.averageSwitchesPerDay)
        XCTAssertEqual(range.deepWorkStats, DeepWorkStats())
    }

    func testSwitchesPerDayCountsOnlyFinishedDaysButIncludesDaysOff() {
        let worked = manualDay("2026-09-01", work: 7200, switches: 10)
        let onHoliday = manualDay("2026-09-02", work: 3600, switches: 5)
        let today = manualDay("2026-09-03", work: 3600, switches: 100)
        let range = RangeStats.compute(days: [worked, onHoliday, today], contexts: [],
                                       today: today.day, timeOff: [onHoliday.day])

        XCTAssertEqual(range.averageSwitchesPerDay ?? -1, 15, accuracy: 0.001,
                       "10 on the ordinary day plus 5 bonus switches on the day off, "
                       + "divided by the one day that was meant to be worked")
    }

    func testSwitchesPerDayIsNilWithoutAFinishedWorkday() {
        let today = manualDay("2026-09-03", work: 3600, switches: 100)
        let onlyToday = RangeStats.compute(days: [today], contexts: [], today: today.day)
        XCTAssertNil(onlyToday.averageSwitchesPerDay,
                     "a partial day is not a typical day")

        let onHoliday = manualDay("2026-09-02", work: 3600, switches: 5)
        let onlyHoliday = RangeStats.compute(days: [onHoliday], contexts: [],
                                             timeOff: [onHoliday.day])
        XCTAssertNil(onlyHoliday.averageSwitchesPerDay,
                     "a day off alone is no ordinary workday to divide by")
    }

    func testDeepWorkOnADayOffStillCountsInRangeTotals() {
        let ordinary = manualDay("2026-09-01", work: 3600, switches: 0,
                                 focusWork: 1800, deepWork: 1800, deepWorkBlocks: 1,
                                 focusBlocks: 1, longestFocus: 1800)
        let onHoliday = manualDay("2026-09-02", work: 3600, switches: 0,
                                  focusWork: 1800, deepWork: 1800, deepWorkBlocks: 1,
                                  focusBlocks: 1, longestFocus: 1800)
        let range = RangeStats.compute(days: [ordinary, onHoliday], contexts: [],
                                       timeOff: [onHoliday.day])

        XCTAssertEqual(range.totalDeepWork, 3600, "a bonus, never a penalty")
        XCTAssertEqual(range.deepWorkBlocks, 2)
        XCTAssertEqual(range.longestFocus, 1800)
    }
}

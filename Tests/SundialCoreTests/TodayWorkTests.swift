import XCTest
@testable import SundialCore

final class TodayWorkTests: XCTestCase {
    private let today = "2026-12-11"

    private func totals(work: TimeInterval) -> Totals {
        var t = Totals()
        t.byState[.work] = work
        return t
    }

    private func daily(_ date: String, _ work: TimeInterval) -> DailySummary {
        DailySummary(date: date, work: work)
    }

    func testDetailedTotalsForTodayWinOverDailyRow() {
        let seconds = TodayWork.seconds(today: today, totalsDay: today,
                                        totals: totals(work: 3600), hasDetail: true,
                                        daily: [daily(today, 1800)])
        XCTAssertEqual(seconds, 3600)
    }

    func testZeroDetailedTotalsForTodayAreAKnownZero() {
        let seconds = TodayWork.seconds(today: today, totalsDay: today,
                                        totals: totals(work: 0), hasDetail: true,
                                        daily: [])
        XCTAssertEqual(seconds, 0)
    }

    func testNoDetailAndNoDailyRowForTodayIsUnknownNotZero() {
        let seconds = TodayWork.seconds(today: today, totalsDay: today,
                                        totals: totals(work: 0), hasDetail: false,
                                        daily: [daily("2026-12-10", 3600)])
        XCTAssertNil(seconds)
    }

    func testDailyRowForTodayIsUsedWhenDetailIsForAnotherDay() {
        let seconds = TodayWork.seconds(today: today, totalsDay: "2026-12-10",
                                        totals: totals(work: 7200), hasDetail: true,
                                        daily: [daily(today, 900)])
        XCTAssertEqual(seconds, 900)
    }

    func testDailyRowForTodayIsUsedWhenThereIsNoDetail() {
        let seconds = TodayWork.seconds(today: today, totalsDay: today,
                                        totals: totals(work: 0), hasDetail: false,
                                        daily: [daily(today, 900)])
        XCTAssertEqual(seconds, 900)
    }

    func testNegativeValuesAreClampedToZero() {
        let seconds = TodayWork.seconds(today: today, totalsDay: today,
                                        totals: totals(work: -5), hasDetail: true,
                                        daily: [])
        XCTAssertEqual(seconds, 0)
    }

    func testActivityEndsOnDayRolloverOnly() {
        XCTAssertFalse(TodayWork.shouldEnd(activityDay: today, today: today))
        XCTAssertTrue(TodayWork.shouldEnd(activityDay: "2026-12-10", today: today))
        XCTAssertTrue(TodayWork.shouldEnd(activityDay: "", today: today))
    }
}

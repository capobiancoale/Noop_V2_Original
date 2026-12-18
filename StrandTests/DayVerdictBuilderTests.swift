import XCTest
import NoopPersonal
import WhoopStore
@testable import Strand

/// The mapping from stored app data to the engine's `NightRecord`s (`DayVerdictBuilder`), and the one
/// verdict word every surface shows (`DayPlanCopy.levelWord`). The engine's own rules are tested in the
/// NoopPersonal package; these cover only what the app decides before calling it.
final class DayVerdictBuilderTests: XCTestCase {

    private let utc = TimeZone(identifier: "UTC")!
    private let todayKey = "2026-03-20"

    private func date(_ s: String) -> Date {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)!
    }

    private var now: Date { date("2026-03-20T12:00:00Z") }

    private func metric(_ day: String, charge: Double? = 80, hrv: Double? = 60, rhr: Int? = 52,
                        tst: Double? = 420, strain: Double? = 40, skin: Double? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: tst, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: rhr, avgHrv: hrv, recovery: charge, strain: strain,
                    exerciseCount: nil, skinTempDevC: skin)
    }

    /// A night that ended at 07:00 on `day` and began at 23:00 the evening before.
    private func span(_ day: String) -> NightSpan {
        NightSpan(start: date("\(CivilDay.shifted(day, by: -1)!)T23:00:00Z"), end: date("\(day)T07:00:00Z"))
    }

    private func history(days: Int, charge: Double = 80) -> ([DailyMetric], [String: NightSpan]) {
        var rows: [DailyMetric] = []
        var spans: [String: NightSpan] = [:]
        for back in 0..<days {
            let key = CivilDay.shifted(todayKey, by: -back)!
            rows.append(metric(key, charge: charge))
            spans[key] = span(key)
        }
        return (rows, spans)
    }

    private func inputs(days: [DailyMetric], spans: [String: NightSpan], journal: [JournalEntry] = [],
                        workouts: [WorkoutSpan] = [], glucose: GlucoseFeed? = nil) -> DayVerdictInputs {
        DayVerdictInputs(now: now, todayKey: todayKey, days: days, nightSpans: spans, workouts: workouts,
                         journal: journal, glucose: glucose, timeZone: utc)
    }

    private func record(_ day: String, in records: [NightRecord]) throws -> NightRecord {
        try XCTUnwrap(records.first { $0.day == day })
    }

    // MARK: Today is complete only once its session has ended (P7)

    func testToday_completeWhenSleepIsLongEnoughAndSessionEnded() throws {
        let (rows, spans) = history(days: 5)
        let r = try record(todayKey, in: DayVerdictBuilder.records(inputs(days: rows, spans: spans)))
        XCTAssertTrue(r.complete)
    }

    func testToday_incompleteWhenSleepUnderThreeHours() throws {
        var (rows, spans) = history(days: 5)
        rows[0] = metric(todayKey, tst: 170)
        let r = try record(todayKey, in: DayVerdictBuilder.records(inputs(days: rows, spans: spans)))
        XCTAssertFalse(r.complete)
    }

    func testToday_incompleteWhileTheSessionIsStillOpen() throws {
        var (rows, spans) = history(days: 5)
        spans[todayKey] = NightSpan(start: date("2026-03-19T23:00:00Z"), end: date("2026-03-20T13:00:00Z"))
        rows[0] = metric(todayKey)
        let r = try record(todayKey, in: DayVerdictBuilder.records(inputs(days: rows, spans: spans)))
        XCTAssertFalse(r.complete)
    }

    func testToday_withoutAnyRowIsStillEmittedAsIncomplete() throws {
        let (rows, spans) = history(days: 5)
        let past = rows.filter { $0.day != todayKey }
        let r = try record(todayKey, in: DayVerdictBuilder.records(inputs(days: past, spans: spans)))
        XCTAssertFalse(r.complete)
        XCTAssertNil(r.charge)
    }

    // MARK: Effort belongs to completed days only

    func testEffort_isNilForTodayAndKeptForPastDays() throws {
        let (rows, spans) = history(days: 5)
        let records = DayVerdictBuilder.records(inputs(days: rows, spans: spans))
        XCTAssertNil(try record(todayKey, in: records).effort)
        XCTAssertEqual(try record("2026-03-19", in: records).effort, 40)
    }

    // MARK: Skin temperature is a deviation or nothing

    func testSkinDeviation_dropsAbsoluteWristValues() {
        XCTAssertNil(DayVerdictBuilder.skinDeviation(33.4))
        XCTAssertNil(DayVerdictBuilder.skinDeviation(5.0))
        XCTAssertNil(DayVerdictBuilder.skinDeviation(-5.0))
        XCTAssertNil(DayVerdictBuilder.skinDeviation(nil))
        XCTAssertEqual(DayVerdictBuilder.skinDeviation(0.4), 0.4)
        XCTAssertEqual(DayVerdictBuilder.skinDeviation(-4.9), -4.9)
    }

    func testRecords_passTheSkinFilterThrough() throws {
        var (rows, spans) = history(days: 5)
        rows[0] = metric(todayKey, skin: 33.4)
        rows[1] = metric("2026-03-19", skin: 0.6)
        let records = DayVerdictBuilder.records(inputs(days: rows, spans: spans))
        XCTAssertNil(try record(todayKey, in: records).skinTempDevC)
        XCTAssertEqual(try record("2026-03-19", in: records).skinTempDevC, 0.6)
    }

    // MARK: Journal answers match exactly

    func testJournal_matchesTheStarterQuestionsExactlyNotBySubstring() {
        XCTAssertTrue(DayVerdictBuilder.journalMatches("  did you feel sick or ill?  ", DayVerdictBuilder.sickQuestion))
        XCTAssertFalse(DayVerdictBuilder.journalMatches("Did you feel ill after the flight?", DayVerdictBuilder.sickQuestion))
        XCTAssertFalse(DayVerdictBuilder.journalMatches("Did you drink any alcohol-free beer?", DayVerdictBuilder.alcoholQuestion))
    }

    func testJournal_isReadOnTheMorningAndTheEveningBefore() {
        let entries = [
            JournalEntry(day: "2026-03-19", question: DayVerdictBuilder.alcoholQuestion, answeredYes: true, notes: nil),
            JournalEntry(day: "2026-03-18", question: DayVerdictBuilder.sickQuestion, answeredYes: true, notes: nil),
            JournalEntry(day: "2026-03-20", question: DayVerdictBuilder.sickQuestion, answeredYes: false, notes: nil),
        ]
        let f = DayVerdictBuilder.journalFlags(entries, morningKey: "2026-03-20")
        XCTAssertTrue(f.alcohol)
        XCTAssertFalse(f.sick, "a day-old answer two days back and a 'no' do not count")
    }

    func testJournal_starterQuestionsAreTheStoredOnes() {
        XCTAssertTrue(JournalCatalogStore.starterQuestions.contains(DayVerdictBuilder.alcoholQuestion))
        XCTAssertTrue(JournalCatalogStore.starterQuestions.contains(DayVerdictBuilder.sickQuestion))
    }

    // MARK: Late workout and carbohydrate flags

    func testLateWorkout_flagsASessionThatEndedWithinThreeHoursOfSleep() throws {
        let (rows, spans) = history(days: 5)
        let onset = span(todayKey).start
        let near = WorkoutSpan(start: onset.addingTimeInterval(-5400), end: onset.addingTimeInterval(-3600))
        let far = WorkoutSpan(start: onset.addingTimeInterval(-20000), end: onset.addingTimeInterval(-18000))
        let withNear = DayVerdictBuilder.records(inputs(days: rows, spans: spans, workouts: [near]))
        XCTAssertTrue(try record(todayKey, in: withNear).lateWorkoutBeforeSleep)
        let withFar = DayVerdictBuilder.records(inputs(days: rows, spans: spans, workouts: [far]))
        XCTAssertFalse(try record(todayKey, in: withFar).lateWorkoutBeforeSleep)
    }

    func testCarbs_flagAnEntryWithinFourHoursBeforeSleepOnly() throws {
        let (rows, spans) = history(days: 5)
        let onset = span(todayKey).start
        let near = GlucoseFeed(readings: [], carbTimes: [onset.addingTimeInterval(-7200)])
        let far = GlucoseFeed(readings: [], carbTimes: [onset.addingTimeInterval(-6 * 3600)])
        let a = DayVerdictBuilder.records(inputs(days: rows, spans: spans, glucose: near))
        XCTAssertTrue(try record(todayKey, in: a).journal.carbsWithin4hOfSleep)
        let b = DayVerdictBuilder.records(inputs(days: rows, spans: spans, glucose: far))
        XCTAssertFalse(try record(todayKey, in: b).journal.carbsWithin4hOfSleep)
    }

    // MARK: Chain

    func testChain_judgesTodayAndYesterdayOnAWellFilledHistory() throws {
        let (rows, spans) = history(days: 40)
        let records = DayVerdictBuilder.records(inputs(days: rows, spans: spans))
        let chain = DayVerdictBuilder.chain(records: records, todayKey: todayKey)
        XCTAssertEqual(chain.today?.day, todayKey)
        XCTAssertEqual(chain.yesterday?.day, "2026-03-19")
        XCTAssertNotNil(chain.today)
        XCTAssertNotEqual(chain.today?.level, .noRead, "a complete morning on a full history is always read")
    }

    func testChain_hasNothingToSayWithoutRecords() {
        let chain = DayVerdictBuilder.chain(records: [], todayKey: todayKey)
        XCTAssertNil(chain.today)
        XCTAssertNil(chain.yesterday)
    }

    // MARK: The one verdict word

    func testLevelWord_mapsEveryLevel() {
        XCTAssertEqual(DayPlanCopy.levelWord(.push, headsUpHeld: false), String(localized: "Push"))
        XCTAssertEqual(DayPlanCopy.levelWord(.normal, headsUpHeld: false), String(localized: "Train as usual"))
        XCTAssertEqual(DayPlanCopy.levelWord(.easy, headsUpHeld: false), String(localized: "Light day"))
        XCTAssertEqual(DayPlanCopy.levelWord(.easySoft, headsUpHeld: false), String(localized: "Light day"))
        XCTAssertEqual(DayPlanCopy.levelWord(.easy, headsUpHeld: true), String(localized: "Recovery day"))
    }

    func testLevelWord_noReadHasNoWord() {
        XCTAssertNil(DayPlanCopy.levelWord(.noRead, headsUpHeld: false))
    }
}

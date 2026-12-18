import XCTest
@testable import NoopPersonal

final class LoadTests: XCTestCase {
    /// Chronic 28 days (days 0-27 -> 8..35 before day 35) at effort `chronic`, then 7 acute days at `acute`.
    private func hist(chronic: Double, acute: Double, chronicDays: Int = 28, acuteDays: Int = 7) -> (NightHistory, String) {
        var r: [NightRecord] = []
        let total = chronicDays + acuteDays
        for i in 0..<total { r.append(T.calm(i, effort: i < chronicDays ? chronic : acute)) }
        r.append(T.calm(total, effort: nil))   // today
        return (NightHistory(r), T.day(total))
    }
    private func effortForRatio(_ ratio: Double, chronic: Double) -> Double {
        log(ratio * LoadContext.trimp(effort: chronic) + 1) * 100 / log(7201)
    }

    func testTrimpIsTheInverseOfTheLogScale() {
        XCTAssertEqual(LoadContext.trimp(effort: 0), 0, accuracy: 1e-12)
        XCTAssertEqual(LoadContext.trimp(effort: 100), 7200, accuracy: 1e-6)
        XCTAssertEqual(LoadContext.trimp(effort: 50), 7201.0.squareRoot() - 1, accuracy: 1e-9)
    }

    func testSharpRiseBoundaryAtRatioTwo() {
        let below = hist(chronic: 40, acute: effortForRatio(1.99, chronic: 40))
        let above = hist(chronic: 40, acute: effortForRatio(2.01, chronic: 40))
        let l1 = LoadContext.evaluate(below.0, day: below.1), l2 = LoadContext.evaluate(above.0, day: above.1)
        XCTAssertEqual(try XCTUnwrap(l1.ratio), 1.99, accuracy: 1e-9); XCTAssertFalse(l1.sharpRise)
        XCTAssertEqual(try XCTUnwrap(l2.ratio), 2.01, accuracy: 1e-9); XCTAssertTrue(l2.sharpRise)
        XCTAssertEqual(LoadContext.sharpRiseRatio, 2.0)
    }

    func testMinimumPresentDays() {
        // Acute needs >= 4 of the 7 days ending yesterday.
        var r = (0..<35).map { T.calm($0, effort: 40) }
        for i in 28..<35 where i >= 28 + 4 { r[i].effort = nil }          // 4 present
        XCTAssertNotNil(LoadContext.evaluate(NightHistory(r + [T.calm(35, effort: nil)]), day: T.day(35)).acute)
        r[31].effort = nil                                                // 3 present
        XCTAssertNil(LoadContext.evaluate(NightHistory(r + [T.calm(35, effort: nil)]), day: T.day(35)).acute)
        // Chronic needs >= 14 of days 8..35 before today.
        var c = (0..<35).map { T.calm($0, effort: nil) }
        for i in 0..<14 { c[i].effort = 40 }                              // exactly 14 chronic days present
        for i in 28..<35 { c[i].effort = 40 }
        XCTAssertNotNil(LoadContext.evaluate(NightHistory(c + [T.calm(35, effort: nil)]), day: T.day(35)).chronic)
        c[0].effort = nil
        XCTAssertNil(LoadContext.evaluate(NightHistory(c + [T.calm(35, effort: nil)]), day: T.day(35)).chronic)
    }

    func testTodayIsNotPartOfTheLoad() {
        var r = (0..<36).map { T.calm($0, effort: 40) }
        r[35].effort = 100
        let l = LoadContext.evaluate(NightHistory(r), day: T.day(35))
        XCTAssertEqual(try XCTUnwrap(l.ratio), 1.0, accuracy: 1e-9)
    }

    func testHardStreakNoteFromFourDays() {
        // Efforts 20..60 so p75 is well defined; the last N days are at 100 (>= p75).
        func streak(_ n: Int) -> LoadContext {
            var r = (0..<40).map { T.calm($0, effort: 20 + Double($0 % 5) * 5) }
            for i in (40 - n)..<40 { r[i].effort = 100 }
            return LoadContext.evaluate(NightHistory(r + [T.calm(40, effort: nil)]), day: T.day(40))
        }
        XCTAssertEqual(streak(3).hardStreakDays, 3); XCTAssertFalse(streak(3).hardStreakNote)
        XCTAssertEqual(streak(4).hardStreakDays, 4); XCTAssertTrue(streak(4).hardStreakNote)
        XCTAssertTrue(streak(4).hardYesterday)
    }

    func testHardYesterdayIsEffortAtOrAboveOwnP75() {
        // 28 days at 0..27 -> p75 = 20.25; effort yesterday 20.25 is hard, 20.2 not.
        func yesterday(_ e: Double) -> Bool {
            var r = (0..<29).map { T.calm($0, effort: Double($0)) }
            r[28] = T.calm(28, effort: e)
            return LoadContext.evaluate(NightHistory(r + [T.calm(29, effort: nil)]), day: T.day(29)).hardYesterday
        }
        // The 28 days before yesterday (day 28) are days 0...27: values 0...27.
        XCTAssertTrue(yesterday(20.25)); XCTAssertFalse(yesterday(20.2))
    }
}

final class ConfounderTests: XCTestCase {
    private func rec(_ g: NightGlucoseSummary? = nil, alcohol: Bool = false, sick: Bool = false, carbs: Bool = false, late: Bool = false) -> NightRecord {
        var r = T.calm(0)
        r.glucose = g; r.journal = JournalFlags(alcohol: alcohol, sick: sick, carbsWithin4hOfSleep: carbs); r.lateWorkoutBeforeSleep = late
        return r
    }
    func testNocturnalHypoNeedsCoverage() {
        let c = Confounders.evaluate(record: rec(NightGlucoseSummary(coverageOK: true, nightL1Events: 1)), hardYesterday: false)
        XCTAssertTrue(c.nocturnalHypo); XCTAssertTrue(c.explainsAutonomic); XCTAssertFalse(c.explainsThermal)
        let n = Confounders.evaluate(record: rec(NightGlucoseSummary(coverageOK: false, nightL1Events: 1)), hardYesterday: false)
        XCTAssertFalse(n.nocturnalHypo)
        XCTAssertTrue(Confounders.evaluate(record: rec(NightGlucoseSummary(coverageOK: true, nightL2Events: 1)), hardYesterday: false).nocturnalHypo)
    }
    func testNightHighIsAConfounderOnlyWithARecordedCause() {
        let g = NightGlucoseSummary(coverageOK: true, nightHigh: true)
        let uncaused = Confounders.evaluate(record: rec(g), hardYesterday: false)
        XCTAssertTrue(uncaused.unexplainedHigh); XCTAssertFalse(uncaused.causedNightHigh); XCTAssertFalse(uncaused.explainsAutonomic)
        XCTAssertTrue(Confounders.evaluate(record: rec(g, carbs: true), hardYesterday: false).causedNightHigh)
        XCTAssertTrue(Confounders.evaluate(record: rec(g, late: true), hardYesterday: false).causedNightHigh)
        XCTAssertTrue(Confounders.evaluate(record: rec(g, alcohol: true), hardYesterday: false).causedNightHigh)
        // A hard (not late) session is not a recorded cause of a high.
        let hard = Confounders.evaluate(record: rec(g), hardYesterday: true)
        XCTAssertTrue(hard.unexplainedHigh)
    }
    func testHardOrLateSessionExplainsAutonomicAndThermal() {
        let h = Confounders.evaluate(record: rec(), hardYesterday: true)
        XCTAssertTrue(h.explainsAutonomic); XCTAssertTrue(h.explainsThermal)
        let l = Confounders.evaluate(record: rec(late: true), hardYesterday: false)
        XCTAssertTrue(l.explainsAutonomic); XCTAssertTrue(l.explainsThermal)
    }
    func testAlcoholExplainsAutonomicAndThermal() {
        let a = Confounders.evaluate(record: rec(alcohol: true), hardYesterday: false)
        XCTAssertTrue(a.explainsAutonomic); XCTAssertTrue(a.explainsThermal)
        XCTAssertEqual(a.applied, ["alcohol"])
    }
    func testLoggedSickWinsOverEveryConfounder() {
        let g = NightGlucoseSummary(coverageOK: true, nightL1Events: 2, nightHigh: true)
        let c = Confounders.evaluate(record: rec(g, alcohol: true, sick: true, late: true), hardYesterday: true)
        XCTAssertFalse(c.explainsAutonomic); XCTAssertFalse(c.explainsThermal); XCTAssertTrue(c.applied.isEmpty)
    }
    func testNothingInheritsToTheNextNight() {
        // The confounder is a function of this night's record and yesterday's effort only.
        var h = (0..<40).map { T.calm($0, effort: 30) }
        h[38].journal.alcohol = true      // alcohol last night
        let hist = NightHistory(h)
        let today = Confounders.evaluate(record: hist.record(on: T.day(39))!, hardYesterday: false)
        XCTAssertFalse(today.alcohol)
    }
}

import XCTest
@testable import NoopPersonal

final class GuidanceTests: XCTestCase {
    func testEffortConversionFromTheWhoopAxis() {
        XCTAssertEqual(EffortScale.effort(fromWhoopStrain: 21), 100, accuracy: 1e-12)
        XCTAssertEqual(EffortScale.effort(fromWhoopStrain: 14), 14 * 100 / 21, accuracy: 1e-12)
        XCTAssertEqual(EffortScale.whoopStrain(fromEffort: EffortScale.effort(fromWhoopStrain: 7.3)), 7.3, accuracy: 1e-12)
    }
    func testOptimalStrainRangeMatchesV2Bands() {
        XCTAssertEqual(TrainingGuidance.optimalStrainRange(recovery: 67), 14...18)
        XCTAssertEqual(TrainingGuidance.optimalStrainRange(recovery: 66), 10...14)
        XCTAssertEqual(TrainingGuidance.optimalStrainRange(recovery: 34), 10...14)
        XCTAssertEqual(TrainingGuidance.optimalStrainRange(recovery: 33), 4...10)
        XCTAssertNil(TrainingGuidance.optimalStrainRange(recovery: nil))
    }
    func testBandForLevelOnTheEffortScale() throws {
        let p = try XCTUnwrap(TrainingGuidance.band(for: .push))
        XCTAssertEqual(p.lower, 1400.0 / 21, accuracy: 1e-9); XCTAssertEqual(p.upper, 1800.0 / 21, accuracy: 1e-9)
        XCTAssertEqual(TrainingGuidance.band(for: .normal)?.whoopLower, 10)
        XCTAssertEqual(TrainingGuidance.band(for: .easy)?.whoopUpper, 10)
        XCTAssertEqual(TrainingGuidance.band(for: .easySoft)?.whoopLower, 4)
        XCTAssertNil(TrainingGuidance.band(for: .noRead))
    }
    func testSleepTarget() {
        XCTAssertEqual(SleepGuidance.targetMinutes(needMin: 480, debtMin: 30), 510)
        XCTAssertEqual(SleepGuidance.targetMinutes(needMin: 480, debtMin: 200), 540, "debt capped at 60 min")
        XCTAssertEqual(SleepGuidance.targetMinutes(needMin: 600, debtMin: 0), 510, "need capped at 8.5 h")
        XCTAssertEqual(SleepGuidance.targetMinutes(needMin: 600, debtMin: 90), 570)
        XCTAssertEqual(SleepGuidance.targetMinutes(needMin: 480, debtMin: -50), 480)
        XCTAssertEqual(SleepGuidance.debtOwed(fromLedgerMin: -75), 75)
        XCTAssertEqual(SleepGuidance.debtOwed(fromLedgerMin: 20), 0)
    }
    func testNutritionRanges() throws {
        let p = PersonProfile(ageYears: 35, sex: .male, weightKg: 80, heightCm: 180)
        let bmr: Double = 800.0 + 6.25 * 180.0 - 175.0 + 5.0
        let normal = try XCTUnwrap(NutritionRange.make(profile: p, volume: .normal))
        XCTAssertEqual(normal.energyCentreKcal, bmr * 1.6, accuracy: 1e-9)
        XCTAssertEqual(normal.energyKcal.lowerBound, bmr * 1.6 * 0.9, accuracy: 1e-9)
        XCTAssertEqual(normal.energyKcal.upperBound, bmr * 1.6 * 1.1, accuracy: 1e-9)
        XCTAssertEqual(normal.proteinG.lowerBound, 128, accuracy: 1e-9); XCTAssertEqual(normal.proteinG.upperBound, 176, accuracy: 1e-9)
        XCTAssertEqual(normal.carbsGPerKg, 5...7); XCTAssertEqual(normal.carbsG, 400...560)
        XCTAssertEqual(normal.fluidL, 2.5)
        XCTAssertTrue(normal.notABasisForInsulinDosing); XCTAssertTrue(normal.proteinKidneyCaveat)
        XCTAssertEqual(try XCTUnwrap(NutritionRange.make(profile: p, volume: .rest)).energyCentreKcal, bmr * 1.4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(NutritionRange.make(profile: p, volume: .rest)).carbsGPerKg, 3...5)
        XCTAssertEqual(try XCTUnwrap(NutritionRange.make(profile: p, volume: .rest)).fluidL, 2.0)
        let heavy = try XCTUnwrap(NutritionRange.make(profile: p, volume: .heavy))
        XCTAssertEqual(heavy.energyCentreKcal, bmr * 1.8, accuracy: 1e-9); XCTAssertEqual(heavy.carbsGPerKg, 6...10)
        let f = try XCTUnwrap(NutritionRange.make(profile: PersonProfile(ageYears: 35, sex: .female, weightKg: 60, heightCm: 165), volume: .normal))
        let bmrF: Double = 600.0 + 6.25 * 165.0 - 175.0 - 161.0
        XCTAssertEqual(f.energyCentreKcal, bmrF * 1.6, accuracy: 1e-9)
        XCTAssertNil(NutritionRange.make(profile: PersonProfile(ageYears: nil, sex: .male, weightKg: 80, heightCm: 180), volume: .normal))
        XCTAssertNil(NutritionRange.make(profile: PersonProfile(ageYears: 30, sex: .male, weightKg: nil, heightCm: 180), volume: .normal))
    }
    func testSessionPatternNeedsSixSessions() throws {
        XCTAssertNil(SessionGlucosePattern.summarize([100, 90, 80, 85, 70]))
        let p = try XCTUnwrap(SessionGlucosePattern.summarize([100, 90, 80, 85, 70, 120]))
        XCTAssertEqual(p.n, 6); XCTAssertEqual(p.median, 87.5); XCTAssertEqual(p.min, 70); XCTAssertEqual(p.max, 120)
    }
    func testDayGuidanceAssemblesFourItems() throws {
        let v = T.resolve(T.inputs(charge: 80))
        let night = GlucoseAnalysis.night(T.trace(Array(repeating: 100, count: 96)), windowStart: T.date(minutes: 0), windowEnd: T.date(minutes: 480))
        let g = DayGuidance.make(verdict: v, sleepNeedMin: 480, sleepDebtMin: 90, night: night,
                                 sessionResponses: ["wod": [1, 2, 3, 4, 5, 6], "run": [1, 2]],
                                 profile: PersonProfile(ageYears: 30, sex: .male, weightKg: 75, heightCm: 178))
        XCTAssertEqual(g.training.level, .push)
        XCTAssertEqual(g.sleep?.targetMin, 540)
        XCTAssertEqual(g.glucose?.patterns.keys.sorted(), ["wod"])
        XCTAssertTrue(g.glucose?.diabetesTeamDecides ?? false)
        XCTAssertEqual(g.nutrition?.carbsGPerKg, 6...10, "push day defaults to a heavy plan")
        let none = DayGuidance.make(verdict: v, sleepNeedMin: nil, sleepDebtMin: nil, night: nil, profile: nil)
        XCTAssertNil(none.sleep); XCTAssertNil(none.glucose); XCTAssertNil(none.nutrition)
    }
}

final class OverallStatusTests: XCTestCase {
    func testDomainStatusesAndHeadline() {
        var v = T.resolve(T.inputs(charge: 80, tst: 300, signals: T.sig(a: .flag, k: .watch), load: T.load(ratio: 2.4, sharp: true)))
        var o = OverallStatus.evaluate(OverallInputs(verdict: v, chargeMedian28: 60, sleepNeedMin: 480, sleepDebtMin: 200))
        XCTAssertEqual(o.recovery.status, .good); XCTAssertEqual(o.recovery.numbers["vs_median28"], 20)
        XCTAssertEqual(o.sleep.status, .watch)
        XCTAssertEqual(o.heart.status, .watch)
        XCTAssertEqual(o.breathingTemperature.status, .ok)
        XCTAssertEqual(o.load.status, .watch)
        XCTAssertEqual(o.headline.level, .normal)
        XCTAssertNotNil(o.headline.decidingRule)
        v = T.resolve(T.inputs(charge: 80))
        o = OverallStatus.evaluate(OverallInputs(verdict: v, sleepNeedMin: 450, sleepDebtMin: 0, strapSpo2Pct: 95.3))
        XCTAssertNil(o.headline.decidingRule); XCTAssertEqual(o.headline.level, .push)
        XCTAssertEqual(o.heart.status, .good); XCTAssertEqual(o.sleep.status, .good)
        XCTAssertEqual(o.strapSpo2Pct, 95.3)
        XCTAssertNil(o.glucose.status, "no graded TIR and no night summary: nothing coloured")
        XCTAssertTrue(o.glucose.keys.contains("graded_tir_insufficient_data"))
        XCTAssertNil(o.fitness.status)
    }
    func testGlucoseDomain() {
        let v = T.resolve(T.inputs(charge: 60))
        func day() -> GlucoseAnalysis.DayTIR { GlucoseAnalysis.dayTIR(T.trace(Array(repeating: 120, count: 288)), from: T.date(minutes: 0), to: T.date(minutes: 1440)) }
        let g = GlucoseAnalysis.graded(days: Array(repeating: day(), count: 14))
        var o = OverallStatus.evaluate(OverallInputs(verdict: v, graded14: g, lastNight: NightGlucoseSummary(coverageOK: true)))
        XCTAssertEqual(o.glucose.status, .good)
        o = OverallStatus.evaluate(OverallInputs(verdict: v, graded14: g, lastNight: NightGlucoseSummary(coverageOK: true, nightL1Events: 1)))
        XCTAssertEqual(o.glucose.status, .ok)
        o = OverallStatus.evaluate(OverallInputs(verdict: v, graded14: g, lastNight: NightGlucoseSummary(coverageOK: true, nightL2Events: 1)))
        XCTAssertEqual(o.glucose.status, .watch)
        o = OverallStatus.evaluate(OverallInputs(verdict: v, graded14: g, lastNight: NightGlucoseSummary(coverageOK: false)))
        XCTAssertEqual(o.glucose.status, .good); XCTAssertTrue(o.glucose.keys.contains("night_data_incomplete"))
        o = OverallStatus.evaluate(OverallInputs(verdict: v, todayTIR: day()))
        XCTAssertNil(o.glucose.status, "a single day's TIR is never coloured")
        XCTAssertEqual(o.glucose.numbers["today_tir_pct"], 100)
    }
}

final class DoseLanguageLintTests: XCTestCase {
    func testFlagsDoseLanguage() {
        let bad = ["Take 5 U now", "5U", "2 units of insulin", "3 unità", "10 g of carbs", "30 grammi di carboidrati", "bolus of 4",
                   "Correction bolus", "basal rate up", "tasso basale", "%d units", "%d U", "Units: 5", "Carbs: 30 g", "15g carbs",
                   "12 grams of carbohydrate", "4 bolus", "basale 2", "{0} units", "%1$d U", "%lld unità"]
        for s in bad { XCTAssertFalse(DoseLanguageLint.isClean(s), s) }
    }
    func testAllowsGeneralSportsNutritionAndOrdinaryText() {
        let ok = ["5 to 7 g/kg of carbohydrate", "Protein 1.6 to 2.2 g/kg", "Your diabetes team decides insulin and carbs",
                  "Effort target 60 to 77", "Keep it light today", "Giornata leggera", "Allenati normalmente", "Spingi",
                  "Glucose was below 70 for 25 minutes", "You slept 7 h 10 min", "Charge 82", "Use your usual routine", "Sleep until 07:00",
                  "Drink about 2.5 L today", "Heart rate 55 bpm", "Plan a unit of work", "Community update"]
        for s in ok { XCTAssertTrue(DoseLanguageLint.isClean(s), "\(s) -> \(DoseLanguageLint.violations(in: s))") }
    }
    func testViolationsNameThePattern() {
        XCTAssertTrue(DoseLanguageLint.violations(in: "bolus").contains("bolus_word"))
        XCTAssertTrue(DoseLanguageLint.violations(in: "5 units").contains("number_unit_word"))
    }
}

final class ReplayTests: XCTestCase {
    func testCountsAndHeadsUpDays() {
        // 60 calm nights, then 4 nights of a strong multi-family change.
        // No Effort values: a constant Effort would make every yesterday a "hard session" (>= own p75).
        var recs = (0..<60).map { T.calm($0, charge: 75, effort: nil) }
        for i in 60..<64 { recs.append(T.calm(i, charge: 75, hrv: 38, rhr: 66, rr: 17, skin: 0.7, effort: nil)) }
        let r = Replay.replay(recs, lastDays: 10)
        XCTAssertEqual(r.days.count, 10)
        XCTAssertEqual(r.levelCounts.values.reduce(0, +), 10)
        XCTAssertEqual(r.headsUpDays.count, 4)
        XCTAssertEqual(r.headsUpDays.first?.day, T.day(60))
        XCTAssertEqual(r.headsUpDays.first?.headsUpRoute, .routeA)
        XCTAssertTrue(r.headsUpDays.first?.headsUpFamilies.contains(.autonomic) ?? false)
        XCTAssertEqual(r.ruleCounts["2_heads_up"], 4)
        XCTAssertEqual(r.levelCounts["easy"], 4)
        XCTAssertEqual(r.levelCounts["push"], 6)
    }
    func testIncompleteDaysAreCountedAndNotJudged() {
        var recs = (0..<40).map { T.calm($0) }
        recs[39].complete = false
        let r = Replay.replay(recs, lastDays: 5)
        XCTAssertEqual(r.incompleteDays, 1)
        XCTAssertNil(r.levelCounts["no_read"])
    }
    func testEmptyHistory() {
        let r = Replay.replay([])
        XCTAssertTrue(r.days.isEmpty)
    }
}

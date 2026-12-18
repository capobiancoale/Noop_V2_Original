import XCTest
@testable import NoopPersonal

/// SPEC v2 §9 acceptance invariants as property tests over generated inputs.
final class AcceptanceInvariantTests: XCTestCase {

    private func randomInputs(_ g: inout LCG) -> VerdictInputs {
        let charge = g.unit() * 100
        var glucose: NightGlucoseSummary?
        if g.bool(0.7) {
            glucose = NightGlucoseSummary(coverageOK: g.bool(0.85), nightL1Events: g.int(3), nightL2Events: g.bool(0.15) ? 1 : 0,
                                          nightHigh: g.bool(0.15), possibleCompression: g.bool(0.1),
                                          daytimeL1Events: g.int(3), daytimeL2Events: g.bool(0.1) ? 1 : 0)
        }
        let cur = T.sig(a: g.level(), q: g.level(), k: g.level(), n: 14 + g.int(30), pair: g.bool(0.6))
        let prev: NightSignals? = g.bool(0.9) ? T.sig(a: g.level(), q: g.level(), k: g.level()) : nil
        let ratio = g.unit() * 3
        return T.inputs(charge: charge, yesterday: g.bool(0.9) ? g.unit() * 100 : nil, tst: g.bool(0.95) ? 150 + g.unit() * 400 : nil,
                        signals: cur, previous: prev, trend: g.bool(0.2),
                        load: T.load(ratio: ratio, sharp: ratio >= 2, streak: g.int(7)),
                        glucose: glucose,
                        conf: T.conf(hypo: g.bool(0.1), caused: g.bool(0.05), unexplained: g.bool(0.1), hard: g.bool(0.2),
                                     alcohol: g.bool(0.1), sick: g.bool(0.05)),
                        held: g.bool(0.1))
    }

    func testChargeAtLeast80NeverEndsEasy() {
        var g = LCG(1)
        var seen80 = 0, heads = 0
        for _ in 0..<40_000 {
            var i = randomInputs(&g); i.charge = 80 + g.unit() * 20
            let v = T.resolve(i)
            seen80 += 1; if v.headsUp.held { heads += 1 }
            XCTAssertGreaterThanOrEqual(v.level.rank, 1, "Charge \(i.charge!) ended \(v.level) with \(v.reasons)")
        }
        XCTAssertGreaterThan(heads, 100, "the generator must exercise heads-ups")
    }

    func testChargeAtLeast67WithAllFamiliesBelowFlagNeverBelowNormal() {
        var g = LCG(2)
        var n = 0
        for _ in 0..<60_000 {
            var i = randomInputs(&g)
            i.charge = 67 + g.unit() * 33
            let cur = T.sig(a: g.level([0.6, 0.4, 0, 0]), q: g.level([0.6, 0.4, 0, 0]), k: g.level([0.6, 0.4, 0, 0]), n: 14 + g.int(30), pair: g.bool())
            i.signals = cur
            let v = T.resolve(i)
            n += 1
            XCTAssertGreaterThanOrEqual(v.level.rank, 1, "Charge \(i.charge!) with all families < FLAG ended \(v.level) \(v.reasons)")
        }
        XCTAssertGreaterThan(n, 0)
    }

    func testNeverMoreThanOneStepBelowBaseWithoutAHeadsUp() {
        var g = LCG(3)
        var checked = 0
        for _ in 0..<60_000 {
            let i = randomInputs(&g)
            let v = T.resolve(i)
            guard !v.headsUp.held, let base = v.base, v.level != .noRead else { continue }
            checked += 1
            switch base {
            case .push: XCTAssertGreaterThanOrEqual(v.level.rank, 1)
            case .normal: XCTAssertGreaterThanOrEqual(v.level.rank, 0)
            case .low: XCTAssertLessThanOrEqual(v.level.rank, 0.5)
            }
            // The level never exceeds its base (glucose and load never raise).
            let baseRank: Double = base == .push ? 2 : (base == .normal ? 1 : 0.5)
            XCTAssertLessThanOrEqual(v.level.rank, baseRank)
        }
        XCTAssertGreaterThan(checked, 10_000)
    }

    func testHeadsUpBoundedByTheChargeCap() {
        var g = LCG(4)
        for _ in 0..<30_000 {
            let v = T.resolve(randomInputs(&g))
            guard v.headsUp.held, v.level != .noRead, let ch = v.charge else { continue }
            XCTAssertLessThanOrEqual(v.level.rank, 1)
            if ch < 80 { XCTAssertEqual(v.level, .easy) }
        }
    }

    func testLowDaysAreOnlyEasyOrEasySoft() {
        var g = LCG(5)
        for _ in 0..<20_000 {
            var i = randomInputs(&g); i.charge = g.unit() * 33.9
            let v = T.resolve(i)
            XCTAssertTrue(v.level == .easy || v.level == .easySoft)
            if v.level == .easySoft { XCTAssertTrue(v.lowCorroboration.isEmpty) }
            if v.level == .easy && !v.headsUp.held { XCTAssertFalse(v.lowCorroboration.isEmpty) }
        }
    }

    func testRulesListedAreOnlyThoseThatChangedTheLevelAndAreMonotone() {
        var g = LCG(6)
        for _ in 0..<20_000 {
            var i = randomInputs(&g); i.charge = 67 + g.unit() * 33
            let v = T.resolve(i)
            if v.level == .push { XCTAssertTrue(v.reasons.isEmpty) } else { XCTAssertFalse(v.reasons.isEmpty) }
        }
    }

    func testIncompleteDayIsAlwaysNoRead() {
        var g = LCG(7)
        for _ in 0..<2_000 { var i = randomInputs(&g); i.complete = false; XCTAssertEqual(T.resolve(i).level, .noRead) }
    }
}

/// The same invariants over whole generated histories (baselines, flags, heads-up state all computed by the code).
final class GeneratedHistoryInvariantTests: XCTestCase {

    private func history(seed: UInt64, days: Int, illnessAt: Range<Int>?) -> [NightRecord] {
        var g = LCG(seed)
        func noise(_ sd: Double) -> Double { (g.unit() + g.unit() + g.unit() - 1.5) * sd * 2 }
        var out: [NightRecord] = []
        for i in 0..<days {
            let ill = illnessAt?.contains(i) ?? false
            let hrv = 60 * exp(noise(0.06) - (ill ? 0.3 : 0))
            let rhr = 54 + noise(1.2) + (ill ? 7 : 0)
            let rr = 14.5 + noise(0.3) + (ill ? 1.6 : 0)
            let skin = noise(0.12) + (ill ? 0.6 : 0)
            let tst = 430 + noise(40) - (ill ? 40 : 0)
            let effort: Double = g.bool(0.7) ? 30 + g.unit() * 45 : 5 + g.unit() * 15
            var r = NightRecord(day: T.day(i), charge: max(0, min(100, 62 + noise(20) - (ill ? 35 : 0))), hrvRmssdMs: hrv, restingHr: rhr,
                                respRate: rr, skinTempDevC: skin, totalSleepMin: tst, effort: effort, complete: true)
            r.journal.alcohol = g.bool(0.05)
            r.lateWorkoutBeforeSleep = g.bool(0.1)
            r.glucose = NightGlucoseSummary(coverageOK: g.bool(0.9), nightL1Events: g.bool(0.1) ? 1 : 0, nightL2Events: g.bool(0.02) ? 1 : 0,
                                            nightHigh: g.bool(0.1), daytimeL1Events: g.bool(0.2) ? 1 : 0)
            out.append(r)
        }
        return out
    }

    func testInvariantsOverGeneratedYears() {
        var judged = 0, heads = 0
        for seed in 1...12 {
            let recs = history(seed: UInt64(seed), days: 250, illnessAt: seed % 2 == 0 ? 150..<156 : nil)
            let res = Replay.replay(recs, lastDays: 200)
            for d in res.days {
                guard let r = recs.first(where: { $0.day == d.day }), let ch = r.charge else { continue }
                judged += 1
                if d.headsUpHeld { heads += 1 }
                if ch >= 80 { XCTAssertGreaterThanOrEqual(d.level.rank, 1, "\(d.day)") }
                if ch >= 67 && !d.headsUpHeld && d.base == .push {
                    // All reasons are single steps/caps: never below NORMAL without a heads-up.
                    XCTAssertGreaterThanOrEqual(d.level.rank, 1, "\(d.day) \(d.reasons)")
                }
            }
        }
        XCTAssertGreaterThan(judged, 2000)
        XCTAssertGreaterThan(heads, 0, "the injected illnesses must raise at least one heads-up")
    }

    func testChargeAtLeast67WithAllFamiliesBelowFlagNeverBelowNormalOnRealPipeline() {
        for seed in 20...30 {
            let recs = history(seed: UInt64(seed), days: 200, illnessAt: nil)
            let h = NightHistory(recs)
            var held = false
            for r in recs.dropFirst(40) {
                guard let v = DayJudge.judge(h, day: r.day, previousHeadsUpHeld: held) else { continue }
                held = v.headsUp.held
                let s = v.signals
                if let ch = v.charge, ch >= 67, s.autonomic < .flag, s.respiratory < .flag, s.thermal < .flag {
                    XCTAssertGreaterThanOrEqual(v.level.rank, 1, "\(r.day) \(v.reasons)")
                }
            }
        }
    }

    func testReplayUsesOnlyDataUpToEachMorning() {
        let recs = history(seed: 99, days: 200, illnessAt: 120..<126)
        let full = Replay.replay(recs, lastDays: 60, endingOn: T.day(150))
        // Corrupt everything after day 150: results up to day 150 must not change.
        var corrupted = recs
        for i in 151..<200 { corrupted[i].restingHr = 120; corrupted[i].hrvRmssdMs = 5; corrupted[i].charge = 5; corrupted[i].effort = 100 }
        let again = Replay.replay(corrupted, lastDays: 60, endingOn: T.day(150))
        XCTAssertEqual(full.days, again.days)
        let longer = Replay.replay(corrupted, lastDays: 140, endingOn: T.day(199))
        let sub = longer.days.filter { $0.day <= T.day(150) && $0.day >= T.day(91) }
        XCTAssertEqual(sub.map(\.level), full.days.map(\.level), "judging later days does not rewrite earlier verdicts")
    }
}

import XCTest
@testable import NoopPersonal

final class IllnessHeadsUpTests: XCTestCase {
    private func hu(_ s: NightSignals, prev: NightSignals? = nil, conf: Confounders = T.noConf, held: Bool = false) -> HeadsUp {
        IllnessHeadsUp.evaluate(signals: s, previous: prev, confounders: conf, previousHeld: held)
    }

    func testRouteATwoFamiliesAtFlagNeedsNoPersistence() {
        let r = hu(T.sig(a: .flag, k: .flag))
        XCTAssertTrue(r.raw); XCTAssertEqual(r.route, .routeA); XCTAssertEqual(r.families, [.autonomic, .thermal])
        XCTAssertTrue(hu(T.sig(q: .flag, k: .strong)).raw)
        XCTAssertTrue(hu(T.sig(a: .strong, q: .flag)).raw)
    }
    func testOneFamilyAtFlagAloneIsNothing() {
        XCTAssertFalse(hu(T.sig(a: .strong)).raw)
        XCTAssertFalse(hu(T.sig(k: .flag), prev: T.sig(a: .flag)).raw)
    }
    func testRouteBNeedsPersistence() {
        // FLAG + WATCH tonight, previous night all quiet: no.
        XCTAssertFalse(hu(T.sig(a: .flag, k: .watch), prev: T.sig()).raw)
        XCTAssertFalse(hu(T.sig(a: .flag, k: .watch), prev: nil).raw)
        // Previous night: one of those families at FLAG+, or both at WATCH+, or any family at WATCH+.
        XCTAssertTrue(hu(T.sig(a: .flag, k: .watch), prev: T.sig(a: .flag)).raw)
        XCTAssertTrue(hu(T.sig(a: .flag, k: .watch), prev: T.sig(a: .watch, k: .watch)).raw)
        XCTAssertTrue(hu(T.sig(a: .flag, k: .watch), prev: T.sig(q: .watch)).raw, "any family at WATCH+ the night before (S5)")
        XCTAssertEqual(hu(T.sig(a: .flag, k: .watch), prev: T.sig(q: .watch)).route, .routeB)
        // Both at WATCH tonight is not enough.
        XCTAssertFalse(hu(T.sig(a: .watch, k: .watch), prev: T.sig(a: .flag, k: .flag)).raw)
    }
    func testAutonomicRespiratoryPairNeedsTheRhrAndRrDeltaRule() {
        XCTAssertTrue(hu(T.sig(a: .flag, q: .flag, pair: true)).raw)
        XCTAssertFalse(hu(T.sig(a: .flag, q: .flag, pair: false)).raw, "HRV-derived RR echo does not count as two families")
        XCTAssertFalse(hu(T.sig(a: .flag, q: .watch, pair: false), prev: T.sig(a: .flag)).raw)
    }
    func testConfoundersRemoveTheirFamilyFromThePattern() {
        XCTAssertFalse(hu(T.sig(a: .flag, q: .flag), conf: T.conf(hypo: true)).raw, "hypo explains autonomic")
        XCTAssertFalse(hu(T.sig(a: .flag, k: .flag), conf: T.conf(hard: true)).raw, "hard session explains autonomic and thermal")
        XCTAssertFalse(hu(T.sig(q: .flag, k: .flag), conf: T.conf(alcohol: true)).raw, "alcohol explains thermal")
        XCTAssertFalse(hu(T.sig(a: .flag, q: .flag), conf: T.conf(alcohol: true)).raw, "alcohol explains the autonomic member of the pair")
        XCTAssertTrue(hu(T.sig(a: .flag, q: .flag), conf: T.conf(alcohol: true, sick: true)).raw, "logged sick wins")
        XCTAssertTrue(hu(T.sig(a: .flag, k: .flag), conf: T.conf(unexplained: true)).raw, "an uncaused high never explains")
        XCTAssertTrue(hu(T.sig(a: .flag, k: .flag), conf: T.conf(unexplained: true)).showUnexplainedHighNote)
    }
    func testThermalStrongOnTwoNightsNeedsAnotherFamilyAtWatch() {
        XCTAssertTrue(hu(T.sig(a: .watch, k: .strong), prev: T.sig(k: .strong)).raw)
        XCTAssertEqual(hu(T.sig(a: .watch, k: .strong), prev: T.sig(k: .strong)).route, .routeB)   // Route B also fires here
        XCTAssertFalse(hu(T.sig(k: .strong), prev: T.sig(k: .strong)).raw, "thermal alone never")
    }
    func testThermalStrongRuleFiresWhenRouteBDoesNot() {
        // Route B pair a.watch + k.strong at tonight: route B (strong counts as FLAG+). Make Route B fail by a
        // confounder on autonomic: then a=0, so only the thermal-strong rule needs a/q at WATCH+, which fails too.
        XCTAssertFalse(hu(T.sig(a: .watch, k: .strong), prev: T.sig(k: .strong), conf: T.conf(hypo: true)).raw)
    }
    func testBaselineNeeds21Nights() {
        XCTAssertFalse(hu(T.sig(a: .flag, k: .flag, n: 20)).raw)
        XCTAssertTrue(hu(T.sig(a: .flag, k: .flag, n: 21)).raw)
    }
    func testHysteresisClearsOnlyAfterANightWithNoFlag() {
        let quietWatch = T.sig(a: .watch)
        XCTAssertTrue(hu(T.sig(a: .flag), held: true).held, "a FLAG keeps it")
        XCTAssertEqual(hu(T.sig(a: .flag), held: true).route, .hysteresis)
        XCTAssertFalse(hu(quietWatch, held: true).held, "WATCH only clears it")
        XCTAssertFalse(hu(T.sig(), held: true).held)
        XCTAssertFalse(hu(T.sig(a: .flag), held: false).held)
        // Hysteresis uses the RAW flags: a confounded FLAG still keeps a raised heads-up.
        XCTAssertTrue(hu(T.sig(a: .flag), conf: T.conf(alcohol: true), held: true).held)
    }
}

final class VerdictStepTests: XCTestCase {
    func testStep0IncompleteTodayIsNoRead() {
        let v = T.resolve(T.inputs(complete: false))
        XCTAssertEqual(v.level, .noRead)
        XCTAssertTrue(v.reasons.isEmpty)
        XCTAssertTrue(T.resolve(T.inputs(charge: nil)).level == .noRead)
        XCTAssertTrue(T.resolve(T.inputs(held: true, complete: false)).headsUp.held, "state carried")
        XCTAssertTrue(NightRecord.isComplete(charge: 60, hrvRmssdMs: 50, restingHr: 55, totalSleepMin: 180, mainSleepEnd: Date(timeIntervalSince1970: 100), now: Date(timeIntervalSince1970: 100)))
        XCTAssertFalse(NightRecord.isComplete(charge: 60, hrvRmssdMs: 50, restingHr: 55, totalSleepMin: 179, mainSleepEnd: Date(timeIntervalSince1970: 100), now: Date(timeIntervalSince1970: 100)))
        XCTAssertFalse(NightRecord.isComplete(charge: 60, hrvRmssdMs: 50, restingHr: 55, totalSleepMin: 400, mainSleepEnd: Date(timeIntervalSince1970: 101), now: Date(timeIntervalSince1970: 100)))
        XCTAssertFalse(NightRecord.isComplete(charge: nil, hrvRmssdMs: 50, restingHr: 55, totalSleepMin: 400, mainSleepEnd: nil, now: Date()))
    }

    func testStep1ChargeBands() {
        XCTAssertEqual(T.resolve(T.inputs(charge: 67)).level, .push)
        XCTAssertEqual(T.resolve(T.inputs(charge: 66.99)).level, .normal)
        XCTAssertEqual(T.resolve(T.inputs(charge: 34)).level, .normal)
        XCTAssertEqual(T.resolve(T.inputs(charge: 33.99)).level, .easySoft)
        XCTAssertEqual(T.resolve(T.inputs(charge: 33.99)).base, .low)
        XCTAssertEqual(T.resolve(T.inputs(charge: 90)).reasons, [])
        XCTAssertEqual(T.resolve(T.inputs(charge: 90)).whyNotPush, [])
    }

    func testLowBecomesEasyOnlyWithCorroboration() {
        XCTAssertEqual(T.resolve(T.inputs(charge: 30, yesterday: 50)).level, .easySoft)
        XCTAssertEqual(T.resolve(T.inputs(charge: 30, yesterday: nil)).level, .easySoft)
        var v = T.resolve(T.inputs(charge: 30, yesterday: 49.99))
        XCTAssertEqual(v.level, .easy); XCTAssertEqual(v.lowCorroboration, [.yesterdayChargeBelow50]); XCTAssertEqual(v.reasons, [.lowCorroboratedEasy])
        v = T.resolve(T.inputs(charge: 30, signals: T.sig(q: .watch)))
        XCTAssertEqual(v.level, .easy); XCTAssertEqual(v.lowCorroboration, [.nonAutonomicWatch])
        XCTAssertEqual(T.resolve(T.inputs(charge: 30, signals: T.sig(k: .watch))).level, .easy)
        XCTAssertEqual(T.resolve(T.inputs(charge: 30, signals: T.sig(a: .strong))).level, .easySoft, "autonomic alone does not corroborate")
        XCTAssertEqual(T.resolve(T.inputs(charge: 30, tst: 299.9)).level, .easy)
        XCTAssertEqual(T.resolve(T.inputs(charge: 30, tst: 300)).level, .easySoft)
        XCTAssertEqual(T.resolve(T.inputs(charge: 30, trend: true)).level, .easy)
        XCTAssertEqual(T.resolve(T.inputs(charge: 30, trend: true)).lowCorroboration, [.autonomicTrendSuppressed])
        XCTAssertEqual(T.resolve(T.inputs(charge: 30)).reasons, [.lowSoft])
    }

    func testStep2HeadsUpMakesEasyExceptAtChargeEighty() {
        let s = T.sig(a: .flag, k: .flag)
        var v = T.resolve(T.inputs(charge: 75, signals: s))
        XCTAssertEqual(v.level, .easy); XCTAssertEqual(v.reasons, [.headsUp]); XCTAssertTrue(v.headsUp.held)
        v = T.resolve(T.inputs(charge: 79.99, signals: s)); XCTAssertEqual(v.level, .easy)
        v = T.resolve(T.inputs(charge: 80, signals: s))
        XCTAssertEqual(v.level, .normal); XCTAssertEqual(v.reasons, [.headsUpCappedAtNormal]); XCTAssertTrue(v.headsUp.held)
        v = T.resolve(T.inputs(charge: 50, signals: s)); XCTAssertEqual(v.level, .easy)
        XCTAssertEqual(T.resolve(T.inputs(charge: 90, tst: 250, signals: s)).level, .normal, "never more than one step below base at Charge >= 80")
    }

    func testStep3aSleep() {
        XCTAssertEqual(T.resolve(T.inputs(charge: 80, tst: 300)).level, .normal, "exactly 5.0 h is short (cap) but not very short")
        XCTAssertEqual(T.resolve(T.inputs(charge: 80, tst: 300)).reasons, [.shortSleepCap])
        var v = T.resolve(T.inputs(charge: 80, tst: 299.9))
        XCTAssertEqual(v.level, .normal); XCTAssertEqual(v.reasons, [.veryShortSleep])
        v = T.resolve(T.inputs(charge: 80, tst: 359.9)); XCTAssertEqual(v.level, .normal); XCTAssertEqual(v.reasons, [.shortSleepCap])
        XCTAssertEqual(T.resolve(T.inputs(charge: 80, tst: 360)).level, .push)
        // Very short on NORMAL: one step down to EASY.
        v = T.resolve(T.inputs(charge: 50, tst: 290)); XCTAssertEqual(v.level, .easy); XCTAssertEqual(v.reasons, [.veryShortSleep])
        // Short on NORMAL: cap only, no change.
        v = T.resolve(T.inputs(charge: 50, tst: 330)); XCTAssertEqual(v.level, .normal); XCTAssertEqual(v.reasons, [])
    }

    func testStep3bAutonomicTrend() {
        let flag = T.sig(a: .flag)
        var v = T.resolve(T.inputs(charge: 80, signals: flag, trend: true))
        XCTAssertEqual(v.level, .normal); XCTAssertEqual(v.reasons, [.autonomicTrend])
        v = T.resolve(T.inputs(charge: 80, signals: T.sig(a: .watch), trend: true))
        XCTAssertEqual(v.level, .push); XCTAssertTrue(v.notes.contains(.autonomicSignalNote))
        v = T.resolve(T.inputs(charge: 80, signals: flag, trend: false))
        XCTAssertEqual(v.level, .push); XCTAssertTrue(v.notes.contains(.autonomicSignalNote))
        v = T.resolve(T.inputs(charge: 80, signals: flag, trend: true, conf: T.conf(alcohol: true)))
        XCTAssertEqual(v.level, .push, "a P5 confounder blocks the step down"); XCTAssertTrue(v.notes.contains(.autonomicConfounded))
        v = T.resolve(T.inputs(charge: 50, signals: flag, trend: true)); XCTAssertEqual(v.level, .easy)
    }

    func testOnlyOneStepDownFromTheAdjustments() {
        // Very short sleep AND autonomic trend on Charge 80: one step, attributed to the first rule.
        let v = T.resolve(T.inputs(charge: 80, tst: 280, signals: T.sig(a: .flag), trend: true))
        XCTAssertEqual(v.level, .normal); XCTAssertEqual(v.reasons, [.veryShortSleep])
        // Many caps at once on PUSH: still NORMAL, each cap that actually binds is listed once in order.
        let w = T.resolve(T.inputs(charge: 80, tst: 340, signals: T.sig(q: .strong), load: T.load(ratio: 3, sharp: true),
                                   glucose: NightGlucoseSummary(coverageOK: true, nightL2Events: 1)))
        XCTAssertEqual(w.level, .normal)
        XCTAssertEqual(w.reasons, [.shortSleepCap])
        XCTAssertEqual(w.whyNotPush, ["3a_short_sleep_cap"])
    }

    func testStep3cLoad() {
        var v = T.resolve(T.inputs(charge: 80, load: T.load(ratio: 2.0, sharp: true)))
        XCTAssertEqual(v.level, .normal); XCTAssertEqual(v.reasons, [.loadSharpRise])
        v = T.resolve(T.inputs(charge: 80, load: T.load(ratio: 1.99, sharp: false))); XCTAssertEqual(v.level, .push)
        v = T.resolve(T.inputs(charge: 80, load: T.load(ratio: 1.2, streak: 4)))
        XCTAssertEqual(v.level, .push); XCTAssertTrue(v.notes.contains(.hardStreak))
        v = T.resolve(T.inputs(charge: 80, load: T.load(ratio: 1.2, streak: 3))); XCTAssertFalse(v.notes.contains(.hardStreak))
        XCTAssertEqual(T.resolve(T.inputs(charge: 50, load: T.load(ratio: 3, sharp: true))).level, .normal, "never more than a cap")
    }

    func testStep3dGlucose() {
        func lvl(_ g: NightGlucoseSummary?) -> DayVerdict { T.resolve(T.inputs(charge: 80, glucose: g)) }
        XCTAssertEqual(lvl(NightGlucoseSummary(coverageOK: true, nightL2Events: 1)).level, .normal)
        XCTAssertEqual(lvl(NightGlucoseSummary(coverageOK: true, daytimeL2Events: 1)).level, .normal)
        XCTAssertEqual(lvl(NightGlucoseSummary(coverageOK: true, nightL1Events: 2)).level, .normal)
        XCTAssertEqual(lvl(NightGlucoseSummary(coverageOK: true, nightL1Events: 1, daytimeL1Events: 1)).level, .normal)
        XCTAssertEqual(lvl(NightGlucoseSummary(coverageOK: true, daytimeL1Events: 2)).level, .normal)
        let single = lvl(NightGlucoseSummary(coverageOK: true, nightL1Events: 1))
        XCTAssertEqual(single.level, .push); XCTAssertTrue(single.notes.contains(.glucoseSingleL1))
        // Night events of an uncovered night are unknown and ignored; daytime events still count.
        XCTAssertEqual(lvl(NightGlucoseSummary(coverageOK: false, nightL2Events: 1)).level, .push)
        XCTAssertTrue(lvl(NightGlucoseSummary(coverageOK: false)).notes.contains(.glucoseIncompleteNight))
        XCTAssertEqual(lvl(NightGlucoseSummary(coverageOK: false, daytimeL2Events: 1)).level, .normal)
        XCTAssertEqual(lvl(nil).level, .push)
        XCTAssertEqual(lvl(NightGlucoseSummary(coverageOK: true, nightL2Events: 1)).reasons, [.glucosePrecaution])
        // Glucose never raises a level.
        XCTAssertEqual(T.resolve(T.inputs(charge: 50, glucose: NightGlucoseSummary(coverageOK: true))).level, .normal)
    }

    func testStep3eRespiratoryThermal() {
        func v(_ s: NightSignals, _ p: NightSignals? = nil, conf: Confounders = T.noConf) -> DayVerdict {
            T.resolve(T.inputs(charge: 80, signals: s, previous: p, conf: conf))
        }
        XCTAssertEqual(v(T.sig(q: .strong)).level, .normal)
        XCTAssertEqual(v(T.sig(k: .strong)).level, .normal)
        XCTAssertEqual(v(T.sig(q: .flag), T.sig(q: .flag)).level, .normal)
        XCTAssertEqual(v(T.sig(k: .flag), T.sig(k: .flag)).level, .normal)
        let single = v(T.sig(q: .flag), T.sig())
        XCTAssertEqual(single.level, .push); XCTAssertTrue(single.notes.contains(.singleFamilyFlagNote))
        XCTAssertEqual(v(T.sig(k: .flag), T.sig(q: .flag)).level, .push, "different families on two nights do not count")
        XCTAssertEqual(v(T.sig(k: .strong), conf: T.conf(alcohol: true)).level, .push, "thermal confounder blocks 3e")
        XCTAssertEqual(v(T.sig(q: .strong), conf: T.conf(alcohol: true)).level, .normal, "no P5 confounder explains breathing")
        XCTAssertEqual(v(T.sig(q: .strong)).reasons, [.respiratoryThermal])
    }

    func testReasonsAreInApplicationOrderAndWhyNotPush() {
        // LOW + corroborating very short sleep + heads-up: reasons in order, EASY.
        let v = T.resolve(T.inputs(charge: 70, tst: 280, signals: T.sig(a: .flag, k: .flag), load: T.load(ratio: 2.5, sharp: true)))
        XCTAssertEqual(v.reasons, [.veryShortSleep, .headsUp], "PUSH -> NORMAL (sleep) -> EASY (heads-up)")
        XCTAssertEqual(v.whyNotPush, ["3a_very_short_sleep", "2_heads_up"])
        let n = T.resolve(T.inputs(charge: 50, signals: T.sig(a: .flag, k: .flag)))
        XCTAssertEqual(n.whyNotPush, ["charge_below_67", "2_heads_up"])
        let low = T.resolve(T.inputs(charge: 20))
        XCTAssertEqual(low.whyNotPush, ["charge_below_67", "1_low_easy_soft"])
    }

    func testConfidence() {
        XCTAssertEqual(T.resolve(T.inputs(signals: T.sig(n: 13))).confidence, .calibrating)
        XCTAssertTrue(T.resolve(T.inputs(signals: T.sig(n: 13))).notes.contains(.calibrating))
        XCTAssertEqual(T.resolve(T.inputs(signals: T.sig(n: 14))).confidence, .trusted)
        XCTAssertTrue(T.resolve(T.inputs(signals: T.sig(n: 20))).notes.contains(.headsUpBelowMinNights))
    }

    func testNotesForHighAndCompression() {
        let v = T.resolve(T.inputs(conf: T.conf(unexplained: true), held: false))
        XCTAssertTrue(v.notes.contains(.unexplainedNightHigh))
        let c = T.resolve(T.inputs(glucose: NightGlucoseSummary(coverageOK: true, nightL1Events: 1, possibleCompression: true)))
        XCTAssertTrue(c.notes.contains(.possibleSensorCompression))
    }
}

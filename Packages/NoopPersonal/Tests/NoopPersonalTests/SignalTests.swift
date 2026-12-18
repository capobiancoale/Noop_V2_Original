import XCTest
@testable import NoopPersonal

final class CivilDayTests: XCTestCase {
    func testRoundTripAndShift() {
        XCTAssertEqual(CivilDay.ordinal(of: "1970-01-01"), 0)
        XCTAssertEqual(CivilDay.key(ofOrdinal: 0), "1970-01-01")
        XCTAssertEqual(CivilDay.shifted("2024-02-28", by: 2), "2024-03-01")   // leap year
        XCTAssertEqual(CivilDay.shifted("2025-01-01", by: -1), "2024-12-31")
        for o in stride(from: -800, to: 30_000, by: 37) { XCTAssertEqual(CivilDay.ordinal(of: CivilDay.key(ofOrdinal: o)), o) }
        XCTAssertNil(CivilDay.ordinal(of: "2025-13-01"))
        XCTAssertNil(CivilDay.ordinal(of: "garbage"))
    }
    func testNoFunctionNamedDayString() throws {
        // A repo gate fails on any function named dayString: scan this package's sources.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let src = root.appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: src, includingPropertiesForKeys: nil))
        var n = 0
        for case let u as URL in files where u.pathExtension == "swift" {
            n += 1
            XCTAssertFalse(try String(contentsOf: u).contains("dayString"), u.lastPathComponent)
        }
        XCTAssertGreaterThan(n, 5)
    }
}

final class RobustBaselineTests: XCTestCase {
    func testMedianMadAndFloor() throws {
        let b = try XCTUnwrap(RobustBaseline.make([1, 2, 3, 4, 100], floor: 0.5))
        XCTAssertEqual(b.center, 3)
        XCTAssertEqual(b.scale, 1.4826, accuracy: 1e-12)   // MAD of |x-3| = [2,1,0,1,97] -> 1
        XCTAssertEqual(b.sigma, 1.4826, accuracy: 1e-12)
        let flat = try XCTUnwrap(RobustBaseline.make([5, 5, 5, 5], floor: 0.25))
        XCTAssertEqual(flat.scale, 0)
        XCTAssertEqual(flat.sigma, 0.25)
        XCTAssertNil(RobustBaseline.make([], floor: 1))
        XCTAssertEqual(Stats.median([1, 2, 3, 4]), 2.5)
    }
    func testPercentileMatchesLinearInterpolation() {
        XCTAssertEqual(Stats.percentile([1, 2, 3, 4], 75) ?? 0, 3.25, accuracy: 1e-12)
        XCTAssertEqual(Stats.percentile([10], 75), 10)
        XCTAssertEqual(Stats.percentile(Array(0..<28).map(Double.init), 75) ?? 0, 20.25, accuracy: 1e-12)
    }
}

/// Every threshold boundary of the §2 table (baseline of 28 identical nights, so sigma = the floor).
final class SignalFlagTests: XCTestCase {

    func testHrvBoundaries() {
        // z = ln(60/v) / 0.15 (floor); WATCH z>=1, FLAG z>=1.5, STRONG z>=2 AND drop>=27 %.
        func level(z: Double) -> FlagLevel { T.signals(hrv: 60 * exp(-z * 0.15)).hrv.level }
        XCTAssertEqual(level(z: 0.99), .none)
        XCTAssertEqual(level(z: 1.01), .watch)
        XCTAssertEqual(level(z: 1.49), .watch)
        XCTAssertEqual(level(z: 1.51), .flag)
        XCTAssertEqual(level(z: 1.99), .flag)
        XCTAssertEqual(level(z: 2.2), .strong, "z 2.2 is a 28.1 % drop")
    }

    func testHrvStrongNeedsTheDropAndFlagDropBinds() {
        // drop 26.9 % (z 2.07) -> FLAG; drop 27.1 % -> STRONG.
        XCTAssertEqual(T.signals(hrv: 60 * (1 - 0.269)).hrv.level, .flag)
        XCTAssertEqual(T.signals(hrv: 60 * (1 - 0.271)).hrv.level, .strong)
        let s = T.signals(hrv: 60 * (1 - 0.271))
        XCTAssertEqual(try XCTUnwrap(s.hrv.delta), 0.271, accuracy: 1e-9)
        XCTAssertEqual(T.signals(hrv: 80).hrv.level, .none, "HRV above range is never a flag")
        XCTAssertTrue(T.signals(hrv: 80).hrvAboveRange)
    }

    func testRhrBoundaries() {
        XCTAssertEqual(T.signals(rhr: 55 + 2.99).rhr.level, .none)
        XCTAssertEqual(T.signals(rhr: 55 + 3.01).rhr.level, .watch)
        XCTAssertEqual(T.signals(rhr: 55 + 4.99).rhr.level, .watch)
        XCTAssertEqual(T.signals(rhr: 55 + 5.01).rhr.level, .flag)
        XCTAssertEqual(T.signals(rhr: 55 + 7.99).rhr.level, .flag)
        XCTAssertEqual(T.signals(rhr: 55 + 8.01).rhr.level, .strong)
        XCTAssertEqual(T.signals(rhr: 45).rhr.level, .none, "lower RHR is not a flag")
    }

    func testRrBoundaries() {
        // floor 0.6: WATCH needs delta >= 0.9 (z 1.5); FLAG 1.2 (z 2.0); STRONG 1.5 (z 2.5 and delta 1.5).
        XCTAssertEqual(T.signals(rr: 15 + 0.89).rr.level, .none)
        XCTAssertEqual(T.signals(rr: 15 + 0.91).rr.level, .watch)
        XCTAssertEqual(T.signals(rr: 15 + 1.19).rr.level, .watch)
        XCTAssertEqual(T.signals(rr: 15 + 1.21).rr.level, .flag)
        XCTAssertEqual(T.signals(rr: 15 + 1.49).rr.level, .flag)
        XCTAssertEqual(T.signals(rr: 15 + 1.51).rr.level, .strong)
    }

    func testSkinBoundariesAndUpwardOnly() {
        XCTAssertEqual(T.signals(skin: 0.37).skin.level, .none)
        XCTAssertEqual(T.signals(skin: 0.38).skin.level, .watch)
        XCTAssertEqual(T.signals(skin: 0.49).skin.level, .watch)
        XCTAssertEqual(T.signals(skin: 0.51).skin.level, .flag)
        XCTAssertEqual(T.signals(skin: 0.79).skin.level, .flag)
        XCTAssertEqual(T.signals(skin: 0.81).skin.level, .strong)
        XCTAssertEqual(T.signals(skin: -0.9).skin.level, .none)
    }

    func testBothAutonomicMembersAtFlagMakeStrong() {
        let s = T.signals(hrv: 60 * exp(-1.6 * 0.15), rhr: 55 + 5.5)
        XCTAssertEqual(s.hrv.level, .flag); XCTAssertEqual(s.rhr.level, .flag)
        XCTAssertEqual(s.autonomic, .strong)
        let one = T.signals(hrv: 60 * exp(-1.6 * 0.15))
        XCTAssertEqual(one.autonomic, .flag)
    }

    func testZMustAlsoBeMetWhenTheBaselineIsNoisy() {
        // RHR baseline alternating 50/60: median 55, sigma 7.41. A +8 bpm night is z 1.08: WATCH only.
        let noisy = (0..<28).map { T.calm($0, rhr: $0 % 2 == 0 ? 50 : 60) }
        let s = T.signals(rhr: 63.0, baseline: noisy)
        XCTAssertEqual(s.rhr.level, .watch)
        XCTAssertEqual(try XCTUnwrap(s.rhr.z), 8 / 7.413, accuracy: 0.01)
    }

    func testRrPairingRule() {
        // RHR at WATCH+ and RR delta >= 1.2 -> pair valid.
        XCTAssertTrue(T.signals(rhr: 55 + 3.5, rr: 15 + 1.25).rrPairValid)
        XCTAssertFalse(T.signals(rhr: 55 + 3.5, rr: 15 + 1.15).rrPairValid, "RR delta below 1.2")
        XCTAssertFalse(T.signals(rhr: 55 + 2.5, rr: 15 + 1.25).rrPairValid, "RHR below WATCH")
        XCTAssertFalse(T.signals(hrv: 60 * exp(-0.4), rhr: 55, rr: 15 + 2).rrPairValid, "HRV alone is not enough")
    }

    func testDataQualityGates() {
        // Fewer than 14 baseline nights: no flag.
        let few = T.signals(rhr: 80, baseline: T.calmHistory(13))
        XCTAssertEqual(few.rhr.level, .none)
        XCTAssertEqual(T.signals(rhr: 80, baseline: T.calmHistory(14)).rhr.level, .strong)
        // Nights with TST < 180 do not enter the baseline; 14 good + 14 short nights = 14 nights.
        var mixed = (0..<14).map { T.calm($0) }; mixed += (14..<28).map { T.calm($0, rhr: 99, tst: 179) }
        let m = T.signals(rhr: 65, baseline: mixed)
        XCTAssertEqual(m.rhr.baselineN, 14)
        XCTAssertEqual(m.rhr.level, .strong)
        // Today's own TST < 180: no flags.
        XCTAssertEqual(T.signals(rhr: 80, tst: 179).rhr.level, .none)
        XCTAssertEqual(T.signals(rhr: 80, tst: 180).rhr.level, .strong)
        // RR outside 8...25 and absolute skin temperatures are ignored.
        XCTAssertEqual(T.signals(rr: 26).rr.level, .none)
        XCTAssertEqual(T.signals(skin: 5.0).skin.level, .none)
        let absoluteSkin = (0..<28).map { T.calm($0, skin: 33.5) }
        XCTAssertEqual(T.signals(skin: 1.0, baseline: absoluteSkin).skin.level, .none, "imported absolute values are missing")
        // Only the 28 calendar days before today count: a spike 29 days back is outside.
        var h = T.calmHistory(29); h[0] = T.calm(0, rhr: 200)
        XCTAssertEqual(SignalEngine.signals(NightHistory(h + [T.calm(29, rhr: 55)]), day: T.day(29)).rhr.baselineN, 28)
        // No record for the day.
        XCTAssertEqual(SignalEngine.signals(NightHistory(T.calmHistory(5)), day: T.day(40)).autonomic, .none)
    }

    func testBaselineNightsCountsHrvAndRhr() {
        XCTAssertEqual(T.signals().baselineNights, 28)
        XCTAssertEqual(T.signals(baseline: T.calmHistory(20)).baselineNights, 20)
    }
}

final class AutonomicTrendTests: XCTestCase {
    private func history(refLn: Double, recentLn: Double, recentCount: Int = 7, total: Int = 70) -> NightHistory {
        // 60 prior nights alternating +-0.1 around refLn, then `recentCount` nights at recentLn (and calm gaps).
        var recs: [NightRecord] = []
        for i in 0..<total {
            let recent = i >= total - 7
            let present = !recent || i >= total - recentCount
            let ln = recent ? recentLn : refLn + (i % 2 == 0 ? 0.1 : -0.1)
            recs.append(NightRecord(day: T.day(i), charge: 60, hrvRmssdMs: present ? exp(ln) : nil, restingHr: 55, respRate: 15,
                                    totalSleepMin: 450))
        }
        return NightHistory(recs)
    }
    func testSuppressedBelowHalfSDAndNotAbove() {
        let ref = log(60.0)
        // SD of +-0.1 alternating is ~0.1; threshold = mean - 0.05.
        XCTAssertTrue(AutonomicTrend.evaluate(history(refLn: ref, recentLn: ref - 0.2), day: T.day(69)).suppressed)
        XCTAssertFalse(AutonomicTrend.evaluate(history(refLn: ref, recentLn: ref - 0.02), day: T.day(69)).suppressed)
        XCTAssertFalse(AutonomicTrend.evaluate(history(refLn: ref, recentLn: ref + 0.3), day: T.day(69)).suppressed)
    }
    func testNeedsFiveOfSevenNights() {
        let ref = log(60.0)
        XCTAssertTrue(AutonomicTrend.evaluate(history(refLn: ref, recentLn: ref - 0.3, recentCount: 5), day: T.day(69)).suppressed)
        let four = AutonomicTrend.evaluate(history(refLn: ref, recentLn: ref - 0.3, recentCount: 4), day: T.day(69))
        XCTAssertFalse(four.suppressed); XCTAssertEqual(four.nights7, 4)
    }
    func testReferenceWindowFallbacks() {
        let ref = log(60.0)
        let r60 = AutonomicTrend.evaluate(history(refLn: ref, recentLn: ref), day: T.day(69))
        XCTAssertEqual(r60.referenceNights, 60)
        let r30 = AutonomicTrend.evaluate(history(refLn: ref, recentLn: ref, total: 45), day: T.day(44))
        XCTAssertEqual(r30.referenceNights, 30)
        let r21 = AutonomicTrend.evaluate(history(refLn: ref, recentLn: ref, total: 22), day: T.day(21))
        XCTAssertEqual(r21.referenceNights, 21)
        let none = AutonomicTrend.evaluate(history(refLn: ref, recentLn: ref - 1, total: 21), day: T.day(20))
        XCTAssertFalse(none.suppressed); XCTAssertEqual(none.referenceNights, 0, "fewer than 21 reference nights")
    }
}

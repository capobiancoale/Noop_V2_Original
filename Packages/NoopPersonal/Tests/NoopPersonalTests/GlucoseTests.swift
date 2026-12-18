import XCTest
@testable import NoopPersonal

/// Consensus CGM events (Battelino 2023) on SPEC v2's 5-minute grid with a 20-minute interpolation gap.
final class GlucoseEventTests: XCTestCase {
    private let t0 = T.t0
    private func events(_ r: [GlucoseReading]) -> [GlucoseEvent] { GlucoseAnalysis.events(r) }

    func testTenMinutesLowIsNotAnEvent() {
        XCTAssertTrue(events(T.trace([100, 90, 68, 66, 100, 110, 120])).isEmpty)
    }
    func testFifteenMinutesLowIsALevel1Event() {
        let e = events(T.trace([100, 68, 65, 63, 80, 90, 100, 110]))
        XCTAssertEqual(e.count, 1)
        XCTAssertEqual(e[0].level, 1)
        XCTAssertEqual(e[0].start.timeIntervalSince1970, t0 + 5 * 60)
        XCTAssertEqual(e[0].end.timeIntervalSince1970, t0 + 20 * 60, "ends where the 15-minute recovery starts")
        XCTAssertEqual(e[0].durationMin, 15)
        XCTAssertEqual(e[0].nadir, 63)
        XCTAssertFalse(e[0].extended); XCTAssertFalse(e[0].censored)
    }
    func testExactly70IsNotLow() {
        XCTAssertTrue(events(T.trace([100, 70, 70, 70, 70, 100, 100, 100])).isEmpty)
        XCTAssertEqual(events(T.trace([100, 69.9, 69.9, 69.9, 100, 100, 100, 100])).count, 1)
    }
    func testShortRecoveryDoesNotEndTheEvent() {
        // 15 min low, 10 min back in range, 15 min low again, then a real recovery: ONE event.
        let e = events(T.trace([68, 65, 63, 75, 80, 66, 64, 62, 90, 95, 100, 105]))
        XCTAssertEqual(e.count, 1); XCTAssertEqual(e[0].durationMin, 40); XCTAssertEqual(e[0].nadir, 62)
    }
    func testTwoEventsWhenTheRecoveryLastsFifteenMinutes() {
        XCTAssertEqual(events(T.trace([68, 65, 63, 75, 80, 85, 66, 64, 62, 90, 95, 100])).count, 2)
    }
    func testEndRuleNeeds15MinutesAtOrAbove70() {
        // Exactly 70 counts as back in range: 3 points (15 min) at 70 end the event.
        XCTAssertEqual(events(T.trace([68, 65, 63, 70, 70, 70, 66, 64, 62, 90, 95, 100])).count, 2)
        XCTAssertEqual(events(T.trace([68, 65, 63, 70, 70, 66, 64, 62, 90, 95, 100])).count, 1)
    }
    func testLevel2NeedsFifteenMinutesBelow54() {
        let l2 = events(T.trace([80, 60, 52, 50, 49, 58, 65, 80, 85, 90]))
        XCTAssertEqual(l2.count, 1); XCTAssertEqual(l2[0].level, 2); XCTAssertEqual(l2[0].nadir, 49)
        XCTAssertEqual(events(T.trace([80, 60, 52, 50, 58, 60, 80, 85, 90]))[0].level, 1, "10 minutes below 54 is not Level 2")
        XCTAssertEqual(events(T.trace([80, 53.9, 53.9, 53.9, 80, 85, 90, 95]))[0].level, 2)
        XCTAssertEqual(events(T.trace([80, 54, 54, 54, 80, 85, 90, 95]))[0].level, 1, "54 itself is level 1")
    }
    func testExtendedNeedsMoreThan120ConsecutiveMinutes() {
        XCTAssertFalse(events(T.trace([90] + Array(repeating: 65, count: 24) + [90, 95, 100]))[0].extended)
        XCTAssertTrue(events(T.trace([90] + Array(repeating: 65, count: 25) + [90, 95, 100]))[0].extended)
    }
    func testInterpolatesAcrossGapsUpToTwentyMinutes() {
        // 20-minute gap between the readings at minute 5 and minute 25 is bridged: one 25-minute event.
        let r = T.trace([100, 65]) + T.trace([63, 100, 105, 110], startMin: 25)
        let e = events(r)
        XCTAssertEqual(e.count, 1); XCTAssertEqual(e[0].durationMin, 25)
    }
    func testGapOfTwentyFiveMinutesIsMissingData() {
        // 25 min between minute 5 and minute 30 (was bridged by the old 45-min rule): missing, event censored.
        let r = T.trace([100, 65, 64, 63]) + T.trace([62, 100, 105, 110], startMin: 40)
        let e = events(r)
        XCTAssertEqual(e.count, 1)
        XCTAssertTrue(e[0].censored)
        let g = GlucoseAnalysis.resample(T.trace([100]) + T.trace([100], startMin: 20))
        XCTAssertEqual(g.compactMap(\.mgdl).count, 5, "gap of exactly 20 min is bridged")
        let g2 = GlucoseAnalysis.resample(T.trace([100]) + T.trace([100], startMin: 25))
        XCTAssertEqual(g2.compactMap(\.mgdl).count, 2, "gap of 25 min is not")
    }
    func testLongGapCensorsTheEvent() {
        let r = T.trace([100, 66, 64, 62, 61]) + T.trace([120, 125, 130], startMin: 80)
        let e = events(r)
        XCTAssertEqual(e.count, 1); XCTAssertTrue(e[0].censored)
        XCTAssertEqual(e[0].end.timeIntervalSince1970, t0 + 25 * 60)
    }
    func testEventsAfterAGapAreStillFound() {
        let first = T.trace([100, 66, 64, 62])
        let second = T.trace([100, 95, 67, 65, 63, 90, 95, 100, 105], startMin: 135)
        let e = events(first + second)
        XCTAssertEqual(e.count, 2); XCTAssertTrue(e[0].censored); XCTAssertFalse(e[1].censored)
        XCTAssertEqual(e[1].start.timeIntervalSince1970, t0 + (135 + 10) * 60); XCTAssertEqual(e[1].nadir, 63)
    }
    func testFifteenMinuteSensorsNeedTwoLowReadings() {
        XCTAssertTrue(events(T.trace([100, 65, 100, 110], every: 15)).isEmpty)
        // 15-minute spacing is bridged (<= 20 min), so two low readings 15 min apart span 20 min below 70: one event.
        XCTAssertEqual(events(T.trace([100, 65, 64, 100, 110, 115], every: 15)).count, 1)
    }
    func testDuplicateReadingsFromTwoAppsDoNotChangeEvents() {
        let a = T.trace([100, 68, 65, 63, 80, 90, 100, 110])
        XCTAssertEqual(events(a + a).count, 1)
    }
}

final class GlucoseNightTests: XCTestCase {
    private let ws = T.date(minutes: 0), we = T.date(minutes: 480)   // 8 h night
    private func flat(_ v: Double, from: Double = 0, to: Double = 480, every: Double = 5) -> [GlucoseReading] {
        let n = Int((to - from) / every)
        return T.trace(Array(repeating: v, count: n), every: every, startMin: from)
    }

    func testCoverageThresholdIs70Percent() {
        // 96 grid points in 8 h; 70 % = 67.2 points. 68 points present => OK, 67 => not.
        func night(points: Int) -> GlucoseAnalysis.NightAnalysis {
            GlucoseAnalysis.night(T.trace(Array(repeating: 100, count: points)), windowStart: ws, windowEnd: we)
        }
        XCTAssertFalse(night(points: 67).coverageOK)
        XCTAssertTrue(night(points: 68).coverageOK)
        XCTAssertEqual(night(points: 96).coverage, 1, accuracy: 1e-12)
        XCTAssertTrue(night(points: 67).events.isEmpty, "no event statement without coverage")
        XCTAssertNil(night(points: 67).nightHigh, "no high statement without coverage")
        XCTAssertEqual(night(points: 96).nightHigh, false)
    }
    func testNightEventsAreCounted() {
        var v = Array(repeating: 100.0, count: 96)
        for i in 30..<35 { v[i] = 60 }          // 25 min L1
        for i in 60..<65 { v[i] = 50 }          // 25 min L2
        let n = GlucoseAnalysis.night(T.trace(v), windowStart: ws, windowEnd: we)
        XCTAssertEqual(n.l1Events, 1); XCTAssertEqual(n.l2Events, 1)
        let s = GlucoseAnalysis.summary(T.trace(v), windowStart: ws, windowEnd: we)
        XCTAssertEqual(s.nightL1Events, 1); XCTAssertEqual(s.nightL2Events, 1); XCTAssertTrue(s.coverageOK)
    }
    func testDaytimeEventsOfThePrevious24hAreSeparate() {
        // A low at minute -600 (daytime before the night window), the night is clean.
        let day = T.trace([100, 66, 64, 62, 61, 100, 100, 100], startMin: -600)
        let night = flat(100)
        let s = GlucoseAnalysis.summary(day + night, windowStart: ws, windowEnd: we)
        XCTAssertEqual(s.daytimeL1Events, 1); XCTAssertEqual(s.nightL1Events, 0)
        // An event older than 24 h before the window end is not counted.
        let old = T.trace([100, 66, 64, 62, 61, 100, 100, 100], startMin: -1_600)
        XCTAssertEqual(GlucoseAnalysis.summary(old + night, windowStart: ws, windowEnd: we).daytimeL1Events, 0)
    }

    func testCompressionArtefactPattern() {
        // Plunge 100 -> 40 in 5 min, low for 15-20 min, rebound 45 -> 100 in 5 min: possible compression.
        var v = Array(repeating: 100.0, count: 96)
        v[40] = 55; v[41] = 45; v[42] = 45; v[43] = 45; v[44] = 100
        let e = GlucoseAnalysis.events(T.trace(v))
        XCTAssertEqual(e.count, 1); XCTAssertTrue(e[0].possibleCompression)
        XCTAssertTrue(GlucoseAnalysis.night(T.trace(v), windowStart: ws, windowEnd: we).possibleCompression)
        // A gentle physiological fall and slow recovery is not.
        var w = Array(repeating: 100.0, count: 96)
        let shape: [Double] = [95, 88, 80, 72, 66, 62, 60, 61, 63, 66, 69, 72, 76, 80]
        for (k, x) in shape.enumerated() { w[30 + k] = x }
        let g = GlucoseAnalysis.events(T.trace(w))
        XCTAssertEqual(g.count, 1); XCTAssertFalse(g[0].possibleCompression)
        // Steep fall but slow rebound: not flagged.
        var x = Array(repeating: 100.0, count: 96)
        x[40] = 55; x[41] = 45; x[42] = 45; x[43] = 48; x[44] = 52; x[45] = 58; x[46] = 64; x[47] = 69; x[48] = 75; x[49] = 82; x[50] = 90
        XCTAssertFalse(GlucoseAnalysis.events(T.trace(x))[0].possibleCompression)
    }

    // MARK: Night high (>= 120 contiguous min > 250, starting >= 90 min after onset)

    private func high(runStart: Int, runPoints: Int, onsetMin: Double = 0, level: Double = 260) -> Bool? {
        var v = Array(repeating: 150.0, count: 96)
        for i in runStart..<(runStart + runPoints) where i < 96 { v[i] = level }
        return GlucoseAnalysis.night(T.trace(v), windowStart: ws, windowEnd: we, sleepOnset: T.date(minutes: onsetMin)).nightHigh
    }
    func testNightHighNeeds120ContiguousMinutes() {
        XCTAssertEqual(high(runStart: 30, runPoints: 24), true)     // 120 min
        XCTAssertEqual(high(runStart: 30, runPoints: 23), false)    // 115 min
    }
    func testNightHighThresholdIsStrictlyAbove250() {
        XCTAssertEqual(high(runStart: 30, runPoints: 30, level: 250), false)
        XCTAssertEqual(high(runStart: 30, runPoints: 30, level: 250.1), true)
    }
    func testNightHighMustStartAtLeast90MinutesAfterOnset() {
        XCTAssertEqual(high(runStart: 18, runPoints: 30), true)     // starts at minute 90
        XCTAssertEqual(high(runStart: 17, runPoints: 30), false)    // minute 85: the tail of a late meal
        XCTAssertEqual(high(runStart: 0, runPoints: 40), false)
    }
    func testNightHighBrokenByADipIsNotContiguous() {
        var v = Array(repeating: 150.0, count: 96)
        for i in 30..<54 { v[i] = 260 }
        v[42] = 240
        XCTAssertEqual(GlucoseAnalysis.night(T.trace(v), windowStart: ws, windowEnd: we, sleepOnset: ws).nightHigh, false)
    }

    func testFallbackWindowIsMidnightToSixLocal() throws {
        let w = try XCTUnwrap(GlucoseAnalysis.fallbackNightWindow(day: "2024-05-01", utcOffsetSeconds: 7200))
        XCTAssertEqual(w.start.timeIntervalSince1970, 1_714_521_600 - 7200)
        XCTAssertEqual(w.end.timeIntervalSince(w.start), 6 * 3600)
    }
}

final class GlucoseTIRTests: XCTestCase {
    private func day(cover: Double, values: (Int) -> Double) -> GlucoseAnalysis.DayTIR {
        let n = Int(288 * cover)
        let tr = T.trace((0..<n).map(values))
        return GlucoseAnalysis.dayTIR(tr, from: T.date(minutes: 0), to: T.date(minutes: 1440))
    }
    func testSingleDayTIRIsDescriptive() {
        let d = day(cover: 1) { i in i < 144 ? 120 : (i < 216 ? 200 : (i < 252 ? 260 : 60)) }
        XCTAssertEqual(d.tirPct, 50, accuracy: 1e-9)
        XCTAssertEqual(d.tarPct, 25 + 12.5, accuracy: 1e-9)       // > 180: 200 (25 %) + 260 (12.5 %)
        XCTAssertEqual(d.tar250Pct, 12.5, accuracy: 1e-9)
        XCTAssertEqual(d.tbrPct, 12.5, accuracy: 1e-9)
        XCTAssertEqual(d.tbr54Pct, 0)
        XCTAssertTrue(d.coverageOK)
        XCTAssertNotNil(d.cvPct)
    }
    func testTIRBoundsAre70And180Inclusive() {
        let d = GlucoseAnalysis.dayTIR(T.trace([70, 180, 69.9, 180.1]), from: T.date(minutes: 0), to: T.date(minutes: 20))
        XCTAssertEqual(d.tirPct, 50, accuracy: 1e-9)
    }
    func testDayCoverageBoundary() {
        XCTAssertFalse(day(cover: 0.69) { _ in 100 }.coverageOK)
        XCTAssertTrue(day(cover: 0.71) { _ in 100 }.coverageOK)
    }
    func testGradedNeeds10Of14DaysWith70PercentCoverage() {
        let good = day(cover: 1) { _ in 120 }, bad = day(cover: 0.5) { _ in 120 }
        XCTAssertNil(GlucoseAnalysis.graded(days: Array(repeating: good, count: 9) + Array(repeating: bad, count: 5)))
        let g = GlucoseAnalysis.graded(days: Array(repeating: good, count: 10) + Array(repeating: bad, count: 4))
        XCTAssertEqual(g?.daysUsed, 10)
        XCTAssertEqual(g?.targetsMet, 3)
        XCTAssertNil(GlucoseAnalysis.graded(days: []))
    }
    func testGradedTargets() {
        // Counts of the 288 grid points of a full day: < 54, < 70 (incl. those), > 180.
        func graded(severe: Int, low: Int, high: Int) -> GlucoseAnalysis.GradedTIR? {
            let d = day(cover: 1) { i in i < severe ? 50 : (i < low ? 65 : (i < low + high ? 220 : 120)) }
            return GlucoseAnalysis.graded(days: Array(repeating: d, count: 14))
        }
        XCTAssertEqual(graded(severe: 2, low: 11, high: 40)?.targetsMet, 3)          // 0.69 %, 3.8 %, TIR 82 %
        XCTAssertEqual(graded(severe: 2, low: 11, high: 40)?.tbrPct ?? 0, 11.0 / 288 * 100, accuracy: 1e-9)
        XCTAssertEqual(graded(severe: 2, low: 12, high: 40)?.tbrMet, false)          // 4.17 %
        XCTAssertEqual(graded(severe: 3, low: 11, high: 40)?.tbr54Met, false)        // 1.04 %
        XCTAssertEqual(graded(severe: 2, low: 11, high: 75)?.tirMet, true)           // 70.1 %
        XCTAssertEqual(graded(severe: 2, low: 11, high: 77)?.tirMet, false)          // 69.4 %
        XCTAssertEqual(GlucoseAnalysis.gradedMinDays, 10)
    }
}

extension GlucoseNowTests {
    func testRateOnAGlucoseReadingValueType() {
        let r = T.trace([100, 105, 110, 115])
        XCTAssertEqual(GlucoseNow.latest(r)?.ratePerMinute ?? 0, 1.0, accuracy: 1e-9)
        XCTAssertEqual(GlucoseNow.latest(r)?.trend, .steady)
    }
}

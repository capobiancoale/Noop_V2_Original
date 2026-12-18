import XCTest
@testable import NoopPersonal

/// Reproduces the Monte Carlo simulator's SPEC v2 logic (sim2.py, final persistence) exactly: inputs and
/// expected verdicts come from Tools/make_vectors.py.
final class VectorTests: XCTestCase {

    struct File: Decodable { let w0: Int; let series: [Series] }
    struct Series: Decodable {
        let name: String; let length: Int; let days: [String]
        let charge: [Double?], hrv: [Double?], rhr: [Double?], rr: [Double?], skin: [Double?], tst_min: [Double?], effort: [Double?]
        let late_prev: [Bool], alcohol: [Bool], carbs: [Bool], cgm_ok: [Bool]
        let night_l1: [Int], night_l2: [Int], night_high: [Bool], day_l1: [Int], day_l2: [Int]
        let expect: Expect
    }
    struct Expect: Decodable {
        let level: [Double]; let held: [Bool]; let ill: [Bool]; let A: [Int]; let Q: [Int]; let K: [Int]
        let susp: [Bool]; let reasons: [[String]]; let corrob: [[String]]; let conf_auto: [Bool]; let ratio: [Double?]
        let held_prev: [Bool]
    }

    private func load() throws -> File {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "vectors", withExtension: "json", subdirectory: "Resources"))
        return try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
    }

    private func records(_ s: Series) -> [NightRecord] {
        (0..<s.length).map { t in
            NightRecord(day: s.days[t], charge: s.charge[t], hrvRmssdMs: s.hrv[t], restingHr: s.rhr[t], respRate: s.rr[t],
                        skinTempDevC: s.skin[t], totalSleepMin: s.tst_min[t], effort: s.effort[t], complete: true,
                        lateWorkoutBeforeSleep: s.late_prev[t],
                        journal: JournalFlags(alcohol: s.alcohol[t], sick: false, carbsWithin4hOfSleep: s.carbs[t]),
                        glucose: NightGlucoseSummary(coverageOK: s.cgm_ok[t], nightL1Events: s.night_l1[t], nightL2Events: s.night_l2[t],
                                                     nightHigh: s.night_high[t], daytimeL1Events: s.day_l1[t], daytimeL2Events: s.day_l2[t]))
        }
    }

    func testEveryVectorIsReproducedExactly() throws {
        let f = try load()
        var judged = 0, heads = 0, reasonsSeen = Set<String>()
        for s in f.series {
            let h = NightHistory(records(s))
            for t in f.w0..<s.length {
                let i = t - f.w0
                let v = try XCTUnwrap(DayJudge.judge(h, day: s.days[t], previousHeadsUpHeld: s.expect.held_prev[i]))
                let ctx = "\(s.name) day \(t) \(s.days[t])"
                XCTAssertEqual(v.signals.autonomic.rawValue, s.expect.A[i], "A \(ctx)")
                XCTAssertEqual(v.signals.respiratory.rawValue, s.expect.Q[i], "Q \(ctx)")
                XCTAssertEqual(v.signals.thermal.rawValue, s.expect.K[i], "K \(ctx)")
                XCTAssertEqual(v.trendSuppressed, s.expect.susp[i], "trend \(ctx)")
                XCTAssertEqual(v.headsUp.raw, s.expect.ill[i], "ill \(ctx)")
                XCTAssertEqual(v.headsUp.held, s.expect.held[i], "held \(ctx)")
                XCTAssertEqual(v.confounders.explainsAutonomic, s.expect.conf_auto[i], "confAuto \(ctx)")
                XCTAssertEqual(v.level.rank, s.expect.level[i], "level \(ctx)")
                XCTAssertEqual(v.reasons.map(\.rawValue), s.expect.reasons[i], "reasons \(ctx)")
                XCTAssertEqual(v.lowCorroboration.map(\.rawValue), s.expect.corrob[i], "corroboration \(ctx)")
                if let r = s.expect.ratio[i], let m = v.load.ratio { XCTAssertEqual(m, r, accuracy: 1e-9 * max(1, abs(r)), "ratio \(ctx)") }
                else { XCTAssertEqual(s.expect.ratio[i] == nil, v.load.ratio == nil, "ratio presence \(ctx)") }
                judged += 1; if v.headsUp.held { heads += 1 }
                v.reasons.forEach { reasonsSeen.insert($0.rawValue) }
            }
        }
        XCTAssertGreaterThanOrEqual(judged, 1000)
        XCTAssertGreaterThan(heads, 0)
        for r in ["1_low_easy", "1_low_easy_soft", "3a_very_short_sleep", "3a_short_sleep_cap", "3c_load_sharp_rise", "3d_glucose", "3e_resp_thermal", "2_heads_up"] {
            XCTAssertTrue(reasonsSeen.contains(r), "vectors never exercise \(r)")
        }
    }

    /// The chained replay (hysteresis carried by the code itself) agrees with the simulator's held flags and levels.
    func testChainedReplayMatchesTheSimulator() throws {
        let f = try load()
        for s in f.series {
            let res = Replay.replay(records(s), lastDays: s.length)
            let byDay = Dictionary(uniqueKeysWithValues: res.days.map { ($0.day, $0) })
            for t in f.w0..<s.length {
                let i = t - f.w0
                let d = try XCTUnwrap(byDay[s.days[t]])
                XCTAssertEqual(d.headsUpHeld, s.expect.held[i], "held \(s.name) \(t)")
                XCTAssertEqual(d.level.rank, s.expect.level[i], "level \(s.name) \(t)")
            }
        }
    }
}

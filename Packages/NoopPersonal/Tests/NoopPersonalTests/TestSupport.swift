import XCTest
@testable import NoopPersonal

enum T {
    static let base = CivilDay.ordinal(of: "2025-01-01")!
    static func day(_ i: Int) -> String { CivilDay.key(ofOrdinal: base + i) }

    /// A calm night: Charge 60, HRV 60, RHR 55, RR 15, skin 0, TST 450 min, Effort 40.
    static func calm(_ i: Int, charge: Double = 60, hrv: Double = 60, rhr: Double = 55, rr: Double = 15,
                     skin: Double = 0, tst: Double = 450, effort: Double? = 40) -> NightRecord {
        NightRecord(day: day(i), charge: charge, hrvRmssdMs: hrv, restingHr: rhr, respRate: rr, skinTempDevC: skin,
                    totalSleepMin: tst, effort: effort, complete: true)
    }

    /// `n` calm nights (days 0..<n).
    static func calmHistory(_ n: Int) -> [NightRecord] { (0..<n).map { calm($0) } }

    /// 28 calm baseline nights and then today (day 28) with the given values.
    static func signals(hrv: Double = 60, rhr: Double = 55, rr: Double = 15, skin: Double = 0,
                        baseline: [NightRecord]? = nil, tst: Double = 450) -> NightSignals {
        let b = baseline ?? calmHistory(28)
        let h = NightHistory(b + [calm(b.count, hrv: hrv, rhr: rhr, rr: rr, skin: skin, tst: tst)])
        return SignalEngine.signals(h, day: day(b.count))
    }

    static func sig(a: FlagLevel = .none, q: FlagLevel = .none, k: FlagLevel = .none, n: Int = 28,
                    pair: Bool = true, day d: String = "2025-03-01") -> NightSignals {
        NightSignals(day: d,
                     hrv: SignalFlag(kind: .hrv, level: a, z: nil, delta: nil, baselineN: n),
                     rhr: SignalFlag(kind: .rhr, level: a == .strong ? .flag : a, z: nil, delta: nil, baselineN: n),
                     rr: SignalFlag(kind: .rr, level: q, z: nil, delta: nil, baselineN: n),
                     skin: SignalFlag(kind: .skin, level: k, z: nil, delta: nil, baselineN: n),
                     autonomic: a, respiratory: q, thermal: k, baselineNights: n, rrPairValid: pair, hrvAboveRange: false)
    }

    static let noLoad = LoadContext(acute: nil, chronic: nil, ratio: nil, sharpRise: false, hardStreakDays: 0,
                                    hardStreakNote: false, hardYesterday: false)
    static let noConf = Confounders(nocturnalHypo: false, causedNightHigh: false, unexplainedHigh: false,
                                    hardOrLateSession: false, alcohol: false, sickLogged: false)

    static func inputs(charge: Double? = 60, yesterday: Double? = 60, tst: Double? = 450,
                       signals: NightSignals = sig(), previous: NightSignals? = nil, trend: Bool = false,
                       load: LoadContext = noLoad, glucose: NightGlucoseSummary? = nil,
                       conf: Confounders = noConf, held: Bool = false, complete: Bool = true) -> VerdictInputs {
        VerdictInputs(day: "2025-03-01", complete: complete, charge: charge, yesterdayCharge: yesterday, totalSleepMin: tst,
                      signals: signals, previousSignals: previous, trendSuppressed: trend, load: load, glucose: glucose,
                      confounders: conf, previousHeadsUpHeld: held)
    }
    static func resolve(_ i: VerdictInputs) -> DayVerdict { DayVerdictResolver.resolve(i) }

    static func load(ratio: Double? = nil, sharp: Bool = false, streak: Int = 0) -> LoadContext {
        LoadContext(acute: nil, chronic: nil, ratio: ratio, sharpRise: sharp, hardStreakDays: streak, hardStreakNote: streak >= 4, hardYesterday: false)
    }
    static func conf(hypo: Bool = false, caused: Bool = false, unexplained: Bool = false, hard: Bool = false,
                     alcohol: Bool = false, sick: Bool = false) -> Confounders {
        Confounders(nocturnalHypo: hypo, causedNightHigh: caused, unexplainedHigh: unexplained, hardOrLateSession: hard,
                    alcohol: alcohol, sickLogged: sick)
    }

    static let t0 = 1_714_521_600.0   // 2024-05-01 00:00 UTC
    /// A trace from `values` every `every` minutes starting `startMin` minutes after t0.
    static func trace(_ v: [Double], every: Double = 5, startMin: Double = 0) -> [GlucoseReading] {
        v.enumerated().map { i, x in GlucoseReading(date: Date(timeIntervalSince1970: t0 + (startMin + Double(i) * every) * 60), mgdl: x) }
    }
    static func date(minutes: Double) -> Date { Date(timeIntervalSince1970: t0 + minutes * 60) }
}

/// Deterministic generator for property tests.
struct LCG {
    var s: UInt64
    init(_ seed: UInt64) { s = seed }
    mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s >> 11 }
    mutating func unit() -> Double { Double(next() % 1_000_000) / 1_000_000 }
    mutating func int(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    mutating func bool(_ p: Double = 0.5) -> Bool { unit() < p }
    mutating func level(_ weights: [Double] = [0.55, 0.2, 0.15, 0.1]) -> FlagLevel {
        let u = unit(); var acc = 0.0
        for (i, w) in weights.enumerated() { acc += w; if u < acc { return FlagLevel(rawValue: i)! } }
        return .strong
    }
}

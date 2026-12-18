import Foundation

// Overall (§6): per-domain status plus the headline, from the verdict and the context numbers.
// Statuses are good / ok / watch (WATCH is shown in a neutral colour, never red). The numeric cut-offs for
// sleep, load and glucose grading are heuristics of this package (the spec names the inputs, not the cuts).

public enum DomainStatus: String, Sendable, Codable { case good, ok, watch }

public struct DomainReading: Sendable, Equatable {
    /// nil = no statement possible (insufficient data): the app shows nothing coloured.
    public let status: DomainStatus?
    /// Keys explaining the status, e.g. "hrv_flag", "tst_short".
    public let keys: [String]
    /// Supporting numbers by key.
    public let numbers: [String: Double]
    public init(status: DomainStatus?, keys: [String] = [], numbers: [String: Double] = [:]) {
        self.status = status; self.keys = keys; self.numbers = numbers
    }
}

public struct OverallInputs: Sendable {
    public var verdict: DayVerdict
    public var chargeMedian28: Double?
    /// Sleep need in minutes (the app's SleepModel) and the sleep debt owed in minutes (positive = owed).
    public var sleepNeedMin: Double?
    public var sleepDebtMin: Double?
    public var graded14: GlucoseAnalysis.GradedTIR?
    public var lastNight: NightGlucoseSummary?
    /// Today's single-day TIR, shown descriptively (never coloured).
    public var todayTIR: GlucoseAnalysis.DayTIR?
    public var glucoseNow: GlucoseNow?
    /// Weekly VO2max trend in mL/kg/min per week; display only, never in the verdict.
    public var vo2maxTrendPerWeek: Double?
    public var strapSpo2Pct: Double?
    public init(verdict: DayVerdict, chargeMedian28: Double? = nil, sleepNeedMin: Double? = nil, sleepDebtMin: Double? = nil,
                graded14: GlucoseAnalysis.GradedTIR? = nil, lastNight: NightGlucoseSummary? = nil,
                todayTIR: GlucoseAnalysis.DayTIR? = nil, glucoseNow: GlucoseNow? = nil,
                vo2maxTrendPerWeek: Double? = nil, strapSpo2Pct: Double? = nil) {
        self.verdict = verdict; self.chargeMedian28 = chargeMedian28; self.sleepNeedMin = sleepNeedMin
        self.sleepDebtMin = sleepDebtMin; self.graded14 = graded14; self.lastNight = lastNight
        self.todayTIR = todayTIR; self.glucoseNow = glucoseNow; self.vo2maxTrendPerWeek = vo2maxTrendPerWeek
        self.strapSpo2Pct = strapSpo2Pct
    }
}

public struct OverallStatus: Sendable {
    public let headline: Headline
    public let recovery, sleep, heart, breathingTemperature, load, glucose, fitness: DomainReading
    /// SpO2 is a value only.
    public let strapSpo2Pct: Double?

    public struct Headline: Sendable, Equatable {
        public let level: TrainingLevel
        /// The rule that decided the level (the last one applied), nil = "everything in your usual range".
        public let decidingRule: String?
        public let whyNotPush: [String]
        public let headsUp: Bool
    }

    public static func evaluate(_ x: OverallInputs) -> OverallStatus {
        let v = x.verdict, S = v.signals
        let headline = Headline(level: v.level, decidingRule: v.reasons.last?.rawValue, whyNotPush: v.whyNotPush, headsUp: v.headsUp.held)

        // Recovery: Charge band, with the distance from its own 28-day median as a number.
        var rec = DomainReading(status: nil)
        if let ch = v.charge {
            var nums = ["charge": ch]
            if let m = x.chargeMedian28 { nums["vs_median28"] = ch - m }
            rec = DomainReading(status: ch >= 67 ? .good : (ch >= 34 ? .ok : .watch), keys: ["charge_band_\(BaseBand.of(charge: ch).rawValue)"], numbers: nums)
        }
        // Sleep: TST against need, and the debt.
        var sleep = DomainReading(status: nil)
        if let tst = v.tstMin {
            var keys: [String] = [], nums = ["tst_min": tst]
            var st = DomainStatus.good
            if let need = x.sleepNeedMin, need > 0 {
                let ratio = tst / need; nums["need_min"] = need; nums["tst_vs_need"] = ratio
                if ratio < 0.75 { st = .watch; keys.append("tst_far_below_need") } else if ratio < 0.90 { st = .ok; keys.append("tst_below_need") }
            }
            if tst < DayVerdictResolver.shortSleepMin { st = max2(st, tst < DayVerdictResolver.veryShortSleepMin ? .watch : .ok); keys.append(tst < DayVerdictResolver.veryShortSleepMin ? "tst_very_short" : "tst_short") }
            if let debt = x.sleepDebtMin { nums["debt_min"] = debt; if debt > 180 { st = .watch; keys.append("debt_high") } else if debt > 60 { st = max2(st, .ok); keys.append("debt") } }
            sleep = DomainReading(status: st, keys: keys, numbers: nums)
        }
        // Heart: HRV / RHR flags. HRV above its usual range is shown neutrally (good).
        var hk: [String] = []; var hs = DomainStatus.good
        if S.hrv.level >= .watch { hk.append("hrv_\(name(S.hrv.level))") }
        if S.rhr.level >= .watch { hk.append("rhr_\(name(S.rhr.level))") }
        if S.autonomic >= .flag { hs = .watch } else if S.autonomic == .watch { hs = .ok }
        if S.hrvAboveRange { hk.append("hrv_above_range") }
        let heart = DomainReading(status: S.baselineNights >= SignalThresholds.minNightsFlags ? hs : nil, keys: hk, numbers: nums(S.hrv, S.rhr))
        // Breathing and temperature.
        var bk: [String] = []; var bs = DomainStatus.good
        if S.rr.level >= .watch { bk.append("rr_\(name(S.rr.level))") }
        if S.skin.level >= .watch { bk.append("skin_\(name(S.skin.level))") }
        let bl = max(S.respiratory, S.thermal)
        if bl >= .flag { bs = .watch } else if bl == .watch { bs = .ok }
        let breathing = DomainReading(status: S.baselineNights >= SignalThresholds.minNightsFlags ? bs : nil, keys: bk, numbers: nums(S.rr, S.skin))
        // Load: ratio band, streak note.
        var load = DomainReading(status: nil)
        if let r = v.load.ratio {
            var k: [String] = []; var st = DomainStatus.good
            if r >= LoadContext.sharpRiseRatio { st = .watch; k.append("load_sharp_rise") } else if r >= 1.5 { st = .ok; k.append("load_rising") }
            if v.load.hardStreakNote { k.append("hard_streak") }
            load = DomainReading(status: st, keys: k, numbers: ["ratio": r, "hard_streak_days": Double(v.load.hardStreakDays)])
        }
        // Glucose.
        var gk: [String] = [], gn: [String: Double] = [:]
        var gs: DomainStatus?
        if let g = x.graded14 {
            gs = g.targetsMet == 3 ? .good : (g.targetsMet == 2 ? .ok : .watch)
            gn = ["tir_pct": g.tirPct, "tbr_pct": g.tbrPct, "tbr54_pct": g.tbr54Pct, "tar_pct": g.tarPct, "tar250_pct": g.tar250Pct, "days_used": Double(g.daysUsed)]
            if !g.tirMet { gk.append("tir_below_70") }; if !g.tbrMet { gk.append("tbr_at_or_above_4") }; if !g.tbr54Met { gk.append("tbr54_at_or_above_1") }
        } else { gk.append("graded_tir_insufficient_data") }
        if let n = x.lastNight {
            if !n.coverageOK { gk.append("night_data_incomplete") }
            else if n.nightL2Events > 0 { gs = .watch; gk.append("night_l2_event") }
            else if n.nightL1Events > 0 { if gs == .good || gs == nil { gs = .ok }; gk.append("night_l1_event") }
        }
        if let t = x.todayTIR { gn["today_tir_pct"] = t.tirPct; gn["today_coverage"] = t.coverage }
        if let now = x.glucoseNow { gn["now_mgdl"] = now.mgdl; if let r = now.ratePerMinute { gn["now_rate_per_min"] = r } }
        let glucose = DomainReading(status: gs, keys: gk, numbers: gn)
        // Fitness (never in the verdict).
        let fitness = DomainReading(status: x.vo2maxTrendPerWeek.map { $0 < -0.1 ? .ok : .good }, keys: [],
                                    numbers: x.vo2maxTrendPerWeek.map { ["vo2max_trend_per_week": $0] } ?? [:])
        return OverallStatus(headline: headline, recovery: rec, sleep: sleep, heart: heart, breathingTemperature: breathing,
                             load: load, glucose: glucose, fitness: fitness, strapSpo2Pct: x.strapSpo2Pct)
    }

    private static func name(_ l: FlagLevel) -> String { ["none", "watch", "flag", "strong"][l.rawValue] }
    private static func max2(_ a: DomainStatus, _ b: DomainStatus) -> DomainStatus {
        let r: [DomainStatus: Int] = [.good: 0, .ok: 1, .watch: 2]; return r[a]! >= r[b]! ? a : b
    }
    private static func nums(_ a: SignalFlag, _ b: SignalFlag) -> [String: Double] {
        var o: [String: Double] = [:]
        for f in [a, b] { if let z = f.z { o["\(f.kind.rawValue)_z"] = z }; if let d = f.delta { o["\(f.kind.rawValue)_delta"] = d } }
        return o
    }
}

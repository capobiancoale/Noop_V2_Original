import Foundation

public enum FlagLevel: Int, Comparable, Sendable, Codable {
    case none = 0, watch = 1, flag = 2, strong = 3
    public static func < (a: FlagLevel, b: FlagLevel) -> Bool { a.rawValue < b.rawValue }
}

public enum SignalKind: String, Sendable, CaseIterable, Codable { case hrv, rhr, rr, skin }

/// P4: autonomic = {HRV, RHR}, respiratory = {RR}, thermal = {skin temperature}. SpO2 is display-only.
public enum SignalFamily: String, Sendable, CaseIterable, Codable { case autonomic, respiratory, thermal }

/// Per-signal thresholds (§2): (min robust z, min absolute change) for WATCH, FLAG, STRONG. The absolute change
/// is a fraction for HRV (drop), bpm for RHR, rpm for RR and degC for skin.
public enum SignalThresholds {
    public typealias Step = (z: Double, delta: Double)
    public static let hrv: [Step] = [(1.0, 0.12), (1.5, 0.18), (2.0, 0.27)]
    public static let rhr: [Step] = [(1.0, 3.0), (1.5, 5.0), (2.0, 8.0)]
    public static let rr: [Step] = [(1.5, 0.7), (2.0, 1.0), (2.5, 1.5)]
    public static let skin: [Step] = [(1.5, 0.3), (2.0, 0.5), (2.5, 0.8)]
    /// Sigma floors (R1, R2).
    public static let hrvLnFloor = 0.15, rhrFloor = 2.5, rrFloor = 0.6, skinFloor = 0.25
    /// Minimum baseline nights for nightly flags / for the illness heads-up.
    public static let minNightsFlags = 14, minNightsHeadsUp = 21
    /// Baseline window in calendar days before today.
    public static let windowDays = 28
    /// RR pairing rule (R4): RR delta needed for an autonomic + respiratory pair to count as two families.
    public static let rrPairDelta = 1.2
    public static let rrValidRange = 8.0...25.0
    public static let skinMaxAbsDev = 5.0

    static func level(z: Double, delta: Double, table: [Step]) -> FlagLevel {
        var l = FlagLevel.none
        for (i, s) in table.enumerated() where z >= s.z && delta >= s.delta { l = FlagLevel(rawValue: i + 1)! }
        return l
    }
}

public struct SignalFlag: Sendable, Equatable {
    public let kind: SignalKind
    public let level: FlagLevel
    /// Robust z in the "bad" direction (HRV low, RHR/RR/skin high); nil when not evaluated.
    public let z: Double?
    /// HRV: fractional drop vs exp(median ln RMSSD); RHR bpm, RR rpm, skin degC: change vs baseline.
    /// For skin the value is the deviation itself (see the note in `SignalEngine`).
    public let delta: Double?
    /// Baseline nights behind the flag.
    public let baselineN: Int
    static func none(_ k: SignalKind, n: Int = 0) -> SignalFlag { SignalFlag(kind: k, level: .none, z: nil, delta: nil, baselineN: n) }
}

public struct NightSignals: Sendable, Equatable {
    public let day: String
    public let hrv: SignalFlag, rhr: SignalFlag, rr: SignalFlag, skin: SignalFlag
    /// Family levels: max of members; HRV FLAG + RHR FLAG on the same night = autonomic STRONG.
    public let autonomic: FlagLevel, respiratory: FlagLevel, thermal: FlagLevel
    /// Nights in the 28-day window that have both HRV and RHR.
    public let baselineNights: Int
    /// P4: RHR at WATCH+ and RR delta >= 1.2 rpm, so autonomic + respiratory may count as two families.
    public let rrPairValid: Bool
    public func level(of f: SignalFamily) -> FlagLevel {
        switch f { case .autonomic: return autonomic; case .respiratory: return respiratory; case .thermal: return thermal }
    }
    /// True HRV above its usual range (shown neutrally, never a flag).
    public let hrvAboveRange: Bool
    static func empty(day: String) -> NightSignals {
        NightSignals(day: day, hrv: .none(.hrv), rhr: .none(.rhr), rr: .none(.rr), skin: .none(.skin),
                     autonomic: .none, respiratory: .none, thermal: .none, baselineNights: 0,
                     rrPairValid: false, hrvAboveRange: false)
    }
}

public enum SignalEngine {

    /// Flags for the night of `day` against the 28 calendar days before it (today excluded). Needs a record
    /// for `day` with TST >= 180; a signal needs its own >= 14 baseline nights.
    public static func signals(_ h: NightHistory, day: String) -> NightSignals {
        guard let o = CivilDay.ordinal(of: day), let today = h.record(onOrdinal: o), today.isBaselineNight else {
            return .empty(day: day)
        }
        let window = h.records(from: o - SignalThresholds.windowDays, through: o - 1).filter { $0.isBaselineNight }
        let nBoth = window.filter { $0.hrvRmssdMs != nil && $0.restingHr != nil }.count

        // HRV on ln RMSSD.
        var hrv = SignalFlag.none(.hrv)
        var above = false
        let lnH = window.compactMap { r -> Double? in r.hrvRmssdMs.flatMap { $0 > 0 ? log($0) : nil } }
        if lnH.count >= SignalThresholds.minNightsFlags, let v = today.hrvRmssdMs, v > 0,
           let b = RobustBaseline.make(lnH, floor: SignalThresholds.hrvLnFloor) {
            let z = (b.center - log(v)) / b.sigma
            let drop = 1 - v / exp(b.center)
            hrv = SignalFlag(kind: .hrv, level: SignalThresholds.level(z: z, delta: drop, table: SignalThresholds.hrv),
                             z: z, delta: drop, baselineN: b.n)
            above = z <= -1.5
        }
        // RHR.
        var rhr = SignalFlag.none(.rhr)
        let rv = window.compactMap { $0.restingHr }
        if rv.count >= SignalThresholds.minNightsFlags, let v = today.restingHr,
           let b = RobustBaseline.make(rv, floor: SignalThresholds.rhrFloor) {
            let z = (v - b.center) / b.sigma, d = v - b.center
            rhr = SignalFlag(kind: .rhr, level: SignalThresholds.level(z: z, delta: d, table: SignalThresholds.rhr),
                             z: z, delta: d, baselineN: b.n)
        }
        // RR: value and centre must lie within 8...25.
        var rr = SignalFlag.none(.rr)
        let qv = window.compactMap { r -> Double? in r.respRate.flatMap { SignalThresholds.rrValidRange.contains($0) ? $0 : nil } }
        if qv.count >= SignalThresholds.minNightsFlags, let v = today.respRate, SignalThresholds.rrValidRange.contains(v),
           let b = RobustBaseline.make(qv, floor: SignalThresholds.rrFloor), SignalThresholds.rrValidRange.contains(b.center) {
            let z = (v - b.center) / b.sigma, d = v - b.center
            rr = SignalFlag(kind: .rr, level: SignalThresholds.level(z: z, delta: d, table: SignalThresholds.rr),
                            z: z, delta: d, baselineN: b.n)
        }
        // Skin: deviation values only; upward only. z is relative to the median deviation; the absolute change
        // tested against the table is the deviation itself, as in the simulation (sim2.py: k_d = skin). The
        // spec says only "delta"; with a median deviation near 0 the two readings coincide.
        var skin = SignalFlag.none(.skin)
        let sv = window.compactMap { r -> Double? in r.skinTempDevC.flatMap { abs($0) < SignalThresholds.skinMaxAbsDev ? $0 : nil } }
        if sv.count >= SignalThresholds.minNightsFlags, let v = today.skinTempDevC, abs(v) < SignalThresholds.skinMaxAbsDev,
           let b = RobustBaseline.make(sv, floor: SignalThresholds.skinFloor) {
            let z = (v - b.center) / b.sigma
            skin = SignalFlag(kind: .skin, level: SignalThresholds.level(z: z, delta: v, table: SignalThresholds.skin),
                              z: z, delta: v, baselineN: b.n)
        }
        var aut = max(hrv.level, rhr.level)
        if hrv.level >= .flag && rhr.level >= .flag { aut = .strong }
        let pair = rhr.level >= .watch && (rr.delta ?? -.infinity) >= SignalThresholds.rrPairDelta
        return NightSignals(day: day, hrv: hrv, rhr: rhr, rr: rr, skin: skin, autonomic: aut,
                            respiratory: rr.level, thermal: skin.level, baselineNights: nBoth,
                            rrPairValid: pair, hrvAboveRange: above)
    }
}

/// Autonomic 7-night trend (R7, Plews/Buchheit): rolling mean of ln RMSSD over the last 7 nights (>= 5 of 7,
/// today included) against the mean and SD of the nights before today: the last 60 valid nights, else the
/// last 30, else all of them when there are at least 21. "Suppressed" below mean - 0.5 SD.
public struct AutonomicTrend: Sendable, Equatable {
    public let suppressed: Bool
    public let rollingMean: Double?
    public let referenceMean: Double?
    public let referenceSD: Double?
    public let nights7: Int
    public let referenceNights: Int

    public static let k = 0.5
    static let sdFloor = 1e-9

    public static func evaluate(_ h: NightHistory, day: String) -> AutonomicTrend {
        let none = AutonomicTrend(suppressed: false, rollingMean: nil, referenceMean: nil, referenceSD: nil, nights7: 0, referenceNights: 0)
        guard let o = CivilDay.ordinal(of: day) else { return none }
        func ln(_ r: NightRecord) -> Double? { r.isBaselineNight ? r.hrvRmssdMs.flatMap { $0 > 0 ? log($0) : nil } : nil }
        let last7 = h.records(from: o - 6, through: o).compactMap(ln)
        let prior = h.records.filter { (CivilDay.ordinal(of: $0.day) ?? Int.max) < o }.compactMap(ln)
        var ref: [Double] = []
        if prior.count >= 60 { ref = Array(prior.suffix(60)) }
        else if prior.count >= 30 { ref = Array(prior.suffix(30)) }
        else if prior.count >= 21 { ref = prior }
        guard last7.count >= 5, !ref.isEmpty, let rm = Stats.mean(last7), let mu = Stats.mean(ref),
              let sd = Stats.sampleSD(ref) else {
            return AutonomicTrend(suppressed: false, rollingMean: Stats.mean(last7), referenceMean: nil, referenceSD: nil,
                                  nights7: last7.count, referenceNights: ref.count)
        }
        return AutonomicTrend(suppressed: rm < mu - k * max(sd, sdFloor), rollingMean: rm, referenceMean: mu,
                              referenceSD: sd, nights7: last7.count, referenceNights: ref.count)
    }
}

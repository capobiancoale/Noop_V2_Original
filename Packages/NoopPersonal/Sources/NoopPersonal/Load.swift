import Foundation

/// Training-load context (R11, S3). Context only: it caps a push at NORMAL, never more (P6).
public struct LoadContext: Sendable, Equatable {
    public let acute: Double?
    public let chronic: Double?
    public let ratio: Double?
    /// acute/chronic >= 2.0. This threshold is a SIMULATION-CALIBRATED HEURISTIC on the TRIMP scale below
    /// (S3: 1.5 fired on ~20 % of green days, 2.0 on ~8 %), not a validated injury threshold.
    public let sharpRise: Bool
    /// Consecutive days up to yesterday at or above the user's own p75 of the 28 days before each of them.
    public let hardStreakDays: Int
    /// >= 4 hard days in a row: a note only (R11). Never "injury" or "overtraining" wording.
    public let hardStreakNote: Bool
    /// Yesterday's Effort was >= own p75 of the 28 days before it (explains autonomic + thermal, P5).
    public let hardYesterday: Bool

    public static let sharpRiseRatio = 2.0
    public static let hardStreakMinDays = 4
    public static let acuteDays = 7, acuteMinPresent = 4
    public static let chronicFirstDay = 8, chronicLastDay = 35, chronicMinPresent = 14
    public static let p75WindowDays = 28, p75MinPresent = 14

    /// Daily TRIMP-like load: the inverse of the log Effort scale, exp(effort * ln(7201) / 100) - 1.
    public static func trimp(effort: Double) -> Double { exp(effort * log(7201.0) / 100) - 1 }

    /// Own p75 of the Effort of the 28 days before `ordinal`; nil with fewer than 14 present.
    static func p75(_ h: NightHistory, before ordinal: Int) -> Double? {
        let v = h.records(from: ordinal - p75WindowDays, through: ordinal - 1).compactMap { $0.effort }
        return v.count >= p75MinPresent ? Stats.percentile(v, 75) : nil
    }

    static func isHard(_ h: NightHistory, ordinal: Int) -> Bool {
        guard let e = h.record(onOrdinal: ordinal)?.effort, let p = p75(h, before: ordinal) else { return false }
        return e >= p
    }

    /// Load through yesterday (today excluded: today is not a completed day).
    public static func evaluate(_ h: NightHistory, day: String) -> LoadContext {
        guard let o = CivilDay.ordinal(of: day) else {
            return LoadContext(acute: nil, chronic: nil, ratio: nil, sharpRise: false, hardStreakDays: 0, hardStreakNote: false, hardYesterday: false)
        }
        func trimps(_ from: Int, _ to: Int) -> [Double] {
            h.records(from: from, through: to).compactMap { $0.effort.map(trimp(effort:)) }
        }
        let a = trimps(o - acuteDays, o - 1)
        let c = trimps(o - chronicLastDay, o - chronicFirstDay)
        let acute = a.count >= acuteMinPresent ? Stats.mean(a) : nil
        let chronic = c.count >= chronicMinPresent ? Stats.mean(c) : nil
        var ratio: Double?
        if let x = acute, let y = chronic, y > 0 { ratio = x / y }
        var streak = 0
        var d = o - 1
        while isHard(h, ordinal: d) { streak += 1; d -= 1; if streak > 60 { break } }
        return LoadContext(acute: acute, chronic: chronic, ratio: ratio, sharpRise: (ratio ?? 0) >= sharpRiseRatio,
                           hardStreakDays: streak, hardStreakNote: streak >= hardStreakMinDays,
                           hardYesterday: isHard(h, ordinal: o - 1))
    }
}

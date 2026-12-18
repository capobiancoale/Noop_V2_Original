import Foundation

// Day guidance (§7, at most 4 items: training, sleep tonight, glucose, nutrition). Keys and numbers only;
// the app words them. There is no bedtime clock here: the app derives it with WindDownNudge.

/// Effort is the app's 0...100 log scale; V2's `optimalStrainRange` is on WHOOP's 0...21 axis.
public enum EffortScale {
    public static let whoopMax = 21.0, effortMax = 100.0
    /// effortValue = whoop * 100 / 21 (same as StrainScorer.effortValue(fromWhoopStrain:)).
    public static func effort(fromWhoopStrain v: Double) -> Double { v * (effortMax / whoopMax) }
    public static func whoopStrain(fromEffort v: Double) -> Double { v * (whoopMax / effortMax) }
}

public struct EffortBand: Sendable, Equatable {
    /// On the 0...21 axis.
    public let whoopLower: Int, whoopUpper: Int
    /// On the displayed 0...100 Effort scale.
    public var lower: Double { EffortScale.effort(fromWhoopStrain: Double(whoopLower)) }
    public var upper: Double { EffortScale.effort(fromWhoopStrain: Double(whoopUpper)) }
}

public enum TrainingGuidance {
    /// V2's recovery -> optimal strain band on the 0...21 axis: >= 67 -> 14...18, 34...66 -> 10...14, else 4...10.
    public static func optimalStrainRange(recovery: Double?) -> ClosedRange<Int>? {
        guard let r = recovery else { return nil }
        if r >= 67 { return 14...18 }
        if r >= 34 { return 10...14 }
        return 4...10
    }

    /// The Effort band for the verdict: the V2 band of the Charge tier the verdict sits in (equal to V2's own
    /// band whenever the verdict equals the Charge base; one tier lower when a rule lowered the level).
    public static func band(for level: TrainingLevel) -> EffortBand? {
        switch level {
        case .push: return EffortBand(whoopLower: 14, whoopUpper: 18)
        case .normal: return EffortBand(whoopLower: 10, whoopUpper: 14)
        case .easy, .easySoft: return EffortBand(whoopLower: 4, whoopUpper: 10)
        case .noRead: return nil
        }
    }
}

public enum SleepGuidance {
    public static let needCapMin = 510.0, debtCapMin = 60.0
    /// target = min(need, 8.5 h) + min(debt, 60 min). `debtMin` is minutes OWED (>= 0).
    public static func targetMinutes(needMin: Double, debtMin: Double) -> Double {
        min(needMin, needCapMin) + min(max(debtMin, 0), debtCapMin)
    }
    /// V2's SleepModel.debtLedger is negative when in debt: converts it to minutes owed.
    public static func debtOwed(fromLedgerMin ledger: Double) -> Double { max(-ledger, 0) }
}

/// Glucose after one kind of session: median and range, only with >= 6 sessions (F6, R13).
public struct SessionGlucosePattern: Sendable, Equatable {
    public let n: Int
    public let median: Double, min: Double, max: Double
    public static let minSessions = 6
    public static func summarize(_ values: [Double]) -> SessionGlucosePattern? {
        guard values.count >= minSessions, let m = Stats.median(values), let lo = values.min(), let hi = values.max() else { return nil }
        return SessionGlucosePattern(n: values.count, median: m, min: lo, max: hi)
    }
}

public enum PlannedVolume: String, Sendable, Codable {
    case rest, normal, heavy
    /// Default plan when the user has not entered one.
    public static func suggested(for level: TrainingLevel) -> PlannedVolume {
        switch level { case .push: return .heavy; case .normal: return .normal; case .easy, .easySoft, .noRead: return .rest }
    }
}

public struct NutritionRange: Sendable, Equatable {
    public let energyKcal: ClosedRange<Double>
    public let energyCentreKcal: Double
    public let proteinG: ClosedRange<Double>
    /// Always true: the app shows the kidney-disease caveat next to the protein range.
    public let proteinKidneyCaveat = true
    public let carbsGPerKg: ClosedRange<Double>
    public let carbsG: ClosedRange<Double>
    public let fluidL: Double
    /// Always true: "not a basis for insulin dosing" is shown next to every carbohydrate range.
    public let notABasisForInsulinDosing = true

    public static let proteinGPerKg = 1.6...2.2
    public static let energyBand = 0.10

    /// Mifflin-St Jeor x activity factor (rest 1.4, normal 1.6, heavy 1.8) shown as +-10 %; protein 1.6-2.2 g/kg
    /// (Morton 2018); carbohydrate 3-5 / 5-7 / 6-10 g/kg (ACSM/AND/DC 2016); fluid ~2 L + 0.5 L on training
    /// days. nil without age, weight and height. An unspecified sex uses the midpoint of the two constants.
    public static func make(profile p: PersonProfile, volume: PlannedVolume) -> NutritionRange? {
        guard let a = p.ageYears, let w = p.weightKg, let h = p.heightCm, a > 0, w > 0, h > 0 else { return nil }
        let s: Double = p.sex == .male ? 5 : (p.sex == .female ? -161 : -78)
        let bmr = 10 * w + 6.25 * h - 5 * a + s
        let af: Double, carbs: ClosedRange<Double>
        switch volume {
        case .rest: af = 1.4; carbs = 3...5
        case .normal: af = 1.6; carbs = 5...7
        case .heavy: af = 1.8; carbs = 6...10
        }
        let e = bmr * af
        return NutritionRange(energyKcal: (e * (1 - energyBand))...(e * (1 + energyBand)), energyCentreKcal: e,
                              proteinG: (proteinGPerKg.lowerBound * w)...(proteinGPerKg.upperBound * w),
                              carbsGPerKg: carbs, carbsG: (carbs.lowerBound * w)...(carbs.upperBound * w),
                              fluidL: volume == .rest ? 2.0 : 2.5)
    }
}

public struct DayGuidance: Sendable {
    public struct Training: Sendable, Equatable { public let level: TrainingLevel; public let band: EffortBand? }
    public struct SleepTonight: Sendable, Equatable { public let targetMin: Double; public let needMin: Double; public let debtMin: Double }
    public struct Glucose: Sendable, Equatable {
        public let nightEvents: [GlucoseEvent]
        public let coverageOK: Bool
        public let nightHigh: Bool
        public let patterns: [String: SessionGlucosePattern]
        /// Always true: "your diabetes team decides insulin and carbs" is shown with this item.
        public let diabetesTeamDecides = true
    }
    public let training: Training
    public let sleep: SleepTonight?
    public let glucose: Glucose?
    public let nutrition: NutritionRange?

    public static func make(verdict: DayVerdict, sleepNeedMin: Double?, sleepDebtMin: Double?, night: GlucoseAnalysis.NightAnalysis?,
                            sessionResponses: [String: [Double]] = [:], profile: PersonProfile?, planned: PlannedVolume? = nil) -> DayGuidance {
        let training = Training(level: verdict.level, band: TrainingGuidance.band(for: verdict.level))
        let sleep = sleepNeedMin.map {
            SleepTonight(targetMin: SleepGuidance.targetMinutes(needMin: $0, debtMin: sleepDebtMin ?? 0), needMin: $0, debtMin: max(sleepDebtMin ?? 0, 0))
        }
        var glucose: Glucose?
        if let n = night {
            var pats: [String: SessionGlucosePattern] = [:]
            for (k, v) in sessionResponses { if let p = SessionGlucosePattern.summarize(v) { pats[k] = p } }
            glucose = Glucose(nightEvents: n.events, coverageOK: n.coverageOK, nightHigh: n.nightHigh ?? false, patterns: pats)
        }
        let nutrition = profile.flatMap { NutritionRange.make(profile: $0, volume: planned ?? PlannedVolume.suggested(for: verdict.level)) }
        return DayGuidance(training: training, sleep: sleep, glucose: glucose, nutrition: nutrition)
    }
}

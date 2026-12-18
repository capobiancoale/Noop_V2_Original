import Foundation

/// P5 confounders. Each explains ONE night only and never carries over to the next (F2).
public struct Confounders: Sendable, Equatable {
    /// Nocturnal L1/L2 hypo with sufficient CGM coverage (explains autonomic).
    public let nocturnalHypo: Bool
    /// Night high WITH a recorded cause (carbs < 4 h before sleep, late hard session, alcohol): explains autonomic.
    public let causedNightHigh: Bool
    /// Night high with no recorded cause: never an explanation, only an "unexplained high" note shown next to
    /// any heads-up (F1).
    public let unexplainedHigh: Bool
    /// Hard session yesterday (Effort >= own p75) or a workout ending < 3 h before sleep: explains autonomic AND thermal.
    public let hardOrLateSession: Bool
    /// Alcohol (exact journal question): explains autonomic AND thermal.
    public let alcohol: Bool
    /// The user logged sick: wins over everything; no confounder is applied.
    public let sickLogged: Bool

    public var explainsAutonomic: Bool { !sickLogged && (nocturnalHypo || causedNightHigh || hardOrLateSession || alcohol) }
    public var explainsThermal: Bool { !sickLogged && (hardOrLateSession || alcohol) }
    /// Names of the confounders applied (keys).
    public var applied: [String] {
        guard !sickLogged else { return [] }
        var out: [String] = []
        if nocturnalHypo { out.append("nocturnal_hypo") }
        if causedNightHigh { out.append("night_high_with_cause") }
        if hardOrLateSession { out.append("hard_or_late_session") }
        if alcohol { out.append("alcohol") }
        return out
    }

    public static func evaluate(record r: NightRecord, hardYesterday: Bool) -> Confounders {
        let g = r.glucose
        let hypo = (g?.coverageOK ?? false) && ((g?.nightL1Events ?? 0) + (g?.nightL2Events ?? 0)) > 0
        let high = g?.nightHigh ?? false
        let cause = r.journal.carbsWithin4hOfSleep || r.lateWorkoutBeforeSleep || r.journal.alcohol
        return Confounders(nocturnalHypo: hypo, causedNightHigh: high && cause, unexplainedHigh: high && !cause,
                           hardOrLateSession: hardYesterday || r.lateWorkoutBeforeSleep, alcohol: r.journal.alcohol,
                           sickLogged: r.journal.sick)
    }
}

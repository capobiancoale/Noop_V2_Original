import Foundation

/// Illness HEADS-UP (§5, P4, P5): "some of your signals are off in a way that sometimes comes before feeling
/// unwell". Never a detection or a diagnosis; mild illness is expected to be missed often.
public struct HeadsUp: Sendable, Equatable {
    public enum Route: String, Sendable, Codable {
        /// Two different families at FLAG+ the same night: no persistence needed (S6).
        case routeA = "A"
        /// One family FLAG+ and another WATCH+, with persistence from the previous night (S1, S5).
        case routeB = "B"
        /// Thermal STRONG on 2 consecutive nights with another family at WATCH+ (R5).
        case thermalStrong = "thermal_strong"
        /// Not fired tonight, kept by hysteresis (clears after a night with no family at FLAG+).
        case hysteresis = "hysteresis"
    }
    /// The pattern fired tonight (before hysteresis).
    public let raw: Bool
    /// Shown: `raw` or carried by hysteresis. Feed this back as `previousHeadsUpHeld` tomorrow.
    public let held: Bool
    public let route: Route?
    /// Families involved in the pattern that fired.
    public let families: [SignalFamily]
    /// An uncaused night high is shown NEXT to the heads-up, never as its explanation (F1).
    public let showUnexplainedHighNote: Bool

    public static let none = HeadsUp(raw: false, held: false, route: nil, families: [], showUnexplainedHighNote: false)
}

public enum IllnessHeadsUp {

    /// - Parameters:
    ///   - signals: tonight's raw flags (confounders are applied here, not in `signals`).
    ///   - previous: the previous night's raw flags (nil = none).
    public static func evaluate(signals S: NightSignals, previous P: NightSignals?, confounders c: Confounders,
                                previousHeld: Bool) -> HeadsUp {
        let A = S.autonomic.rawValue, Q = S.respiratory.rawValue, K = S.thermal.rawValue
        let Ap = P?.autonomic.rawValue ?? 0, Qp = P?.respiratory.rawValue ?? 0, Kp = P?.thermal.rawValue ?? 0
        let a = c.explainsAutonomic ? 0 : A
        let k = c.explainsThermal ? 0 : K
        let q = Q
        let anyPrev = Ap >= 1 || Qp >= 1 || Kp >= 1

        func pair(_ x: Int, _ y: Int, _ xp: Int, _ yp: Int, valid: Bool) -> HeadsUp.Route? {
            guard valid else { return nil }
            if x >= 2 && y >= 2 { return .routeA }
            let b = (x >= 2 && y >= 1) || (x >= 1 && y >= 2)
            let pers = xp >= 2 || yp >= 2 || (xp >= 1 && yp >= 1)
            return b && (pers || anyPrev) ? .routeB : nil
        }
        var route: HeadsUp.Route?
        var fam = Set<SignalFamily>()
        func take(_ r: HeadsUp.Route?, _ f1: SignalFamily, _ f2: SignalFamily) {
            guard let r = r else { return }
            fam.insert(f1); fam.insert(f2)
            if route == nil || (route == .routeB && r == .routeA) { route = r }
        }
        take(pair(a, q, Ap, Qp, valid: S.rrPairValid), .autonomic, .respiratory)
        take(pair(a, k, Ap, Kp, valid: true), .autonomic, .thermal)
        take(pair(q, k, Qp, Kp, valid: true), .respiratory, .thermal)
        if K >= 3 && Kp >= 3 && !c.explainsThermal && (a >= 1 || q >= 1) {
            fam.insert(.thermal); if a >= 1 { fam.insert(.autonomic) }; if q >= 1 { fam.insert(.respiratory) }
            if route == nil { route = .thermalStrong }
        }
        var raw = route != nil
        if S.baselineNights < SignalThresholds.minNightsHeadsUp { raw = false; route = nil; fam = [] }
        let anyFlag = A >= 2 || Q >= 2 || K >= 2
        let carried = !raw && previousHeld && anyFlag && S.baselineNights >= SignalThresholds.minNightsHeadsUp
        let held = raw || carried
        return HeadsUp(raw: raw, held: held, route: raw ? route : (carried ? .hysteresis : nil),
                       families: SignalFamily.allCases.filter { fam.contains($0) },
                       showUnexplainedHighNote: held && c.unexplainedHigh)
    }
}

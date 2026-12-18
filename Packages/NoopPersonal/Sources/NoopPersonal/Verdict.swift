import Foundation

// DayVerdict resolver (§4). One funnel (P10): everything that shows a "how am I today" level reads this.
// Output is keys and numbers only; the app words them.

public enum TrainingLevel: String, Sendable, Codable {
    /// "Spingi"
    case push
    /// "Allenati normalmente"
    case normal
    /// "Giornata leggera", soft variant: Charge is low but the rest is in range.
    case easySoft = "easy_soft"
    /// "Giornata leggera"
    case easy
    /// Step 0: today is not complete yet.
    case noRead = "no_read"

    /// push 2, normal 1, easy_soft 0.5, easy 0.
    public var rank: Double {
        switch self { case .push: return 2; case .normal: return 1; case .easySoft: return 0.5; case .easy, .noRead: return 0 }
    }
}

/// The Charge band the verdict starts from (V2 bands).
public enum BaseBand: String, Sendable, Codable {
    case push, normal, low
    public static func of(charge: Double) -> BaseBand { charge >= 67 ? .push : (charge >= 34 ? .normal : .low) }
}

/// Rules that changed the level, in the order they were applied.
public enum VerdictRule: String, Sendable, Codable {
    case lowCorroboratedEasy = "1_low_easy"
    case lowSoft = "1_low_easy_soft"
    case veryShortSleep = "3a_very_short_sleep"
    case autonomicTrend = "3b_autonomic_trend"
    case shortSleepCap = "3a_short_sleep_cap"
    case loadSharpRise = "3c_load_sharp_rise"
    case glucosePrecaution = "3d_glucose"
    case respiratoryThermal = "3e_resp_thermal"
    case headsUp = "2_heads_up"
    case headsUpCappedAtNormal = "2_heads_up_charge_ge_80"
}

public enum LowCorroboration: String, Sendable, Codable {
    case yesterdayChargeBelow50 = "yesterday_charge_lt_50"
    case nonAutonomicWatch = "non_autonomic_watch"
    case veryShortSleep = "very_short_sleep"
    case autonomicTrendSuppressed = "autonomic_trend_suppressed"
}

/// Notes that do not change the level.
public enum VerdictNote: String, Sendable, Codable {
    case autonomicSignalNote = "autonomic_signal_note"
    case autonomicConfounded = "autonomic_explained_by_confounder"
    case singleFamilyFlagNote = "single_night_flag_note"
    case hardStreak = "hard_streak_note"
    case glucoseSingleL1 = "glucose_single_l1_note"
    case glucoseIncompleteNight = "glucose_incomplete_night"
    case possibleSensorCompression = "possible_sensor_compression"
    case unexplainedNightHigh = "unexplained_night_high"
    case calibrating = "calibrating"
    case headsUpBelowMinNights = "heads_up_needs_21_nights"
}

public enum Confidence: String, Sendable, Codable { case calibrating, trusted }

public struct VerdictInputs: Sendable {
    public var day: String
    public var complete: Bool
    public var charge: Double?
    public var yesterdayCharge: Double?
    public var totalSleepMin: Double?
    public var signals: NightSignals
    public var previousSignals: NightSignals?
    public var trendSuppressed: Bool
    public var load: LoadContext
    public var glucose: NightGlucoseSummary?
    public var confounders: Confounders
    public var previousHeadsUpHeld: Bool
    public init(day: String, complete: Bool, charge: Double?, yesterdayCharge: Double?, totalSleepMin: Double?,
                signals: NightSignals, previousSignals: NightSignals?, trendSuppressed: Bool, load: LoadContext,
                glucose: NightGlucoseSummary?, confounders: Confounders, previousHeadsUpHeld: Bool) {
        self.day = day; self.complete = complete; self.charge = charge; self.yesterdayCharge = yesterdayCharge
        self.totalSleepMin = totalSleepMin; self.signals = signals; self.previousSignals = previousSignals
        self.trendSuppressed = trendSuppressed; self.load = load; self.glucose = glucose
        self.confounders = confounders; self.previousHeadsUpHeld = previousHeadsUpHeld
    }
}

public struct DayVerdict: Sendable {
    public let day: String
    public let level: TrainingLevel
    public let base: BaseBand?
    /// Rules that changed the level, in the order applied.
    public let reasons: [VerdictRule]
    /// Why the day is not PUSH: "charge_below_67" first when the base is not PUSH, then `reasons`.
    public let whyNotPush: [String]
    public let lowCorroboration: [LowCorroboration]
    public let notes: [VerdictNote]
    public let headsUp: HeadsUp
    public let confounders: Confounders
    public let confidence: Confidence
    public let signals: NightSignals
    public let load: LoadContext
    public let trendSuppressed: Bool
    public let charge: Double?
    public let tstMin: Double?
    /// Glucose precaution (3d) conditions: events counted in the last 24 h.
    public let glucoseL1Last24h: Int, glucoseL2Last24h: Int
}

public enum DayVerdictResolver {

    public static let pushCharge = 67.0, lowCharge = 34.0, heldCapCharge = 80.0
    public static let veryShortSleepMin = 300.0, shortSleepMin = 360.0
    public static let lowCorroborationYesterdayCharge = 50.0

    public static func resolve(_ x: VerdictInputs) -> DayVerdict {
        let S = x.signals
        let conf = x.confounders
        let confidence: Confidence = S.baselineNights >= SignalThresholds.minNightsFlags ? .trusted : .calibrating
        var notes: [VerdictNote] = []
        if confidence == .calibrating { notes.append(.calibrating) }

        guard x.complete, let ch = x.charge else {
            // Step 0: no read yet. The heads-up state is carried unchanged.
            return DayVerdict(day: x.day, level: .noRead, base: nil, reasons: [], whyNotPush: [], lowCorroboration: [],
                              notes: notes, headsUp: HeadsUp(raw: false, held: x.previousHeadsUpHeld, route: nil, families: [], showUnexplainedHighNote: false),
                              confounders: conf, confidence: confidence, signals: S, load: x.load,
                              trendSuppressed: x.trendSuppressed, charge: x.charge, tstMin: x.totalSleepMin, glucoseL1Last24h: 0, glucoseL2Last24h: 0)
        }

        let heads = IllnessHeadsUp.evaluate(signals: S, previous: x.previousSignals, confounders: conf, previousHeld: x.previousHeadsUpHeld)
        let tst = x.totalSleepMin
        let A = S.autonomic, Q = S.respiratory, K = S.thermal
        let Qp = x.previousSignals?.respiratory ?? .none, Kp = x.previousSignals?.thermal ?? .none

        // Step 1: base from Charge.
        let base = BaseBand.of(charge: ch)
        var lvl: Double
        var reasons: [VerdictRule] = []
        var corrob: [LowCorroboration] = []
        switch base {
        case .push: lvl = 2
        case .normal: lvl = 1
        case .low:
            if let y = x.yesterdayCharge, y < lowCorroborationYesterdayCharge { corrob.append(.yesterdayChargeBelow50) }
            if Q >= .watch || K >= .watch { corrob.append(.nonAutonomicWatch) }
            if let t = tst, t < veryShortSleepMin { corrob.append(.veryShortSleep) }
            if x.trendSuppressed { corrob.append(.autonomicTrendSuppressed) }
            if corrob.isEmpty { lvl = 0.5; reasons.append(.lowSoft) } else { lvl = 0; reasons.append(.lowCorroboratedEasy) }
        }

        // Step 3 rule conditions.
        let veryShort = (tst ?? .infinity) < veryShortSleepMin
        let short = (tst ?? .infinity) < shortSleepMin
        let autonomicRule = x.trendSuppressed && A >= .flag && !conf.explainsAutonomic
        let respThermalRule = (Q == .strong || (Q >= .flag && Qp >= .flag))
            || ((K == .strong || (K >= .flag && Kp >= .flag)) && !conf.explainsThermal)
        let g = x.glucose
        let known = g?.coverageOK ?? false
        let l1 = (known ? g?.nightL1Events ?? 0 : 0) + (g?.daytimeL1Events ?? 0)
        let l2 = (known ? g?.nightL2Events ?? 0 : 0) + (g?.daytimeL2Events ?? 0)
        let glucoseRule = l2 >= 1 || (l1 + l2) >= 2

        // 3a/3b: at most ONE step down in total.
        let downRules: [VerdictRule] = (veryShort ? [.veryShortSleep] : []) + (autonomicRule ? [.autonomicTrend] : [])
        if let first = downRules.first {
            let new = lvl >= 1 ? lvl - 1 : 0
            if new != lvl { lvl = new; reasons.append(first) }
        }
        // Caps at NORMAL.
        func cap(_ active: Bool, _ r: VerdictRule) { if active && lvl > 1 { lvl = 1; reasons.append(r) } }
        cap(short, .shortSleepCap)
        cap(x.load.sharpRise, .loadSharpRise)
        cap(glucoseRule, .glucosePrecaution)
        cap(respThermalRule, .respiratoryThermal)
        // Step 2: heads-up -> EASY, except Charge >= 80 where it is capped at NORMAL.
        if heads.held {
            let target = ch >= heldCapCharge ? min(lvl, 1) : 0
            if target < lvl {
                lvl = target
                reasons.append(ch >= heldCapCharge ? .headsUpCappedAtNormal : .headsUp)
            }
        }

        // Notes (do not change the level).
        if !autonomicRule && A >= .watch {
            notes.append(conf.explainsAutonomic ? .autonomicConfounded : .autonomicSignalNote)
        }
        if (Q == .flag && !respThermalRule) || (K == .flag && !respThermalRule) { notes.append(.singleFamilyFlagNote) }
        if x.load.hardStreakNote { notes.append(.hardStreak) }
        if l2 == 0 && l1 == 1 { notes.append(.glucoseSingleL1) }
        if let gg = g, !gg.coverageOK { notes.append(.glucoseIncompleteNight) }
        if known, g?.possibleCompression == true { notes.append(.possibleSensorCompression) }
        if conf.unexplainedHigh { notes.append(.unexplainedNightHigh) }
        if S.baselineNights < SignalThresholds.minNightsHeadsUp { notes.append(.headsUpBelowMinNights) }

        let level: TrainingLevel = lvl >= 2 ? .push : (lvl >= 1 ? .normal : (lvl > 0 ? .easySoft : .easy))
        var why: [String] = []
        if level != .push {
            if base != .push { why.append("charge_below_67") }
            why += reasons.map(\.rawValue)
        }
        return DayVerdict(day: x.day, level: level, base: base, reasons: reasons, whyNotPush: why, lowCorroboration: corrob,
                          notes: notes, headsUp: heads, confounders: conf, confidence: confidence, signals: S, load: x.load,
                          trendSuppressed: x.trendSuppressed, charge: ch, tstMin: tst, glucoseL1Last24h: l1, glucoseL2Last24h: l2)
    }
}

/// Builds the resolver inputs from a history and resolves one morning, using only data up to that day.
public enum DayJudge {

    public static func inputs(_ history: NightHistory, day: String, previousHeadsUpHeld: Bool = false) -> VerdictInputs? {
        guard let o = CivilDay.ordinal(of: day), let today = history.record(onOrdinal: o) else { return nil }
        let signals = SignalEngine.signals(history, day: day)
        let prev = history.record(onOrdinal: o - 1) != nil ? SignalEngine.signals(history, day: CivilDay.key(ofOrdinal: o - 1)) : nil
        let load = LoadContext.evaluate(history, day: day)
        let trend = AutonomicTrend.evaluate(history, day: day)
        return VerdictInputs(day: day, complete: today.complete, charge: today.charge,
                             yesterdayCharge: history.record(onOrdinal: o - 1)?.charge,
                             totalSleepMin: today.totalSleepMin, signals: signals, previousSignals: prev,
                             trendSuppressed: trend.suppressed, load: load, glucose: today.glucose,
                             confounders: Confounders.evaluate(record: today, hardYesterday: load.hardYesterday),
                             previousHeadsUpHeld: previousHeadsUpHeld)
    }

    /// Uses only the records up to and including `day` (what was known that morning).
    public static func judge(_ history: NightHistory, day: String, previousHeadsUpHeld: Bool = false) -> DayVerdict? {
        inputs(history.truncated(through: day), day: day, previousHeadsUpHeld: previousHeadsUpHeld).map(DayVerdictResolver.resolve)
    }
}

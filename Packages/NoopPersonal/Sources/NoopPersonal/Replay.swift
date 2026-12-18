import Foundation

/// §11 diagnostic: replays the verdict engine over stored history, each day judged with only the data
/// available up to that morning, the heads-up state carried from day to day.
public struct ReplayDay: Sendable, Equatable {
    public let day: String
    public let level: TrainingLevel
    public let base: BaseBand?
    public let reasons: [VerdictRule]
    public let lowCorroboration: [LowCorroboration]
    public let headsUpRaw: Bool
    public let headsUpHeld: Bool
    public let headsUpRoute: HeadsUp.Route?
    public let headsUpFamilies: [SignalFamily]
    public let confounders: [String]
}

public struct ReplayResult: Sendable {
    public let days: [ReplayDay]
    /// Days per level (TrainingLevel raw value).
    public let levelCounts: [String: Int]
    /// Days on which each rule changed the level (VerdictRule raw value; includes "1_low_easy").
    public let ruleCounts: [String: Int]
    /// Days with the heads-up shown, with the families that fired it.
    public let headsUpDays: [ReplayDay]
    public let confounderCounts: [String: Int]
    public let incompleteDays: Int
}

public enum Replay {
    /// Days of warm-up before the window so the heads-up hysteresis state is right at its start.
    public static let warmupDays = 14

    /// - Parameters:
    ///   - lastDays: size of the calendar window (default 90).
    ///   - endingOn: last day judged; default the latest record.
    public static func replay(_ records: [NightRecord], lastDays: Int = 90, endingOn: String? = nil) -> ReplayResult {
        let history = NightHistory(records)
        guard let lastKey = endingOn ?? history.records.last?.day, let end = CivilDay.ordinal(of: lastKey) else {
            return ReplayResult(days: [], levelCounts: [:], ruleCounts: [:], headsUpDays: [], confounderCounts: [:], incompleteDays: 0)
        }
        let start = end - max(lastDays, 1) + 1
        var held = false
        var out: [ReplayDay] = []
        var incomplete = 0
        for o in (start - warmupDays)...end {
            let key = CivilDay.key(ofOrdinal: o)
            guard history.record(onOrdinal: o) != nil,
                  let v = DayJudge.judge(history, day: key, previousHeadsUpHeld: held) else { continue }
            held = v.headsUp.held
            guard o >= start else { continue }
            if v.level == .noRead { incomplete += 1 }
            out.append(ReplayDay(day: key, level: v.level, base: v.base, reasons: v.reasons, lowCorroboration: v.lowCorroboration,
                                 headsUpRaw: v.headsUp.raw, headsUpHeld: v.headsUp.held, headsUpRoute: v.headsUp.route,
                                 headsUpFamilies: v.headsUp.families, confounders: v.confounders.applied))
        }
        var lc: [String: Int] = [:], rc: [String: Int] = [:], cc: [String: Int] = [:]
        for d in out where d.level != .noRead {
            lc[d.level.rawValue, default: 0] += 1
            for r in d.reasons { rc[r.rawValue, default: 0] += 1 }
            for c in d.confounders { cc[c, default: 0] += 1 }
        }
        return ReplayResult(days: out, levelCounts: lc, ruleCounts: rc, headsUpDays: out.filter { $0.headsUpHeld },
                            confounderCounts: cc, incompleteDays: incomplete)
    }
}

import Foundation

// CGM maths (mg/dL), ported from NOOP's DiabetesMetrics with the SPEC v2 changes: a 20-minute interpolation
// gap (was 45), night coverage >= 70 %, compression-artefact note, the night-high heuristic and graded 14-day
// TIR. Pure and descriptive: it never produces an insulin or carbohydrate figure and never says a low was
// "ruled out" (a CGM cannot see level-3 hypos).

public struct GlucoseReading: Sendable, Equatable, Codable {
    public let date: Date
    public let mgdl: Double
    public init(date: Date, mgdl: Double) { self.date = date; self.mgdl = mgdl }
    var ts: Double { date.timeIntervalSince1970 }
}

/// A CGM hypoglycaemia event (Battelino 2023): >= 15 consecutive min < 70, ended only after >= 15 min back at
/// >= 70. Level 2 when it contains >= 15 consecutive min < 54.
public struct GlucoseEvent: Sendable, Equatable {
    public let start: Date
    public let end: Date
    public let nadir: Double
    /// 1 or 2.
    public let level: Int
    /// > 120 consecutive minutes below 70.
    public let extended: Bool
    /// Data stopped before a 15-minute recovery was seen.
    public let censored: Bool
    /// Steep fall into the low and steep rebound within 30 min (R13): a note only, the event still counts.
    public let possibleCompression: Bool
    public var durationMin: Double { end.timeIntervalSince(start) / 60 }
}

public struct GlucoseGridPoint: Sendable, Equatable {
    public let ts: Double
    public let mgdl: Double?
}

public enum GlucoseAnalysis {

    public static let gridMinutes = 5
    /// Longest gap bridged by linear interpolation (F3/SPEC v2 §3); a longer gap is missing data.
    public static let maxInterpolatedGapMinutes = 20
    public static let eventMinutes = 15
    public static let extendedMinutes = 120
    public static let lowMgdl = 70.0, severeLowMgdl = 54.0, highMgdl = 180.0, veryHighMgdl = 250.0
    /// Minimum share of grid points present for a night / a day to count.
    public static let minCoverage = 0.70
    public static let nightHighMinutes = 120
    public static let nightHighMinMinutesAfterOnset = 90
    public static let compressionSlope = 2.0   // mg/dL per minute
    public static let compressionReboundMinutes = 30

    // MARK: Grid

    /// The trace on a 5-minute epoch-aligned grid over [from, to) (default: first to last reading). A point
    /// is nil where the surrounding readings are further apart than 20 minutes or absent.
    public static func resample(_ readings: [GlucoseReading], from: Date? = nil, to: Date? = nil) -> [GlucoseGridPoint] {
        var r: [GlucoseReading] = []
        var seen = Set<Double>()
        for x in readings.sorted(by: { $0.ts < $1.ts }) where seen.insert(x.ts).inserted { r.append(x) }
        guard let first = r.first, let last = r.last else {
            guard let f = from, let t = to else { return [] }
            return gridTimes(f.timeIntervalSince1970, t.timeIntervalSince1970).map { GlucoseGridPoint(ts: $0, mgdl: nil) }
        }
        let lo = from?.timeIntervalSince1970 ?? first.ts
        let hi = to?.timeIntervalSince1970 ?? (last.ts + 1)
        let maxGap = Double(maxInterpolatedGapMinutes * 60)
        var out: [GlucoseGridPoint] = []
        var j = 0
        for t in gridTimes(lo, hi) {
            while j + 1 < r.count && r[j + 1].ts <= t { j += 1 }
            let a = r[j]
            if a.ts == t {
                out.append(GlucoseGridPoint(ts: t, mgdl: a.mgdl))
            } else if a.ts < t, j + 1 < r.count, r[j + 1].ts - a.ts <= maxGap {
                let b = r[j + 1]
                out.append(GlucoseGridPoint(ts: t, mgdl: a.mgdl + (b.mgdl - a.mgdl) * (t - a.ts) / (b.ts - a.ts)))
            } else {
                out.append(GlucoseGridPoint(ts: t, mgdl: nil))
            }
        }
        return out
    }

    private static func gridTimes(_ lo: Double, _ hi: Double) -> [Double] {
        let step = Double(gridMinutes * 60)
        var t = (lo / step).rounded(.up) * step
        var out: [Double] = []
        while t < hi { out.append(t); t += step }
        return out
    }

    /// Share of grid points of [from, to) that have a value.
    public static func coverage(_ readings: [GlucoseReading], from: Date, to: Date) -> Double {
        let g = resample(readings, from: from, to: to)
        guard !g.isEmpty else { return 0 }
        return Double(g.filter { $0.mgdl != nil }.count) / Double(g.count)
    }

    // MARK: Events

    struct Episode { let first: Int; let last: Int; let endIndex: Int; let censored: Bool; let longestLowRun: Int }

    /// Episodes below `threshold`: start at a run of >= 15 min below it, end at the start of the first run of
    /// >= 15 min at or above it (shorter recoveries stay inside the episode); missing data censors.
    static func episodes(_ g: [GlucoseGridPoint], below threshold: Double) -> [Episode] {
        let need = eventMinutes / gridMinutes
        var out: [Episode] = []
        var i = 0
        while i < g.count {
            guard let v = g[i].mgdl, v < threshold else { i += 1; continue }
            var k = i
            while k < g.count, let x = g[k].mgdl, x < threshold { k += 1 }
            guard k - i >= need else { i = k; continue }
            let start = i
            var lastLow = k - 1, longest = k - i, run = 0, censored = false, endIndex = -1
            var p = k
            while p < g.count {
                guard let x = g[p].mgdl else { censored = true; break }
                if x < threshold {
                    run = 0
                    var q = p
                    while q < g.count, let y = g[q].mgdl, y < threshold { q += 1 }
                    longest = max(longest, q - p)
                    lastLow = q - 1
                    p = q
                    continue
                }
                run += 1
                if run == need { endIndex = p - need + 1; break }
                p += 1
            }
            if endIndex < 0 { censored = true }
            out.append(Episode(first: start, last: lastLow, endIndex: max(endIndex, lastLow), censored: censored, longestLowRun: longest))
            i = endIndex >= 0 ? endIndex + need : p
        }
        return out
    }

    /// Consensus events of a trace (any order), each flagged for the compression pattern.
    public static func events(_ readings: [GlucoseReading]) -> [GlucoseEvent] {
        let grid = resample(readings)
        guard !grid.isEmpty else { return [] }
        let l1 = episodes(grid, below: lowMgdl)
        let l2 = episodes(grid, below: severeLowMgdl)
        let step = Double(gridMinutes * 60)
        return l1.map { e in
            let startTs = grid[e.first].ts
            let endTs = e.censored ? grid[e.last].ts + step : grid[e.endIndex].ts
            let nadir = grid[e.first...e.last].compactMap(\.mgdl).min() ?? lowMgdl
            let isL2 = l2.contains { grid[$0.first].ts < endTs && grid[$0.last].ts >= startTs }
            return GlucoseEvent(start: Date(timeIntervalSince1970: startTs), end: Date(timeIntervalSince1970: endTs),
                                nadir: nadir, level: isL2 ? 2 : 1, extended: e.longestLowRun * gridMinutes > extendedMinutes,
                                censored: e.censored, possibleCompression: compression(grid, e))
        }
    }

    /// Steepest 5-minute fall (> 2 mg/dL/min) in the 15 minutes before the first low point AND steepest
    /// 5-minute rise (> 2 mg/dL/min) within 30 minutes after the last low point.
    static func compression(_ g: [GlucoseGridPoint], _ e: Episode) -> Bool {
        let stepMin = Double(gridMinutes)
        var fall = false
        for j in max(0, e.first - 3)..<e.first {
            if let a = g[j].mgdl, let b = g[j + 1].mgdl, (a - b) / stepMin > compressionSlope { fall = true }
        }
        guard fall else { return false }
        let n = compressionReboundMinutes / gridMinutes
        var j = e.last
        while j < min(e.last + n, g.count - 1) {
            if let a = g[j].mgdl, let b = g[j + 1].mgdl, (b - a) / stepMin > compressionSlope { return true }
            j += 1
        }
        return false
    }

    // MARK: Night

    public struct NightAnalysis: Sendable, Equatable {
        public let coverage: Double
        /// >= 70 % of the night window has CGM data. When false: "glucose data incomplete for last night"
        /// (never "no lows"), and `events` is empty.
        public let coverageOK: Bool
        public let events: [GlucoseEvent]
        public var l1Events: Int { events.filter { $0.level == 1 }.count }
        public var l2Events: Int { events.filter { $0.level == 2 }.count }
        /// nil when coverage is insufficient: no statement about a high is made.
        public let nightHigh: Bool?
        public let possibleCompression: Bool
    }

    /// The night window is the main sleep session (the caller falls back to 00:00-06:00 local without one).
    /// Events are those overlapping the window; the trace around the window may be passed so events that
    /// straddle its edges are seen whole.
    public static func night(_ readings: [GlucoseReading], windowStart: Date, windowEnd: Date, sleepOnset: Date? = nil) -> NightAnalysis {
        let cov = coverage(readings, from: windowStart, to: windowEnd)
        guard cov >= minCoverage else {
            return NightAnalysis(coverage: cov, coverageOK: false, events: [], nightHigh: nil, possibleCompression: false)
        }
        let ev = events(readings).filter { $0.start < windowEnd && $0.end > windowStart }
        let high = nightHigh(readings, windowStart: windowStart, windowEnd: windowEnd, sleepOnset: sleepOnset ?? windowStart)
        return NightAnalysis(coverage: cov, coverageOK: true, events: ev, nightHigh: high,
                             possibleCompression: ev.contains { $0.possibleCompression })
    }

    /// App heuristic (R13, B3): >= 120 CONTIGUOUS minutes above 250 that START at least 90 minutes after sleep
    /// onset, so the tail of a late meal does not count. The caller checks coverage first.
    public static func nightHigh(_ readings: [GlucoseReading], windowStart: Date, windowEnd: Date, sleepOnset: Date) -> Bool {
        let g = resample(readings, from: windowStart, to: windowEnd)
        let need = nightHighMinutes / gridMinutes
        let earliest = sleepOnset.timeIntervalSince1970 + Double(nightHighMinMinutesAfterOnset * 60)
        var i = 0
        while i < g.count {
            guard let v = g[i].mgdl, v > veryHighMgdl else { i += 1; continue }
            var k = i
            while k < g.count, let x = g[k].mgdl, x > veryHighMgdl { k += 1 }
            if k - i >= need && g[i].ts >= earliest { return true }
            i = k
        }
        return false
    }

    /// The `NightRecord.glucose` summary: night events plus the events of the 24 h before `windowEnd` outside
    /// the night window.
    public static func summary(_ readings: [GlucoseReading], windowStart: Date, windowEnd: Date, sleepOnset: Date? = nil) -> NightGlucoseSummary {
        let n = night(readings, windowStart: windowStart, windowEnd: windowEnd, sleepOnset: sleepOnset)
        let dayFrom = windowEnd.addingTimeInterval(-24 * 3600)
        let day = events(readings).filter { $0.start >= dayFrom && $0.start <= windowEnd && !($0.start < windowEnd && $0.end > windowStart) }
        return NightGlucoseSummary(coverageOK: n.coverageOK, nightL1Events: n.l1Events, nightL2Events: n.l2Events,
                                   nightHigh: n.nightHigh ?? false, possibleCompression: n.possibleCompression,
                                   daytimeL1Events: day.filter { $0.level == 1 }.count,
                                   daytimeL2Events: day.filter { $0.level == 2 }.count)
    }

    /// 00:00-06:00 local of the civil day `day` (the fallback night window) for a UTC offset in seconds.
    public static func fallbackNightWindow(day: String, utcOffsetSeconds: Int) -> (start: Date, end: Date)? {
        guard let o = CivilDay.ordinal(of: day) else { return nil }
        let start = Double(o * 86_400 - utcOffsetSeconds)
        return (Date(timeIntervalSince1970: start), Date(timeIntervalSince1970: start + 6 * 3600))
    }

    // MARK: Time in range

    public struct DayTIR: Sendable, Equatable {
        public let coverage: Double
        public let points: Int
        public let mean: Double?
        public let cvPct: Double?
        /// Percentages of the present grid points (0-100): 70-180, < 70, < 54, > 180, > 250.
        public let tirPct: Double, tbrPct: Double, tbr54Pct: Double, tarPct: Double, tar250Pct: Double
        public var coverageOK: Bool { coverage >= GlucoseAnalysis.minCoverage }
        fileprivate let nIn: Int, nBelow: Int, nBelow54: Int, nAbove: Int, nAbove250: Int
    }

    /// One day's time in range over the window [from, to). A single day's TIR is shown descriptively, without
    /// colour (SPEC v2 §3); `coverageOK` says whether it may enter the 14-day grading.
    public static func dayTIR(_ readings: [GlucoseReading], from: Date, to: Date) -> DayTIR {
        let g = resample(readings, from: from, to: to)
        let v = g.compactMap(\.mgdl)
        let n = v.count
        func pct(_ c: Int) -> Double { n == 0 ? 0 : Double(c) / Double(n) * 100 }
        let nIn = v.filter { $0 >= lowMgdl && $0 <= highMgdl }.count
        let nB = v.filter { $0 < lowMgdl }.count, nB54 = v.filter { $0 < severeLowMgdl }.count
        let nA = v.filter { $0 > highMgdl }.count, nA250 = v.filter { $0 > veryHighMgdl }.count
        let mean = Stats.mean(v)
        var cv: Double?
        if let m = mean, m > 0, let sd = Stats.sampleSD(v) { cv = sd / m * 100 }
        return DayTIR(coverage: g.isEmpty ? 0 : Double(n) / Double(g.count), points: n, mean: mean, cvPct: cv,
                      tirPct: pct(nIn), tbrPct: pct(nB), tbr54Pct: pct(nB54), tarPct: pct(nA), tar250Pct: pct(nA250),
                      nIn: nIn, nBelow: nB, nBelow54: nB54, nAbove: nA, nAbove250: nA250)
    }

    public struct GradedTIR: Sendable, Equatable {
        public let daysUsed: Int
        public let tirPct: Double, tbrPct: Double, tbr54Pct: Double, tarPct: Double, tar250Pct: Double
        /// Consensus targets: TIR >= 70 %, TBR < 4 %, TBR < 54 mg/dL < 1 %.
        public var tirMet: Bool { tirPct >= 70 }
        public var tbrMet: Bool { tbrPct < 4 }
        public var tbr54Met: Bool { tbr54Pct < 1 }
        public var targetsMet: Int { [tirMet, tbrMet, tbr54Met].filter { $0 }.count }
    }

    public static let gradedWindowDays = 14, gradedMinDays = 10

    /// 14-day TIR/TBR/TAR graded only when >= 10 of the 14 days have >= 70 % coverage (F5); else nil.
    /// `days` are the last 14 days (fewer entries simply count fewer days). Pooled over the qualifying days.
    public static func graded(days: [DayTIR]) -> GradedTIR? {
        let ok = days.suffix(gradedWindowDays).filter { $0.coverageOK }
        guard ok.count >= gradedMinDays else { return nil }
        let n = Double(ok.reduce(0) { $0 + $1.points })
        guard n > 0 else { return nil }
        func p(_ pick: (DayTIR) -> Int) -> Double { Double(ok.reduce(0) { $0 + pick($1) }) / n * 100 }
        return GradedTIR(daysUsed: ok.count, tirPct: p { $0.nIn }, tbrPct: p { $0.nBelow }, tbr54Pct: p { $0.nBelow54 },
                         tarPct: p { $0.nAbove }, tar250Pct: p { $0.nAbove250 })
    }
}

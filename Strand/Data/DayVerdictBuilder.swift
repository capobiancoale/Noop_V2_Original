import Foundation
import NoopPersonal
import WhoopStore

// Maps NOOP's own data onto the NoopPersonal engine and resolves "how am I today". Pure: every input is
// passed in (no repository, no HealthKit, no clock), so it is testable with in-memory rows and so the ONE
// resolver behind every Today read-out (Liquid card, classic card, Coupled pill, alert banner, notification)
// cannot be fed two different versions of the same day.

/// CGM readings and the times of carbohydrate entries read from Apple Health over one window. Carbohydrate
/// entries are TIMES only (a confounder for a night high); they are never shown as amounts.
struct GlucoseFeed: Equatable {
    var readings: [GlucoseReading]
    var carbTimes: [Date]
}

/// A workout reduced to its span, which is all the verdict needs (a session that ended shortly before sleep).
struct WorkoutSpan: Equatable {
    let start: Date
    let end: Date
}

/// A night's main sleep session (the canonical bridged span the Sleep tab shows).
struct NightSpan: Equatable {
    let start: Date
    let end: Date
}

/// Everything the builder reads. `nightSpans` is keyed by the calendar day the night ENDS on (the morning).
struct DayVerdictInputs {
    var now: Date
    var todayKey: String
    var days: [DailyMetric]
    var nightSpans: [String: NightSpan]
    var workouts: [WorkoutSpan]
    var journal: [JournalEntry]
    var glucose: GlucoseFeed?
    var timeZone: TimeZone
}

/// Today's verdict, yesterday's, and the hysteresis state behind them.
struct DayVerdictChain {
    let today: DayVerdict?
    let yesterday: DayVerdict?
}

enum DayVerdictBuilder {

    /// How much history is mapped. The engine needs 35 days for the load ratio, 60 nights for the HRV
    /// trend and 14 days of heads-up warm-up; the diagnostic replays 90 days on top of that.
    static let historyDays = 200
    /// Days of CGM readings read live (14 graded days plus the night around the oldest one).
    static let glucoseDays = 16
    /// The journal's starter questions, matched whole (trimmed, case-insensitive) and never by substring.
    /// They are DATA, stored verbatim by `JournalCatalogStore.starterQuestions`.
    static let alcoholQuestion = "Did you drink any alcohol?"
    static let sickQuestion = "Did you feel sick or ill?"
    /// A workout that ended less than this long before sleep onset counts as a late session.
    static let lateWorkoutSeconds: TimeInterval = 3 * 3600
    /// Carbohydrates logged this long before sleep onset are a recorded cause for a night high.
    static let carbWindowSeconds: TimeInterval = 4 * 3600

    // MARK: Journal

    static func journalMatches(_ question: String, _ canonical: String) -> Bool {
        question.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == canonical.lowercased()
    }

    /// Alcohol / sick answers that belong to the night ending on `morningKey`: logged that morning or the
    /// evening before (the same two days the old illness watch read).
    static func journalFlags(_ journal: [JournalEntry], morningKey: String) -> (alcohol: Bool, sick: Bool) {
        let prior = CivilDay.shifted(morningKey, by: -1)
        var alcohol = false, sick = false
        for e in journal where e.answeredYes && (e.day == morningKey || e.day == prior) {
            if journalMatches(e.question, alcoholQuestion) { alcohol = true }
            if journalMatches(e.question, sickQuestion) { sick = true }
        }
        return (alcohol, sick)
    }

    // MARK: Records

    /// A skin-temperature value is a DEVIATION only below 5 degC; imported absolute wrist values are missing.
    static func skinDeviation(_ v: Double?) -> Double? {
        guard let v, v.isFinite, abs(v) < SignalThresholds.skinMaxAbsDev else { return nil }
        return v
    }

    /// One `NightRecord` per stored day (plus today even when it has no row yet), oldest first.
    static func records(_ x: DayVerdictInputs) -> [NightRecord] {
        guard let todayOrdinal = CivilDay.ordinal(of: x.todayKey) else { return [] }
        let floorOrdinal = todayOrdinal - historyDays
        let glucoseFloor = todayOrdinal - glucoseDays
        var byKey: [String: DailyMetric] = [:]
        for d in x.days { byKey[d.day] = d }
        var keys = Set(byKey.keys)
        keys.insert(x.todayKey)
        var out: [NightRecord] = []
        for key in keys.sorted() {
            guard let o = CivilDay.ordinal(of: key), o >= floorOrdinal, o <= todayOrdinal else { continue }
            let d = byKey[key]
            let isToday = key == x.todayKey
            let span = x.nightSpans[key]
            // A past day whose session was never stored (an import) is judged on its numbers; today needs a
            // session that has actually ended (P7).
            let sessionEnd: Date? = span?.end ?? (isToday ? nil : fallbackNoon(key, x.timeZone))
            let charge = d?.recovery
            let hrv = d?.avgHrv
            let rhr = d?.restingHr.map(Double.init)
            let tst = d?.totalSleepMin
            let complete = NightRecord.isComplete(charge: charge, hrvRmssdMs: hrv, restingHr: rhr, totalSleepMin: tst,
                                                  mainSleepEnd: sessionEnd, now: x.now)
            let flags = journalFlags(x.journal, morningKey: key)
            let onset = span?.start
            let late = onset.map { on in
                x.workouts.contains { $0.end > on.addingTimeInterval(-lateWorkoutSeconds) && $0.end <= on }
            } ?? false
            let carbs = onset.map { on in
                (x.glucose?.carbTimes ?? []).contains { $0 > on.addingTimeInterval(-carbWindowSeconds) && $0 <= on }
            } ?? false
            var summary: NightGlucoseSummary?
            if o >= glucoseFloor, let feed = x.glucose, !feed.readings.isEmpty {
                summary = glucoseSummary(feed.readings, morningKey: key, span: span, timeZone: x.timeZone)
            }
            out.append(NightRecord(
                day: key, charge: charge, hrvRmssdMs: hrv, restingHr: rhr, respRate: d?.respRateBpm,
                skinTempDevC: skinDeviation(d?.skinTempDevC), totalSleepMin: tst,
                // Effort of a COMPLETED day only: today's number is still accumulating.
                effort: isToday ? nil : d?.strain,
                complete: complete, mainSleepStart: span?.start, mainSleepEnd: span?.end,
                lateWorkoutBeforeSleep: late,
                journal: JournalFlags(alcohol: flags.alcohol, sick: flags.sick, carbsWithin4hOfSleep: carbs),
                glucose: summary))
        }
        return out
    }

    /// The night window is the main sleep session; without one the package's 00:00-06:00 local fallback.
    static func nightWindow(morningKey: String, span: NightSpan?, timeZone: TimeZone) -> (start: Date, end: Date, onset: Date?)? {
        if let s = span { return (s.start, s.end, s.start) }
        let offset = CivilDay.ordinal(of: morningKey).map {
            timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: Double($0) * 86_400 + 43_200))
        } ?? 0
        guard let w = GlucoseAnalysis.fallbackNightWindow(day: morningKey, utcOffsetSeconds: offset) else { return nil }
        return (w.start, w.end, nil)
    }

    static func glucoseSummary(_ readings: [GlucoseReading], morningKey: String, span: NightSpan?,
                               timeZone: TimeZone) -> NightGlucoseSummary? {
        guard let w = nightWindow(morningKey: morningKey, span: span, timeZone: timeZone) else { return nil }
        // The trace around the window, so an event that straddles its edges is seen whole and the 24 h before
        // the morning are covered.
        let lo = w.end.addingTimeInterval(-26 * 3600), hi = w.end.addingTimeInterval(2 * 3600)
        let near = readings.filter { $0.date >= lo && $0.date <= hi }
        return GlucoseAnalysis.summary(near, windowStart: w.start, windowEnd: w.end, sleepOnset: w.onset)
    }

    private static func fallbackNoon(_ key: String, _ tz: TimeZone) -> Date? {
        guard let o = CivilDay.ordinal(of: key) else { return nil }
        let utcNoon = Double(o) * 86_400 + 43_200
        return Date(timeIntervalSince1970: utcNoon - Double(tz.secondsFromGMT(for: Date(timeIntervalSince1970: utcNoon))))
    }

    // MARK: Verdicts

    /// Today's verdict and yesterday's, chaining `DayJudge` over the 14 days before so the heads-up
    /// hysteresis (`previousHeadsUpHeld`) is DERIVED from the data and nothing is stored: the same warm-up
    /// `Replay` uses, so the diagnostic and the card cannot disagree about which days held a heads-up.
    static func chain(records: [NightRecord], todayKey: String) -> DayVerdictChain {
        guard let o = CivilDay.ordinal(of: todayKey) else { return DayVerdictChain(today: nil, yesterday: nil) }
        let history = NightHistory(records)
        var held = false
        var yesterday: DayVerdict?
        for ordinal in (o - Replay.warmupDays - 1)...(o - 1) {
            let key = CivilDay.key(ofOrdinal: ordinal)
            guard history.record(onOrdinal: ordinal) != nil,
                  let v = DayJudge.judge(history, day: key, previousHeadsUpHeld: held) else { continue }
            held = v.headsUp.held
            if ordinal == o - 1 { yesterday = v }
        }
        return DayVerdictChain(today: DayJudge.judge(history, day: todayKey, previousHeadsUpHeld: held), yesterday: yesterday)
    }

    // MARK: Context numbers

    static func median(_ v: [Double]) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted(), n = s.count
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }

    /// Median Charge of the 28 days before today.
    static func chargeMedian28(records: [NightRecord], todayKey: String) -> Double? {
        guard let o = CivilDay.ordinal(of: todayKey) else { return nil }
        let h = NightHistory(records)
        return median((1...28).compactMap { h.record(onOrdinal: o - $0)?.charge })
    }

    /// Per-day time in range over the 14 days before today, oldest first, for the graded 14-day TIR.
    static func dayTIRs(_ readings: [GlucoseReading], todayKey: String, calendar: Calendar) -> [GlucoseAnalysis.DayTIR] {
        guard let o = CivilDay.ordinal(of: todayKey) else { return [] }
        var out: [GlucoseAnalysis.DayTIR] = []
        for back in stride(from: GlucoseAnalysis.gradedWindowDays, through: 1, by: -1) {
            guard let (from, to) = localDayBounds(CivilDay.key(ofOrdinal: o - back), calendar: calendar) else { continue }
            out.append(GlucoseAnalysis.dayTIR(readings.filter { $0.date >= from && $0.date < to }, from: from, to: to))
        }
        return out
    }

    static func localDayBounds(_ key: String, calendar: Calendar) -> (Date, Date)? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3,
              let start = calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2])),
              let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        return (start, end)
    }
}

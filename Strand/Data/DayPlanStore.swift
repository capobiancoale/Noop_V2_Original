import Foundation
import SwiftUI
import NoopPersonal
import StrandAnalytics
import WhoopStore

/// The resolved "how am I today / how to run my day" for one moment: the ONE value every Today read-out
/// (Liquid cards, classic card, Coupled pill, alert banner, notification) renders from, so two screens can
/// never state two different levels for the same day.
struct DayPlan {
    let todayKey: String
    /// Today's verdict (`.noRead` until today is complete). nil only for a malformed day key.
    let today: DayVerdict?
    /// The verdict the cards show: today's, or yesterday's (labelled with its date) while today has no read.
    let shown: DayVerdict?
    /// `shown` is yesterday's because today is not complete yet.
    let shownIsCarried: Bool
    let overall: OverallStatus?
    let guidance: DayGuidance?
    /// A glucose figure only when the reading is recent (no arrow beyond the package's stale limit).
    let glucoseNow: GlucoseNow?
    /// The wind-down reminder's minute of day (WindDownNudge's own clock) when that reminder is on.
    let windDownReminderMinute: Int?
    /// This device can read glucose and the last read found a CGM trace.
    let hasGlucoseData: Bool
    /// Illness heads-up held today (the only thing that may say "keep today easy").
    var headsUpHeld: Bool { today?.headsUp.held ?? false }
    let computedAt: Date
}

/// The shared resolver. Recomputed whenever a Today screen reloads its data; coalesces concurrent calls.
@MainActor
final class DayPlanStore: ObservableObject {

    static let shared = DayPlanStore()

    @Published private(set) var plan: DayPlan?

    /// Reads CGM readings and carbohydrate times from Apple Health. Set by `AppModel`; nil off iOS.
    var glucoseReader: ((Date, Date) async -> GlucoseFeed?)?

    /// The user's choice for the illness early-warning notification (Automations toggle; same key).
    var illnessWatchOn: Bool { UserDefaults.standard.bool(forKey: "behavior.illnessWatch") }

    private var lastKey: String?
    private var lastComputed: Date = .distantPast
    private var computing = false
    /// A plan older than this is recomputed even when no stored data changed (the CGM trace moves on its own).
    private static let maxAge: TimeInterval = 120

    /// Records behind the plan, kept for the "How NOOP decides" diagnostic so it replays the SAME inputs.
    private(set) var records: [NightRecord] = []

    func refresh(repo: Repository, profile: ProfileStore, force: Bool = false) async {
        let now = Date()
        let todayKey = Repository.logicalDayKey(now)
        let key = "\(repo.refreshSeq)|\(todayKey)|\(repo.days.count)"
        if !force, key == lastKey, now.timeIntervalSince(lastComputed) < Self.maxAge, plan != nil { return }
        guard !computing else { return }
        computing = true
        defer { computing = false }

        // Sessions, grouped exactly as the Sleep tab groups them, so the night spans and the sleep debt are
        // the very numbers that tab shows.
        let allSessions = await repo.allSleepSessions(days: DayVerdictBuilder.historyDays + 5)
        let habitual = await repo.habitualMidsleepSec()
        let groups = SleepModel.navDays(navSessions: allSessions.isEmpty ? repo.sleeps : allSessions)
        var spans: [String: NightSpan] = [:]
        for g in groups {
            guard let end = g.first?.endTs,
                  let span = SleepView.mainNightSpan(g, habitualMidsleepSec: habitual) else { continue }
            let day = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(end)))
            spans[day] = NightSpan(start: Date(timeIntervalSince1970: TimeInterval(span.start)),
                                   end: Date(timeIntervalSince1970: TimeInterval(span.end)))
        }
        let naps = SleepModel.napSleepMinutesByDay(navDays: groups, habitualMidsleepSec: habitual)
        let ledger = SleepModel.debtLedger(days: repo.days, napSleepMinByDay: naps)
        let needMin = SleepModel.debtNeedMin(days: repo.days)

        let workouts = await repo.workoutRows(days: DayVerdictBuilder.historyDays).map {
            WorkoutSpan(start: Date(timeIntervalSince1970: TimeInterval($0.startTs)),
                        end: Date(timeIntervalSince1970: TimeInterval($0.endTs)))
        }
        let journal = await repo.journalEntries(days: DayVerdictBuilder.historyDays)
        var feed: GlucoseFeed?
        if let reader = glucoseReader {
            feed = await reader(now.addingTimeInterval(-Double(DayVerdictBuilder.glucoseDays + 1) * 86_400), now)
        }

        let tz = TimeZone.current
        let inputs = DayVerdictInputs(now: now, todayKey: todayKey, days: repo.days, nightSpans: spans,
                                      workouts: workouts, journal: journal, glucose: feed, timeZone: tz)
        let recs = DayVerdictBuilder.records(inputs)
        let chain = DayVerdictBuilder.chain(records: recs, todayKey: todayKey)
        records = recs

        var cal = Calendar.current
        cal.timeZone = tz
        let readings = feed?.readings ?? []
        let carried = chain.today?.level == .noRead && chain.yesterday != nil && chain.yesterday?.level != .noRead
        let shown = carried ? chain.yesterday : chain.today
        var built: DayPlan?
        if let shown {
            let debtOwed = SleepGuidance.debtOwed(fromLedgerMin: ledger.balanceMin)
            let graded = readings.isEmpty ? nil
                : GlucoseAnalysis.graded(days: DayVerdictBuilder.dayTIRs(readings, todayKey: todayKey, calendar: cal))
            var todayTIR: GlucoseAnalysis.DayTIR?
            if !readings.isEmpty, let b = DayVerdictBuilder.localDayBounds(todayKey, calendar: cal) {
                todayTIR = GlucoseAnalysis.dayTIR(readings.filter { $0.date >= b.0 && $0.date < b.1 }, from: b.0, to: min(b.1, now))
            }
            var gnow = GlucoseNow.latest(readings)
            if let g = gnow, g.isStale(now: now.timeIntervalSince1970) { gnow = nil }
            let record = recs.first { $0.day == shown.day }
            var night: GlucoseAnalysis.NightAnalysis?
            if !readings.isEmpty, let w = DayVerdictBuilder.nightWindow(morningKey: shown.day,
                                                                       span: spans[shown.day], timeZone: tz) {
                let near = readings.filter { $0.date >= w.end.addingTimeInterval(-26 * 3600) && $0.date <= w.end.addingTimeInterval(2 * 3600) }
                night = GlucoseAnalysis.night(near, windowStart: w.start, windowEnd: w.end, sleepOnset: w.onset)
            }
            let overall = OverallStatus.evaluate(OverallInputs(
                verdict: shown, chargeMedian28: DayVerdictBuilder.chargeMedian28(records: recs, todayKey: shown.day),
                sleepNeedMin: needMin, sleepDebtMin: debtOwed, graded14: graded, lastNight: record?.glucose,
                todayTIR: todayTIR, glucoseNow: gnow))
            let guidance = DayGuidance.make(verdict: shown, sleepNeedMin: needMin, sleepDebtMin: debtOwed, night: night,
                                            profile: Self.personProfile(profile))
            var reminder: Int?
            if WindDownNudge.isEnabled {
                // WindDownNudge's own clock for tonight: the reminder for tomorrow's wake time, when it falls on
                // the evening before. No second bedtime is computed here.
                let tomorrow = WindDownNudge.shiftedWeekday(weekday: cal.component(.weekday, from: now), by: 1)
                if WindDownNudge.nudgeDayShift(forWeekday: tomorrow) == -1 {
                    reminder = WindDownNudge.nudgeMinuteOfDay(forWeekday: tomorrow)
                }
            }
            built = DayPlan(todayKey: todayKey, today: chain.today, shown: shown, shownIsCarried: carried,
                            overall: overall, guidance: guidance, glucoseNow: gnow, windDownReminderMinute: reminder,
                            hasGlucoseData: !readings.isEmpty, computedAt: now)
        }
        lastKey = key
        lastComputed = now
        plan = built ?? DayPlan(todayKey: todayKey, today: chain.today, shown: nil, shownIsCarried: false, overall: nil,
                                guidance: nil, glucoseNow: nil, windDownReminderMinute: nil, hasGlucoseData: false,
                                computedAt: now)
        notifyHeadsUpIfNeeded()
    }

    /// The profile fields the nutrition range needs. The profile always holds values (defaults included), so a
    /// range is shown only once the user has entered weight and height themselves.
    static func personProfile(_ p: ProfileStore) -> PersonProfile? {
        let d = UserDefaults.standard
        guard d.object(forKey: "profile.weightKg") != nil, d.object(forKey: "profile.heightCm") != nil else { return nil }
        let sex: Sex = p.sex == "male" ? .male : (p.sex == "female" ? .female : .unspecified)
        return PersonProfile(ageYears: Double(p.age), sex: sex, weightKg: p.weightKg, heightCm: p.heightCm)
    }

    /// One notification per local day, only when the user opted in to the early warning and today's verdict
    /// (not a carried one) holds the heads-up. The wording is the card's own.
    private func notifyHeadsUpIfNeeded() {
        guard illnessWatchOn, let p = plan, p.headsUpHeld, p.today?.level != .noRead else { return }
        IllnessNotifier.postHeadsUp(DayPlanCopy.headsUp)
    }
}

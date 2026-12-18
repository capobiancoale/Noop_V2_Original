import Foundation
import SwiftUI
import StrandDesign
import NoopPersonal

// All user-visible wording for the Overall card, the "Your day" card, the alert banner and the diagnostic.
// NoopPersonal returns keys and numbers only; the words live here so every one goes through the String Catalog.
// Wording rules (SPEC v2): never "cold", never "coming down with something"; glucose is described in the
// past tense; no insulin or carbohydrate dose anywhere; the heads-up is a heads-up, not a detection.

enum DayPlanCopy {

    // MARK: Verdict

    /// The one sentence that may say "keep today easy". Used by the Today cards, the banner and the notification.
    static var headsUp: String {
        String(localized: "Some of your signals are off in a way that sometimes comes before feeling unwell. Keep today easy and see how you feel.")
    }

    /// The verdict word. A held heads-up that put the day at EASY reads "Recovery day".
    static func levelWord(_ level: TrainingLevel, headsUpHeld: Bool) -> String? {
        switch level {
        case .push: return String(localized: "Push")
        case .normal: return String(localized: "Train as usual")
        case .easy, .easySoft: return headsUpHeld ? String(localized: "Recovery day") : String(localized: "Light day")
        case .noRead: return nil
        }
    }

    /// The pill / chip colour of a verdict: a design token, never a literal.
    static func levelTint(_ level: TrainingLevel, headsUpHeld: Bool) -> Color {
        switch level {
        case .push: return StrandPalette.accent
        case .normal: return StrandPalette.statusPositive
        case .easy, .easySoft: return headsUpHeld ? StrandPalette.statusWarning : StrandPalette.textSecondary
        case .noRead: return StrandPalette.textTertiary
        }
    }

    /// The verdict word of a resolved plan, or nil while nothing can be said yet.
    static func word(for plan: DayPlan?) -> String? {
        guard let v = plan?.shown else { return nil }
        return levelWord(v.level, headsUpHeld: v.headsUp.held)
    }

    /// The tint of the verdict word of a resolved plan.
    static func tint(for plan: DayPlan?) -> Color? {
        guard let v = plan?.shown else { return nil }
        return levelTint(v.level, headsUpHeld: v.headsUp.held)
    }

    /// The sentence behind the verdict: the rule that decided it, or "everything in range".
    static func reason(_ v: DayVerdict) -> String {
        guard let last = v.reasons.last else { return String(localized: "Everything is in your usual range.") }
        switch last {
        case .lowSoft:
            return String(localized: "Charge is low today; the rest of your signals are in range. Keep it light, and if you feel good a normal session is fine.")
        case .lowCorroboratedEasy:
            return String(localized: "Charge is low and other signals back it up.")
        case .veryShortSleep:
            return String(localized: "You slept under 5 hours, which lowers today by one step.")
        case .autonomicTrend:
            return String(localized: "Your heart-rate variability has trended low this week and last night was low again.")
        case .shortSleepCap:
            return String(localized: "You slept under 6 hours, so today is capped at a normal session.")
        case .loadSharpRise:
            return String(localized: "Your training load rose sharply compared with your usual, so today is capped at a normal session.")
        case .glucosePrecaution:
            return String(localized: "Your sensor showed a low in the last 24 hours, so today is capped at a normal session as a precaution.")
        case .respiratoryThermal:
            return String(localized: "Your breathing rate or skin temperature is off from your usual, so today is capped at a normal session.")
        case .headsUp:
            return headsUp
        case .headsUpCappedAtNormal:
            return String(localized: "Some signals are off, but Charge is high, so today is capped at a normal session. See how you feel.")
        }
    }

    /// "Why not Push: ..." when the day is below its Charge base, nil on a Push day or before a read.
    static func whyNotPush(_ v: DayVerdict) -> String? {
        guard v.level != .push, v.level != .noRead else { return nil }
        var parts: [String] = []
        for key in v.whyNotPush {
            let text: String?
            switch key {
            case "charge_below_67": text = String(localized: "Charge is below 67")
            case VerdictRule.veryShortSleep.rawValue: text = String(localized: "Sleep under 5 h")
            case VerdictRule.shortSleepCap.rawValue: text = String(localized: "Sleep under 6 h")
            case VerdictRule.autonomicTrend.rawValue: text = String(localized: "HRV trending low")
            case VerdictRule.loadSharpRise.rawValue: text = String(localized: "Training load rising fast")
            case VerdictRule.glucosePrecaution.rawValue: text = String(localized: "A low in the last 24 h")
            case VerdictRule.respiratoryThermal.rawValue: text = String(localized: "Breathing or temperature off")
            case VerdictRule.headsUp.rawValue, VerdictRule.headsUpCappedAtNormal.rawValue:
                text = String(localized: "Heads-up from your signals")
            default: text = nil   // the two Charge-low rules are already said by "Charge is below 67"
            }
            if let text, !parts.contains(text) { parts.append(text) }
        }
        guard !parts.isEmpty else { return nil }
        let f = ListFormatter()
        f.locale = AppLanguage.activeLocale
        let joined = f.string(from: parts) ?? parts.joined(separator: ", ")
        return String(localized: "Why not Push: \(joined)")
    }

    /// Notes that do not change the level, at most three, in the engine's order.
    static func notes(_ v: DayVerdict) -> [String] {
        var out: [String] = []
        for n in v.notes {
            switch n {
            case .calibrating:
                out.append(String(localized: "Still calibrating: your signals are compared with your own usual range, which firms up after about two weeks of nights."))
            case .autonomicSignalNote:
                out.append(String(localized: "Heart-rate variability or resting heart rate is a little off; on its own that does not change today's read."))
            case .autonomicConfounded:
                out.append(String(localized: "Heart-rate variability or resting heart rate is off, but alcohol, a late session or an overnight low may explain last night."))
            case .singleFamilyFlagNote:
                out.append(String(localized: "One signal was clearly off for a single night; a note only, it does not change today's read."))
            case .hardStreak:
                out.append(String(localized: "Several hard days in a row. A note, not a warning."))
            case .glucoseSingleL1:
                out.append(String(localized: "Your sensor showed one low in the last 24 hours; a note only."))
            case .glucoseIncompleteNight:
                out.append(String(localized: "Glucose data was incomplete last night, so nothing is said about lows or highs."))
            case .possibleSensorCompression:
                out.append(String(localized: "A night low may be a sensor compression artefact (lying on the sensor)."))
            case .unexplainedNightHigh:
                out.append(String(localized: "Glucose stayed high for a long stretch overnight with no logged cause."))
            case .headsUpBelowMinNights:
                break
            }
        }
        return Array(out.prefix(3))
    }

    // MARK: Domains

    enum Domain: CaseIterable {
        case recovery, sleep, heart, breathing, load, glucose, fitness
        var title: String {
            switch self {
            case .recovery: return String(localized: "Recovery")
            case .sleep: return String(localized: "Sleep")
            case .heart: return String(localized: "Heart")
            case .breathing: return String(localized: "Breathing & temperature")
            case .load: return String(localized: "Load")
            case .glucose: return String(localized: "Glucose")
            case .fitness: return String(localized: "Fitness")
            }
        }
        func reading(in o: OverallStatus) -> DomainReading {
            switch self {
            case .recovery: return o.recovery
            case .sleep: return o.sleep
            case .heart: return o.heart
            case .breathing: return o.breathingTemperature
            case .load: return o.load
            case .glucose: return o.glucose
            case .fitness: return o.fitness
            }
        }
    }

    static func statusWord(_ s: DomainStatus) -> String {
        switch s {
        case .good: return String(localized: "Good")
        case .ok: return String(localized: "OK")
        case .watch: return String(localized: "Watch")
        }
    }

    /// WATCH is a neutral colour, never a warning red: it asks for attention, it does not say something is wrong.
    static func statusTint(_ s: DomainStatus) -> Color {
        switch s {
        case .good: return StrandPalette.statusPositive
        case .ok: return StrandPalette.textSecondary
        case .watch: return StrandPalette.textPrimary
        }
    }

    /// A glyph beside the word so the status never rests on colour alone.
    static func statusSymbol(_ s: DomainStatus) -> String {
        switch s {
        case .good: return "checkmark.circle.fill"
        case .ok: return "minus.circle.fill"
        case .watch: return "eye.circle.fill"
        }
    }

    /// One line behind a tapped domain chip, from the keys and numbers the engine gave.
    static func detail(_ d: Domain, _ r: DomainReading) -> String? {
        let n = r.numbers
        switch d {
        case .recovery:
            guard let c = n["charge"] else { return nil }
            let diff = n["vs_median28"].map { signed($0) } ?? "0"
            return String(localized: "Charge \(Int(c.rounded())), \(diff) vs your 28-day median")
        case .sleep:
            guard let tst = n["tst_min"] else { return nil }
            var line = String(localized: "Slept \(duration(tst))")
            if let need = n["need_min"] { line += " · " + String(localized: "need about \(duration(need))") }
            if let debt = n["debt_min"], debt > 60 { line += " · " + String(localized: "sleep debt about \(duration(debt))") }
            return line
        case .heart:
            if r.keys.contains(where: { $0.hasPrefix("hrv_") && $0 != "hrv_above_range" }) { return String(localized: "Heart-rate variability is below your usual.") }
            if r.keys.contains(where: { $0.hasPrefix("rhr_") }) { return String(localized: "Resting heart rate is above your usual.") }
            return String(localized: "Heart-rate variability and resting heart rate are in your usual range.")
        case .breathing:
            if r.keys.contains(where: { $0.hasPrefix("rr_") }) { return String(localized: "Breathing rate is above your usual.") }
            if r.keys.contains(where: { $0.hasPrefix("skin_") }) { return String(localized: "Skin temperature is above your usual.") }
            return String(localized: "Breathing rate and skin temperature are in your usual range.")
        case .load:
            if r.keys.contains("load_sharp_rise") { return String(localized: "Recent training load is well above your usual.") }
            if r.keys.contains("load_rising") { return String(localized: "Recent training load is above your usual.") }
            return String(localized: "Training load is in your usual range.")
        case .glucose:
            var parts: [String] = []
            if r.keys.contains("night_l2_event") { parts.append(String(localized: "A low below 54 mg/dL overnight.")) }
            else if r.keys.contains("night_l1_event") { parts.append(String(localized: "A low below 70 mg/dL overnight.")) }
            else if r.keys.contains("night_data_incomplete") { parts.append(String(localized: "Last night's glucose data was incomplete.")) }
            if let tir = n["tir_pct"] {
                parts.append(String(localized: "Time in range over 14 days: \(Int(tir.rounded()))%"))
            } else {
                parts.append(String(localized: "Not enough days of glucose data for a 14-day summary yet."))
            }
            if let now = n["now_mgdl"] {
                parts.append(String(localized: "Latest reading \(Int(now.rounded())) mg/dL \(trendGlyph(n["now_rate_per_min"]))"))
            }
            return parts.joined(separator: " ")
        case .fitness:
            return nil
        }
    }

    // MARK: Your day

    /// "Aim for an Effort of A to B today." on the Effort scale the user chose.
    static func effortBandLine(_ band: EffortBand, scaleRaw: String) -> String {
        let scale = UnitPrefs.resolveEffortScale(scaleRaw)
        let lo = UnitFormatter.effortDisplay(band.lower, scale: scale)
        let hi = UnitFormatter.effortDisplay(band.upper, scale: scale)
        return String(localized: "Aim for an Effort of \(lo) to \(hi) today.")
    }

    static func sleepLine(_ s: DayGuidance.SleepTonight) -> String {
        String(localized: "Tonight, aim for about \(duration(s.targetMin)) of sleep.")
    }

    static func reminderLine(minuteOfDay: Int) -> String {
        String(localized: "Your wind-down reminder is set for \(clock(minuteOfDay: minuteOfDay)).")
    }

    /// Past-tense, descriptive lines about last night, never a recommendation about insulin or food.
    static func glucoseLines(_ g: DayGuidance.Glucose) -> [String] {
        var out: [String] = []
        if !g.coverageOK {
            out.append(String(localized: "Glucose data was incomplete last night, so nothing is said about lows or highs."))
        } else {
            for e in g.nightEvents.prefix(2) {
                out.append(String(localized: "Overnight your sensor showed a low at \(clock(date: e.start)), down to \(Int(e.nadir.rounded())) mg/dL."))
            }
            if g.nightEvents.isEmpty {
                out.append(String(localized: "Overnight your sensor recorded no lows below 70 mg/dL."))
            }
            if g.nightHigh {
                out.append(String(localized: "Overnight your sensor showed glucose above 250 mg/dL for a long stretch."))
            }
        }
        out.append(String(localized: "Your diabetes team decides insulin and carbohydrates."))
        return out
    }

    /// General sports-nutrition ranges. Carbohydrate is per kilogram and always carries the insulin line.
    static func nutritionLines(_ n: NutritionRange) -> [String] {
        let kcalLo = String(Int((n.energyKcal.lowerBound / 10).rounded()) * 10)
        let kcalHi = String(Int((n.energyKcal.upperBound / 10).rounded()) * 10)
        let pLo = String(Int(n.proteinG.lowerBound.rounded())), pHi = String(Int(n.proteinG.upperBound.rounded()))
        let cLo = String(Int(n.carbsGPerKg.lowerBound)), cHi = String(Int(n.carbsGPerKg.upperBound))
        let fluid = String(format: "%.1f", locale: AppLanguage.activeLocale, n.fluidL)
        return [
            String(localized: "About \(kcalLo) to \(kcalHi) kcal today, with protein of \(pLo) to \(pHi) g."),
            String(localized: "If you have kidney disease, check protein with your doctor first."),
            String(localized: "Carbohydrate \(cLo) to \(cHi) g per kg of body weight, and about \(fluid) L of fluids."),
            String(localized: "General sports-nutrition ranges. Not a basis for insulin dosing."),
        ]
    }

    // MARK: Formatting helpers

    static func duration(_ minutes: Double) -> String {
        let f = DateComponentsFormatter()
        f.allowedUnits = [.hour, .minute]
        f.unitsStyle = .abbreviated
        var cal = Calendar.current
        cal.locale = AppLanguage.activeLocale
        f.calendar = cal
        return f.string(from: (minutes * 60).rounded()) ?? String(Int(minutes.rounded()))
    }

    static func clock(minuteOfDay: Int) -> String {
        let cal = Calendar.current
        let base = cal.startOfDay(for: Date())
        return clock(date: cal.date(byAdding: .minute, value: minuteOfDay, to: base) ?? base)
    }

    static func clock(date: Date) -> String {
        let f = DateFormatter()
        f.locale = AppLanguage.activeLocale
        f.setLocalizedDateFormatFromTemplate("jm")
        return f.string(from: date)
    }

    static func shortDate(key: String) -> String {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, let d = Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return key }
        let f = DateFormatter()
        f.locale = AppLanguage.activeLocale
        f.setLocalizedDateFormatFromTemplate("dMMM")
        return f.string(from: d)
    }

    private static func signed(_ v: Double) -> String {
        let r = Int(v.rounded())
        return r > 0 ? "+\(r)" : String(r)
    }

    /// A trend glyph for the latest CGM reading (informational; nothing here suggests an action).
    static func trendGlyph(_ ratePerMinute: Double?) -> String {
        guard let r = ratePerMinute else { return "" }
        switch GlucoseNow.trend(ratePerMinute: r) {
        case .fallingFast: return "↓↓"
        case .falling: return "↓"
        case .fallingSlowly: return "↘"
        case .steady: return "→"
        case .risingSlowly: return "↗"
        case .rising: return "↑"
        case .risingFast: return "↑↑"
        }
    }
}

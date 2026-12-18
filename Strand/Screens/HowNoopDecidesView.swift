import SwiftUI
import StrandDesign
import NoopPersonal

// MARK: - HowNoopDecidesView — "how NOOP decides", a replay of the verdict engine over your own history
//
// Runs the SAME code on the SAME records the Overall card uses (DayPlanStore.records), judging each of the
// last 90 days with only the data available up to that morning. It shows how many days landed on each level,
// which rule moved the level, the days the heads-up was held and which signals fired it, and the confounders
// that were applied, so the thresholds can be checked against how the person actually felt.

struct HowNoopDecidesView: View {
    @EnvironmentObject var repo: Repository
    @EnvironmentObject var profile: ProfileStore
    @ObservedObject private var store = DayPlanStore.shared

    @State private var result: ReplayResult?
    @State private var working = true

    var body: some View {
        ScreenScaffold(title: "How NOOP decides", subtitle: "A replay of your last 90 days") {
            introCard
            if let r = result {
                if r.days.isEmpty {
                    emptyCard
                } else {
                    levelsCard(r)
                    rulesCard(r)
                    headsUpCard(r)
                    confoundersCard(r)
                }
            } else if working {
                ProgressView().frame(maxWidth: .infinity)
            }
            caveatsCard
        }
        .task(id: repo.refreshSeq) { await replay() }
    }

    private func replay() async {
        working = true
        await store.refresh(repo: repo, profile: profile)
        let records = store.records
        let end = Repository.logicalDayKey(Date())
        result = await Task.detached(priority: .utility) {
            Replay.replay(records, lastDays: 90, endingOn: end)
        }.value
        working = false
    }

    // MARK: Cards

    private var introCard: some View {
        NoopCard {
            Text("This replays the same rules over your last 90 days, judging each day with only the data that was available that morning.")
                .font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var emptyCard: some View {
        NoopCard {
            Text("There is not enough history to replay yet.")
                .font(StrandFont.body).foregroundStyle(StrandPalette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func levelsCard(_ r: ReplayResult) -> some View {
        let rows: [(String, Int)] = [
            (String(localized: "Push"), r.levelCounts[TrainingLevel.push.rawValue] ?? 0),
            (String(localized: "Train as usual"), r.levelCounts[TrainingLevel.normal.rawValue] ?? 0),
            (String(localized: "Light day"), r.levelCounts[TrainingLevel.easy.rawValue] ?? 0),
            (String(localized: "Light day, Charge low and the rest in range"), r.levelCounts[TrainingLevel.easySoft.rawValue] ?? 0),
            (String(localized: "No read (incomplete days)"), r.incompleteDays),
        ]
        return countCard(title: "DAYS PER LEVEL", rows: rows)
    }

    private func rulesCard(_ r: ReplayResult) -> some View {
        let rows: [(String, Int)] = Self.ruleOrder.compactMap { rule -> (String, Int)? in
            let n = r.ruleCounts[rule.rawValue] ?? 0
            return n > 0 ? (Self.ruleName(rule), n) : nil
        }
        return Group {
            if rows.isEmpty {
                NoopCard {
                    VStack(alignment: .leading, spacing: 6) {
                        sectionLabel("WHAT CHANGED THE LEVEL")
                        Text("No rule changed a level in this window.")
                            .font(StrandFont.body).foregroundStyle(StrandPalette.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                countCard(title: "WHAT CHANGED THE LEVEL", rows: rows)
            }
        }
    }

    private func headsUpCard(_ r: ReplayResult) -> some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("HEADS-UP DAYS")
                if r.headsUpDays.isEmpty {
                    Text("The heads-up was not raised in this window.")
                        .font(StrandFont.body).foregroundStyle(StrandPalette.textSecondary)
                } else {
                    ForEach(r.headsUpDays, id: \.day) { d in
                        HStack(alignment: .firstTextBaseline) {
                            Text(DayPlanCopy.shortDate(key: d.day)).font(StrandFont.body)
                                .foregroundStyle(StrandPalette.textPrimary)
                            Spacer(minLength: 8)
                            Text(Self.familyList(d.headsUpFamilies)).font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func confoundersCard(_ r: ReplayResult) -> some View {
        let rows: [(String, Int)] = Self.confounderOrder.compactMap { key -> (String, Int)? in
            let n = r.confounderCounts[key] ?? 0
            return n > 0 ? (Self.confounderName(key), n) : nil
        }
        return Group {
            if rows.isEmpty {
                NoopCard {
                    VStack(alignment: .leading, spacing: 6) {
                        sectionLabel("EXPLANATIONS APPLIED")
                        Text("No night was explained by an overnight low, a late session or alcohol.")
                            .font(StrandFont.body).foregroundStyle(StrandPalette.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                countCard(title: "EXPLANATIONS APPLIED", rows: rows)
            }
        }
    }

    private var caveatsCard: some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("HOW FAR TO TRUST THIS")
                ForEach(Self.caveats, id: \.self) { line in
                    Text(line).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func countCard(title: LocalizedStringKey, rows: [(String, Int)]) -> some View {
        NoopCard {
            VStack(alignment: .leading, spacing: 8) {
                sectionLabel(title)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.0).font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Text("\(row.1) days").font(StrandFont.captionNumber)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sectionLabel(_ key: LocalizedStringKey) -> some View {
        Text(key).font(StrandFont.overline)
            .tracking(StrandFont.overlineTracking)
            .foregroundStyle(StrandPalette.textTertiary)
    }

    // MARK: Words

    static let ruleOrder: [VerdictRule] = [
        .lowCorroboratedEasy, .lowSoft, .veryShortSleep, .autonomicTrend, .shortSleepCap, .loadSharpRise,
        .glucosePrecaution, .respiratoryThermal, .headsUp, .headsUpCappedAtNormal,
    ]

    static func ruleName(_ rule: VerdictRule) -> String {
        switch rule {
        case .lowCorroboratedEasy: return String(localized: "Low Charge, backed by other signals")
        case .lowSoft: return String(localized: "Low Charge, other signals in range")
        case .veryShortSleep: return String(localized: "Sleep under 5 h")
        case .autonomicTrend: return String(localized: "HRV trending low")
        case .shortSleepCap: return String(localized: "Sleep under 6 h")
        case .loadSharpRise: return String(localized: "Training load rising fast")
        case .glucosePrecaution: return String(localized: "A low in the last 24 h")
        case .respiratoryThermal: return String(localized: "Breathing or temperature off")
        case .headsUp: return String(localized: "Heads-up from your signals")
        case .headsUpCappedAtNormal: return String(localized: "Heads-up, capped at a normal session by a high Charge")
        }
    }

    static let confounderOrder = ["nocturnal_hypo", "night_high_with_cause", "hard_or_late_session", "alcohol"]

    static func confounderName(_ key: String) -> String {
        switch key {
        case "nocturnal_hypo": return String(localized: "A low overnight")
        case "night_high_with_cause": return String(localized: "A high overnight with a logged cause")
        case "hard_or_late_session": return String(localized: "A hard or late session")
        case "alcohol": return String(localized: "Alcohol")
        default: return key
        }
    }

    static func familyList(_ families: [SignalFamily]) -> String {
        let names = families.map { f -> String in
            switch f {
            case .autonomic: return String(localized: "Heart")
            case .respiratory: return String(localized: "Breathing")
            case .thermal: return String(localized: "Skin temperature")
            }
        }
        let list = ListFormatter()
        list.locale = AppLanguage.activeLocale
        return list.string(from: names) ?? names.joined(separator: ", ")
    }

    static var caveats: [String] {
        [
            String(localized: "The thresholds come from published research and from simulation. They have not been tuned on your own history; this replay is how you can check them."),
            String(localized: "In a simulated moderate illness, about three in four were flagged by the second day. That is a simulated profile, not a measured rate, and a mild illness is often missed."),
            String(localized: "Glucose is counted for the last two weeks only, so older days are judged without it."),
            String(localized: "If the heads-up appears more than about once a month on days you feel well, the rules should be tightened."),
            String(localized: "NOOP is not a medical device. It never gives insulin or carbohydrate doses and does not diagnose anything."),
        ]
    }
}

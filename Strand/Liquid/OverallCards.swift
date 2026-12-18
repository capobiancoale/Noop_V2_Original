import SwiftUI
import StrandDesign
import NoopPersonal

// The Liquid Today's "Overall" and "Your day" cards. Both render the ONE resolved `DayPlan` (DayPlanStore);
// neither re-derives a level, so they cannot disagree with the pill above them, the classic Today, the
// Coupled pill or the alert banner.

/// "How am I today": the verdict word, the rule that decided it, why not Push, and a status chip per domain.
struct OverallDayCard: View {
    let plan: DayPlan?
    /// The baseline-calibration progress line (and its reason) Today already resolves, shown above the verdict.
    var calibrationDetail: String?
    var calibrationReason: String?
    /// "No cardio load yet" note on a calm day.
    var effortNote: String?

    @AppStorage(CardAppearancePrefs.opacityKey) private var cardOpacityPercent = CardAppearancePrefs.defaultPercent
    @State private var selected: DayPlanCopy.Domain?

    private var cardOpacity: Double { max(0, min(1, Double(cardOpacityPercent) / 100)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("OVERALL").font(StrandFont.overline).tracking(1.6)
                .foregroundStyle(StrandPalette.textSecondary)
            if let detail = calibrationDetail {
                Text(detail).font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let why = calibrationReason {
                    Text(why).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let plan, let verdict = plan.shown, verdict.level != .noRead {
                verdictBlock(plan: plan, verdict: verdict)
            } else {
                Text("No read yet").font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                Text("Your overall read appears once last night's sleep has been scored.")
                    .font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = effortNote {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.effortColor)
                        .accessibilityHidden(true)
                    Text(note)
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopPanelSurface(cornerRadius: 22, surfaceOpacity: cardOpacity))
    }

    @ViewBuilder
    private func verdictBlock(plan: DayPlan, verdict: DayVerdict) -> some View {
        let held = verdict.headsUp.held
        let tint = DayPlanCopy.levelTint(verdict.level, headsUpHeld: held)
        if plan.shownIsCarried {
            Text("Showing yesterday's read (\(DayPlanCopy.shortDate(key: verdict.day)))")
                .font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
        }
        HStack(spacing: 8) {
            Circle().fill(tint).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(DayPlanCopy.word(for: plan) ?? "")
                .font(StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
        }
        Text(DayPlanCopy.reason(verdict))
            .font(StrandFont.body).foregroundStyle(StrandPalette.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
        if held, verdict.reasons.last != .headsUp, verdict.reasons.last != .headsUpCappedAtNormal {
            Text(DayPlanCopy.headsUp)
                .font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let why = DayPlanCopy.whyNotPush(verdict) {
            Text(why).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let overall = plan.overall {
            chips(overall)
            if let d = selected, let line = DayPlanCopy.detail(d, d.reading(in: overall)) {
                Text(line).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        ForEach(DayPlanCopy.notes(verdict), id: \.self) { note in
            Text(note).font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chips(_ overall: OverallStatus) -> some View {
        let shown = DayPlanCopy.Domain.allCases.filter { $0.reading(in: overall).status != nil }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8, alignment: .leading)],
                         alignment: .leading, spacing: 8) {
            ForEach(shown, id: \.self) { d in
                if let status = d.reading(in: overall).status {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { selected = (selected == d) ? nil : d }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: DayPlanCopy.statusSymbol(status))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DayPlanCopy.statusTint(status))
                                .accessibilityHidden(true)
                            Text(d.title).font(StrandFont.caption.weight(.semibold))
                                .foregroundStyle(StrandPalette.textPrimary)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Text(DayPlanCopy.statusWord(status)).font(StrandFont.caption)
                                .foregroundStyle(StrandPalette.textSecondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Capsule().strokeBorder(StrandPalette.hairline, lineWidth: 1))
                    }
                    .buttonStyle(LiquidPressStyle())
                    .accessibilityLabel("\(d.title), \(DayPlanCopy.statusWord(status))")
                }
            }
        }
    }
}

/// "How to run my day": at most four items (training, sleep tonight, glucose, nutrition), each with the
/// words the spec allows: descriptive glucose in the past tense, ranges rather than doses.
struct YourDayCard: View {
    let plan: DayPlan?

    @AppStorage(CardAppearancePrefs.opacityKey) private var cardOpacityPercent = CardAppearancePrefs.defaultPercent
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = ""

    private var cardOpacity: Double { max(0, min(1, Double(cardOpacityPercent) / 100)) }

    private struct Item: Identifiable {
        let id: Int
        let symbol: String
        let lines: [String]
    }

    private var items: [Item] {
        guard let plan, let g = plan.guidance, let v = plan.shown, v.level != .noRead else { return [] }
        var out: [Item] = []
        if let band = g.training.band {
            out.append(Item(id: 0, symbol: "figure.run", lines: [DayPlanCopy.effortBandLine(band, scaleRaw: effortScaleRaw)]))
        }
        if let s = g.sleep {
            var lines = [DayPlanCopy.sleepLine(s)]
            if let m = plan.windDownReminderMinute { lines.append(DayPlanCopy.reminderLine(minuteOfDay: m)) }
            out.append(Item(id: 1, symbol: "bed.double.fill", lines: lines))
        }
        if let gl = g.glucose {
            out.append(Item(id: 2, symbol: "drop.fill", lines: DayPlanCopy.glucoseLines(gl)))
        }
        if let n = g.nutrition {
            out.append(Item(id: 3, symbol: "fork.knife", lines: DayPlanCopy.nutritionLines(n)))
        }
        return out
    }

    var body: some View {
        let rows = items
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("YOUR DAY").font(StrandFont.overline).tracking(1.6)
                    .foregroundStyle(StrandPalette.textSecondary)
                ForEach(rows) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(StrandPalette.textSecondary)
                            .frame(width: 22)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(item.lines.enumerated()), id: \.offset) { idx, line in
                                Text(line)
                                    .font(idx == 0 ? StrandFont.subhead : StrandFont.caption)
                                    .foregroundStyle(idx == 0 ? StrandPalette.textPrimary : StrandPalette.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopPanelSurface(cornerRadius: 22, surfaceOpacity: cardOpacity))
        }
    }
}

import Foundation

// Input value types. The app maps its own models onto these; the package never reads a database.

/// Journal answers that act as confounders (P5). `alcohol` comes from the exact starter question, never from
/// substring matching.
public struct JournalFlags: Sendable, Equatable, Codable {
    public var alcohol: Bool
    /// The user answered "sick / ill" for this night. It always wins over every confounder (F2).
    public var sick: Bool
    /// Carbohydrates were logged within 4 h before sleep onset (a recorded cause for a night high).
    public var carbsWithin4hOfSleep: Bool
    public init(alcohol: Bool = false, sick: Bool = false, carbsWithin4hOfSleep: Bool = false) {
        self.alcohol = alcohol; self.sick = sick; self.carbsWithin4hOfSleep = carbsWithin4hOfSleep
    }
}

/// What the CGM said about the night that ended this morning and the 24 h around it (see `GlucoseAnalysis`).
public struct NightGlucoseSummary: Sendable, Equatable, Codable {
    /// The night window had >= 70 % CGM coverage. When false no statement about lows or highs is made.
    public var coverageOK: Bool
    /// Level-1 events (>= 15 min < 70, nadir >= 54) inside the night window.
    public var nightL1Events: Int
    /// Level-2 events (>= 15 min < 54) inside the night window.
    public var nightL2Events: Int
    /// Night high (app heuristic): >= 120 contiguous min > 250 starting >= 90 min after sleep onset.
    /// The producer sets it only with sufficient coverage.
    public var nightHigh: Bool
    /// A night low looks like a sensor compression artefact (note only).
    public var possibleCompression: Bool
    /// Events in the 24 h before the morning that are outside the night window.
    public var daytimeL1Events: Int
    public var daytimeL2Events: Int
    public init(coverageOK: Bool, nightL1Events: Int = 0, nightL2Events: Int = 0, nightHigh: Bool = false,
                possibleCompression: Bool = false, daytimeL1Events: Int = 0, daytimeL2Events: Int = 0) {
        self.coverageOK = coverageOK; self.nightL1Events = nightL1Events; self.nightL2Events = nightL2Events
        self.nightHigh = nightHigh; self.possibleCompression = possibleCompression
        self.daytimeL1Events = daytimeL1Events; self.daytimeL2Events = daytimeL2Events
    }
}

/// One night plus the morning's context, keyed by the calendar day it ends on (the "morning" day).
public struct NightRecord: Sendable, Equatable, Codable {
    /// `yyyy-MM-dd` of the morning.
    public var day: String
    /// Charge (recovery) 0...100, computed that morning. nil = not scored.
    public var charge: Double?
    public var hrvRmssdMs: Double?
    public var restingHr: Double?
    public var respRate: Double?
    /// Skin temperature as a DEVIATION in degC. Values with |dev| >= 5 (imported absolute values) are ignored.
    public var skinTempDevC: Double?
    public var totalSleepMin: Double?
    /// Effort of the calendar day `day` on the 0...100 log scale. Past days only: nil = missing, a worn day
    /// without a workout is a real (near-)0 day and must be passed as such.
    public var effort: Double?
    /// P7: Charge, HRV and RHR are present, sleep >= 180 min and the main sleep session has ended.
    public var complete: Bool
    public var mainSleepStart: Date?
    public var mainSleepEnd: Date?
    /// A workout ended < 3 h before this night's sleep onset (the evening before the morning `day`).
    public var lateWorkoutBeforeSleep: Bool
    public var journal: JournalFlags
    public var glucose: NightGlucoseSummary?

    public init(day: String, charge: Double? = nil, hrvRmssdMs: Double? = nil, restingHr: Double? = nil,
                respRate: Double? = nil, skinTempDevC: Double? = nil, totalSleepMin: Double? = nil,
                effort: Double? = nil, complete: Bool = true, mainSleepStart: Date? = nil,
                mainSleepEnd: Date? = nil, lateWorkoutBeforeSleep: Bool = false,
                journal: JournalFlags = JournalFlags(), glucose: NightGlucoseSummary? = nil) {
        self.day = day; self.charge = charge; self.hrvRmssdMs = hrvRmssdMs; self.restingHr = restingHr
        self.respRate = respRate; self.skinTempDevC = skinTempDevC; self.totalSleepMin = totalSleepMin
        self.effort = effort; self.complete = complete; self.mainSleepStart = mainSleepStart
        self.mainSleepEnd = mainSleepEnd; self.lateWorkoutBeforeSleep = lateWorkoutBeforeSleep
        self.journal = journal; self.glucose = glucose
    }

    /// P7 completeness from raw inputs.
    public static func isComplete(charge: Double?, hrvRmssdMs: Double?, restingHr: Double?,
                                  totalSleepMin: Double?, mainSleepEnd: Date?, now: Date) -> Bool {
        guard charge != nil, hrvRmssdMs != nil, restingHr != nil,
              let tst = totalSleepMin, tst >= 180, let end = mainSleepEnd else { return false }
        return end <= now
    }

    /// The night enters baselines only with TST >= 180 min (R15).
    var isBaselineNight: Bool { (totalSleepMin ?? 0) >= 180 }
}

public enum Sex: String, Sendable, Codable { case male, female, unspecified }

/// Optional profile for the nutrition range.
public struct PersonProfile: Sendable, Equatable, Codable {
    public var ageYears: Double?
    public var sex: Sex
    public var weightKg: Double?
    public var heightCm: Double?
    public init(ageYears: Double? = nil, sex: Sex = .unspecified, weightKg: Double? = nil, heightCm: Double? = nil) {
        self.ageYears = ageYears; self.sex = sex; self.weightKg = weightKg; self.heightCm = heightCm
    }
}

/// A night-indexed history: records sorted by day, at most one per day (the last one wins).
public struct NightHistory: Sendable {
    public let records: [NightRecord]
    private let byOrdinal: [Int: NightRecord]

    public init(_ records: [NightRecord]) {
        var map: [Int: NightRecord] = [:]
        for r in records { if let o = CivilDay.ordinal(of: r.day) { map[o] = r } }
        self.byOrdinal = map
        self.records = map.keys.sorted().compactMap { map[$0] }
    }

    public func record(onOrdinal o: Int) -> NightRecord? { byOrdinal[o] }
    public func record(on day: String) -> NightRecord? { CivilDay.ordinal(of: day).flatMap { byOrdinal[$0] } }

    /// Records with ordinals in `lo...hi`, ascending.
    func records(from lo: Int, through hi: Int) -> [NightRecord] {
        guard lo <= hi else { return [] }
        return (lo...hi).compactMap { byOrdinal[$0] }
    }

    /// The history cut at `day` (inclusive): what was known that morning.
    public func truncated(through day: String) -> NightHistory {
        guard let o = CivilDay.ordinal(of: day) else { return self }
        return NightHistory(records.filter { (CivilDay.ordinal(of: $0.day) ?? Int.max) <= o })
    }
}

#if os(iOS)
import Foundation
import HealthKit
import NoopPersonal

/// Read-only HealthKit reader behind the Overall card: CGM readings and the times of logged carbohydrate
/// entries over one window. ON-DEVICE ONLY, a plain sample read of data NOOP did not author.
///
/// Three rules the callers rely on:
/// - NOOP-authored samples are excluded (`HealthKitBridge.notNoopAuthored`), so nothing NOOP wrote can
///   come back as a "CGM reading".
/// - Two apps writing the same sensor reading (a CGM app and a closed-loop app) collapse to one reading
///   per minute, so the 5-minute grid and the event counts never see a reading twice.
/// - A query that FAILED returns nil, never an empty feed: "could not read" and "no readings" must not look
///   alike, because only the second one may be described as an empty night.
enum GlucoseReader {

    static func read(store: HKHealthStore, from: Date, to: Date) async -> GlucoseFeed? {
        guard HKHealthStore.isHealthDataAvailable() else { return nil }
        guard let glucoseType = HKQuantityType.quantityType(forIdentifier: .bloodGlucose) else { return nil }
        let mgdL = HKUnit(from: "mg/dL")
        guard let samples = await fetchSamples(store: store, type: glucoseType, from: from, to: to) else { return nil }
        var seenMinutes = Set<Int>()
        var readings: [GlucoseReading] = []
        readings.reserveCapacity(samples.count)
        for s in samples {
            let minute = Int(s.startDate.timeIntervalSince1970 / 60)
            guard seenMinutes.insert(minute).inserted else { continue }
            let v = s.quantity.doubleValue(for: mgdL)
            guard v.isFinite, v > 0 else { continue }
            readings.append(GlucoseReading(date: s.startDate, mgdl: v))
        }
        // Carbohydrate entries: TIMES only. They answer "was something eaten within 4 h of sleep" and are
        // never shown as an amount. A failed carbs read leaves the list empty, which only means a night
        // high is called "unexplained" rather than "explained", never the other way round.
        var carbTimes: [Date] = []
        if let carbType = HKQuantityType.quantityType(forIdentifier: .dietaryCarbohydrates),
           let carbs = await fetchSamples(store: store, type: carbType, from: from, to: to) {
            carbTimes = carbs.map { $0.startDate }
        }
        return GlucoseFeed(readings: readings, carbTimes: carbTimes)
    }

    /// Samples of `type` over the window, oldest first, excluding NOOP-authored ones. nil on a failed query.
    private static func fetchSamples(store: HKHealthStore, type: HKQuantityType,
                                     from: Date, to: Date) async -> [HKQuantitySample]? {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: from, end: to, options: .strictStartDate),
            HealthKitBridge.notNoopAuthored,
        ])
        return await withCheckedContinuation { (cont: CheckedContinuation<[HKQuantitySample]?, Never>) in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)
            let q = HKSampleQuery(sampleType: type, predicate: predicate,
                                  limit: HKObjectQueryNoLimit, sortDescriptors: [sort]) { _, results, error in
                // The cast is part of the failure test: an unexpected sample type must not read as "empty".
                guard error == nil, let results = results as? [HKQuantitySample] else {
                    cont.resume(returning: nil); return
                }
                cont.resume(returning: results)
            }
            store.execute(q)
        }
    }
}

extension HealthKitBridge {
    /// CGM readings and carbohydrate-entry times over `[from, to)`, or nil when Health is not authorized or
    /// the read failed. Foreground, on demand; there is no observer behind it.
    func glucoseFeed(from: Date, to: Date) async -> GlucoseFeed? {
        guard auth == .authorized else { return nil }
        return await GlucoseReader.read(store: healthStore, from: from, to: to)
    }
}
#endif

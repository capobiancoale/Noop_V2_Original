import Foundation

/// The latest CGM reading and the way it is heading, as CGM apps show it (ported from NOOP's GlucoseNow):
/// the least-squares rate over the last 15 minutes in the usual steps of 1, 2 and 3 mg/dL per minute.
/// Informational only; nothing here suggests carbohydrates or insulin.
public struct GlucoseNow: Equatable, Sendable {

    public enum Trend: Int, Equatable, Sendable, CaseIterable {
        case fallingFast = -3, falling = -2, fallingSlowly = -1, steady = 0, risingSlowly = 1, rising = 2, risingFast = 3
    }

    public let ts: Double
    public let mgdl: Double
    /// mg/dL per minute over the last `trendMinutes`; nil when the readings there are too few or too close.
    public let ratePerMinute: Double?

    public init(ts: Double, mgdl: Double, ratePerMinute: Double?) {
        self.ts = ts; self.mgdl = mgdl; self.ratePerMinute = ratePerMinute
    }

    public static let trendMinutes = 15.0
    public static let minTrendReadings = 3
    public static let minTrendSpanMinutes = 8.0
    /// A reading older than this is not "now": no arrow.
    public static let staleMinutes = 15.0

    public var trend: Trend? { ratePerMinute.map(Self.trend(ratePerMinute:)) }

    public func isStale(now: Double) -> Bool { now - ts > Self.staleMinutes * 60 }

    public static func latest(_ readings: [GlucoseReading]) -> GlucoseNow? {
        guard let last = readings.max(by: { $0.ts < $1.ts }) else { return nil }
        let from = last.ts - trendMinutes * 60
        let recent = readings.filter { $0.ts >= from && $0.ts <= last.ts }
        return GlucoseNow(ts: last.ts, mgdl: last.mgdl, ratePerMinute: rate(recent))
    }

    /// Least-squares slope in mg/dL per minute; the same reading written twice (CGM app and Loop) counts once.
    static func rate(_ readings: [GlucoseReading]) -> Double? {
        var seen = Set<Double>()
        let points = readings.sorted { $0.ts < $1.ts }.filter { seen.insert($0.ts).inserted }
        guard points.count >= minTrendReadings, let first = points.first, let last = points.last,
              last.ts - first.ts >= minTrendSpanMinutes * 60 else { return nil }
        let xs = points.map { ($0.ts - first.ts) / 60 }
        let ys = points.map(\.mgdl)
        let mx = xs.reduce(0, +) / Double(xs.count)
        let my = ys.reduce(0, +) / Double(ys.count)
        var sxx = 0.0, sxy = 0.0
        for (x, y) in zip(xs, ys) { sxx += (x - mx) * (x - mx); sxy += (x - mx) * (y - my) }
        return sxx > 0 ? sxy / sxx : nil
    }

    /// Steady within +-1 mg/dL per minute, then slowly up to 2, plainly up to 3, fast beyond.
    public static func trend(ratePerMinute r: Double) -> Trend {
        let size = abs(r), up = r > 0
        if size <= 1 { return .steady }
        if size <= 2 { return up ? .risingSlowly : .fallingSlowly }
        if size <= 3 { return up ? .rising : .falling }
        return up ? .risingFast : .fallingFast
    }
}

import Foundation

enum Stats {
    static func median(_ v: [Double]) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted(); let n = s.count
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }
    static func mean(_ v: [Double]) -> Double? {
        v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }
    /// Sample SD (n - 1); nil below 2 values.
    static func sampleSD(_ v: [Double]) -> Double? {
        guard v.count >= 2, let m = mean(v) else { return nil }
        return (v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count - 1)).squareRoot()
    }
    /// Percentile with linear interpolation between order statistics (numpy's default).
    static func percentile(_ v: [Double], _ p: Double) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted()
        let pos = Double(s.count - 1) * p / 100
        let lo = Int(pos.rounded(.down)), hi = min(lo + 1, s.count - 1)
        let frac = pos - Double(lo)
        return s[lo] + (s[hi] - s[lo]) * frac
    }
}

/// Median / scaled-MAD baseline (§1): centre = median, scale = 1.4826 x MAD, sigma = max(scale, floor).
public struct RobustBaseline: Sendable, Equatable {
    public let center: Double
    /// 1.4826 x MAD (unfloored).
    public let scale: Double
    public let n: Int
    public let floor: Double
    /// max(scale, floor).
    public var sigma: Double { Swift.max(scale, floor) }

    /// nil with no values.
    public static func make(_ values: [Double], floor: Double) -> RobustBaseline? {
        guard let c = Stats.median(values), let mad = Stats.median(values.map { abs($0 - c) }) else { return nil }
        return RobustBaseline(center: c, scale: 1.4826 * mad, n: values.count, floor: floor)
    }
}

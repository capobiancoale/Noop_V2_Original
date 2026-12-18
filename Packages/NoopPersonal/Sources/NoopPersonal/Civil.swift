import Foundation

/// Calendar-day arithmetic on `yyyy-MM-dd` keys without `Calendar` or a time zone (so it is identical on
/// Linux and Apple platforms). Ordinals count days since 1970-01-01.
public enum CivilDay {

    /// Days since 1970-01-01 for a `yyyy-MM-dd` key; nil when the key is malformed.
    public static func ordinal(of key: String) -> Int? {
        let p = key.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, p[0].count == 4, p[1].count == 2, p[2].count == 2,
              let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        // Howard Hinnant's days_from_civil.
        let yy = m <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    /// The `yyyy-MM-dd` key of an ordinal.
    public static func key(ofOrdinal n: Int) -> String {
        let z = n + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        let y = yoe + era * 400 + (m <= 2 ? 1 : 0)
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// The key `days` after (negative: before) `key`.
    public static func shifted(_ key: String, by days: Int) -> String? {
        ordinal(of: key).map { self.key(ofOrdinal: $0 + days) }
    }
}

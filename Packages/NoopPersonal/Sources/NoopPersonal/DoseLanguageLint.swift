import Foundation

/// Guard for the "no insulin or carbohydrate doses" boundary (R13, SPEC v2 §8): finds text that reads like a
/// dose. App tests run it over the whole string catalog. General sports-nutrition ranges per kilogram
/// ("5 to 7 g/kg") are allowed; a bare number next to a dose word is not.
public enum DoseLanguageLint {

    /// A number, or a format placeholder standing for one (%d, %lld, %@, %1$d, %.1f, {0}).
    private static let num = #"(?:\d+(?:[.,]\d+)?|%\d*\$?(?:\.\d+)?(?:l{0,2}[dfi@])|\{\d*\})"#
    private static let unitWords = #"(?:units?|unit\u00E0|unita|Einheiten?|unidades?|unit\u00E9s?|IU|U)"#
    private static let carbWords = #"(?:g|grams?|grammi|gramm|gramos|gramas|grammes)\s+(?:of\s+|di\s+|von\s+|de\s+|d')?(?:carbs?|carbohydrates?|carboidrati|Kohlenhydrate|carbohidratos|hidratos|glucides)"#
    private static let doseWords = #"(?:bolus|basal(?:e)?|basale)"#

    /// (key, pattern, case-insensitive)
    static let patterns: [(String, String, Bool)] = [
        // 5 U / 5 units / 5u / 5 unita (the bare "U" is case-sensitive).
        ("number_unit_upper", "(?<![A-Za-z])" + num + #"\s?U(?![A-Za-z])"#, false),
        ("number_unit_word", "(?<![A-Za-z])" + num + #"\s?"# + unitWords + #"(?![A-Za-z])"#, true),
        ("unit_word_number", #"(?<![A-Za-z])(?:units?|unit\u00E0|IU)\s?:?\s?"# + num, true),
        ("number_carb_grams", "(?<![A-Za-z])" + num + #"\s?"# + carbWords, true),
        ("carb_grams_number", #"(?:carbs?|carbohydrates?|carboidrati)\s?:?\s?"# + num + #"\s?(?:g|grams?|grammi)\b"#, true),
        ("number_dose_word", "(?<![A-Za-z])" + num + #"\s?"# + doseWords + #"(?![A-Za-z])"#, true),
        ("dose_word_number", #"(?<![A-Za-z])"# + doseWords + #"\s?:?\s?"# + num, true),
        ("bolus_word", #"(?<![A-Za-z])bolus(?![A-Za-z])"#, true),
        ("basal_rate", #"(?<![A-Za-z])(?:basal\s+rate|tasso\s+basale|basal\s+dose|dose\s+basale)(?![A-Za-z])"#, true),
    ]

    /// Keys of the patterns that match `text` (empty = clean).
    public static func violations(in text: String) -> [String] {
        var out: [String] = []
        let range = NSRange(text.startIndex..., in: text)
        for (key, pat, ci) in patterns {
            guard let re = try? NSRegularExpression(pattern: pat, options: ci ? [.caseInsensitive] : []) else { continue }
            if re.firstMatch(in: text, options: [], range: range) != nil { out.append(key) }
        }
        return out
    }

    public static func isClean(_ text: String) -> Bool { violations(in: text).isEmpty }
}

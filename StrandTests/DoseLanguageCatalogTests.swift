import XCTest
import NoopPersonal

/// SPEC v2 section 12: nothing the app says may read as an insulin or carbohydrate dose. The package lints
/// every string it produces; this runs the same lint over every English and Italian value in the app's
/// String Catalog, so a new line of copy cannot slip a dose past review.
final class DoseLanguageCatalogTests: XCTestCase {

    private func catalogURL() -> URL {
        // StrandTests/<this file> -> repository root -> Strand/Resources/Localizable.xcstrings
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Strand/Resources/Localizable.xcstrings")
    }

    func testNoEnglishOrItalianCatalogValueReadsAsADose() throws {
        let data = try Data(contentsOf: catalogURL())
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(root["strings"] as? [String: Any])
        var checked = 0
        var offenders: [String] = []
        for (key, entry) in strings {
            guard let loc = (entry as? [String: Any])?["localizations"] as? [String: Any] else { continue }
            for lang in ["en", "it"] {
                guard let unit = (loc[lang] as? [String: Any])?["stringUnit"] as? [String: Any],
                      let value = unit["value"] as? String else { continue }
                checked += 1
                // Format placeholders stand in as numbers, the way they read on screen.
                let shown = value
                    .replacingOccurrences(of: "%lld", with: "5")
                    .replacingOccurrences(of: "%@", with: "5")
                    .replacingOccurrences(of: "%%", with: "%")
                if !DoseLanguageLint.isClean(shown) { offenders.append("\(lang): \(key)") }
            }
        }
        XCTAssertGreaterThan(checked, 1000, "the catalog was not read")
        XCTAssertEqual(offenders, [], "dose-like wording in the String Catalog")
    }
}

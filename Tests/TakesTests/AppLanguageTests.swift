import XCTest
@testable import Takes

final class AppLanguageTests: XCTestCase {
    private let suite = "AppLanguageTests"
    private let available = ["en", "de", "he", "pt-BR", "pt-PT", "zh-Hans"]
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private var chosen: String? { AppLanguage.chosen(defaults, domain: suite, available: available) }

    func testFollowsMacUntilOneIsPicked() {
        XCTAssertNil(chosen)
        AppLanguage.choose("he", in: defaults)
        XCTAssertEqual(chosen, "he")
        XCTAssertEqual(defaults.persistentDomain(forName: suite)?["AppleLanguages"] as? [String], ["he"])
        AppLanguage.choose(nil, in: defaults)
        XCTAssertNil(chosen)
        XCTAssertNil(defaults.persistentDomain(forName: suite)?["AppleLanguages"])
    }

    /// System Settings may save a language with its region; it still names one of Takes's translations.
    func testReadsWhatSystemSettingsWrites() {
        defaults.set(["de-DE"], forKey: "AppleLanguages")
        XCTAssertEqual(chosen, "de")
        defaults.set(["pt-BR"], forKey: "AppleLanguages")
        XCTAssertEqual(chosen, "pt-BR")
        defaults.set(["zh-Hans-CN"], forKey: "AppleLanguages")
        XCTAssertEqual(chosen, "zh-Hans")
    }

    func testNames() {
        XCTAssertTrue(AppLanguage.name("he").hasPrefix("עברית"))
        XCTAssertTrue(AppLanguage.name("de").hasPrefix("Deutsch"))
    }

    func testOffersEveryTranslationButBase() {
        XCTAssertFalse(AppLanguage.available().contains("Base"))
    }
}

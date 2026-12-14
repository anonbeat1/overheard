import XCTest
@testable import Overheard

final class TranscriptionTests: XCTestCase {
    private let keys = [
        "local.model",
        "transcript.verbatim",
        "localModelsReady.v2.2b",
        "localModelsReady.v2.nano",
    ]
    private var saved: [String: Any] = [:]

    override func setUp() {
        let d = UserDefaults.standard
        saved = Dictionary(uniqueKeysWithValues: keys.compactMap { k in d.object(forKey: k).map { (k, $0) } })
        keys.forEach(d.removeObject(forKey:))
    }

    override func tearDown() {
        let d = UserDefaults.standard
        keys.forEach(d.removeObject(forKey:))
        for (k, v) in saved { d.set(v, forKey: k) }
    }

    func testLocalModelPreferenceDefaultsTo2BAndAcceptsNano() {
        XCTAssertEqual(Prefs.localModel, "2b")
        UserDefaults.standard.set("nano", forKey: "local.model")
        XCTAssertEqual(Prefs.localModel, "nano")
        UserDefaults.standard.set("unknown", forKey: "local.model")
        XCTAssertEqual(Prefs.localModel, "2b")
    }

    func testVerbatimPreferenceDefaultsToCleanMode() {
        XCTAssertFalse(Prefs.verbatim)
        UserDefaults.standard.set(true, forKey: "transcript.verbatim")
        XCTAssertTrue(Prefs.verbatim)
    }

    @MainActor
    func testLocalModelsTracksReadinessPerCohereV2Variant() {
        XCTAssertFalse(LocalModels.isReady("2b"))
        XCTAssertFalse(LocalModels.isReady("nano"))
        UserDefaults.standard.set(true, forKey: LocalModels.readyKey("nano"))
        XCTAssertFalse(LocalModels.isReady("2b"))
        XCTAssertTrue(LocalModels.isReady("nano"))
    }
}

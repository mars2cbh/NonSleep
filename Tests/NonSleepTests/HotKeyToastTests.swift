import XCTest
@testable import NonSleep

final class HotKeyToastTests: XCTestCase {
    @MainActor
    func testPlacementStaysInVisibleScreenIncludingDisplaysLeftOrBelowPrimary() {
        for screen in [NSRect(x: 0, y: 70, width: 1440, height: 800),
                       NSRect(x: -1920, y: -1080, width: 1920, height: 1050),
                       NSRect(x: 100, y: 100, width: 300, height: 120)] {
            let toast = HotKeyToastController.frame(in: screen)
            XCTAssertTrue(screen.contains(toast))
            XCTAssertEqual(toast.midX, screen.midX)
            XCTAssertGreaterThan(toast.minY, screen.minY)
        }
    }

    @MainActor
    func testNoSuccessResultWhenLidStateIsUnknownOrFocusSetupHasNotBeenCompleted() async {
        let suite = "NonSleep-toast-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults)
        let lidSucceeded = await model.setLid(true)
        XCTAssertFalse(lidSucceeded, "A skipped action cannot produce a success toast")
        let focusSucceeded = await model.setFocus(true)
        XCTAssertFalse(focusSucceeded, "Opening setup cannot produce a success toast")
        XCTAssertNil(model.focusRequest)
    }
}

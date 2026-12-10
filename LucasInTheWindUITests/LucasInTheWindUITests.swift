//
//  LucasInTheWindUITests.swift
//  LucasInTheWindUITests
//
//  Created by Maxime LECLERCQ on 12/9/26.
//

import XCTest

final class LucasInTheWindUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// M0 exit test: launched in Fixture mode, the app finds
    /// `Fixtures.bundle/terrain/12/720/1356.png` in `Bundle.main`.
    @MainActor
    func testFixtureModeLaunchFindsFixturesBundle() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UseFixtures", "YES"]
        app.launch()

        let mode = app.staticTexts["dataMode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 10))
        XCTAssertEqual(mode.value as? String, "fixtures")

        let status = app.descendants(matching: .any)["fixturesStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertEqual(status.value as? String, "ok")
    }

    /// M3 exit test 2: the overlay changes with the hour and the model, and disappears past the
    /// model horizon. Reads the map's accessibility value `overlay:<model>:<hourISO>:<hash>`.
    @MainActor
    func testOverlayFollowsHourAndModel() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UseFixtures", "YES"]
        app.launch()

        let map = app.descendants(matching: .any)["map"]
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        let first = try waitForOverlay(on: map, prefix: "overlay:hrdps:2026-12-10T05:00:00Z:")

        // Scrub +6 h.
        let next = app.buttons["nextHour"]
        for _ in 0..<6 { next.tap() }
        let plusSix = try waitForOverlay(on: map, prefix: "overlay:hrdps:2026-12-10T11:00:00Z:")
        XCTAssertNotEqual(hash(first), hash(plusSix), "the overlay must change after scrubbing 6 h")

        // Switch to ECMWF at the same hour.
        app.buttons["ECMWF"].tap()
        let ecmwf = try waitForOverlay(on: map, prefix: "overlay:ecmwf:2026-12-10T11:00:00Z:")
        XCTAssertNotEqual(hash(plusSix), hash(ecmwf), "the overlay must change with the model")

        // HRDPS at hour 47 is past its horizon: no overlay and a visible "No data" label.
        app.buttons["HRDPS"].tap()
        _ = try waitForOverlay(on: map, prefix: "overlay:hrdps:2026-12-10T11:00:00Z:")
        app.sliders["hourSlider"].adjust(toNormalizedSliderPosition: 1.0)
        let none = NSPredicate(format: "value == %@", "overlay:none")
        wait(for: [XCTNSPredicateExpectation(predicate: none, object: map)], timeout: 15)
        XCTAssertTrue(app.staticTexts["noDataLabel"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["scrubberTime"].label.isEmpty, false)
    }

    /// Waits until the map reports an overlay whose value starts with `prefix`, and returns that value.
    @MainActor
    private func waitForOverlay(on map: XCUIElement, prefix: String, timeout: TimeInterval = 30) throws -> String {
        let predicate = NSPredicate(format: "value BEGINSWITH %@", prefix)
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: map)], timeout: timeout)
        let value = map.value as? String ?? "nil"
        XCTAssertEqual(result, .completed, "expected \(prefix)…, map says \(value)")
        return value
    }

    private func hash(_ value: String) -> String {
        String(value.split(separator: ":").last ?? "")
    }

    /// M4 exit test: tap the map → the point sheet opens → the 3 charts exist with audio-graph descriptors.
    @MainActor
    func testTapOpensPointSheetWithChartsAndAudioGraphs() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UseFixtures", "YES"]
        app.launch()

        let map = app.descendants(matching: .any)["map"]
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        _ = try waitForOverlay(on: map, prefix: "overlay:hrdps:")
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()

        XCTAssertTrue(app.descendants(matching: .any)["pointTitle"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["pointMethod"].waitForExistence(timeout: 30))
        XCTAssertEqual(app.staticTexts["pointMethod"].label, "Same model cells as the map")

        // Expand to the large detent so every chart is on screen.
        app.descendants(matching: .any)["pointTitle"].swipeUp()
        for id in ["chart.speed", "chart.upslope", "chart.direction"] {
            let chart = app.descendants(matching: .any)[id]
            XCTAssertTrue(chart.waitForExistence(timeout: 10), "\(id) is missing")
            let value = chart.value as? String ?? ""
            XCTAssertTrue(value.hasPrefix("audiograph:4 series"), "\(id) has no audio-graph descriptor: \(value)")
        }
        XCTAssertTrue(app.descendants(matching: .any)["agreementRow"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["kiteWindows"].exists)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Point sheet"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.scrollViews["pointSheet"].swipeUp()
        let scrolled = XCTAttachment(screenshot: app.screenshot())
        scrolled.name = "Point sheet, scrolled to direction and windows"
        scrolled.lifetime = .keepAlways
        add(scrolled)
    }
}

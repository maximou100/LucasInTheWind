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
}

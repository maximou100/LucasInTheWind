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
        app.launchArguments = ["-UseFixtures", "YES", "-SkipOnboarding", "YES"]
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
        app.launchArguments = ["-UseFixtures", "YES", "-SkipOnboarding", "YES"]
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
        app.launchArguments = ["-UseFixtures", "YES", "-SkipOnboarding", "YES"]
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

    /// M5 exit test: a favourite set in the Spots list is still there after the app is relaunched.
    @MainActor
    func testFavouritesPersistAcrossRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UseFixtures", "YES", "-SkipOnboarding", "YES", "-ResetLocalData", "YES"]
        app.launch()

        let spot = try openSpotsAndFind("Bow Lake", id: "spot.bow-lake-and-bow-glacier-flats", in: app)
        XCTAssertNotEqual(spot.value as? String, "favourite")
        spot.swipeRight()
        app.buttons["Favourite"].firstMatch.tap()
        XCTAssertEqual(spot.value as? String, "favourite")
        attachScreenshot(of: app, named: "Spots list after favouriting")

        app.terminate()
        app.launchArguments = ["-UseFixtures", "YES", "-SkipOnboarding", "YES"]
        app.launch()
        let relaunched = try openSpotsAndFind("Bow Lake", id: "spot.bow-lake-and-bow-glacier-flats", in: app)
        XCTAssertEqual(relaunched.value as? String, "favourite", "the favourite did not survive a relaunch")
    }

    @MainActor
    private func openSpotsAndFind(_ query: String, id: String, in app: XCUIApplication) throws -> XCUIElement {
        let button = app.buttons["spotsButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(query)
        let row = app.buttons[id]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "\(id) not found")
        return row
    }

    /// Regions screen: the active region, its size and the storage footer (downloads are Live-only).
    @MainActor
    func testRegionsScreenShowsRegionsAndStorage() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UseFixtures", "YES", "-SkipOnboarding", "YES", "-ResetLocalData", "YES"]
        app.launch()
        let map = app.descendants(matching: .any)["map"]
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        _ = try waitForOverlay(on: map, prefix: "overlay:hrdps:")
        attachScreenshot(of: app, named: "Map with spot markers and wind arrows")

        app.buttons["regionsButton"].tap()
        let bow = app.buttons["region.bow-summit"]
        XCTAssertTrue(bow.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["storageFooter"].exists)
        attachScreenshot(of: app, named: "Regions")

        // Every row lists its offline size; the editor renames the region.
        let size = app.staticTexts["regionSize.bow-summit"]
        XCTAssertTrue(size.label.contains("MB") || size.label.contains("GB"), size.label)
        app.buttons["editRegion.bow-summit"].tap()
        let name = app.textFields["regionName"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["deleteRegion"].isEnabled, "the only region can't be deleted")
        attachScreenshot(of: app, named: "Edit region")
        name.tap()
        name.clearAndType("Bow Pass")
        app.buttons["saveRegion"].tap()
        XCTAssertTrue(app.buttons["region.bow-summit"].staticTexts["Bow Pass"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func attachScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// M7 exit test: with a fake generator, the briefing shows the generated text when it validates
    /// and the template when it doesn't; the disclaimer is always visible.
    @MainActor
    func testBriefingShowsValidTextOrTheTemplate() throws {
        for (mode, expectedSource, labelPrefix) in [("valid", "onDevice", "Written on-device from"),
                                                    ("invalid", "template", "Summary from the forecast data")] {
            let app = XCUIApplication()
            app.launchArguments = ["-UseFixtures", "YES", "-SkipOnboarding", "YES", "-FakeBriefing", mode]
            app.launch()
            let map = app.descendants(matching: .any)["map"]
            XCTAssertTrue(map.waitForExistence(timeout: 10))
            _ = try waitForOverlay(on: map, prefix: "overlay:hrdps:")
            map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()

            let button = app.buttons["briefingButton"]
            XCTAssertTrue(button.waitForExistence(timeout: 15))
            let enabled = NSPredicate(format: "isEnabled == true")
            wait(for: [XCTNSPredicateExpectation(predicate: enabled, object: button)], timeout: 30)
            button.tap()

            let text = app.staticTexts["briefingText"]
            let done = NSPredicate(format: "value == %@", expectedSource)
            wait(for: [XCTNSPredicateExpectation(predicate: done, object: text)], timeout: 15)
            XCTAssertTrue(app.staticTexts["briefingLabel"].label.hasPrefix(labelPrefix), "\(mode): \(app.staticTexts["briefingLabel"].label)")
            XCTAssertTrue(app.staticTexts["briefingDisclaimer"].exists)
            if mode == "invalid" {
                XCTAssertFalse(text.label.contains("99"), "an unvalidated number reached the screen")
                XCTAssertFalse(text.label.lowercased().contains("safe"))
            }
            attachScreenshot(of: app, named: "Briefing (\(mode) generator)")
            app.terminate()
        }
    }

    /// M7: the natural-language request becomes editable chips and a ranked list of spots.
    @MainActor
    func testAskTurnsARequestIntoChipsAndMatches() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UseFixtures", "YES", "-SkipOnboarding", "YES", "-ResetLocalData", "YES"]
        app.launch()
        let button = app.buttons["spotsButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()

        let field = app.textFields["askField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("SW wind tomorrow near Bow Lake\n")

        XCTAssertTrue(app.descendants(matching: .any)["filterChips"].waitForExistence(timeout: 30))
        let firstMatch = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'match.'")).firstMatch
        XCTAssertTrue(firstMatch.waitForExistence(timeout: 60), "no ranked spots")
        attachScreenshot(of: app, named: "Ask: chips and matches")
    }

    /// M8: the welcome screen and disclaimer appear on first launch only, until acknowledged.
    @MainActor
    func testOnboardingShownOnceAndAcknowledged() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UseFixtures", "YES", "-ResetLocalData", "YES"]
        app.launch()
        let disclaimer = app.staticTexts["onboardingDisclaimer"]
        XCTAssertTrue(disclaimer.waitForExistence(timeout: 10))
        XCTAssertTrue(disclaimer.label.hasPrefix("Lucas in the Wind shows modelled wind. It is not an avalanche forecast"))
        attachScreenshot(of: app, named: "Onboarding")
        app.buttons["acknowledgeButton"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["map"].waitForExistence(timeout: 10))

        app.terminate()
        app.launchArguments = ["-UseFixtures", "YES"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["map"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["onboardingDisclaimer"].exists, "the welcome screen came back after acknowledging")
    }

    /// M8 exit test: accessibility audits pass on the Map, the point Sheet and Settings.
    @MainActor
    func testAccessibilityAuditsOnMapSheetAndSettings() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UseFixtures", "YES", "-SkipOnboarding", "YES"]
        app.launch()
        let map = app.descendants(matching: .any)["map"]
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        _ = try waitForOverlay(on: map, prefix: "overlay:hrdps:")
        var issues = try auditIssues(app, screen: "Map")

        map.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()
        XCTAssertTrue(app.staticTexts["pointMethod"].waitForExistence(timeout: 30))
        // Expand to the large detent with the grabber, as a user would, so nothing is cut off by the detent.
        let grabber = app.buttons["Sheet Grabber"]
        if grabber.waitForExistence(timeout: 5), (grabber.value as? String) != "Expanded" { grabber.tap() }
        attachScreenshot(of: app, named: "Sheet (audited)")
        issues += try auditIssues(app, screen: "Sheet")
        // Settings in a fresh launch: SwiftUI won't present it over the point sheet.
        app.terminate()
        app.launch()
        let settings = app.buttons["settingsButton"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        attachScreenshot(of: app, named: "Settings")
        issues += try auditIssues(app, screen: "Settings")

        for issue in issues { print("AUDIT ISSUE \(issue)") }
        // Real issues first: with continueAfterFailure = false, an expected failure would otherwise end the
        // test before this assertion runs (it once passed while ignoring a real issue).
        let real = issues.filter { !$0.hasPrefix(Self.knownArtefactMarker) }
        XCTAssertTrue(real.isEmpty, "\(real.count) accessibility issues:\n" + real.joined(separator: "\n"))
        // Known audit artefacts are reported as expected failures (visible in every test report), never dropped.
        continueAfterFailure = true
        for issue in issues where issue.hasPrefix(Self.knownArtefactMarker) {
            XCTExpectFailure("Known accessibility-audit artefact, see `knownArtefact(_:screen:app:)`", strict: false) {
                XCTFail(issue)
            }
        }
    }

    private static let knownArtefactMarker = "KNOWN "

    /// The three audit findings investigated during M8 that are not defects in the app:
    /// 1. The system navigation-bar "Done" button: iOS caps bar-button text size by design (Large Content
    ///    Viewer instead) and draws it on system glass.
    /// 2. Any element that isn't fully on screen: the contrast check samples a partly hidden element
    ///    (the sheet's last heading cut by the screen edge).
    /// 3. "Dynamic Type partially unsupported" on Settings rows below the fold: shown to depend on scroll
    ///    position (they pass when scrolled into view), i.e. the audit pushes them off screen as text grows.
    @MainActor
    private func knownArtefact(_ issue: XCUIAccessibilityAuditIssue, screen: String, app: XCUIApplication) -> String? {
        let element = issue.element
        if element?.identifier == "settingsDone" { return "system navigation-bar button" }
        if let frame = element?.frame, !app.frame.contains(frame) { return "element not fully on screen" }
        if screen == "Settings", issue.auditType == .dynamicType,
           issue.compactDescription.contains("partially") { return "below-the-fold row in Settings" }
        return nil
    }

    /// Runs every audit type and returns every issue (element + description) instead of stopping at the first.
    @MainActor
    private func auditIssues(_ app: XCUIApplication, screen: String) throws -> [String] {
        var issues: [String] = []
        try app.performAccessibilityAudit { issue in
            let element = issue.element.map { "\($0.elementType.rawValue) id=\($0.identifier) label=\($0.label)" } ?? "no element"
            let line = "[\(screen)] \(issue.compactDescription) — \(element) — \(issue.detailedDescription)"
            if let reason = self.knownArtefact(issue, screen: screen, app: app) {
                issues.append(Self.knownArtefactMarker + "(\(reason)) " + line)
            } else {
                issues.append(line)
            }
            return true
        }
        return issues
    }

    /// Settings shows the About section (version, build, developer) and the theme choice; the map has a locate button.
    @MainActor
    func testSettingsAboutThemeAndLocateButton() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UseFixtures", "YES", "-SkipOnboarding", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["locateButton"].waitForExistence(timeout: 10))
        app.buttons["settingsButton"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["themePicker"].exists)
        let aiStatus = app.descendants(matching: .any)["aiStatus"]
        for _ in 0..<6 where !aiStatus.isHittable { app.swipeUp() }
        XCTAssertTrue(app.descendants(matching: .any)["lastBackup"].exists)
        XCTAssertTrue(app.switches["aiBriefingsToggle"].exists)
        attachScreenshot(of: app, named: "Settings: iCloud and AI")
        let developer = app.descendants(matching: .any)["aboutDeveloper"]
        for _ in 0..<6 where !developer.isHittable { app.swipeUp() }
        XCTAssertTrue(developer.exists)
        XCTAssertTrue(developer.label.contains("Max Leclercq"), developer.label)
        XCTAssertTrue(app.descendants(matching: .any)["aboutVersion"].label.contains("1.0"))
        attachScreenshot(of: app, named: "Settings: About")
        let howItWorks = app.buttons["howItWorks"]
        // Clear of the navigation bar, not just "hittable" under it.
        let barBottom = app.navigationBars["Settings"].frame.maxY
        for _ in 0..<6 where !howItWorks.isHittable || howItWorks.frame.minY < barBottom { app.swipeDown() }
        howItWorks.tap()
        XCTAssertTrue(app.navigationBars["How It Works"].waitForExistence(timeout: 5))
        attachScreenshot(of: app, named: "How it works")
    }

    /// Dark mode top bar (icons in the label colour) and the compass below the bar when the map is rotated.
    @MainActor
    func testDarkTopBarAndCompass() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UseFixtures", "YES", "-SkipOnboarding", "YES", "-ResetLocalData", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["settingsButton"].waitForExistence(timeout: 10))
        app.buttons["settingsButton"].tap()
        let picker = app.descendants(matching: .any)["themePicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        picker.buttons["Dark"].tap()
        app.buttons["settingsDone"].tap()

        let map = app.descendants(matching: .any)["map"]
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        _ = try waitForOverlay(on: map, prefix: "overlay:hrdps:")
        map.rotate(0.8, withVelocity: 1.0)
        sleep(1)
        attachScreenshot(of: app, named: "Dark top bar, rotated map with compass")
    }
}

extension XCUIElement {
    /// Replaces a text field's contents.
    func clearAndType(_ text: String) {
        let current = (value as? String) ?? ""
        typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + text)
    }
}

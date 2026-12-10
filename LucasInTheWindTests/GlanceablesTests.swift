//
//  GlanceablesTests.swift
//  LucasInTheWindTests
//
//  M6: FactSheet, widget timeline, intent texts and notification dedupe.
//

import Foundation
import Testing
@testable import LucasInTheWind

/// Bow Summit's time zone: the texts are what a rider there would read.
private let mountain = TimeZone(identifier: "America/Edmonton")!

/// A synthetic forecast: wind from the east onto an east-facing 20° slope (kites at 6 m/s, not at 14 m/s).
private func syntheticForecast(_ speeds: [ModelID: [Double?]], start: Date) -> PointForecast {
    let count = speeds.values.map(\.count).max() ?? 0
    let times = (0..<count).map { start.addingTimeInterval(Double($0) * 3600) }
    let terrain = TerrainSample(elevation: 2000, slopeDeg: 20, aspectDeg: 90, downE: 1, downN: 0)
    var series: [ModelID: ModelPointSeries] = [:]
    for (model, values) in speeds {
        series[model] = ModelPointSeries(model: model, hours: zip(times, values).map { time, speed in
            speed.map { s in
                let wind = SlopeWindMath.uv(speed: s, fromDeg: 90)
                return PointHour(time: time, wind: wind, fromDeg: 90, gust: nil,
                                 slope: SlopeWindMath.slopeWind(u: wind.u, v: wind.v, terrain: terrain))
            }
        })
    }
    return PointForecast(lat: 51.7, lon: -116.5, terrain: terrain, method: .regionIDW, times: times, series: series)
}

/// 2026-12-12 00:00 in Mountain time (a Saturday), from the time-zone data rather than an assumed offset.
private let saturdayMidnight: Date = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = mountain
    return calendar.date(from: DateComponents(year: 2026, month: 12, day: 12))!
}()

struct FactSheetTests {

    private func sheet(_ speeds: [ModelID: [Double?]]) -> FactSheet {
        let forecast = syntheticForecast(speeds, start: saturdayMidnight)
        let runs: [ModelID: Date?] = [.hrdps: saturdayMidnight.addingTimeInterval(-6 * 3600), .rdps: nil]
        return FactSheet.make(spotName: "Test Ridge", forecast: forecast,
                              day: dayInterval(offset: 0, from: saturdayMidnight, timeZone: mountain),
                              now: saturdayMidnight, fetchedAt: saturdayMidnight.addingTimeInterval(-7200),
                              runs: runs,
                              timeZone: mountain)
    }

    /// M6 exit test: a 1-hour blip is not a window.
    @Test func oneHourBlipIsNotAWindow() {
        let facts = sheet([.hrdps: [14, 6, 14, 14, 14, 14]])
        #expect(facts.windows.isEmpty)
        #expect(facts.facts.contains { $0.text == "No kite window in any model" })
    }

    /// M6 exit test: a gap of one hour splits a window.
    @Test func oneHourGapSplitsAWindow() {
        let facts = sheet([.hrdps: [6, 6, 6, 14, 6, 6]])
        #expect(facts.windows.map(\.window) == [
            KiteWindow(start: saturdayMidnight, end: saturdayMidnight.addingTimeInterval(2 * 3600)),
            KiteWindow(start: saturdayMidnight.addingTimeInterval(4 * 3600), end: saturdayMidnight.addingTimeInterval(5 * 3600)),
        ])
        // A missing hour also splits.
        #expect(sheet([.hrdps: [6, 6, nil, 6, 6, 14]]).windows.count == 2)
    }

    @Test func factsAreTaggedAndDeterministic() {
        let facts = sheet([.hrdps: [14, 6, 6, 6, 14, 14], .ecmwf: [14, 6, 6, 14, 14, 14]])
        #expect(facts.facts.map(\.id) == (1...facts.facts.count).map { "F\($0)" })
        #expect(facts.text == """
            F1: Spot Test Ridge, Sat 12 Dec
            F2: All models kite window 01:00–03:00, mean 22 km/h from E, mean upslope 6.0 m/s
            F3: HRDPS kite window 01:00–04:00, mean 22 km/h from E, mean upslope 6.0 m/s
            F4: ECMWF kite window 01:00–03:00, mean 22 km/h from E, mean upslope 6.0 m/s
            F5: Wind 22–50 km/h, mostly from E
            F6: Model agreement high
            F7: Data age 2 h
            F8: Runs HRDPS \(Format.runTime(saturdayMidnight.addingTimeInterval(-6 * 3600))), RDPS latest
            """)
        #expect(facts.agreement == .high)
    }

    @Test func windowLineMatchesTheSpecFormat() throws {
        let forecast = syntheticForecast([.hrdps: [14, 6, 6, 6, 14]], start: saturdayMidnight.addingTimeInterval(10 * 3600))
        let next = try #require(GlanceText.upcomingWindows(forecast, after: saturdayMidnight).first)
        #expect(GlanceText.windowLine(next, timeZone: mountain) == "Sat 11:00–14:00 · E 22 km/h · upslope")
        #expect(next.source == "HRDPS")
    }
}

@MainActor
@Suite(.serialized) struct GlanceablesFixtureTests {

    private func makeService(favourite: Bool = true) throws -> (GlanceablesService, SpotsStore) {
        let directory = try makeTemporaryDirectory()
        let sources = DataSources(forecast: FixtureForecastSource(root: ProjectPaths.fixtures),
                                  terrain: FixtureTerrainSource(root: ProjectPaths.fixtures))
        let spots = SpotsStore(directory: directory, seed: SpotsStore.bundledSeed(root: ProjectPaths.fixtures))
        if favourite { spots.toggleFavourite("bow-lake-and-bow-glacier-flats") }
        let map = MapViewModel(environment: .fixtures, sources: sources)
        map.prefetchEnabled = false
        let service = GlanceablesService(environment: .fixtures, sources: sources, spots: spots,
                                         regions: RegionsStore(directory: directory), map: map,
                                         notifier: WindowNotifier(directory: directory))
        service.timeZone = mountain
        return (service, spots)
    }

    /// M6 exit test: the intents return deterministic text for the fixture.
    @Test func windAtSpotTextForTheFixture() async throws {
        let (service, _) = try makeService()
        let tomorrow = try await service.windSummary(spotID: "bow-lake-and-bow-glacier-flats", dayOffset: 1)
        let again = try await service.windSummary(spotID: "bow-lake-and-bow-glacier-flats", dayOffset: 1)
        print("FIXTURE WIND AT: \(tomorrow)")
        #expect(tomorrow == again)
        #expect(tomorrow == FixtureTexts.windAtBowLakeTomorrow)
    }

    @Test func nextKiteWindowTextForTheFixture() async throws {
        let (service, _) = try makeService()
        let text = await service.nextWindowAnswer()
        print("FIXTURE NEXT WINDOW: \(text)")
        #expect(text == "No kite window in the next 48 h at your favourite spots.")
        let (noFavourites, _) = try makeService(favourite: false)
        #expect(await noFavourites.nextWindowAnswer() == "You have no favourite spots yet. Add one in Lucas in the Wind.")
    }

    @Test func unknownSpotThrows() async throws {
        let (service, _) = try makeService()
        await #expect(throws: GlanceError.self) { _ = try await service.windSummary(spotID: "nowhere", dayOffset: 0) }
    }

    /// M6 exit test (app side of the widget preview): the fixture timeline is exactly what the widget previews.
    @Test func widgetTimelineForTheFixtureMatchesThePreview() async throws {
        let (service, spots) = try makeService()
        let spot = try #require(spots.favouriteSpots.first)
        let forecast = try await service.forecast(for: spot)
        let timeline = WidgetTimeline.make(spotName: spot.name,
                                           next: GlanceText.upcomingWindows(forecast.forecast, after: AppEnvironment.fixtureNow).first,
                                           now: AppEnvironment.fixtureNow, timeZone: mountain)
        // Same values as `WidgetTimeline.fixture` in WindWidget/WindWidget.swift.
        #expect(timeline == WidgetTimeline(generatedAt: AppEnvironment.fixtureNow,
                                           spotName: "Bow Lake and Bow Glacier flats",
                                           headline: "No window in 48 h", source: nil))

        // The JSON contract the widget decodes: these keys, ISO-8601 dates.
        let directory = try makeTemporaryDirectory()
        try WidgetTimelineStore.write(timeline, directory: directory)
        let data = try Data(contentsOf: directory.appending(path: "widget-timeline.json"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(json.keys) == ["generatedAt", "spotName", "headline"])
        #expect(json["generatedAt"] as? String == "2026-12-10T05:00:00Z")
        #expect(WidgetTimelineStore.read(directory: directory) == timeline)
        #expect(WidgetTimeline.make(spotName: nil, next: nil, now: .now, timeZone: mountain).headline == "Add a favourite spot")
    }
}

enum FixtureTexts {
    static let windAtBowLakeTomorrow =
        "Bow Lake and Bow Glacier flats, Thu 10 Dec: no kite window. Wind 5–14 km/h, mostly from S. Model agreement: high."
}

@MainActor
struct NotificationDedupeTests {
    private func alert(_ spot: String, startHour: Double, hours: Int, model: ModelID? = nil) -> WindowAlert {
        let start = saturdayMidnight.addingTimeInterval(startHour * 3600)
        let window = KiteWindow(start: start, end: start.addingTimeInterval(Double(hours - 1) * 3600))
        return WindowAlert(spotID: spot, spotName: spot, summary: WindowSummary(model: model, window: window, meanSpeed: 6,
                                                                               direction: "W", meanUp: 3))
    }

    /// M6 exit test: one notification per spot and window start; short windows and repeats are dropped.
    @Test func plannerDedupesBySpotAndWindowStart() {
        let candidates = [
            alert("bow", startHour: 10, hours: 4),
            alert("bow", startHour: 10, hours: 5, model: .hrdps),   // same start: same window
            alert("bow", startHour: 20, hours: 2),                  // too short
            alert("hector", startHour: 10, hours: 3),               // other spot: its own window
        ]
        let fresh = NotificationPlanner.newAlerts(candidates, alreadyNotified: [], minimumHours: 3)
        #expect(fresh.map(\.key) == [candidates[0].key, candidates[3].key])
        #expect(NotificationPlanner.newAlerts(candidates, alreadyNotified: Set(fresh.map(\.key)), minimumHours: 3).isEmpty)
    }

    @Test func notifierRemembersAcrossInstances() async throws {
        let directory = try makeTemporaryDirectory()
        let candidates = [alert("bow", startHour: 10, hours: 4)]
        let first = await WindowNotifier(directory: directory).deliver(candidates, now: saturdayMidnight, timeZone: mountain)
        #expect(first.count == 1)
        let second = await WindowNotifier(directory: directory).deliver(candidates, now: saturdayMidnight, timeZone: mountain)
        #expect(second.isEmpty, "a relaunch must not announce the same window again")
        // Once the window is over it's forgotten (the file doesn't grow forever).
        let later = saturdayMidnight.addingTimeInterval(2 * 86400)
        await WindowNotifier(directory: directory).deliver([], now: later, timeZone: mountain)
        #expect(WindowNotifier(directory: directory).notifiedKeys.isEmpty)
    }

    @Test func notificationTextUsesTheWindowLine() {
        let text = NotificationPlanner.content(for: alert("Bow Lake", startHour: 11, hours: 4), timeZone: mountain)
        #expect(text.title == "Kite window at Bow Lake")
        #expect(text.body == "Sat 11:00–15:00 · W 22 km/h · upslope (All models, 4 h). Modelled wind: check conditions on site.")
    }
}

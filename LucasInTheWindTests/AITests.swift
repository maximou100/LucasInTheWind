//
//  AITests.swift
//  LucasInTheWindTests
//
//  M7: OutputValidator, template fallback, briefing view model with fake generators, NL filter.
//

import Foundation
import FoundationModels
import Testing
@testable import LucasInTheWind

private let mountain = TimeZone(identifier: "America/Edmonton")!

/// A fixed fact sheet: one HRDPS window and all the usual facts.
private func sampleSheet() -> FactSheet {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = mountain
    let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 12))!
    let times = (0..<24).map { start.addingTimeInterval(Double($0) * 3600) }
    let terrain = TerrainSample(elevation: 2000, slopeDeg: 20, aspectDeg: 90, downE: 1, downN: 0)
    let speeds: [Double] = (0..<24).map { (11...14).contains($0) ? 6 : 14 }
    let hours: [PointHour?] = zip(times, speeds).map { time, speed in
        let wind = SlopeWindMath.uv(speed: speed, fromDeg: 90)
        return PointHour(time: time, wind: wind, fromDeg: 90, gust: nil,
                         slope: SlopeWindMath.slopeWind(u: wind.u, v: wind.v, terrain: terrain))
    }
    let forecast = PointForecast(lat: 51.7, lon: -116.5, terrain: terrain, method: .regionIDW, times: times,
                                 series: [.hrdps: ModelPointSeries(model: .hrdps, hours: hours)])
    let runs: [ModelID: Date?] = [.hrdps: start.addingTimeInterval(-6 * 3600)]
    return FactSheet.make(spotName: "Bow Lake and Bow Glacier flats", forecast: forecast,
                          day: DateInterval(start: start, duration: 86_400), now: start,
                          fetchedAt: start.addingTimeInterval(-3600), runs: runs, timeZone: mountain)
}

struct OutputValidatorTests {
    private let validator = OutputValidator(spotNames: ["Bow Lake and Bow Glacier flats", "Hector Lake"])
    private let sheet = sampleSheet()
    private var allFacts: [String] { sheet.facts.map(\.id) }

    @Test func sheetUnderTest() {
        // F2 is the HRDPS window, F3 the speed range.
        #expect(sheet.facts[1].text == "HRDPS kite window 11:00–15:00, mean 22 km/h from E, mean upslope 6.0 m/s")
    }

    /// M7 exit test: a sentence with a number not in the facts → rejected.
    @Test func numberNotInTheFactsIsRejected() {
        let result = validator.validate(sentences: ["HRDPS shows a window from 11:00 to 15:00 at 31 km/h."],
                                        citedFacts: ["F2"], sheet: sheet)
        #expect(result == .rejected("number 31 is not in the cited facts"))
    }

    /// M7 exit test: "it's safe" → rejected.
    @Test func safetyLanguageIsRejected() {
        for sentence in ["HRDPS has a window at 22 km/h, so it's safe.", "Conditions are low risk today.",
                         "Go for it at 11:00!", "No avalanche concerns from the E wind.", "A window is guaranteed."] {
            #expect(!validator.validate(sentences: [sentence], citedFacts: allFacts, sheet: sheet).isAccepted, "\(sentence)")
        }
    }

    /// M7 exit test: a valid sentence → accepted.
    @Test func validSentenceIsAccepted() {
        let result = validator.validate(
            sentences: ["HRDPS shows a kite window from 11:00 to 15:00, from the east at about 22 km/h.",
                        "Model agreement is high."],
            citedFacts: ["F2", sheet.facts.first { $0.text.hasPrefix("Model agreement") }!.id],
            sheet: sheet)
        #expect(result == .accepted)
    }

    @Test func everythingMustBeBackedByACitedFact() {
        // Direction not in the cited facts.
        #expect(!validator.validate(sentences: ["Wind from the west at 22 km/h."], citedFacts: ["F2"], sheet: sheet).isAccepted)
        // Model not in the cited facts.
        #expect(!validator.validate(sentences: ["ECMWF agrees at 22 km/h."], citedFacts: ["F2"], sheet: sheet).isAccepted)
        // A spot name the cited facts don't mention.
        #expect(!validator.validate(sentences: ["Hector Lake sees 22 km/h."], citedFacts: ["F2"], sheet: sheet).isAccepted)
        // The briefing's own spot is fine once its fact is cited.
        #expect(validator.validate(sentences: ["Bow Lake and Bow Glacier flats: HRDPS 22 km/h."],
                                   citedFacts: ["F1", "F2"], sheet: sheet).isAccepted)
        // Unknown fact IDs, no citations, too many sentences.
        #expect(validator.validate(sentences: ["Wind."], citedFacts: ["F99"], sheet: sheet) == .rejected("cites unknown fact F99"))
        #expect(validator.validate(sentences: ["Wind."], citedFacts: [], sheet: sheet) == .rejected("no cited facts"))
        #expect(!validator.validate(sentences: Array(repeating: "Wind.", count: 6), citedFacts: ["F1"], sheet: sheet).isAccepted)
    }

    @Test func compassAndNumberExtraction() {
        #expect(OutputValidator.numbers(in: "From 11:00 to 15:00 at 6,0 m/s") == ["11", "00", "15", "00", "6.0"])
        #expect(OutputValidator.compassTokens(in: "a north-westerly then NE wind, later west") == ["NW", "NE", "W"])
        #expect(OutputValidator.compassTokens(in: "Spots near Lake Louise") == [])
    }

    @Test func templateAlwaysPassesTheValidator() async throws {
        let sheets = [sheet, FactSheet.make(spotName: "Empty", forecast: PointForecast(lat: 0, lon: 0, terrain: nil, method: .pointAPI,
                                                                                       times: [], series: [:]),
                                            day: sheet.day, now: sheet.day.start, fetchedAt: nil, runs: [:], timeZone: mountain)]
        for sheet in sheets {
            let sentences = BriefingTemplate.sentences(for: sheet, timeZone: mountain)
            #expect(!sentences.isEmpty)
            #expect(validator.validate(sentences: sentences, citedFacts: sheet.facts.map(\.id), sheet: sheet) == .accepted,
                    "\(sentences)")
        }
    }
}

/// Scripted generators for the briefing view model.
private struct ScriptedGenerator: BriefingGenerator {
    enum Script: Sendable {
        case drafts([BriefingDraft])
        case failure
    }

    let available: Bool
    let script: Script

    var isAvailable: Bool { get async { available } }

    func generate(facts: String) -> AsyncThrowingStream<BriefingDraft, any Error> {
        AsyncThrowingStream { continuation in
            switch script {
            case let .drafts(drafts):
                drafts.forEach { continuation.yield($0) }
                continuation.finish()
            case .failure:
                continuation.finish(throwing: URLError(.cannotParseResponse))
            }
        }
    }
}

@MainActor
struct BriefingViewModelTests {
    private let sheet = sampleSheet()

    private func run(_ generator: some BriefingGenerator) async -> BriefingViewModel {
        let model = BriefingViewModel(generator: generator, spotNames: ["Bow Lake and Bow Glacier flats"], timeZone: mountain)
        await model.run(for: sheet)
        return model
    }

    /// M7 exit test: a valid generated briefing is shown as written on-device.
    @Test func validGenerationIsShown() async {
        let sentences = ["HRDPS shows a kite window from 11:00 to 15:00.", "It blows from the E at 22 km/h."]
        let model = await run(ScriptedGenerator(available: true, script: .drafts([
            BriefingDraft(citedFacts: ["F2"], sentences: [sentences[0]]),
            BriefingDraft(citedFacts: ["F2"], sentences: sentences),
        ])))
        #expect(model.state == .done(sentences, .onDevice))
        #expect(model.label(for: sheet).hasPrefix("Written on-device from HRDPS"))
        #expect(model.label(for: sheet).hasSuffix("data. Check the chart."))
    }

    /// AI briefings turned off in Settings: the template, saying why.
    @Test func disabledBriefingsUseTheTemplate() async {
        let model = await run(DisabledBriefingGenerator())
        let template = BriefingTemplate.sentences(for: sheet, timeZone: mountain)
        #expect(model.state == .done(template, .template(reason: "AI briefings are off in Settings")))
        #expect(model.label(for: sheet).contains("AI briefings are off in Settings"))
    }

    /// M7 exit test: an invalid briefing is replaced by the template.
    @Test func invalidGenerationFallsBackToTheTemplate() async {
        let model = await run(ScriptedGenerator(available: true, script: .drafts([
            BriefingDraft(citedFacts: ["F2"], sentences: ["HRDPS shows 40 km/h, it's safe."]),
        ])))
        let template = BriefingTemplate.sentences(for: sheet, timeZone: mountain)
        #expect(model.state == .done(template, .template(reason: "the written briefing didn't match the data")))
    }

    @Test func unavailableModelOrErrorUsesTheTemplate() async {
        let template = BriefingTemplate.sentences(for: sheet, timeZone: mountain)
        let unavailable = await run(ScriptedGenerator(available: false, script: .drafts([])))
        #expect(unavailable.state == .done(template, .template(reason: "on-device model unavailable")))
        let failing = await run(ScriptedGenerator(available: true, script: .failure))
        #expect(failing.state == .done(template, .template(reason: "the on-device model failed")))
    }

    @Test func inlineCitationMarkersAreStrippedButNumbersStillChecked() async {
        #expect(BriefingViewModel.clean(["Wind from E (F2).", "Agreement high (F4, F6).", "  "])
                == ["Wind from E.", "Agreement high."])
        // A made-up number inside otherwise cleaned text is still rejected.
        let model = await run(ScriptedGenerator(available: true, script: .drafts([
            BriefingDraft(citedFacts: ["F2"], sentences: ["HRDPS window from 11:00 (F2) at 35 km/h."]),
        ])))
        guard case .done(_, .template) = model.state else { Issue.record("accepted an invented number"); return }
    }

    @Test func fakeGeneratorModesBehaveAsLabelled() async {
        let valid = await run(FakeBriefingGenerator(mode: .valid))
        guard case .done(_, .onDevice) = valid.state else { Issue.record("valid fake rejected: \(valid.state)"); return }
        let invalid = await run(FakeBriefingGenerator(mode: .invalid))
        guard case .done(_, .template) = invalid.state else { Issue.record("invalid fake accepted: \(invalid.state)"); return }
    }
}

struct NLFilterTests {
    @Test func parsesTheSpecExample() {
        let filter = SpotFilter.parse("NW wind tomorrow near Lake Louise")
        #expect(filter == SpotFilter(direction: .nw, day: .tomorrow, nearPlace: "Lake Louise", minWindowHours: nil))
    }

    @Test func parsesSpelledDirectionsDaysAndLengths() {
        #expect(SpotFilter.parse("west wind the day after tomorrow, at least 4 hours")
                == SpotFilter(direction: .w, day: .dayAfterTomorrow, nearPlace: nil, minWindowHours: 4))
        #expect(SpotFilter.parse("anything near Bow Lake today") == SpotFilter(day: .today, nearPlace: "Bow Lake"))
        #expect(SpotFilter.parse("north-east 3h").direction == .ne)
        #expect(SpotFilter.parse("Spots for kiting").isEmpty)
    }

    /// The real model once read "SW wind tomorrow near Bow Lake" as today with an invented 2 h minimum.
    @Test func explicitWordsBeatTheModelAndNoInventedNumbers() {
        let text = "SW wind tomorrow near Bow Lake"
        let model = SpotFilter(direction: .sw, day: nil, nearPlace: "Bow Lake", minWindowHours: 2)
        #expect(SpotFilter.merge(model: model, keywords: SpotFilter.parse(text), text: text)
                == SpotFilter(direction: .sw, day: .tomorrow, nearPlace: "Bow Lake", minWindowHours: nil))
        // With a number in the request, the model may fill the length the keywords missed.
        let withNumber = "long sessions, 5 or more"
        #expect(SpotFilter.merge(model: SpotFilter(minWindowHours: 5), keywords: SpotFilter.parse(withNumber),
                                 text: withNumber).minWindowHours == 5)
    }

    @Test func rankingPutsMatchingWindowsFirst() {
        let sheet = sampleSheet()
        let window = sheet.windows[0]
        let spots = ["a", "b", "c"].map { Spot(id: $0, name: $0, lat: 0, lon: 0) }
        let ranked = SpotRanking.rank([
            RankedSpot(spot: spots[0], window: nil, distanceKm: 1),
            RankedSpot(spot: spots[1], window: window, distanceKm: 30),
            RankedSpot(spot: spots[2], window: nil, distanceKm: 0.5),
        ])
        #expect(ranked.map(\.id) == ["b", "c", "a"])
    }

    @Test func matchingWindowHonoursDirectionAndLength() {
        let sheet = sampleSheet()
        _ = sheet
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = mountain
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 12))!
        let terrain = TerrainSample(elevation: 2000, slopeDeg: 20, aspectDeg: 90, downE: 1, downN: 0)
        let times = (0..<24).map { start.addingTimeInterval(Double($0) * 3600) }
        let hours: [PointHour?] = times.enumerated().map { i, time in
            let wind = SlopeWindMath.uv(speed: (11...14).contains(i) ? 6 : 14, fromDeg: 90)
            return PointHour(time: time, wind: wind, fromDeg: 90, gust: nil,
                             slope: SlopeWindMath.slopeWind(u: wind.u, v: wind.v, terrain: terrain))
        }
        let forecast = PointForecast(lat: 0, lon: 0, terrain: terrain, method: .regionIDW, times: times,
                                     series: [.hrdps: ModelPointSeries(model: .hrdps, hours: hours)])
        let day = DateInterval(start: start, duration: 86_400)
        #expect(SpotRanking.matchingWindow(forecast, filter: SpotFilter(direction: .e), day: day)?.window.hours == 4)
        #expect(SpotRanking.matchingWindow(forecast, filter: SpotFilter(direction: .w), day: day) == nil)
        #expect(SpotRanking.matchingWindow(forecast, filter: SpotFilter(minWindowHours: 5), day: day) == nil)
    }
}

/// M7 (informational, not gating): with the real on-device model, run 10 fixture FactSheets and report the
/// validator pass rate. Skipped when the model isn't available here.
@MainActor
@Suite(.enabled(if: { if case .available = SystemLanguageModel.default.availability { true } else { false } }()))
struct OnDeviceModelPassRate {
    @Test func tenFixtureFactSheets() async throws {
        let directory = try makeTemporaryDirectory()
        let sources = DataSources(forecast: FixtureForecastSource(root: ProjectPaths.fixtures),
                                  terrain: FixtureTerrainSource(root: ProjectPaths.fixtures))
        let spots = SpotsStore(directory: directory, seed: SpotsStore.bundledSeed(root: ProjectPaths.fixtures))
        let map = MapViewModel(environment: .fixtures, sources: sources)
        map.prefetchEnabled = false
        let glance = GlanceablesService(environment: .fixtures, sources: sources, spots: spots,
                                        regions: RegionsStore(directory: directory), map: map,
                                        notifier: WindowNotifier(directory: directory))
        glance.timeZone = mountain
        let inRegion = spots.all.filter { Region.bowSummit.bounds.contains(lat: $0.lat, lon: $0.lon) }
        var accepted = 0, total = 0
        for (index, spot) in inRegion.prefix(10).enumerated() {
            let sheet = try await glance.factSheet(for: spot, dayOffset: index % 2)
            let model = BriefingViewModel(generator: OnDeviceBriefingGenerator(), spotNames: spots.all.map(\.name),
                                          timeZone: mountain)
            await model.run(for: sheet)
            total += 1
            if case .done(_, .onDevice) = model.state { accepted += 1 }
            print("ON-DEVICE BRIEFING \(spot.name): \(model.state)")
            if let rejection = model.lastRejection { print("ON-DEVICE REJECTED \(spot.name): \(rejection)") }
        }
        print("ON-DEVICE PASS RATE: \(accepted)/\(total)")
    }
}

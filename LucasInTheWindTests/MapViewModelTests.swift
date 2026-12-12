//
//  MapViewModelTests.swift
//  LucasInTheWindTests
//
//  M3: the map view model over the fixtures, and exit test 3 (overlay update time once cached).
//

import Foundation
import Observation
import Testing
@testable import LucasInTheWind

@MainActor
@Suite(.serialized) struct MapViewModelTests {

    private func loadedViewModel() async throws -> MapViewModel {
        let sources = DataSources(forecast: FixtureForecastSource(root: ProjectPaths.fixtures),
                                  terrain: FixtureTerrainSource(root: ProjectPaths.fixtures))
        let viewModel = MapViewModel(environment: .fixtures, sources: sources)
        viewModel.prefetchEnabled = false
        await viewModel.load()
        #expect(viewModel.loadError == nil)
        return viewModel
    }

    private func hash(_ viewModel: MapViewModel) -> String? {
        if case let .shown(_, hash) = viewModel.overlayState { return hash }
        return nil
    }

    /// The screen's `.task(id: overlayRequest)` must re-run when loading finishes; an untracked
    /// dependency once left the map at `overlay:loading` forever.
    @Test func finishingLoadInvalidatesTheOverlayRequest() async throws {
        let sources = DataSources(forecast: FixtureForecastSource(root: ProjectPaths.fixtures),
                                  terrain: FixtureTerrainSource(root: ProjectPaths.fixtures))
        let viewModel = MapViewModel(environment: .fixtures, sources: sources)
        let changed = Flag()
        withObservationTracking {
            _ = viewModel.overlayRequest
        } onChange: {
            changed.set()
        }
        #expect(viewModel.overlayRequest == nil)
        await viewModel.load()
        #expect(changed.isSet)
        #expect(viewModel.overlayRequest != nil)
    }

    @Test func loadsAllModelsAndStartsAtFixtureNow() async throws {
        let viewModel = try await loadedViewModel()
        #expect(Set(viewModel.forecasts.keys) == Set(ModelID.allCases))
        #expect(viewModel.timeline.count == 48)
        #expect(viewModel.selectedTime == AppEnvironment.fixtureNow)
        #expect(viewModel.dataAgeText == "Updated just now")
        #expect(viewModel.scrubberLabel == "HRDPS · run Dec 10 00Z · +5 h")
        viewModel.model = .rdps
        #expect(viewModel.scrubberLabel == "RDPS · latest run")  // stale meta → no run time
    }

    @Test func overlayChangesWithHourAndModelAndVanishesPastTheHorizon() async throws {
        let viewModel = try await loadedViewModel()
        await viewModel.refreshOverlay()
        let first = try #require(hash(viewModel))
        #expect(viewModel.overlayAccessibilityValue == "overlay:hrdps:2026-12-10T05:00:00Z:\(first)")

        viewModel.step(by: 6)
        await viewModel.refreshOverlay()
        let plusSix = try #require(hash(viewModel))
        #expect(plusSix != first)

        viewModel.model = .ecmwf
        await viewModel.refreshOverlay()
        #expect(try #require(hash(viewModel)) != plusSix)

        viewModel.model = .hrdps
        viewModel.hourIndex = 47
        await viewModel.refreshOverlay()
        #expect(viewModel.overlayState == .noData)
        #expect(viewModel.overlay == nil)
        #expect(viewModel.overlayAccessibilityValue == "overlay:none")

        // ECMWF still has data at hour 47.
        viewModel.model = .ecmwf
        await viewModel.refreshOverlay()
        #expect(hash(viewModel) != nil)
    }

    @Test func arrowsFollowTheDisplayedOverlay() async throws {
        let viewModel = try await loadedViewModel()
        let bowLake = (lat: 51.674, lon: -116.464)
        #expect(viewModel.displayedWind(lat: bowLake.lat, lon: bowLake.lon) == nil)  // nothing shown yet
        await viewModel.refreshOverlay()
        let wind = try #require(viewModel.displayedWind(lat: bowLake.lat, lon: bowLake.lon))
        #expect(wind.speed > 0 && wind.speed < 30)
        let versionAtHour0 = viewModel.arrowsVersion

        viewModel.hourIndex = 47                                     // HRDPS has no data: no arrows
        await viewModel.refreshOverlay()
        #expect(viewModel.displayedWind(lat: bowLake.lat, lon: bowLake.lon) == nil)
        #expect(viewModel.arrowsVersion != versionAtHour0)

        viewModel.arrowsOn = false
        #expect(viewModel.arrowsVersion == "off")
    }

    /// Opening a region frames it (even the one already shown); an automatic switch leaves the camera alone.
    @Test func automaticSwitchDoesNotMoveTheCamera() {
        let sources = DataSources(forecast: FixtureForecastSource(root: ProjectPaths.fixtures),
                                  terrain: FixtureTerrainSource(root: ProjectPaths.fixtures))
        let viewModel = MapViewModel(environment: .fixtures, sources: sources)
        let start = viewModel.cameraTarget
        let other = Region.around(lat: 51.43, lon: -116.18, id: "louise", name: "Louise")
        viewModel.show(region: other, moveCamera: false)
        #expect(viewModel.region.id == "louise")
        #expect(viewModel.cameraTarget == start)
        viewModel.show(region: other)
        #expect(viewModel.cameraTarget.region.id == "louise" && viewModel.cameraTarget != start)
        let framed = viewModel.cameraTarget
        viewModel.show(region: other)                                     // re-open: frame again
        #expect(viewModel.cameraTarget != framed)
    }

    @Test func modeAndKiteFilterChangeTheOverlay() async throws {
        let viewModel = try await loadedViewModel()
        await viewModel.refreshOverlay()
        let upDown = try #require(hash(viewModel))
        viewModel.settings.mode = .cross
        await viewModel.refreshOverlay()
        let cross = try #require(hash(viewModel))
        #expect(!viewModel.settings.kiteFilterOn)   // off by default
        viewModel.settings.kiteFilterOn = true
        await viewModel.refreshOverlay()
        let filtered = try #require(hash(viewModel))
        #expect(Set([upDown, cross, filtered]).count == 3)
    }

    /// Exit test 3: scrubbing between cached hours stays responsive (target < 50 ms per update).
    @Test func scrubbingCachedHoursIsFast() async throws {
        let viewModel = try await loadedViewModel()
        var uncached: [Double] = []
        for hour in 0..<8 {
            viewModel.hourIndex = hour
            await viewModel.refreshOverlay()
            uncached.append(try #require(viewModel.lastUpdateMilliseconds))
        }
        var cached: [Double] = []
        for hour in (0..<8).reversed() {
            viewModel.hourIndex = hour
            await viewModel.refreshOverlay()
            cached.append(try #require(viewModel.lastUpdateMilliseconds))
        }
        let format = { (values: [Double]) in
            String(format: "mean %.2f ms, max %.2f ms", values.reduce(0, +) / Double(values.count), values.max() ?? 0)
        }
        print("OVERLAY TIMING: uncached \(format(uncached)); cached \(format(cached))")
        #expect((cached.max() ?? .infinity) < 50)
    }
}

/// Terrain that fails chosen tiles (always, or only on the first attempt).
private actor FlakyTerrain: TerrainSource {
    let base = FixtureTerrainSource(root: ProjectPaths.fixtures)
    let failing: Set<GlobalPixel>
    let failOnlyOnce: Bool
    private var failedOnce: Set<GlobalPixel> = []

    init(failing: Set<GlobalPixel>, failOnlyOnce: Bool) {
        self.failing = failing
        self.failOnlyOnce = failOnlyOnce
    }

    func tile(z: Int, x: Int, y: Int) async throws -> ElevationTile {
        let key = GlobalPixel(x: x, y: y)
        if failing.contains(key), !(failOnlyOnce && failedOnce.contains(key)) {
            failedOnce.insert(key)
            throw URLError(.timedOut)
        }
        return try await base.tile(z: z, x: x, y: y)
    }
}

/// A forecast source where one model fails until `heal()` is called.
private actor BrokenModelSource: ForecastSource {
    let base = FixtureForecastSource(root: ProjectPaths.fixtures)
    let broken: ModelID
    private var healed = false

    init(broken: ModelID) { self.broken = broken }
    func heal() { healed = true }

    func region(_ region: Region, model: ModelID) async throws -> RegionForecast {
        if model == broken, !healed { throw URLError(.cannotParseResponse) }
        return try await base.region(region, model: model)
    }
    func point(lat: Double, lon: Double) async throws -> [ModelID: PointSeries] { try await base.point(lat: lat, lon: lon) }
    func runInfo(_ model: ModelID) async throws -> RunInfo? { try await base.runInfo(model) }
}

/// "HRDPS keeps loading": loading must finish, explain failures and recover on retry.
@MainActor
@Suite(.serialized) struct LoadResilienceTests {

    @Test func aFlakyTileIsRetriedAndAMissingTileDoesNotBlockTheMap() async throws {
        let terrain = FlakyTerrain(failing: [GlobalPixel(x: 720, y: 1356), GlobalPixel(x: 725, y: 1361)], failOnlyOnce: false)
        let flakyOnce = FlakyTerrain(failing: [GlobalPixel(x: 722, y: 1358)], failOnlyOnce: true)
        for (source, missing) in [(terrain, 2), (flakyOnce, 0)] {
            let viewModel = MapViewModel(environment: .fixtures,
                                         sources: DataSources(forecast: FixtureForecastSource(root: ProjectPaths.fixtures),
                                                              terrain: source))
            viewModel.prefetchEnabled = false
            await viewModel.load()
            #expect(viewModel.loadStage == .ready)
            #expect(viewModel.loadError == nil)
            #expect(viewModel.missingTerrainTiles == missing)
            await viewModel.refreshOverlay()
            #expect(viewModel.overlayAccessibilityValue.hasPrefix("overlay:hrdps:"))
        }
    }

    @Test func aFailingModelSaysSoAndRetryRecovers() async throws {
        let source = BrokenModelSource(broken: .hrdps)
        let viewModel = MapViewModel(environment: .fixtures,
                                     sources: DataSources(forecast: source,
                                                          terrain: FixtureTerrainSource(root: ProjectPaths.fixtures)))
        viewModel.prefetchEnabled = false
        await viewModel.load()
        #expect(viewModel.loadStage == .ready)
        #expect(viewModel.modelErrors[.hrdps] != nil)
        #expect(viewModel.dataAgeText == "HRDPS unavailable")   // not an endless "Loading…"
        #expect(viewModel.forecasts.count == 3)

        await source.heal()
        await viewModel.retry()
        #expect(viewModel.modelErrors.isEmpty)
        #expect(viewModel.forecasts.count == 4)
        #expect(viewModel.dataAgeText == "Updated just now")
    }

    @Test func stageTextsAreShownWhileLoading() {
        #expect(MapViewModel.LoadStage.terrain(done: 12, total: 36).text == "Loading terrain 12/36…")
        #expect(MapViewModel.LoadStage.forecasts.text == "Loading forecasts…")
    }
}

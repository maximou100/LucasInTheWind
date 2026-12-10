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

    @Test func modeAndKiteFilterChangeTheOverlay() async throws {
        let viewModel = try await loadedViewModel()
        await viewModel.refreshOverlay()
        let upDown = try #require(hash(viewModel))
        viewModel.settings.mode = .cross
        await viewModel.refreshOverlay()
        let cross = try #require(hash(viewModel))
        viewModel.settings.kiteFilterOn = false
        await viewModel.refreshOverlay()
        let unfiltered = try #require(hash(viewModel))
        #expect(Set([upDown, cross, unfiltered]).count == 3)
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

//
//  ForecastStoreTests.swift
//  LucasInTheWindTests
//
//  M2: cache, refresh cadence, persisted call budget and backoff. No network: a stub transport
//  serves the fixtures. The live smoke test runs only with LIVE_TESTS=1.
//

import Foundation
import Testing
@testable import LucasInTheWind

extension Tag {
    /// Hits the real network. Excluded unless LIVE_TESTS=1 (e.g. TEST_RUNNER_LIVE_TESTS=1 xcodebuild test …).
    @Tag static var live: Tag
}

struct ForecastStoreTests {
    private let directory: URL
    private let clock = TestClock()
    private let transport = StubTransport(StubTransport.fixtures)

    init() throws {
        directory = try makeTemporaryDirectory()
    }

    private func makeStore() -> ForecastStore {
        let clock = self.clock
        return ForecastStore(client: OpenMeteoClient(transport: transport), directory: directory,
                             clock: { clock.now })
    }

    private func regionRequests() async -> Int {
        await transport.requests.filter { $0.absoluteString.contains("bounding_box") }.count
    }

    @Test func fetchesCachesAndChargesPerCell() async throws {
        let store = makeStore()
        let forecast = try await store.region(.bowSummit, model: .hrdps)
        #expect(forecast.cells.count == 196)
        #expect(forecast.runInit == isoDate("2026-12-10T00:00:00Z"))  // trusted HRDPS meta
        #expect(forecast.fetchedAt == AppEnvironment.fixtureNow)
        #expect(await store.budgetStatus().used == 196 + 1)  // cells + meta.json

        // Within the cadence an automatic load is served from cache.
        clock.advance(by: 3600)
        _ = try await store.region(.bowSummit, model: .hrdps)
        #expect(await regionRequests() == 1)
    }

    @Test func staleMetaIsLabelledLatest() async throws {
        let forecast = try await makeStore().region(.bowSummit, model: .rdps)
        #expect(forecast.runInit == nil)
    }

    @Test func budgetCounterAndCachePersistAcrossStoreInstances() async throws {
        _ = try await makeStore().region(.bowSummit, model: .hrdps)
        await transport.respond { _ in nil }  // network gone

        let second = makeStore()
        #expect(await second.budgetStatus().used == 197)
        let cached = try await second.region(.bowSummit, model: .hrdps)
        #expect(cached.cells.count == 196)
        #expect(cached.fetchedAt == AppEnvironment.fixtureNow)
        #expect(cached.runInit == isoDate("2026-12-10T00:00:00Z"))
        #expect(await regionRequests() == 1)
    }

    @Test func refreshesWhenTheNextRunIsLikely() async throws {
        let store = makeStore()
        _ = try await store.region(.bowSummit, model: .hrdps)
        // HRDPS run appeared 04:26:21Z, every 6 h → next run due ≈ 10:26Z.
        clock.set(isoDate("2026-12-10T10:20:00Z"))
        _ = try await store.region(.bowSummit, model: .hrdps)
        #expect(await regionRequests() == 1)
        clock.set(isoDate("2026-12-10T10:30:00Z"))
        _ = try await store.region(.bowSummit, model: .hrdps)
        #expect(await regionRequests() == 2)
    }

    @Test func untrustedMetaFallsBackToTheModelCadence() async throws {
        let store = makeStore()
        _ = try await store.region(.bowSummit, model: .gdps)
        clock.advance(by: 11 * 3600)
        _ = try await store.region(.bowSummit, model: .gdps)
        #expect(await regionRequests() == 1)
        clock.advance(by: 2 * 3600)  // past GDPS's 12 h
        _ = try await store.region(.bowSummit, model: .gdps)
        #expect(await regionRequests() == 2)
    }

    @Test func manualRefreshIgnoresTheCadence() async throws {
        let store = makeStore()
        _ = try await store.region(.bowSummit, model: .hrdps)
        _ = try await store.load(.bowSummit, model: .hrdps, trigger: .manual)
        #expect(await regionRequests() == 2)
    }

    @Test func hardStopRefusesCallsThatDoNotFit() async throws {
        let ledger = CallLedger(day: CallLedger.utcDay(clock.now), used: CallLedger.hardLimit - 50)
        try JSONEncoder().encode(ledger).write(to: directory.appending(path: "call-ledger.json"))
        let store = makeStore()

        await #expect(throws: ForecastStore.StoreError.self) {
            _ = try await store.load(.bowSummit, model: .hrdps, trigger: .manual)
        }
        #expect(await transport.requests.isEmpty)
        // ECMWF (≈ 21 calls) still fits.
        _ = try await store.region(.bowSummit, model: .ecmwf)
        #expect(await store.budgetStatus().used == CallLedger.hardLimit - 50 + 18 + 1)
    }

    @Test func budgetResetsAtUTCMidnight() async throws {
        let ledger = CallLedger(day: "2026-12-09", used: CallLedger.hardLimit)
        try JSONEncoder().encode(ledger).write(to: directory.appending(path: "call-ledger.json"))
        let store = makeStore()  // clock is 2026-12-10T05:00Z
        #expect(await store.budgetStatus().used == 0)
        _ = try await store.region(.bowSummit, model: .ecmwf)
        #expect(await store.budgetStatus().used == 19)
    }

    @Test func backsOffAfterRateLimitingWithGrowingDelays() async throws {
        await transport.respond { _ in (429, Data()) }
        let store = makeStore()

        await #expect(throws: OpenMeteoError.rateLimited) { _ = try await store.region(.bowSummit, model: .hrdps) }
        #expect(await store.budgetStatus().backoffUntil == clock.now.addingTimeInterval(30))

        // Inside the window: refused without touching the network.
        clock.advance(by: 10)
        await #expect(throws: ForecastStore.StoreError.self) { _ = try await store.region(.bowSummit, model: .hrdps) }
        #expect(await regionRequests() == 1)

        clock.advance(by: 21)
        await #expect(throws: OpenMeteoError.rateLimited) { _ = try await store.region(.bowSummit, model: .hrdps) }
        #expect(await store.budgetStatus().backoffUntil == clock.now.addingTimeInterval(120))

        clock.advance(by: 121)
        await #expect(throws: OpenMeteoError.rateLimited) { _ = try await store.region(.bowSummit, model: .hrdps) }
        #expect(await store.budgetStatus().backoffUntil == clock.now.addingTimeInterval(600))

        clock.advance(by: 601)
        await #expect(throws: OpenMeteoError.rateLimited) { _ = try await store.region(.bowSummit, model: .hrdps) }
        #expect(await store.budgetStatus().backoffUntil == clock.now.addingTimeInterval(600))  // capped
        #expect(await regionRequests() == 4)

        // Recovery resets the backoff.
        await transport.respond(with: StubTransport.fixtures)
        clock.advance(by: 601)
        _ = try await store.region(.bowSummit, model: .hrdps)
        #expect(await store.budgetStatus().backoffUntil == nil)
    }

    @Test func apiErrorBodyAlsoBacksOff() async throws {
        let body = Data(#"{"error":true,"reason":"Too many requests"}"#.utf8)
        await transport.respond { _ in (400, body) }
        let store = makeStore()
        await #expect(throws: OpenMeteoError.api(reason: "Too many requests")) {
            _ = try await store.region(.bowSummit, model: .ecmwf)
        }
        #expect(await store.budgetStatus().backoffUntil != nil)
    }

    @Test func refusedRefreshServesTheCacheWithItsAge() async throws {
        let store = makeStore()
        _ = try await store.region(.bowSummit, model: .hrdps)
        await transport.respond { _ in (429, Data()) }
        clock.advance(by: 7 * 3600)
        let stale = try await store.load(.bowSummit, model: .hrdps, trigger: .manual)
        #expect(stale.fetchedAt == AppEnvironment.fixtureNow)  // the UI shows its age
        #expect(await store.budgetStatus().backoffUntil != nil)
    }

    @Test func concurrentLoadsShareOneRequest() async throws {
        let store = makeStore()
        async let a = store.region(.bowSummit, model: .hrdps)
        async let b = store.region(.bowSummit, model: .hrdps)
        _ = try await (a, b)
        #expect(await regionRequests() == 1)
    }

    @Test func pointForecastCostsFourCallsAndIsCached() async throws {
        let store = makeStore()
        #expect(try await store.point(lat: 51.674, lon: -116.464).count == 4)
        _ = try await store.point(lat: 51.674, lon: -116.464)
        #expect(await store.budgetStatus().used == 4)
    }

    @Test func autoRefreshIsCappedAtThreeRegions() {
        let regions = (0..<5).map { Region(id: "r\($0)", name: "R\($0)", bounds: Region.bowSummit.bounds) }
        #expect(ForecastStore.regionsForAutoRefresh(regions).map(\.id) == ["r0", "r1", "r2"])
    }
}

struct TerrainTileStoreTests {

    @Test func downloadsOnceThenServesFromDisk() async throws {
        let directory = try makeTemporaryDirectory()
        let png = try Data(contentsOf: ProjectPaths.fixtures.appending(path: "terrain/12/720/1356.png"))
        let transport = StubTransport { _ in (200, png) }

        let first = TerrainTileStore(transport: transport, directory: directory)
        let tile = try await first.tile(z: 12, x: 720, y: 1356)
        #expect(tile.heights.count == 256 * 256)
        let file = await first.fileURL(z: 12, x: 720, y: 1356)
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))

        await transport.respond { _ in nil }
        let second = TerrainTileStore(transport: transport, directory: directory)
        let cached = try await second.tile(z: 12, x: 720, y: 1356)
        #expect(cached.heights == tile.heights)
        #expect(await transport.requests.count == 1)
    }

    @Test func badDownloadIsNotCached() async throws {
        let directory = try makeTemporaryDirectory()
        let transport = StubTransport { _ in (200, Data("not a png".utf8)) }
        let store = TerrainTileStore(transport: transport, directory: directory)
        await #expect(throws: ElevationTile.DecodeError.notAnImage) { _ = try await store.tile(z: 12, x: 1, y: 2) }
        let file = await store.fileURL(z: 12, x: 1, y: 2)
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }
}

@Suite(.tags(.live), .enabled(if: ProcessInfo.processInfo.environment["LIVE_TESTS"] == "1"))
struct LiveSmokeTests {

    /// Bow Summit HRDPS from the real API: > 100 cells, non-null speeds in the first hour.
    @Test func bowSummitHRDPS() async throws {
        let store = ForecastStore(client: OpenMeteoClient(transport: URLSession.shared),
                                  directory: try makeTemporaryDirectory())
        let forecast = try await store.load(.bowSummit, model: .hrdps, trigger: .manual)
        #expect(forecast.cells.count > 100)
        let firstHourSpeeds = forecast.cells.compactMap { $0.speed10.first ?? nil }
        #expect(firstHourSpeeds.count == forecast.cells.count)
        #expect(forecast.cells.allSatisfy { $0.wind(hourIndex: 0, level: .surface10m) != nil })
    }

    @Test func liveTerrainTile() async throws {
        let store = TerrainTileStore(transport: URLSession.shared, directory: try makeTemporaryDirectory())
        let tile = try await store.tile(z: 12, x: 722, y: 1358)
        let fixture = try await FixtureTerrainSource(root: ProjectPaths.fixtures).tile(z: 12, x: 722, y: 1358)
        #expect(tile.heights == fixture.heights)
    }
}

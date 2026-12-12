//
//  MapViewModel.swift
//  LucasInTheWind
//

import Foundation
import Observation
import os

private let log = Logger(subsystem: "Max-Leclercq.LucasInTheWind", category: "map")

/// A tapped map location; drives the point sheet.
struct PointSelection: Identifiable, Equatable, Sendable {
    let id = UUID()
    let lat: Double
    let lon: Double
    /// Set when the tap was on a spot (or a spot was picked from the list).
    var spotID: String?
}

/// Identifies one overlay image: model, hour and drawing settings.
struct OverlayKey: Hashable, Sendable {
    let model: ModelID
    let time: Date
    let settings: OverlaySettings
}

@MainActor
@Observable
final class MapViewModel {
    enum OverlayState: Equatable {
        case loading
        /// The selected model has no data at this hour: no overlay at all.
        case noData
        case shown(OverlayKey, hash: String)
    }

    let environment: AppEnvironment
    private(set) var region: Region
    /// Where the camera was last asked to go; an automatic region switch leaves it alone.
    private(set) var cameraTarget: CameraTarget
    let mapConfiguration: MapConfiguration?
    /// Centre of the visible map, for "new region here" and distances.
    var cameraCentre: (lat: Double, lon: Double)?

    var model: ModelID = .hrdps
    var settings = OverlaySettings()
    var hourIndex = 0
    var hillshadeOn = true
    var arrowsOn = true
    var overlayOpacity = 0.85
    var isPlaying = false
    /// The point whose forecast sheet is open.
    var pointSelection: PointSelection? {
        didSet { if pointSelection == nil { selectedPointWindowHours = [] } }
    }
    /// Changes each time the user asks to centre the map on their location.
    var locateRequest: UUID?

    /// Hours inside any kite window at the selected point (set by the sheet), for the window-boundary haptic.
    var selectedPointWindowHours: Set<Date> = []

    /// True while the scrubber sits inside a kite window at the selected point.
    var isInWindowAtSelectedHour: Bool {
        selectedTime.map { selectedPointWindowHours.contains($0) } ?? false
    }

    private(set) var timeline: [Date] = []
    private(set) var forecasts: [ModelID: RegionForecast] = [:]
    private(set) var tileRange: TileRange?
    private(set) var overlay: OverlayImage?
    private(set) var overlayState: OverlayState = .loading
    private(set) var loadError: String?
    /// What loading is doing now (shown instead of a bare "Loading…").
    private(set) var loadStage: LoadStage = .idle
    /// Why a model has no forecast (e.g. a failed request); shown instead of spinning.
    private(set) var modelErrors: [ModelID: String] = [:]
    /// Set when loading takes unusually long, naming the step it's waiting for.
    private(set) var slowLoadNotice: String?
    /// Terrain tiles that couldn't be fetched (their area stays transparent).
    private(set) var missingTerrainTiles = 0

    enum LoadStage: Equatable {
        case idle
        case forecasts
        case terrain(done: Int, total: Int)
        case preparing
        case ready
        case failed

        var text: String {
            switch self {
            case .idle, .forecasts: "Loading forecasts…"
            case let .terrain(done, total): "Loading terrain \(done)/\(total)…"
            case .preparing: "Preparing the map…"
            case .ready: "Ready"
            case .failed: "Couldn't load"
            }
        }
    }

    /// A load that takes longer than this shows which step it's waiting for.
    static let slowLoadThreshold: Duration = .seconds(45)
    /// Observed on purpose: `overlayRequest` reads it first, so its arrival must re-trigger the overlay task.
    private var renderer: OverlayRenderer?
    /// Duration of the last overlay update (scrub → image ready), for the M3 timing report.
    private(set) var lastUpdateMilliseconds: Double?

    /// Prefetch ±2 hours after each update (off in timing tests).
    @ObservationIgnored var prefetchEnabled = true
    @ObservationIgnored private let sources: DataSources
    @ObservationIgnored private var cache = OverlayCache<OverlayKey>()
    @ObservationIgnored private var noDataKeys: Set<OverlayKey> = []
    @ObservationIgnored private var windGrids: [WindGridKey: WindGrid] = [:]
    @ObservationIgnored private var prefetchTask: Task<Void, Never>?
    @ObservationIgnored private var mosaic: TerrainMosaic?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private let clock: @Sendable () -> Date

    private struct WindGridKey: Hashable {
        let model: ModelID
        let time: Date
    }

    /// `now` overrides the environment's clock (tests).
    init(environment: AppEnvironment, sources: DataSources, region: Region = .bowSummit,
         now: (@Sendable () -> Date)? = nil) {
        self.environment = environment
        self.sources = sources
        self.region = region
        self.cameraTarget = CameraTarget(region: region)
        self.mapConfiguration = MapConfiguration.make(for: environment, region: region)
        self.clock = now ?? { environment.now() }
    }

    /// A rename changes only the label; the forecasts and terrain stay loaded.
    func renameRegion(_ name: String) {
        region.name = name
    }

    /// Switches the map to another region: drops everything derived from the old one.
    /// The screen's `.task(id: region.id)` then calls `load()`. `moveCamera: false` is for an automatic switch
    /// while the user pans: the data follows the map, the map doesn't jump.
    func show(region newRegion: Region, moveCamera: Bool = true) {
        if moveCamera { cameraTarget = CameraTarget(region: newRegion) }
        guard newRegion.id != region.id else { return }
        region = newRegion
        resetForReload()
    }

    /// Retry after a failure or a stall: drops everything derived from the region and loads again.
    func retry() async {
        resetForReload()
        await load()
    }

    private func resetForReload() {
        loadTask?.cancel()
        prefetchTask?.cancel()
        loadTask = nil
        loadStage = .idle
        modelErrors = [:]
        slowLoadNotice = nil
        missingTerrainTiles = 0
        forecasts = [:]
        timeline = []
        tileRange = nil
        renderer = nil
        mosaic = nil
        overlay = nil
        overlayState = .loading
        loadError = nil
        hourIndex = 0
        cache = OverlayCache()
        noDataKeys = []
        windGrids = [:]
    }

    // MARK: Derived state

    var selectedTime: Date? {
        timeline.indices.contains(hourIndex) ? timeline[hourIndex] : nil
    }

    /// What the overlay should show now; `nil` until loading has finished.
    var overlayRequest: OverlayKey? {
        guard renderer != nil, let time = selectedTime else { return nil }
        return OverlayKey(model: model, time: time, settings: settings)
    }

    /// `overlay:<model>:<hourISO>:<hash>` or `overlay:none` (UI tests read this from the map).
    var overlayAccessibilityValue: String {
        switch overlayState {
        case .loading: "overlay:loading"
        case .noData: "overlay:none"
        case let .shown(key, hash): "overlay:\(key.model.rawValue):\(key.time.ISO8601Format()):\(hash)"
        }
    }

    /// `Model · run <date> <HH>Z · +<lead> h` (01 §Scrubber).
    var scrubberLabel: String {
        guard let time = selectedTime else { return model.displayName }
        guard let runInit = forecasts[model]?.runInit else {
            return "\(model.displayName) · latest run"
        }
        let run = runInit.formatted(Date.VerbatimFormatStyle(
            format: "\(month: .abbreviated) \(day: .defaultDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))Z",
            locale: Locale(identifier: "en_US_POSIX"), timeZone: .gmt, calendar: Calendar(identifier: .gregorian)))
        let lead = Int((time.timeIntervalSince(runInit) / 3600).rounded())
        return "\(model.displayName) · run \(run) · +\(lead) h"
    }

    /// The selected hour in the device's time zone.
    var localTimeLabel: String {
        selectedTime?.formatted(.dateTime.weekday(.abbreviated).hour().minute()) ?? ""
    }

    var dataAge: TimeInterval? {
        forecasts[model].map { clock().timeIntervalSince($0.fetchedAt) }
    }

    var dataAgeText: String {
        guard let age = dataAge else {
            if modelErrors[model] != nil { return "\(model.displayName) unavailable" }
            if loadError != nil { return "No data" }
            return loadStage == .ready ? "No data" : loadStage.text
        }
        let minutes = Int(age / 60)
        if minutes < 1 { return "Updated just now" }
        if minutes < 60 { return "Updated \(minutes) min ago" }
        return "Updated \(minutes / 60) h ago"
    }

    /// Data older than 12 h is shown in red.
    var isDataOld: Bool {
        (dataAge ?? 0) > 12 * 3600
    }

    // MARK: Loading

    /// Loads the current region once; concurrent callers share the same work.
    func load() async {
        if let loadTask { return await loadTask.value }
        let task = Task { await performLoad() }
        loadTask = task
        await task.value
    }

    private func performLoad() async {
        let region = self.region
        let range = TileRange.covering(region.bounds, zoom: SlopeWindMath.terrainZoom)
        tileRange = range
        let watchdog = Task { [weak self] in
            try? await Task.sleep(for: Self.slowLoadThreshold)
            guard let self, !Task.isCancelled, self.region.id == region.id,
                  self.loadStage != .ready, self.loadStage != .failed else { return }
            self.slowLoadNotice = "Still waiting: \(self.loadStage.text.lowercased()) Check the connection, or retry."
            log.error("Slow load at stage \(self.loadStage.text, privacy: .public)")
        }
        defer { watchdog.cancel() }

        do {
            // 1. Forecasts: every model independently; a failure is recorded, never swallowed.
            loadStage = .forecasts
            let source = sources.forecast
            var loaded: [ModelID: RegionForecast] = [:]
            var errors: [ModelID: String] = [:]
            await withTaskGroup(of: (ModelID, Result<RegionForecast, any Error>).self) { group in
                for model in ModelID.allCases {
                    group.addTask {
                        do { return (model, .success(try await source.region(region, model: model))) }
                        catch { return (model, .failure(error)) }
                    }
                }
                for await (model, result) in group {
                    switch result {
                    case let .success(forecast): loaded[model] = forecast
                    case let .failure(error):
                        errors[model] = error.localizedDescription
                        log.error("\(model.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                    }
                }
            }
            guard region.id == self.region.id, !Task.isCancelled else { return }
            forecasts = loaded
            modelErrors = errors

            // 2. Terrain: each tile retried once; a tile that still fails stays transparent instead of failing all.
            let mosaic = try await loadTerrain(range)
            guard region.id == self.region.id, !Task.isCancelled else { return }
            self.mosaic = mosaic

            // 3. GPU preparation.
            loadStage = .preparing
            let field = await Self.buildField(mosaic: mosaic, range: range)
            let renderer = try OverlayRenderer()
            try await renderer.setTerrain(field)
            // The user may have switched region meanwhile.
            guard region.id == self.region.id, !Task.isCancelled else { return }
            self.renderer = renderer

            timeline = Self.timeline(from: Array(forecasts.values), now: clock())
            hourIndex = 0
            if forecasts.isEmpty {
                loadError = environment == .fixtures && region.id != Region.bowSummit.id
                    ? "Fixture data covers Bow Summit only."
                    : "No forecast could be loaded. \(errors.values.first ?? "")"
            }
            loadStage = .ready
            log.info("Loaded \(self.forecasts.count) models, \(self.timeline.count) hours, terrain \(field.width)×\(field.height), \(self.missingTerrainTiles) tiles missing")
        } catch {
            loadStage = .failed
            loadError = error.localizedDescription
            log.error("Load failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// All tiles of the range, concurrently, each tried twice. Throws only if no tile at all could be loaded.
    private func loadTerrain(_ range: TileRange) async throws -> TerrainMosaic {
        let terrain = sources.terrain
        let total = range.xs.count * range.ys.count
        loadStage = .terrain(done: 0, total: total)
        var tiles: [ElevationTile] = []
        var failures = 0
        var lastError: (any Error)?
        await withTaskGroup(of: Result<ElevationTile, any Error>.self) { group in
            for x in range.xs {
                for y in range.ys {
                    group.addTask {
                        do { return .success(try await terrain.tile(z: range.zoom, x: x, y: y)) }
                        catch {
                            do { return .success(try await terrain.tile(z: range.zoom, x: x, y: y)) }
                            catch { return .failure(error) }
                        }
                    }
                }
            }
            for await result in group {
                switch result {
                case let .success(tile): tiles.append(tile)
                case let .failure(error):
                    failures += 1
                    lastError = error
                }
                loadStage = .terrain(done: tiles.count + failures, total: total)
            }
        }
        missingTerrainTiles = failures
        if tiles.isEmpty, let lastError { throw lastError }
        return TerrainMosaic(zoom: range.zoom, tiles: tiles)
    }

    /// Hourly instants from the current hour to the furthest model horizon.
    static func timeline(from forecasts: [RegionForecast], now: Date) -> [Date] {
        let hour = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
        return Set(forecasts.flatMap(\.times)).filter { $0 >= hour }.sorted()
    }

    // MARK: Overlay

    /// Shows the overlay for the current selection, rendering it if it isn't cached.
    func refreshOverlay() async {
        guard let key = overlayRequest, let renderer else { return }
        let start = ContinuousClock.now
        if let cached = cache.image(for: key) {
            show(cached, for: key, since: start)
        } else if noDataKeys.contains(key) {
            show(nil, for: key, since: start)
        } else {
            // While the slider is dragged, skip hours that are already superseded.
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            overlayState = .loading
            do {
                let image = try await render(key, with: renderer)
                guard !Task.isCancelled, key == overlayRequest else {
                    log.debug("Discarded a stale overlay render")
                    return
                }
                show(image, for: key, since: start)
                log.info("Overlay \(self.overlayAccessibilityValue, privacy: .public) in \(self.lastUpdateMilliseconds ?? -1) ms")
            } catch {
                loadError = error.localizedDescription
                log.error("Overlay render failed: \(error.localizedDescription, privacy: .public)")
                return
            }
        }
        if prefetchEnabled { prefetchAround(key) }
    }

    func step(by hours: Int) {
        guard !timeline.isEmpty else { return }
        hourIndex = min(max(hourIndex + hours, 0), timeline.count - 1)
    }

    private func show(_ image: OverlayImage?, for key: OverlayKey, since start: ContinuousClock.Instant) {
        overlay = image
        overlayState = image.map { .shown(key, hash: $0.hash) } ?? .noData
        let elapsed = ContinuousClock.now - start
        lastUpdateMilliseconds = Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000
    }

    /// Renders and caches one overlay; `nil` when the model has no data at that hour.
    private func render(_ key: OverlayKey, with renderer: OverlayRenderer) async throws -> OverlayImage? {
        guard let forecast = forecasts[key.model],
              let index = forecast.times.firstIndex(of: key.time) else {
            noDataKeys.insert(key)
            return nil
        }
        let gridKey = WindGridKey(model: key.model, time: key.time)
        let grid: WindGrid
        if let cached = windGrids[gridKey] {
            grid = cached
        } else {
            grid = await Self.windGrid(cells: forecast.cells, hourIndex: index, range: tileRange!)
            windGrids[gridKey] = grid
        }
        if Task.isCancelled { return nil }
        guard let image = try await renderer.render(grid, settings: key.settings) else {
            noDataKeys.insert(key)
            return nil
        }
        cache.insert(image, for: key)
        return image
    }

    /// Renders ±2 hours around the selection so scrubbing nearby is instant (04 §Concurrency).
    private func prefetchAround(_ key: OverlayKey) {
        prefetchTask?.cancel()
        guard let renderer, let index = timeline.firstIndex(of: key.time) else { return }
        let neighbours = [1, -1, 2, -2].map { index + $0 }.filter { timeline.indices.contains($0) }
        let keys = neighbours.map { OverlayKey(model: key.model, time: timeline[$0], settings: key.settings) }
        prefetchTask = Task { [weak self] in
            for neighbour in keys {
                guard !Task.isCancelled, let self else { return }
                if self.cache.contains(neighbour) || self.noDataKeys.contains(neighbour) { continue }
                _ = try? await self.render(neighbour, with: renderer)
            }
        }
    }

    // MARK: Wind arrows

    /// Wind at a coordinate for the overlay currently shown (same grid and bilinear rule as the GPU);
    /// `nil` where there's no data or no overlay.
    func displayedWind(lat: Double, lon: Double) -> WindVector? {
        guard case let .shown(key, _) = overlayState, let range = tileRange,
              let grid = windGrids[WindGridKey(model: key.model, time: key.time)] else { return nil }
        return grid.sample(lat: lat, lon: lon, range: range)
    }

    /// Changes whenever the arrows must be redrawn (new overlay, or arrows toggled).
    var arrowsVersion: String {
        arrowsOn ? overlayAccessibilityValue : "off"
    }

    // MARK: Point forecast

    func selectPoint(lat: Double, lon: Double, spotID: String? = nil) {
        pointSelection = PointSelection(lat: lat, lon: lon, spotID: spotID)
    }

    /// Index of the map's selected hour in a point forecast's time axis.
    func selectedIndex(in forecast: PointForecast) -> Int? {
        selectedTime.flatMap { forecast.times.firstIndex(of: $0) }
    }

    /// Inside the loaded region: the map's own IDW path, so chart and map agree.
    /// Outside: the point API (nearest model cell), labelled as such.
    func pointForecast(lat: Double, lon: Double) async throws -> PointForecast {
        // A point picked right after a region switch waits for that region's data.
        await loadTask?.value
        let terrain = await terrainSample(lat: lat, lon: lon)
        if region.bounds.contains(lat: lat, lon: lon), !forecasts.isEmpty {
            return PointForecast.fromRegion(lat: lat, lon: lon, forecasts: forecasts, terrain: terrain,
                                            times: timeline, filter: settings.filter)
        }
        let series = try await sources.forecast.point(lat: lat, lon: lon)
        let start = timeline.first ?? Date(timeIntervalSince1970: (clock().timeIntervalSince1970 / 3600).rounded(.down) * 3600)
        return PointForecast.fromPointAPI(lat: lat, lon: lon, series: series, terrain: terrain,
                                          from: start, filter: settings.filter)
    }

    /// Terrain at the point from the loaded mosaic, else from its 3 × 3 tile neighbourhood; `nil` if unavailable.
    private func terrainSample(lat: Double, lon: Double) async -> TerrainSample? {
        if let mosaic, let sample = try? SlopeWindMath.terrain(at: lat, lon, mosaic: mosaic) {
            return sample
        }
        let pixel = SlopeWindMath.pixel(lat: lat, lon: lon)
        let tx = pixel.x / WebMercator.tileSize, ty = pixel.y / WebMercator.tileSize
        guard let nearby = try? await sources.terrain.mosaic(zoom: SlopeWindMath.terrainZoom,
                                                             xs: (tx - 1)...(tx + 1), ys: (ty - 1)...(ty + 1)) else {
            return nil
        }
        return try? SlopeWindMath.terrain(at: lat, lon, mosaic: nearby)
    }

    // MARK: Off-main-actor work

    @concurrent
    private nonisolated static func buildField(mosaic: TerrainMosaic, range: TileRange) async -> TerrainField {
        TerrainField.build(mosaic: mosaic, range: range)
    }

    @concurrent
    private nonisolated static func windGrid(cells: [WindCell], hourIndex: Int, range: TileRange) async -> WindGrid {
        WindGrid.idw(cells: cells, hourIndex: hourIndex, range: range)
    }
}

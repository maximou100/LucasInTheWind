//
//  Glanceables.swift
//  LucasInTheWind
//
//  Forecasts for any spot, and the widget, intent and notification texts built from them.
//

import Foundation
import os

private let log = Logger(subsystem: "Max-Leclercq.LucasInTheWind", category: "glanceables")

enum GlanceError: Error, LocalizedError {
    case unknownSpot
    case noData(String)

    var errorDescription: String? {
        switch self {
        case .unknownSpot: "That spot isn't in Lucas in the Wind any more."
        case let .noData(name): "No forecast is available for \(name) right now."
        }
    }
}

extension GlanceText {
    /// Upcoming windows (all-agree preferred) starting within `horizon`, earliest first.
    static func upcomingWindows(_ forecast: PointForecast, after now: Date,
                                horizon: TimeInterval = 48 * 3600) -> [WindowSummary] {
        guard let first = forecast.times.first, let last = forecast.times.last else { return [] }
        let all = DateInterval(start: first, end: last.addingTimeInterval(3600))
        let candidates = forecast.allAgreeWindows.compactMap { FactSheet.summarise(forecast, model: nil, window: $0, day: all) }
            + forecast.models.flatMap { model in
                forecast.windows(for: model).compactMap { FactSheet.summarise(forecast, model: model, window: $0, day: all) }
            }
        return candidates
            .filter { $0.window.end >= now && $0.window.start < now.addingTimeInterval(horizon) }
            .sorted { ($0.window.start, $0.model == nil ? 0 : 1) < ($1.window.start, $1.model == nil ? 0 : 1) }
    }
}

@MainActor
final class GlanceablesService {
    /// A spot's forecast plus what the fact sheet needs about its data.
    struct SpotForecast {
        let forecast: PointForecast
        let runs: [ModelID: Date?]
        let fetchedAt: Date?
    }

    private let environment: AppEnvironment
    private let sources: DataSources
    private let spots: SpotsStore
    private let regions: RegionsStore
    private let map: MapViewModel
    let notifier: WindowNotifier
    var timeZone = TimeZone.current
    /// From Settings: display unit, notification switch and minimum window.
    var units: SpeedUnit = .kmh
    var notificationsOn = true
    var minimumWindowHours = NotificationPlanner.defaultMinimumHours
    /// Favourite spots looked at per refresh (keeps background work inside its time budget).
    static let maximumSpots = 5

    init(environment: AppEnvironment, sources: DataSources, spots: SpotsStore, regions: RegionsStore,
         map: MapViewModel, notifier: WindowNotifier) {
        self.environment = environment
        self.sources = sources
        self.spots = spots
        self.regions = regions
        self.map = map
        self.notifier = notifier
    }

    private var now: Date { environment.now() }

    /// The map's own path inside the loaded region; otherwise the (cached) region containing the spot.
    func forecast(for spot: Spot) async throws -> SpotForecast {
        if map.region.bounds.contains(lat: spot.lat, lon: spot.lon) {
            await map.load()
            if !map.forecasts.isEmpty {
                let forecast = try await map.pointForecast(lat: spot.lat, lon: spot.lon)
                return SpotForecast(forecast: forecast, runs: map.forecasts.mapValues(\.runInit),
                                    fetchedAt: map.forecasts.values.map(\.fetchedAt).min())
            }
        }
        let region = regions.region(containingLat: spot.lat, lon: spot.lon)
            ?? Region.around(lat: spot.lat, lon: spot.lon, id: "spot-\(spot.id)", name: spot.name)
        let source = sources.forecast
        var loaded: [ModelID: RegionForecast] = [:]
        await withTaskGroup(of: (ModelID, RegionForecast?).self) { group in
            for model in ModelID.allCases {
                group.addTask { (model, try? await source.region(region, model: model)) }
            }
            for await (model, forecast) in group { loaded[model] = forecast }
        }
        let forecasts = loaded.compactMapValues { $0 }
        guard !forecasts.isEmpty else { throw GlanceError.noData(spot.name) }

        let pixel = SlopeWindMath.pixel(lat: spot.lat, lon: spot.lon)
        let tx = pixel.x / WebMercator.tileSize, ty = pixel.y / WebMercator.tileSize
        let mosaic = try? await sources.terrain.mosaic(zoom: SlopeWindMath.terrainZoom,
                                                       xs: (tx - 1)...(tx + 1), ys: (ty - 1)...(ty + 1))
        let terrain = mosaic.flatMap { try? SlopeWindMath.terrain(at: spot.lat, spot.lon, mosaic: $0) }
        let forecast = PointForecast.fromRegion(lat: spot.lat, lon: spot.lon, forecasts: forecasts, terrain: terrain,
                                                times: MapViewModel.timeline(from: Array(forecasts.values), now: now),
                                                filter: map.settings.filter)
        return SpotForecast(forecast: forecast, runs: forecasts.mapValues(\.runInit),
                            fetchedAt: forecasts.values.map(\.fetchedAt).min())
    }

    func factSheet(for spot: Spot, dayOffset: Int) async throws -> FactSheet {
        let result = try await forecast(for: spot)
        return FactSheet.make(spotName: spot.name, forecast: result.forecast,
                              day: dayInterval(offset: dayOffset, from: now, timeZone: timeZone),
                              now: now, fetchedAt: result.fetchedAt, runs: result.runs, timeZone: timeZone, units: units)
    }

    /// "Wind at <spot> <day>".
    func windSummary(spotID: String, dayOffset: Int) async throws -> String {
        guard let spot = spots.spot(id: spotID) else { throw GlanceError.unknownSpot }
        return GlanceText.windAt(try await factSheet(for: spot, dayOffset: dayOffset), timeZone: timeZone)
    }

    /// "Next kite window" over favourite spots.
    func nextWindowAnswer() async -> String {
        var results: [(spotName: String, summary: WindowSummary?)] = []
        for spot in spots.favouriteSpots.prefix(Self.maximumSpots) {
            guard let result = try? await forecast(for: spot) else { continue }
            results.append((spot.name, GlanceText.upcomingWindows(result.forecast, after: now).first))
        }
        if results.isEmpty, !spots.favouriteSpots.isEmpty {
            return "No forecast is available for your favourite spots right now."
        }
        return GlanceText.nextWindowAnswer(results, timeZone: timeZone, units: units)
    }

    /// Recomputes the widget timeline for the top favourite and, if asked, notifies new windows.
    func refresh(notify: Bool) async {
        let favourites = Array(spots.favouriteSpots.prefix(Self.maximumSpots))
        var alerts: [WindowAlert] = []
        var topWindow: WindowSummary?
        for (index, spot) in favourites.enumerated() {
            guard !Task.isCancelled else { return }
            guard let result = try? await forecast(for: spot) else { continue }
            let windows = GlanceText.upcomingWindows(result.forecast, after: now)
            if index == 0 { topWindow = windows.first }
            alerts += windows.map { WindowAlert(spotID: spot.id, spotName: spot.name, summary: $0) }
        }
        do {
            try WidgetTimelineStore.write(WidgetTimeline.make(spotName: favourites.first?.name, next: topWindow,
                                                              now: now, timeZone: timeZone, units: units))
        } catch {
            log.error("Widget timeline write failed: \(error.localizedDescription, privacy: .public)")
        }
        if notify, notificationsOn {
            await notifier.deliver(alerts, now: now, timeZone: timeZone, minimumHours: minimumWindowHours, units: units)
        } else if !favourites.isEmpty, environment == .live, notificationsOn {
            // Ask once there's something to notify about; never in Fixture mode (UI tests).
            await notifier.requestAuthorizationIfNeeded()
        }
    }
}

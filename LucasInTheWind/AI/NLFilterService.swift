//
//  NLFilterService.swift
//  LucasInTheWind
//
//  "NW wind tomorrow near Lake Louise" → an editable filter (04 §AI). The model only parses the request;
//  the deterministic filter does the ranking.
//

import CoreLocation
import Foundation
import FoundationModels
import MapKit

@Generable
enum Compass: String, CaseIterable, Sendable {
    case n, ne, e, se, s, sw, w, nw

    var abbreviation: String { rawValue.uppercased() }
}

@Generable
enum DayRequest: String, CaseIterable, Sendable {
    case today, tomorrow, dayAfterTomorrow

    var offset: Int {
        switch self {
        case .today: 0
        case .tomorrow: 1
        case .dayAfterTomorrow: 2
        }
    }
}

/// The model's parse of the request (04 §AI).
@Generable
struct SpotQuery {
    @Guide(description: "Wind direction the person wants (the direction the wind comes from), if they said one.")
    var direction: Compass?
    @Guide(description: "Which day, if they said one.")
    var day: DayRequest?
    @Guide(description: "A place name they want spots near, exactly as they wrote it, if any.")
    var nearPlace: String?
    @Guide(description: "Minimum kite window length in hours, if they said one.", .range(1...12))
    var minWindowHours: Int?
}

/// The editable filter shown as chips.
struct SpotFilter: Equatable, Sendable {
    var direction: Compass?
    var day: DayRequest?
    var nearPlace: String?
    var minWindowHours: Int?

    var isEmpty: Bool { direction == nil && day == nil && nearPlace == nil && minWindowHours == nil }

    init(direction: Compass? = nil, day: DayRequest? = nil, nearPlace: String? = nil, minWindowHours: Int? = nil) {
        self.direction = direction
        self.day = day
        self.nearPlace = nearPlace
        self.minWindowHours = minWindowHours
    }

    init(_ query: SpotQuery) {
        self.init(direction: query.direction, day: query.day,
                  nearPlace: query.nearPlace?.trimmingCharacters(in: .whitespaces).nilIfEmpty,
                  minWindowHours: query.minWindowHours)
    }

    /// The deterministic parser: used when the model is unavailable, and as a cross-check in tests.
    static func parse(_ text: String) -> SpotFilter {
        let lowered = " " + text.lowercased() + " "
        var filter = SpotFilter()
        if let match = text.firstMatch(of: /\b(NE|NW|SE|SW|N|E|S|W)\b/) {
            filter.direction = Compass(rawValue: String(match.output.1).lowercased())
        } else if let match = text.lowercased().firstMatch(of: /\b(ne|nw|se|sw)\b/) {
            filter.direction = Compass(rawValue: String(match.output.1))
        } else if let spelled = CompassWords.spelled(in: text).first {
            filter.direction = Compass(rawValue: spelled.lowercased())
        }
        if lowered.contains("day after tomorrow") {
            filter.day = .dayAfterTomorrow
        } else if lowered.contains("tomorrow") {
            filter.day = .tomorrow
        } else if lowered.contains("today") || lowered.contains("tonight") {
            filter.day = .today
        }
        if let match = lowered.firstMatch(of: /(\d+)\s*(?:h\b|hr|hour)/) {
            filter.minWindowHours = Int(match.output.1)
        }
        if let match = text.firstMatch(of: /(?i)\b(?:near|around)\s+([^,.;]+?)(?:\s+(?:today|tomorrow|day after tomorrow|for|with)\b|[,.;]|$)/) {
            filter.nearPlace = String(match.output.1).trimmingCharacters(in: .whitespaces).nilIfEmpty
        }
        return filter
    }
}

extension SpotFilter {
    /// Combines the model's parse with the keyword parse: what the words say explicitly wins, the model only
    /// fills gaps, and it may not invent a window length when the request contains no number.
    static func merge(model: SpotFilter, keywords: SpotFilter, text: String) -> SpotFilter {
        let hasNumber = text.contains(/\d/)
        return SpotFilter(direction: keywords.direction ?? model.direction,
                          day: keywords.day ?? model.day,
                          nearPlace: keywords.nearPlace ?? model.nearPlace,
                          minWindowHours: keywords.minWindowHours ?? (hasNumber ? model.minWindowHours : nil))
    }
}

/// Parses requests with the on-device model when available (merged with the keyword parse), else keywords only.
struct NLFilterService: Sendable {
    /// `false` when the user turned AI search off: keywords only.
    var usesModel = true

    func parse(_ text: String) async -> SpotFilter {
        guard usesModel, case .available = SystemLanguageModel.default.availability else { return SpotFilter.parse(text) }
        do {
            let session = LanguageModelSession(instructions: """
                Turn a snowkiter's request into a filter. Only fill fields the person actually said. \
                Wind direction is where the wind comes from, as an 8-point compass.
                """)
            let response = try await session.respond(to: text, generating: SpotQuery.self,
                                                     options: GenerationOptions(toolCallingMode: .disallowed))
            return SpotFilter.merge(model: SpotFilter(response.content), keywords: SpotFilter.parse(text), text: text)
        } catch {
            return SpotFilter.parse(text)
        }
    }
}

/// A spot that matches the filter, with its best window on the requested day.
struct RankedSpot: Identifiable, Sendable {
    let spot: Spot
    let window: WindowSummary?
    let distanceKm: Double?
    var id: String { spot.id }
}

enum SpotRanking {
    /// Spots within this distance of the requested place.
    static let nearRadiusKm = 40.0

    /// The window on `day` that matches the filter (direction, length), earliest first; all-agree preferred.
    static func matchingWindow(_ forecast: PointForecast, filter: SpotFilter, day: DateInterval) -> WindowSummary? {
        var windows = forecast.allAgreeWindows.compactMap { FactSheet.summarise(forecast, model: nil, window: $0, day: day) }
        for model in forecast.models {
            windows += forecast.windows(for: model).compactMap { FactSheet.summarise(forecast, model: model, window: $0, day: day) }
        }
        return windows
            .filter { filter.direction == nil || $0.direction == filter.direction?.abbreviation }
            .filter { $0.window.hours >= (filter.minWindowHours ?? 2) }
            .min { ($0.window.start, $0.model == nil ? 0 : 1) < ($1.window.start, $1.model == nil ? 0 : 1) }
    }

    /// Spots that have a matching window first (earliest, then longest), then the rest by distance.
    static func rank(_ candidates: [RankedSpot]) -> [RankedSpot] {
        candidates.sorted { a, b in
            switch (a.window, b.window) {
            case let (wa?, wb?):
                wa.window.start != wb.window.start ? wa.window.start < wb.window.start : wa.window.hours > wb.window.hours
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): (a.distanceKm ?? .infinity) < (b.distanceKm ?? .infinity)
            }
        }
    }

    /// Resolves "near <place>": a spot or region name first (works offline), then Apple Maps search (Live only).
    @MainActor
    static func resolve(_ place: String, spots: [Spot], regions: [Region], allowNetwork: Bool) async -> CLLocationCoordinate2D? {
        if let spot = spots.first(where: { $0.name.localizedStandardContains(place) }) {
            return CLLocationCoordinate2D(latitude: spot.lat, longitude: spot.lon)
        }
        if let region = regions.first(where: { $0.name.localizedStandardContains(place) }) {
            return CLLocationCoordinate2D(latitude: region.centre.lat, longitude: region.centre.lon)
        }
        guard allowNetwork else { return nil }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = place
        request.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 51.4, longitude: -116.2),
                                            span: MKCoordinateSpan(latitudeDelta: 8, longitudeDelta: 12))
        return try? await MKLocalSearch(request: request).start().mapItems.first?.location.coordinate
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

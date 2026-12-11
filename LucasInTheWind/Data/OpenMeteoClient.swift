//
//  OpenMeteoClient.swift
//  LucasInTheWind
//

import Foundation

/// Open-Meteo request URLs (02 §A2, §A3, §A5). Parameter order is fixed so URLs are testable as strings.
enum OpenMeteoRequests {
    static let forecastBase = "https://api.open-meteo.com/v1/forecast"
    static let windVariables = "wind_speed_10m,wind_direction_10m,wind_gusts_10m,wind_speed_700hPa,wind_direction_700hPa"
    static let pointVariables = windVariables + ",temperature_2m,cloud_cover,snowfall"

    /// Region bbox request with the model's padding, native grid cells.
    static func regionURL(_ region: Region, model: ModelID) -> URL {
        let box = region.paddedBounds(for: model)
        return url(forecastBase, [
            ("bounding_box", [box.south, box.west, box.north, box.east].map(coordinate).joined(separator: ",")),
            ("hourly", windVariables),
            ("models", model.openMeteoName),
            ("forecast_hours", String(model.forecastHours)),
            ("wind_speed_unit", "ms"),
            ("timezone", "GMT"),
            ("cell_selection", "nearest"),
        ])
    }

    /// All four models at one point, in one call.
    static func pointURL(lat: Double, lon: Double) -> URL {
        url(forecastBase, [
            ("latitude", coordinate(lat)),
            ("longitude", coordinate(lon)),
            ("hourly", pointVariables),
            ("models", ModelID.allCases.map(\.openMeteoName).joined(separator: ",")),
            ("forecast_days", "7"),
            ("wind_speed_unit", "ms"),
            ("timezone", "GMT"),
        ])
    }

    static func metaURL(_ model: ModelID) -> URL {
        URL(string: "https://api.open-meteo.com/data/\(model.metaName)/static/meta.json")!
    }

    /// Four decimals (≈ 10 m), locale-independent.
    static func coordinate(_ value: Double) -> String {
        let text = String(format: "%.4f", value)
        return text == "-0.0000" ? "0.0000" : text
    }

    private static func url(_ base: String, _ query: [(String, String)]) -> URL {
        // Values contain only [A-Za-z0-9_.,-], all legal in a query string.
        URL(string: base + "?" + query.map { "\($0)=\($1)" }.joined(separator: "&"))!
    }
}

enum OpenMeteoError: Error, Equatable {
    /// HTTP 429: over the rate limit.
    case rateLimited
    /// `{"error": true, "reason": …}`.
    case api(reason: String)
    case http(status: Int)

    /// Errors that call for backing off rather than retrying (02 §A2).
    var requiresBackoff: Bool {
        switch self {
        case .rateLimited, .api: true
        case .http: false
        }
    }
}

extension OpenMeteoError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .rateLimited: "Open-Meteo's rate limit was reached. The app will retry after a pause."
        case let .api(reason): "Open-Meteo: \(reason)"
        case let .http(status): "Open-Meteo answered HTTP \(status)."
        }
    }
}

/// Raw Open-Meteo calls. Caching, budget and backoff live in `ForecastStore`.
struct OpenMeteoClient: Sendable {
    let transport: any HTTPTransport

    func regionData(_ region: Region, model: ModelID) async throws -> Data {
        try await get(OpenMeteoRequests.regionURL(region, model: model))
    }

    func pointData(lat: Double, lon: Double) async throws -> Data {
        try await get(OpenMeteoRequests.pointURL(lat: lat, lon: lon))
    }

    func runInfo(_ model: ModelID) async throws -> RunInfo {
        try OpenMeteoParser.runInfo(from: await get(OpenMeteoRequests.metaURL(model)))
    }

    private func get(_ url: URL) async throws -> Data {
        let (data, response) = try await transport.get(url)
        if response.statusCode == 429 { throw OpenMeteoError.rateLimited }
        // Error bodies are small; skip decoding multi-megabyte successes.
        if !(200..<300).contains(response.statusCode) || data.count < 4096,
           let reason = OpenMeteoParser.apiErrorReason(in: data) {
            throw OpenMeteoError.api(reason: reason)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw OpenMeteoError.http(status: response.statusCode)
        }
        return data
    }
}

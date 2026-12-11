//
//  OpenMeteoParsing.swift
//  LucasInTheWind
//

import Foundation

/// Parses Open-Meteo bounding-box responses (02 §A2) into model cells.
/// `null` stays `nil` ("no data"); it never becomes 0.
enum OpenMeteoParser {
    struct RegionGrid: Sendable {
        /// The shared hourly time axis (UTC instants).
        let times: [Date]
        let cells: [WindCell]
    }

    enum ParseError: Error, Equatable {
        case noCells
        case badTime(String)
        case seriesLengthMismatch(cell: Int, variable: String)
        case timeAxisMismatch(cell: Int)
        /// The body isn't the expected JSON; `detail` says where it failed and how the body starts.
        case unreadable(detail: String)
    }

    private struct CellResponse: Decodable {
        let latitude: Double
        let longitude: Double
        let elevation: Double
        let utcOffsetSeconds: Int
        let hourly: Hourly

        enum CodingKeys: String, CodingKey {
            case latitude, longitude, elevation, hourly
            case utcOffsetSeconds = "utc_offset_seconds"
        }
    }

    private struct Hourly: Decodable {
        let time: [String]
        let windSpeed10m: [Double?]
        let windDirection10m: [Double?]
        let windGusts10m: [Double?]
        let windSpeed700hPa: [Double?]
        let windDirection700hPa: [Double?]

        enum CodingKeys: String, CodingKey {
            case time
            case windSpeed10m = "wind_speed_10m"
            case windDirection10m = "wind_direction_10m"
            case windGusts10m = "wind_gusts_10m"
            case windSpeed700hPa = "wind_speed_700hPa"
            case windDirection700hPa = "wind_direction_700hPa"
        }
    }

    /// A multi-cell response is a JSON array; a single-cell one is a bare object.
    static func regionGrid(from data: Data) throws -> RegionGrid {
        // Outside a model's domain (seen for HRDPS over San Francisco) Open-Meteo answers 200 with an empty body.
        guard data.contains(where: { !" \n\r\t".utf8.contains($0) }) else { throw ParseError.noCells }
        let decoder = JSONDecoder()
        let responses: [CellResponse]
        do {
            // Decide by the first byte, so a bad cell inside an array reports its own error
            // instead of a misleading "expected an object" from the single-cell fallback.
            if data.first(where: { !" \n\r\t".utf8.contains($0) }) == UInt8(ascii: "[") {
                responses = try decoder.decode([CellResponse].self, from: data)
            } else {
                responses = [try decoder.decode(CellResponse.self, from: data)]
            }
        } catch let error as DecodingError {
            throw ParseError.unreadable(detail: describe(error, data: data))
        }
        guard let first = responses.first else { throw ParseError.noCells }

        let axis = first.hourly.time
        let times = try axis.map { try parseTime($0, utcOffsetSeconds: first.utcOffsetSeconds) }
        var cells: [WindCell] = []
        cells.reserveCapacity(responses.count)
        for (index, response) in responses.enumerated() {
            let hourly = response.hourly
            guard hourly.time == axis, response.utcOffsetSeconds == first.utcOffsetSeconds else {
                throw ParseError.timeAxisMismatch(cell: index)
            }
            let series: [(String, [Double?])] = [
                ("wind_speed_10m", hourly.windSpeed10m), ("wind_direction_10m", hourly.windDirection10m),
                ("wind_gusts_10m", hourly.windGusts10m), ("wind_speed_700hPa", hourly.windSpeed700hPa),
                ("wind_direction_700hPa", hourly.windDirection700hPa),
            ]
            for (name, values) in series where values.count != axis.count {
                throw ParseError.seriesLengthMismatch(cell: index, variable: name)
            }
            cells.append(WindCell(
                lat: response.latitude, lon: response.longitude, elevation: response.elevation,
                speed10: hourly.windSpeed10m, dir10: hourly.windDirection10m, gust10: hourly.windGusts10m,
                speed700: hourly.windSpeed700hPa, dir700: hourly.windDirection700hPa
            ))
        }
        return RegionGrid(times: times, cells: cells)
    }

    /// A short, specific account of a decoding failure: the field that failed and, for a body
    /// that isn't JSON at all, how it starts (e.g. an HTML page from a captive portal).
    static func describe(_ error: DecodingError, data: Data) -> String {
        func path(_ context: DecodingError.Context) -> String {
            let keys = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }
            return keys.isEmpty ? "" : " at \(keys.joined(separator: "."))"
        }
        let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        switch error {
        case let .keyNotFound(key, context):
            return "missing \(key.stringValue)\(path(context)) (\(size))"
        case let .valueNotFound(_, context):
            return "null value\(path(context)) (\(size))"
        case let .typeMismatch(_, context):
            return "unexpected value\(path(context)) (\(size))"
        case .dataCorrupted:
            let start = String(decoding: data.prefix(80), as: UTF8.self)
                .replacingOccurrences(of: "\n", with: " ")
            return data.isEmpty ? "empty response" : "not JSON (\(size)), starts “\(start)”"
        @unknown default:
            return "unreadable (\(size))"
        }
    }

    /// Parses Open-Meteo's `yyyy-MM-ddTHH:mm` local time (with the response's UTC offset) to an instant.
    static func parseTime(_ string: String, utcOffsetSeconds: Int) throws -> Date {
        let parts = string.split(whereSeparator: { "-T:".contains($0) }).map { Int($0) }
        guard parts.count == 5, let year = parts[0], let month = parts[1], let day = parts[2],
              let hour = parts[3], let minute = parts[4] else {
            throw ParseError.badTime(string)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        guard let local = calendar.date(from: components) else { throw ParseError.badTime(string) }
        return local.addingTimeInterval(-TimeInterval(utcOffsetSeconds))
    }
}

// MARK: - Point, meta and error responses

extension OpenMeteoParser {
    enum PointParseError: Error, Equatable {
        case notAnObject
        case missingTime
        case seriesLengthMismatch(String)
    }

    /// Parses a multi-model point response (02 §A3): every variable key carries a `_<model>` suffix.
    /// Models absent from the response are absent from the result; `null` stays `nil`.
    static func pointSeries(from data: Data) throws -> [ModelID: PointSeries] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hourly = root["hourly"] as? [String: Any] else {
            throw PointParseError.notAnObject
        }
        guard let axis = hourly["time"] as? [String] else { throw PointParseError.missingTime }
        let offset = (root["utc_offset_seconds"] as? NSNumber)?.intValue ?? 0
        let times = try axis.map { try parseTime($0, utcOffsetSeconds: offset) }

        func series(_ variable: String, _ model: ModelID) throws -> [Double?]? {
            let key = "\(variable)_\(model.openMeteoName)"
            guard let raw = hourly[key] as? [Any] else { return nil }
            guard raw.count == axis.count else { throw PointParseError.seriesLengthMismatch(key) }
            // NSNull (JSON null) is not an NSNumber, so it maps to nil, never 0.
            return raw.map { ($0 as? NSNumber)?.doubleValue }
        }

        let empty = [Double?](repeating: nil, count: axis.count)
        var result: [ModelID: PointSeries] = [:]
        for model in ModelID.allCases {
            guard let speed = try series("wind_speed_10m", model),
                  let direction = try series("wind_direction_10m", model) else { continue }
            result[model] = PointSeries(
                model: model, times: times, speed10: speed, dir10: direction,
                gust10: try series("wind_gusts_10m", model) ?? empty,
                speed700: try series("wind_speed_700hPa", model) ?? empty,
                dir700: try series("wind_direction_700hPa", model) ?? empty,
                temperature2m: try series("temperature_2m", model) ?? empty,
                cloudCover: try series("cloud_cover", model) ?? empty,
                snowfall: try series("snowfall", model) ?? empty
            )
        }
        return result
    }

    private struct MetaResponse: Decodable {
        let lastRunInitialisationTime: Double
        let lastRunAvailabilityTime: Double
        let dataEndTime: Double
        let updateIntervalSeconds: Double

        enum CodingKeys: String, CodingKey {
            case lastRunInitialisationTime = "last_run_initialisation_time"
            case lastRunAvailabilityTime = "last_run_availability_time"
            case dataEndTime = "data_end_time"
            case updateIntervalSeconds = "update_interval_seconds"
        }
    }

    /// Parses `/data/<meta>/static/meta.json` (Unix seconds).
    static func runInfo(from data: Data) throws -> RunInfo {
        let meta = try JSONDecoder().decode(MetaResponse.self, from: data)
        return RunInfo(
            initialisation: Date(timeIntervalSince1970: meta.lastRunInitialisationTime),
            availability: Date(timeIntervalSince1970: meta.lastRunAvailabilityTime),
            dataEnd: Date(timeIntervalSince1970: meta.dataEndTime),
            updateInterval: meta.updateIntervalSeconds
        )
    }

    private struct ErrorResponse: Decodable {
        let error: Bool
        let reason: String?
    }

    /// The reason from an `{"error": true, "reason": …}` body, or `nil` if the body isn't an API error.
    static func apiErrorReason(in data: Data) -> String? {
        guard let response = try? JSONDecoder().decode(ErrorResponse.self, from: data), response.error else {
            return nil
        }
        return response.reason ?? "unknown error"
    }

    /// The last hour at which any cell has both speed and direction.
    static func lastHourWithData(times: [Date], cells: [WindCell]) -> Date? {
        times.indices.last { hour in
            cells.contains { $0.wind(hourIndex: hour, level: .surface10m) != nil }
        }.map { times[$0] }
    }
}

extension OpenMeteoParser.ParseError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .noCells: "This model doesn’t cover this area. Pick another model."
        case let .badTime(text): "Open-Meteo sent an unreadable time “\(text)”."
        case let .seriesLengthMismatch(cell, variable): "Open-Meteo sent a short \(variable) series (cell \(cell))."
        case let .timeAxisMismatch(cell): "Open-Meteo cells disagree on the time axis (cell \(cell))."
        case let .unreadable(detail): "Open-Meteo response unreadable: \(detail)."
        }
    }
}

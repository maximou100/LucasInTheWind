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
        let decoder = JSONDecoder()
        let responses: [CellResponse]
        if let array = try? decoder.decode([CellResponse].self, from: data) {
            responses = array
        } else {
            responses = [try decoder.decode(CellResponse.self, from: data)]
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

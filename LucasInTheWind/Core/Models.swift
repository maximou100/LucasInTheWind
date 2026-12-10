//
//  Models.swift
//  LucasInTheWind
//

import Foundation

/// The four weather models the app shows.
enum ModelID: String, CaseIterable, Codable, Sendable {
    case hrdps, rdps, gdps, ecmwf

    /// The `models=` value for Open-Meteo. Never `ecmwf_ifs`: its directions are all null (02 §A1).
    var openMeteoName: String {
        switch self {
        case .hrdps: "gem_hrdps_continental"
        case .rdps: "gem_regional"
        case .gdps: "gem_global"
        case .ecmwf: "ecmwf_ifs025"
        }
    }

    /// Padding added to a region's bbox so IDW has cells on every side (02 §A2).
    var bboxPadDegrees: Double {
        switch self {
        case .hrdps: 0.03
        case .rdps: 0.12
        case .gdps: 0.2
        case .ecmwf: 0.3
        }
    }

    var forecastHours: Int {
        switch self {
        case .hrdps: 48
        case .rdps: 84
        case .gdps, .ecmwf: 120
        }
    }
}

/// Which wind level to interpolate.
enum WindLevel: Sendable {
    case surface10m
    case hPa700
}

/// One model grid cell with hourly series aligned with the forecast's time axis.
/// `nil` means "no data" (e.g. past the model horizon), never 0.
struct WindCell: Sendable {
    let lat: Double
    let lon: Double
    let elevation: Double
    let speed10: [Double?]
    let dir10: [Double?]
    let gust10: [Double?]
    let speed700: [Double?]
    let dir700: [Double?]

    /// Speed and direction for an hour, or `nil` unless both are present.
    func wind(hourIndex: Int, level: WindLevel) -> (speed: Double, fromDeg: Double)? {
        let (speeds, dirs) = switch level {
        case .surface10m: (speed10, dir10)
        case .hPa700: (speed700, dir700)
        }
        guard speeds.indices.contains(hourIndex), dirs.indices.contains(hourIndex),
              let speed = speeds[hourIndex], let dir = dirs[hourIndex] else { return nil }
        return (speed, dir)
    }
}

/// A wind vector: `u` east, `v` north, m/s (direction of motion).
struct WindVector: Sendable, Equatable {
    let u: Double
    let v: Double

    var speed: Double { hypot(u, v) }
}

/// Integer pixel in global Web Mercator pixel space at a zoom level.
struct GlobalPixel: Sendable, Hashable {
    let x: Int
    let y: Int
}

/// Terrain at one z12 pixel (03 §2).
struct TerrainSample: Sendable {
    let elevation: Double
    let slopeDeg: Double
    /// Azimuth the slope faces, degrees clockwise from north; `nil` on a zero gradient.
    let aspectDeg: Double?
    /// Downslope unit vector (east, north); (0, 0) on a zero gradient.
    let downE: Double
    let downN: Double
}

/// Wind projected onto a slope (03 §3).
struct SlopeWind: Sendable {
    let u: Double
    let v: Double
    let speed: Double
    /// > 0: blowing uphill.
    let up: Double
    /// > 0: coming from the left when facing uphill.
    let cross: Double
    /// Angle between the wind's motion and straight uphill; `nil` when flat or calm.
    let offUpslopeDeg: Double?
    let flat: Bool
    let kiteMatch: Bool
}

/// The rider's kite filter (03 §6). Defaults match the goldens.
struct KiteFilter: Codable, Sendable, Equatable {
    var minSpeed = 4.0
    var maxSpeed = 10.0
    var minSlope = 5.0
    var maxSlope = 30.0
    var maxOffUpslope = 60.0
}

/// Agreement between models at one hour (03 §7).
enum Agreement: String, Sendable {
    case notAvailable = "n/a"
    case low
    case medium
    case high
}

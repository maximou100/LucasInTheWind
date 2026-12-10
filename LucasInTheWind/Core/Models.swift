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

    /// The `/data/<meta>/static/meta.json` name (02 §A5). RDPS and GDPS metas are often stale.
    var metaName: String {
        switch self {
        case .hrdps: "cmc_gem_hrdps"
        case .rdps: "cmc_gem_rdps"
        case .gdps: "cmc_gem_gdps"
        case .ecmwf: "ecmwf_ifs025"
        }
    }

    /// How often a new run appears, so how often a refresh can bring anything new (02 §A2).
    var refreshInterval: TimeInterval {
        switch self {
        case .hrdps, .rdps, .ecmwf: 6 * 3600
        case .gdps: 12 * 3600
        }
    }

    /// Effective grid spacing, measured from the fixture cell counts; used only to estimate call cost.
    var effectiveGridSpacingKm: Double {
        switch self {
        case .hrdps: 2.5
        case .rdps: 10
        case .gdps: 12.2
        case .ecmwf: 21.9
        }
    }

    var displayName: String {
        switch self {
        case .hrdps: "HRDPS"
        case .rdps: "RDPS"
        case .gdps: "GDPS"
        case .ecmwf: "ECMWF"
        }
    }
}

/// A latitude/longitude rectangle in degrees.
struct BoundingBox: Codable, Sendable, Hashable {
    let south: Double
    let west: Double
    let north: Double
    let east: Double

    func contains(lat: Double, lon: Double) -> Bool {
        (south...north).contains(lat) && (west...east).contains(lon)
    }

    /// Approximate area in km², from the equirectangular metric at the box's centre.
    var areaKm2: Double {
        let midLat = (south + north) / 2
        let height = Equirectangular.km(lat1: south, lon1: west, lat2: north, lon2: west)
        let width = Equirectangular.km(lat1: midLat, lon1: west, lat2: midLat, lon2: east)
        return height * width
    }
}

/// A rectangle the app fetches forecasts and terrain for (01 §4).
struct Region: Codable, Sendable, Hashable, Identifiable {
    /// Stable, file-name-safe id (used in cache paths).
    let id: String
    var name: String
    let bounds: BoundingBox

    /// The fixture region (Fixtures.bundle/README.md).
    static let bowSummit = Region(
        id: "bow-summit", name: "Bow Summit",
        bounds: BoundingBox(south: 51.55, west: -116.65, north: 51.80, east: -116.25)
    )

    /// The request bbox for a model: latitude padded by the model's pad, longitude by 1.6× that (02 §A2).
    func paddedBounds(for model: ModelID) -> BoundingBox {
        let padLat = model.bboxPadDegrees
        let padLon = padLat * 1.6
        return BoundingBox(south: bounds.south - padLat, west: bounds.west - padLon,
                           north: bounds.north + padLat, east: bounds.east + padLon)
    }
}

/// One model's cells over a region.
struct RegionForecast: Sendable {
    let model: ModelID
    let region: Region
    /// Hourly UTC instants; every cell series is aligned with this axis.
    let times: [Date]
    let cells: [WindCell]
    /// Model run initialisation, or `nil` when the meta file can't be trusted (label the run "latest").
    let runInit: Date?
    let fetchedAt: Date
}

/// One model's hourly series at a point (02 §A3).
struct PointSeries: Sendable {
    let model: ModelID
    let times: [Date]
    let speed10: [Double?]
    let dir10: [Double?]
    let gust10: [Double?]
    let speed700: [Double?]
    let dir700: [Double?]
    let temperature2m: [Double?]
    let cloudCover: [Double?]
    let snowfall: [Double?]
}

/// A model's latest run, from Open-Meteo's meta.json (02 §A5).
struct RunInfo: Codable, Sendable, Equatable {
    let initialisation: Date
    let availability: Date
    let dataEnd: Date
    let updateInterval: TimeInterval

    /// The meta-trust rule: trust a meta file only if its data end reaches the last hour
    /// that actually has data in the forecast received. Stale metas (RDPS/GDPS) fail this.
    func isTrusted(lastHourWithData: Date?) -> Bool {
        guard let lastHourWithData else { return false }
        return dataEnd >= lastHourWithData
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

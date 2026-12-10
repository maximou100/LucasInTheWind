//
//  PointForecast.swift
//  LucasInTheWind
//
//  Everything the point sheet shows for one location (01 §2), computed deterministically.
//  Inside a loaded region it uses the map's own path (IDW over the region's cells + the z12 terrain),
//  so the chart and the map always agree (02 §A3).
//

import Foundation

/// One model at one hour at the point. A missing hour is `nil` in `ModelPointSeries.hours`, never zeros.
struct PointHour: Sendable {
    let time: Date
    let wind: WindVector
    /// Meteorological direction the wind comes from, degrees clockwise from north.
    let fromDeg: Double
    let gust: Double?
    /// Projection on the slope; `nil` when the terrain at the point is unknown.
    let slope: SlopeWind?

    var speed: Double { wind.speed }
}

struct ModelPointSeries: Sendable {
    let model: ModelID
    /// Aligned with `PointForecast.times`.
    let hours: [PointHour?]

    /// Kite-filter flag per hour; `nil` where there's no data (or no terrain), which breaks windows.
    var kiteFlags: [Bool?] { hours.map { $0?.slope?.kiteMatch } }
}

/// A kite window: inclusive first and last hour.
struct KiteWindow: Sendable, Hashable {
    let start: Date
    let end: Date

    var hours: Int { Int((end.timeIntervalSince(start) / 3600).rounded()) + 1 }
}

struct PointForecast: Sendable {
    enum Method: Sendable, Equatable {
        /// IDW from the loaded region's model cells: identical to the map.
        case regionIDW
        /// Open-Meteo point request, nearest model cell (outside any loaded region).
        case pointAPI
    }

    let lat: Double
    let lon: Double
    let terrain: TerrainSample?
    let method: Method
    let times: [Date]
    let series: [ModelID: ModelPointSeries]

    /// Models in display order that have at least one hour of data.
    var models: [ModelID] {
        ModelID.allCases.filter { model in series[model]?.hours.contains { $0 != nil } == true }
    }

    func hour(_ model: ModelID, at index: Int) -> PointHour? {
        guard let hours = series[model]?.hours, hours.indices.contains(index) else { return nil }
        return hours[index]
    }

    /// Model agreement at one hour (03 §7).
    func agreement(at index: Int) -> Agreement {
        let hours = ModelID.allCases.map { hour($0, at: index) }
        return SlopeWindMath.agreement(ups: hours.map { $0?.slope?.up }, speeds: hours.map { $0?.slope == nil ? nil : $0?.speed })
    }

    func windows(for model: ModelID) -> [KiteWindow] {
        kiteWindows(SlopeWindMath.windows(flags: series[model]?.kiteFlags ?? []))
    }

    /// Windows where every model with data matches (and at least two have data).
    var allAgreeWindows: [KiteWindow] {
        let flags = SlopeWindMath.allAgreeFlags(perModelFlags: ModelID.allCases.compactMap { series[$0]?.kiteFlags })
        return kiteWindows(SlopeWindMath.windows(flags: flags))
    }

    private func kiteWindows(_ ranges: [ClosedRange<Int>]) -> [KiteWindow] {
        ranges.map { KiteWindow(start: times[$0.lowerBound], end: times[$0.upperBound]) }
    }

    // MARK: Building

    /// The map's method: IDW over each region forecast's cells at every hour of `times`.
    static func fromRegion(lat: Double, lon: Double, forecasts: [ModelID: RegionForecast],
                           terrain: TerrainSample?, times: [Date], filter: KiteFilter = KiteFilter()) -> PointForecast {
        var series: [ModelID: ModelPointSeries] = [:]
        for (model, forecast) in forecasts {
            let indexByTime = Dictionary(forecast.times.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            let hours: [PointHour?] = times.map { time in
                guard let index = indexByTime[time],
                      let wind = SlopeWindMath.idw(cells: forecast.cells, hourIndex: index, lat: lat, lon: lon) else {
                    return nil
                }
                let gust = SlopeWindMath.idwGust(cells: forecast.cells, hourIndex: index, lat: lat, lon: lon)
                return makeHour(time: time, wind: wind, gust: gust, terrain: terrain, filter: filter)
            }
            series[model] = ModelPointSeries(model: model, hours: hours)
        }
        return PointForecast(lat: lat, lon: lon, terrain: terrain, method: .regionIDW, times: times, series: series)
    }

    /// Outside any loaded region: the point API's nearest-cell series.
    static func fromPointAPI(lat: Double, lon: Double, series pointSeries: [ModelID: PointSeries],
                             terrain: TerrainSample?, from start: Date, filter: KiteFilter = KiteFilter()) -> PointForecast {
        let times = Set(pointSeries.values.flatMap(\.times)).filter { $0 >= start }.sorted()
        var series: [ModelID: ModelPointSeries] = [:]
        for (model, point) in pointSeries {
            let indexByTime = Dictionary(point.times.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            let hours: [PointHour?] = times.map { time in
                guard let i = indexByTime[time], let speed = point.speed10[i], let dir = point.dir10[i] else { return nil }
                return makeHour(time: time, wind: SlopeWindMath.uv(speed: speed, fromDeg: dir),
                                gust: point.gust10[i], terrain: terrain, filter: filter)
            }
            series[model] = ModelPointSeries(model: model, hours: hours)
        }
        return PointForecast(lat: lat, lon: lon, terrain: terrain, method: .pointAPI, times: times, series: series)
    }

    private static func makeHour(time: Date, wind: WindVector, gust: Double?, terrain: TerrainSample?,
                                 filter: KiteFilter) -> PointHour {
        PointHour(time: time, wind: wind, fromDeg: SlopeWindMath.fromDegrees(wind), gust: gust,
                  slope: terrain.map { SlopeWindMath.slopeWind(u: wind.u, v: wind.v, terrain: $0, filter: filter) })
    }
}

extension SlopeWindMath {
    /// Meteorological "from" direction of a wind vector, in [0, 360).
    static func fromDegrees(_ wind: WindVector) -> Double {
        let degrees = Angle.degrees(atan2(-wind.u, -wind.v))
        return (degrees + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Gust at a point: the same IDW (k = 4, power 2) on the scalar gust of cells that report one.
    static func idwGust(cells: [WindCell], hourIndex: Int, lat: Double, lon: Double) -> Double? {
        var nearest: [(dist: Double, index: Int, gust: Double)] = []
        for (index, cell) in cells.enumerated() {
            guard cell.gust10.indices.contains(hourIndex), let gust = cell.gust10[hourIndex] else { continue }
            nearest.append((Equirectangular.km(lat1: lat, lon1: lon, lat2: cell.lat, lon2: cell.lon), index, gust))
        }
        nearest.sort { ($0.dist, $0.index) < ($1.dist, $1.index) }
        let k = nearest.prefix(idwNeighbours)
        guard let first = k.first else { return nil }
        if first.dist < idwExactMatchKm { return first.gust }
        let weights = k.map { 1.0 / ($0.dist * $0.dist) }
        return zip(weights, k).map { $0 * $1.gust }.reduce(0, +) / weights.reduce(0, +)
    }

    /// 8-point compass name for an azimuth (N, NE, E, …).
    static func compass8(_ degrees: Double) -> String {
        let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let index = Int(((degrees.truncatingRemainder(dividingBy: 360) + 360 + 22.5) / 45).rounded(.down)) % 8
        return names[index]
    }
}

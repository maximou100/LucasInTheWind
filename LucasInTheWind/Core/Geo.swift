//
//  Geo.swift
//  LucasInTheWind
//
//  Expressions keep the reference implementation's evaluation order so results match it bit for bit.
//

import Foundation

enum Angle {
    static func radians(_ degrees: Double) -> Double { degrees * (Double.pi / 180.0) }
    static func degrees(_ radians: Double) -> Double { radians * (180.0 / Double.pi) }
}

/// Web Mercator in global pixel space (256-px tiles).
enum WebMercator {
    static let tileSize = 256
    static let earthRadius = 6378137.0

    /// Width of the world in pixels at `zoom`.
    static func worldPixels(zoom: Int) -> Double {
        Double(tileSize * (1 << zoom))
    }

    static func globalPixel(lat: Double, lon: Double, zoom: Int) -> (x: Double, y: Double) {
        let n = worldPixels(zoom: zoom)
        let x = (lon + 180.0) / 360.0 * n
        let phi = Angle.radians(lat)
        let y = (1.0 - log(tan(phi) + 1.0 / cos(phi)) / Double.pi) / 2.0 * n
        return (x, y)
    }

    /// Latitude of a (fractional) global pixel row.
    static func latitude(globalPixelY y: Double, zoom: Int) -> Double {
        let n = worldPixels(zoom: zoom)
        return Angle.degrees(atan(sinh(Double.pi * (1.0 - 2.0 * y / n))))
    }

    /// Ground metres per pixel at a latitude.
    static func metresPerPixel(lat: Double, zoom: Int) -> Double {
        cos(Angle.radians(lat)) * 2.0 * Double.pi * earthRadius / worldPixels(zoom: zoom)
    }

    /// Metres per pixel at the centre of a pixel row (03 §2.3).
    static func metresPerPixel(row: Int, zoom: Int) -> Double {
        metresPerPixel(lat: latitude(globalPixelY: Double(row) + 0.5, zoom: zoom), zoom: zoom)
    }
}

/// Equirectangular distances, fine at region scale (< 200 km).
enum Equirectangular {
    /// Kilometres between two points; the cosine uses the mid-latitude of this pair (03 §4).
    static func km(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let mid = Angle.radians((lat1 + lat2) / 2)
        let dx = (lon2 - lon1) * cos(mid) * 111.320
        let dy = (lat2 - lat1) * 110.574
        return hypot(dx, dy)
    }
}

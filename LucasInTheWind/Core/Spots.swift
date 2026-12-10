//
//  Spots.swift
//  LucasInTheWind
//

import Foundation

/// A named place: one of the 80 seed spots or a user pin (01 §3). Local only, never shared.
struct Spot: Codable, Sendable, Hashable, Identifiable {
    let id: String
    var name: String
    let lat: Double
    let lon: Double
    /// User-added pins can be renamed and deleted; seed spots can't.
    var isUserPin: Bool = false

    /// Distance in km (equirectangular, fine at regional scale).
    func distanceKm(toLat lat: Double, lon: Double) -> Double {
        Equirectangular.km(lat1: lat, lon1: lon, lat2: self.lat, lon2: self.lon)
    }
}

enum SpotSeed {
    private struct File: Decodable {
        struct Entry: Decodable {
            let id: String
            let name: String
            let lat: Double
            let lon: Double
        }
        let spots: [Entry]
    }

    /// Parses `spots-seed.json` (name + coordinates only).
    static func spots(from data: Data) throws -> [Spot] {
        try JSONDecoder().decode(File.self, from: data).spots.map {
            Spot(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon)
        }
    }
}

extension Region {
    /// Default region size around a spot (01 §4) and the maximum allowed.
    static let defaultSideKm = 40.0
    static let maximumSideKm = 80.0

    /// A square region centred on a point, `sideKm` on each side (capped at 80 km).
    static func around(lat: Double, lon: Double, sideKm: Double = defaultSideKm, id: String, name: String) -> Region {
        let half = min(sideKm, maximumSideKm) / 2
        let dLat = half / 110.574
        let dLon = half / (111.320 * cos(Angle.radians(lat)))
        return Region(id: id, name: name,
                      bounds: BoundingBox(south: lat - dLat, west: lon - dLon, north: lat + dLat, east: lon + dLon))
    }

    var centre: (lat: Double, lon: Double) {
        ((bounds.south + bounds.north) / 2, (bounds.west + bounds.east) / 2)
    }

    /// Width × height in km.
    var sizeKm: (width: Double, height: Double) {
        let c = centre
        return (Equirectangular.km(lat1: c.lat, lon1: bounds.west, lat2: c.lat, lon2: bounds.east),
                Equirectangular.km(lat1: bounds.south, lon1: c.lon, lat2: bounds.north, lon2: c.lon))
    }
}

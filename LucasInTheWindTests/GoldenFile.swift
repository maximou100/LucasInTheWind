//
//  GoldenFile.swift
//  LucasInTheWindTests
//
//  Decodable mirror of Handover/golden/golden-v1.json (produced by tools/reference_slopewind.py).
//

import Foundation
@testable import LucasInTheWind

struct Golden: Decodable {
    let constants: [String: Double]
    let tolerances: [String: Double]
    let synthetic: [SyntheticCase]
    let samples: [Sample]
    let uniformWind: [UniformCase]
    let facts: Facts
    let coverageCensus: [String: Int]

    enum CodingKeys: String, CodingKey {
        case constants, tolerances, synthetic, samples, facts
        case uniformWind = "uniform_wind"
        case coverageCensus = "coverage_census"
    }

    static func load() throws -> Golden {
        try JSONDecoder().decode(Golden.self, from: Data(contentsOf: ProjectPaths.golden))
    }

    struct SyntheticCase: Decodable {
        let name: String
        let input: Input
        let expected: Expected

        struct Input: Decodable {
            let downE, downN, slopeDeg, speed, fromDeg: Double
            enum CodingKeys: String, CodingKey {
                case speed
                case downE = "down_e", downN = "down_n", slopeDeg = "slope_deg", fromDeg = "from_deg"
            }
        }

        struct Expected: Decodable {
            let u, v, up, cross: Double
            let flat, kiteMatch: Bool
            enum CodingKeys: String, CodingKey {
                case u, v, up, cross, flat
                case kiteMatch = "kite_match"
            }
        }
    }

    struct Terrain: Decodable {
        let pixel: [Int]
        let elevationM, metresPerPx, slopeDeg: Double
        let aspectDeg: Double?
        let downE, downN: Double
        enum CodingKeys: String, CodingKey {
            case pixel
            case elevationM = "elevation_m", metresPerPx = "metres_per_px", slopeDeg = "slope_deg"
            case aspectDeg = "aspect_deg", downE = "down_e", downN = "down_n"
        }
    }

    struct SlopeWindResult: Decodable {
        let u, v, speed, up, cross: Double
        let offUpslopeDeg: Double?
        let flat, kiteMatch: Bool
        enum CodingKeys: String, CodingKey {
            case u, v, speed, up, cross, flat
            case offUpslopeDeg = "off_upslope_deg", kiteMatch = "kite_match"
        }
    }

    struct Sample: Decodable {
        let name: String
        let lat, lon: Double
        let terrain: Terrain
        let wind: [WindEntry]
    }

    struct WindEntry: Decodable {
        let model: String
        let hourIndex: Int
        let timeUtc: String
        /// `nil` where the golden is `null` (no data).
        let result: SlopeWindResult?
        enum CodingKeys: String, CodingKey {
            case model, result
            case hourIndex = "hour_index", timeUtc = "time_utc"
        }
    }

    struct UniformCase: Decodable {
        let sample: String
        let speed, fromDeg: Double
        let result: SlopeWindResult
        enum CodingKeys: String, CodingKey {
            case sample, speed, result
            case fromDeg = "from_deg"
        }
    }

    struct Facts: Decodable {
        let agreement: [AgreementCase]
        let windows: [WindowCase]
        let allAgree: [AllAgreeCase]
        enum CodingKeys: String, CodingKey {
            case agreement, windows
            case allAgree = "all_agree"
        }
    }

    struct AgreementCase: Decodable {
        let name: String
        let ups, speeds: [Double?]
        let expected: String
    }

    struct WindowCase: Decodable {
        let name: String
        let flags: [Bool?]
        let minHours: Int
        let expected: [[Int]]
        enum CodingKeys: String, CodingKey {
            case name, flags, expected
            case minHours = "min_hours"
        }
    }

    struct AllAgreeCase: Decodable {
        let perModelFlags: [[Bool?]]
        let expected: [Bool?]
        enum CodingKeys: String, CodingKey {
            case expected
            case perModelFlags = "per_model_flags"
        }
    }
}

/// Fixture data decoded by the app's own decoder and parser, read from Handover/ on disk.
enum FixtureData {
    static func mosaic(zoom: Int = SlopeWindMath.terrainZoom) throws -> TerrainMosaic {
        let zoomDir = ProjectPaths.fixtures.appending(path: "terrain/\(zoom)", directoryHint: .isDirectory)
        let fm = FileManager.default
        var tiles: [ElevationTile] = []
        for xName in try fm.contentsOfDirectory(atPath: zoomDir.path(percentEncoded: false)) {
            guard let x = Int(xName) else { continue }
            let xDir = zoomDir.appending(path: xName, directoryHint: .isDirectory)
            for file in try fm.contentsOfDirectory(atPath: xDir.path(percentEncoded: false)) {
                guard file.hasSuffix(".png"), let y = Int(file.dropLast(4)) else { continue }
                let data = try Data(contentsOf: xDir.appending(path: file))
                tiles.append(try ElevationTile(z: zoom, x: x, y: y, terrariumPNG: data))
            }
        }
        return TerrainMosaic(zoom: zoom, tiles: tiles)
    }

    static func region(_ model: ModelID) throws -> OpenMeteoParser.RegionGrid {
        let url = ProjectPaths.fixtures.appending(path: "openmeteo/region-\(model.openMeteoName).json")
        return try OpenMeteoParser.regionGrid(from: Data(contentsOf: url))
    }
}

//
//  TerrainTileClient.swift
//  LucasInTheWind
//

import Foundation

/// AWS Terrain Tiles, terrarium encoding (02 §B).
enum TerrainTileRequests {
    static func url(z: Int, x: Int, y: Int) -> URL {
        URL(string: "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/\(z)/\(x)/\(y).png")!
    }
}

enum TerrainTileError: Error, Equatable {
    case http(status: Int)
}

/// Fetches terrarium tiles, caches the PNGs on disk forever (terrain doesn't change),
/// and keeps recently decoded tiles in memory.
actor TerrainTileStore: TerrainSource {
    private struct Key: Hashable {
        let z: Int, x: Int, y: Int
    }

    /// ≈ 256 KB each decoded; 200 tiles ≈ 50 MB.
    static let memoryLimit = 200

    private let transport: any HTTPTransport
    private let directory: URL
    private var memory: [Key: ElevationTile] = [:]
    private var recency: [Key] = []

    /// `directory` is `Application Support/Cache/terrain`; files are `z/x/y.png`.
    init(transport: any HTTPTransport, directory: URL) {
        self.transport = transport
        self.directory = directory
    }

    func fileURL(z: Int, x: Int, y: Int) -> URL {
        directory.appending(path: "\(z)/\(x)/\(y).png")
    }

    func tile(z: Int, x: Int, y: Int) async throws -> ElevationTile {
        let key = Key(z: z, x: x, y: y)
        if let tile = memory[key] {
            touch(key)
            return tile
        }
        let file = fileURL(z: z, x: x, y: y)
        let png: Data
        if let cached = try? Data(contentsOf: file) {
            png = cached
        } else {
            let (data, response) = try await transport.get(TerrainTileRequests.url(z: z, x: x, y: y))
            guard response.statusCode == 200 else { throw TerrainTileError.http(status: response.statusCode) }
            // Decode before caching so a corrupt download never lands on disk.
            _ = try ElevationTile(z: z, x: x, y: y, terrariumPNG: data)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            png = data
        }
        let tile = try ElevationTile(z: z, x: x, y: y, terrariumPNG: png)
        memory[key] = tile
        touch(key)
        return tile
    }

    private func touch(_ key: Key) {
        recency.removeAll { $0 == key }
        recency.append(key)
        while recency.count > Self.memoryLimit {
            memory[recency.removeFirst()] = nil
        }
    }
}

//
//  ElevationTile.swift
//  LucasInTheWind
//

import Foundation
import CoreGraphics
import ImageIO

/// One 256 × 256 terrarium tile decoded to metres. Row 0 is the tile's north edge.
struct ElevationTile: Sendable {
    static let size = WebMercator.tileSize

    let z: Int
    let x: Int
    let y: Int
    /// Row-major elevations in metres. Float is exact here: terrarium has 1/256 m steps below 2^16 m.
    let heights: [Float]

    enum DecodeError: Error, Equatable {
        case notAnImage
        case unexpectedSize(width: Int, height: Int)
        case unsupportedPixelFormat(String)
        case translucentPixel(x: Int, y: Int)
    }

    init(z: Int, x: Int, y: Int, heights: [Float]) {
        precondition(heights.count == Self.size * Self.size, "a tile has 256 × 256 heights")
        self.z = z
        self.x = x
        self.y = y
        self.heights = heights
    }

    /// Decodes a terrarium PNG: elevation = R·256 + G + B/256 − 32768.
    /// Reads ImageIO's raw decoded samples (never draws into a context, which could colour-convert;
    /// see 02 §B) and honours bytesPerRow, bitsPerPixel, alpha placement and byte order.
    init(z: Int, x: Int, y: Int, terrariumPNG data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw DecodeError.notAnImage
        }
        guard image.width == Self.size, image.height == Self.size else {
            throw DecodeError.unexpectedSize(width: image.width, height: image.height)
        }
        guard image.colorSpace?.model == .rgb, image.bitsPerComponent == 8,
              let pixelData = image.dataProvider?.data else {
            throw DecodeError.unsupportedPixelFormat("need 8-bit RGB samples")
        }
        let layout = try Self.channelLayout(of: image)

        let bytesPerRow = image.bytesPerRow
        let bytesPerPixel = image.bitsPerPixel / 8
        guard CFDataGetLength(pixelData) >= bytesPerRow * (Self.size - 1) + bytesPerPixel * Self.size,
              let bytes = CFDataGetBytePtr(pixelData) else {
            throw DecodeError.unsupportedPixelFormat("pixel buffer is too short")
        }

        var heights = [Float](repeating: 0, count: Self.size * Self.size)
        for py in 0..<Self.size {
            let row = bytes + py * bytesPerRow
            for px in 0..<Self.size {
                let pixel = row + px * bytesPerPixel
                // Premultiplied samples are only trustworthy when opaque.
                if let alpha = layout.premultipliedAlpha, pixel[alpha] != 255 {
                    throw DecodeError.translucentPixel(x: px, y: py)
                }
                let r = Double(pixel[layout.red])
                let g = Double(pixel[layout.green])
                let b = Double(pixel[layout.blue])
                heights[py * Self.size + px] = Float(r * 256 + g + b / 256 - 32768)
            }
        }
        self.init(z: z, x: x, y: y, heights: heights)
    }

    /// Height at a pixel inside this tile.
    func height(px: Int, py: Int) -> Float {
        heights[py * Self.size + px]
    }

    /// Byte offsets of R, G, B (and premultiplied alpha, if any) within one pixel.
    private struct ChannelLayout {
        let red: Int
        let green: Int
        let blue: Int
        let premultipliedAlpha: Int?
    }

    private static func channelLayout(of image: CGImage) throws -> ChannelLayout {
        let alpha = image.alphaInfo
        let little = image.byteOrderInfo == .order32Little
        switch image.bitsPerPixel {
        case 24:
            guard alpha == .none, !little else {
                throw DecodeError.unsupportedPixelFormat("24 bpp with alpha \(alpha.rawValue)")
            }
            return ChannelLayout(red: 0, green: 1, blue: 2, premultipliedAlpha: nil)
        case 32:
            let alphaFirst: Bool
            switch alpha {
            case .first, .premultipliedFirst, .noneSkipFirst: alphaFirst = true
            case .last, .premultipliedLast, .noneSkipLast: alphaFirst = false
            default:
                throw DecodeError.unsupportedPixelFormat("32 bpp with alpha \(alpha.rawValue)")
            }
            let premultiplied = alpha == .premultipliedFirst || alpha == .premultipliedLast
            // Big-endian (or default) order: memory is [A]RGB / RGB[A]. Little-endian reverses the word.
            let (r, g, b, a) = switch (alphaFirst, little) {
            case (true, false): (1, 2, 3, 0)
            case (false, false): (0, 1, 2, 3)
            case (true, true): (2, 1, 0, 3)
            case (false, true): (3, 2, 1, 0)
            }
            return ChannelLayout(red: r, green: g, blue: b, premultipliedAlpha: premultiplied ? a : nil)
        default:
            throw DecodeError.unsupportedPixelFormat("\(image.bitsPerPixel) bpp")
        }
    }
}

/// All elevation tiles of one zoom level, addressed by global pixel.
struct TerrainMosaic: Sendable {
    struct MissingTile: Error, Equatable {
        let z: Int
        let x: Int
        let y: Int
    }

    let zoom: Int
    private let tiles: [GlobalPixel: ElevationTile]

    init(zoom: Int, tiles: [ElevationTile]) {
        self.zoom = zoom
        var byKey: [GlobalPixel: ElevationTile] = [:]
        for tile in tiles where tile.z == zoom {
            byKey[GlobalPixel(x: tile.x, y: tile.y)] = tile
        }
        self.tiles = byKey
    }

    var tileCount: Int { tiles.count }

    /// Elevation at a global pixel. Throws rather than clamping when the pixel's tile is absent (03 §2.5).
    func height(gx: Int, gy: Int) throws(MissingTile) -> Double {
        let size = ElevationTile.size
        let tx = gx.floorDiv(size), ty = gy.floorDiv(size)
        guard let tile = tiles[GlobalPixel(x: tx, y: ty)] else {
            throw MissingTile(z: zoom, x: tx, y: ty)
        }
        return Double(tile.height(px: gx - tx * size, py: gy - ty * size))
    }
}

private extension Int {
    /// Floor division (rounds toward −∞), like Python's `//`.
    func floorDiv(_ divisor: Int) -> Int {
        let q = self / divisor
        return (self % divisor != 0 && (self < 0) != (divisor < 0)) ? q - 1 : q
    }
}

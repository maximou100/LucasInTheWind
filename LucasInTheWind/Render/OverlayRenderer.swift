//
//  OverlayRenderer.swift
//  LucasInTheWind
//
//  Metal compute on a dedicated serial queue: terrain field + wind grid → overlay image (03 §8–9).
//

import CoreGraphics
import CryptoKit
import Foundation
import Metal

enum OverlayMode: String, CaseIterable, Sendable, Hashable {
    case upDown
    case cross

    var title: String {
        switch self {
        case .upDown: "Up/Down"
        case .cross: "Cross"
        }
    }
}

/// Everything besides the wind that changes the overlay's pixels.
struct OverlaySettings: Sendable, Hashable {
    var mode: OverlayMode = .upDown
    /// Off by default (user decision, 2026-12-11): with it on, most terrain is dimmed to 25% and the map reads as empty.
    var kiteFilterOn = false
    var filter = KiteFilter()
    /// |component| at which the colour is full, adjustable 4–20. 6 m/s rather than the spec's 10 (user decision,
    /// 2026-12-11) so typical 4–8 m/s winds read clearly.
    var fullScale = AppSettings.defaultFullScale
}

/// A rendered overlay: the image for MapLibre plus a hash of its bytes (exposed to UI tests).
struct OverlayImage: @unchecked Sendable {
    // CGImage is immutable, so sharing it across concurrency domains is safe.
    let image: CGImage
    let hash: String
    let byteCount: Int
}

/// Must match `OverlayParams` in SlopeWindKernel.metal.
private struct OverlayParams {
    var width: UInt32
    var height: UInt32
    var windWidth: UInt32
    var windHeight: UInt32
    var mode: UInt32
    var kiteFilterOn: UInt32
    var fullScale: Float
    var minSpeed: Float
    var maxSpeed: Float
    var minSlope: Float
    var maxSlope: Float
    var maxOffUpslope: Float
    var flatSlope: Float
}

enum OverlayRendererError: Error, Equatable {
    case metalUnavailable
    case noTerrain
    case commandFailed(String)
}

actor OverlayRenderer {
    private let queue = DispatchSerialQueue(label: "LucasInTheWind.overlay-renderer")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let device: any MTLDevice
    private let commandQueue: any MTLCommandQueue
    private let colorPipeline: any MTLComputePipelineState
    private let debugPipeline: any MTLComputePipelineState
    private var terrainBuffer: (any MTLBuffer)?
    private var terrainSize: (width: Int, height: Int) = (0, 0)

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let color = library.makeFunction(name: "slopeWindColor"),
              let debug = library.makeFunction(name: "slopeWindDebug") else {
            throw OverlayRendererError.metalUnavailable
        }
        self.device = device
        self.commandQueue = commandQueue
        self.colorPipeline = try device.makeComputePipelineState(function: color)
        self.debugPipeline = try device.makeComputePipelineState(function: debug)
    }

    /// Uploads a region's terrain field; later renders use it.
    func setTerrain(_ field: TerrainField) throws {
        guard let buffer = field.packed.withUnsafeBytes({
            device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
        }) else { throw OverlayRendererError.metalUnavailable }
        terrainBuffer = buffer
        terrainSize = (field.width, field.height)
    }

    /// The colour overlay, or `nil` when the hour has no data anywhere (show no overlay at all).
    func render(_ wind: WindGrid, settings: OverlaySettings) throws -> OverlayImage? {
        guard wind.hasData else { return nil }
        let (width, height) = terrainSize
        let out = try run(colorPipeline, wind: wind, settings: settings, bytesPerPixel: 4)
        let bytes = Data(bytesNoCopy: out.contents(), count: out.length, deallocator: .none)
        let digest = SHA256.hash(data: bytes).prefix(8).map { String(format: "%02x", $0) }.joined()
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false,
                                  intent: .defaultIntent) else {
            throw OverlayRendererError.commandFailed("CGImage creation failed")
        }
        return OverlayImage(image: image, hash: digest, byteCount: out.length)
    }

    /// Debug mode: (up, cross, slopeDeg, kite 0/1) per pixel, NaN where there's no data.
    func debugValues(_ wind: WindGrid, settings: OverlaySettings) throws -> [SIMD4<Float>] {
        let out = try run(debugPipeline, wind: wind, settings: settings, bytesPerPixel: 16)
        let count = terrainSize.width * terrainSize.height
        return Array(UnsafeBufferPointer(start: out.contents().bindMemory(to: SIMD4<Float>.self, capacity: count),
                                         count: count))
    }

    /// Raw RGBA8 bytes of a colour render, even when there's no data (tests check transparency).
    func colorBytes(_ wind: WindGrid, settings: OverlaySettings) throws -> [UInt8] {
        let out = try run(colorPipeline, wind: wind, settings: settings, bytesPerPixel: 4)
        return Array(UnsafeBufferPointer(start: out.contents().bindMemory(to: UInt8.self, capacity: out.length),
                                         count: out.length))
    }

    private func run(_ pipeline: any MTLComputePipelineState, wind: WindGrid, settings: OverlaySettings,
                     bytesPerPixel: Int) throws -> any MTLBuffer {
        guard let terrainBuffer else { throw OverlayRendererError.noTerrain }
        let (width, height) = terrainSize
        guard let windBuffer = wind.uv.withUnsafeBytes({
                  device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared)
              }),
              let out = device.makeBuffer(length: width * height * bytesPerPixel, options: .storageModeShared),
              let commands = commandQueue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder() else {
            throw OverlayRendererError.metalUnavailable
        }
        var params = OverlayParams(
            width: UInt32(width), height: UInt32(height),
            windWidth: UInt32(wind.width), windHeight: UInt32(wind.height),
            mode: settings.mode == .upDown ? 0 : 1, kiteFilterOn: settings.kiteFilterOn ? 1 : 0,
            fullScale: Float(settings.fullScale),
            minSpeed: Float(settings.filter.minSpeed), maxSpeed: Float(settings.filter.maxSpeed),
            minSlope: Float(settings.filter.minSlope), maxSlope: Float(settings.filter.maxSlope),
            maxOffUpslope: Float(settings.filter.maxOffUpslope), flatSlope: Float(SlopeWindMath.flatSlopeDeg)
        )
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(terrainBuffer, offset: 0, index: 0)
        encoder.setBuffer(windBuffer, offset: 0, index: 1)
        encoder.setBuffer(out, offset: 0, index: 2)
        encoder.setBytes(&params, length: MemoryLayout<OverlayParams>.stride, index: 3)
        let threads = MTLSize(width: 16, height: 16, depth: 1)
        let groups = MTLSize(width: (width + 15) / 16, height: (height + 15) / 16, depth: 1)
        encoder.dispatchThreadgroups(groups, threadsPerThreadgroup: threads)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error {
            throw OverlayRendererError.commandFailed(error.localizedDescription)
        }
        return out
    }
}

/// Least-recently-used overlay cache, capped by bytes (03 §8.4: ≤ 200 MB).
struct OverlayCache<Key: Hashable> {
    static var defaultLimit: Int { 200 * 1024 * 1024 }

    private var images: [Key: OverlayImage] = [:]
    private var order: [Key] = []
    private(set) var totalBytes = 0
    let limit: Int

    init(limit: Int = OverlayCache.defaultLimit) {
        self.limit = limit
    }

    mutating func image(for key: Key) -> OverlayImage? {
        guard let image = images[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return image
    }

    func contains(_ key: Key) -> Bool { images[key] != nil }

    mutating func insert(_ image: OverlayImage, for key: Key) {
        if let old = images[key] {
            totalBytes -= old.byteCount
            order.removeAll { $0 == key }
        }
        images[key] = image
        order.append(key)
        totalBytes += image.byteCount
        while totalBytes > limit, order.count > 1 {
            let evicted = order.removeFirst()
            totalBytes -= images.removeValue(forKey: evicted)?.byteCount ?? 0
        }
    }
}

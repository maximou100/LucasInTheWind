//
//  OfflinePacks.swift
//  LucasInTheWind
//

import Foundation
import MapLibre

/// MapLibre offline packs (02 §C: region bbox only, z8–z14; personal use, keep regions small).
@MainActor
final class MapLibrePackStore: BasemapPackStore {
    private struct Context: Codable {
        let regionID: String
        let kind: String
    }

    enum PackError: Error, LocalizedError {
        case failed(String)
        var errorDescription: String? {
            if case let .failed(message) = self { return "Map download failed: \(message)" }
            return nil
        }
    }

    func download(regionID: String, kind: String, styleURL: URL, bounds: BoundingBox,
                  zooms: ClosedRange<Int>) async throws -> Int64 {
        let region = MLNTilePyramidOfflineRegion(
            styleURL: styleURL,
            bounds: MLNCoordinateBoundsMake(CLLocationCoordinate2D(latitude: bounds.south, longitude: bounds.west),
                                            CLLocationCoordinate2D(latitude: bounds.north, longitude: bounds.east)),
            fromZoomLevel: Double(zooms.lowerBound), toZoomLevel: Double(zooms.upperBound))
        let context = try JSONEncoder().encode(Context(regionID: regionID, kind: kind))

        // MLNOfflinePack isn't Sendable; MapLibre calls back on the main thread, so keep it in a main-actor local.
        nonisolated(unsafe) var added: MLNOfflinePack?
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            MLNOfflineStorage.shared.addPack(for: region, withContext: context) { pack, error in
                added = pack
                if pack != nil {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? PackError.failed("no pack"))
                }
            }
        }
        guard let pack = added else { throw PackError.failed("no pack") }
        try await waitUntilComplete(pack)
        return Int64(pack.progress.countOfBytesCompleted)
    }

    func remove(regionID: String) async {
        for pack in MLNOfflineStorage.shared.packs ?? [] {
            guard let context = try? JSONDecoder().decode(Context.self, from: pack.context),
                  context.regionID == regionID else { continue }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                MLNOfflineStorage.shared.removePack(pack) { _ in continuation.resume() }
            }
        }
    }

    /// Resumes the pack and waits for MapLibre to report it complete (or failed).
    private func waitUntilComplete(_ pack: MLNOfflinePack) async throws {
        nonisolated(unsafe) let pack = pack
        let center = NotificationCenter.default
        var observers: [any NSObjectProtocol] = []
        defer { observers.forEach(center.removeObserver) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            nonisolated(unsafe) var resumed = false
            observers.append(center.addObserver(forName: .MLNOfflinePackProgressChanged, object: pack, queue: .main) { _ in
                MainActor.assumeIsolated {
                    guard !resumed, pack.state == .complete else { return }
                    resumed = true
                    continuation.resume()
                }
            })
            observers.append(center.addObserver(forName: .MLNOfflinePackError, object: pack, queue: .main) { note in
                let message = (note.userInfo?[MLNOfflinePackUserInfoKey.error] as? NSError)?.localizedDescription ?? "unknown"
                MainActor.assumeIsolated {
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(throwing: PackError.failed(message))
                }
            })
            pack.resume()
        }
    }
}

extension MapConfiguration {
    /// OpenFreeMap terms: offline downloads with at most 4 parallel requests. MapLibre's own User-Agent
    /// already names the app and its bundle id, which the terms also ask for.
    @MainActor static func limitTileConnections() {
        let configuration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = 4
        MLNNetworkConfiguration.sharedManager.sessionConfiguration = configuration
    }
}

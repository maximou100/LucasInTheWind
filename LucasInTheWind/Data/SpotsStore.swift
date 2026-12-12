//
//  SpotsStore.swift
//  LucasInTheWind
//

import Foundation
import Observation
import os

private let log = Logger(subsystem: "Max-Leclercq.LucasInTheWind", category: "spots")

/// Seed spots + user pins + favourites, persisted to `spots.json` (01 §3).
@MainActor
@Observable
final class SpotsStore {
    private struct Saved: Codable {
        var pins: [Spot] = []
        var favourites: [String] = []
    }

    private(set) var seed: [Spot]
    private(set) var pins: [Spot]
    /// Favourite ids in the order they were added; the first is the widget's "top favourite".
    private(set) var favouriteOrder: [String]
    var favourites: Set<String> { Set(favouriteOrder) }
    @ObservationIgnored private let file: JSONFile<Saved>

    init(directory: URL, seed: [Spot]) {
        file = JSONFile(url: directory.appending(path: "spots.json"))
        let saved = file.load() ?? Saved()
        self.seed = seed
        pins = saved.pins
        favouriteOrder = Self.unique(saved.favourites)
    }

    /// Re-reads the file (after a restore from iCloud).
    func reload() {
        let saved = file.load() ?? Saved()
        pins = saved.pins
        favouriteOrder = Self.unique(saved.favourites)
    }

    private static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// Reads the 80 seed spots from `Fixtures.bundle/spots-seed.json` (bundled in every mode).
    static func bundledSeed(root: URL? = FixtureBundle.url()) -> [Spot] {
        guard let root, let data = try? Data(contentsOf: root.appending(path: "spots-seed.json")) else { return [] }
        return (try? SpotSeed.spots(from: data)) ?? []
    }

    var all: [Spot] { seed + pins }

    /// Favourite spots, top favourite first.
    var favouriteSpots: [Spot] {
        favouriteOrder.compactMap(spot(id:))
    }

    func spot(id: String) -> Spot? {
        all.first { $0.id == id }
    }

    /// The spot at a tapped coordinate, if one is within `km`.
    func spot(nearLat lat: Double, lon: Double, withinKm km: Double = 0.15) -> Spot? {
        all.map { ($0, $0.distanceKm(toLat: lat, lon: lon)) }
            .filter { $0.1 <= km }
            .min { $0.1 < $1.1 }?.0
    }

    func isFavourite(_ id: String) -> Bool {
        favouriteOrder.contains(id)
    }

    func toggleFavourite(_ id: String) {
        if let index = favouriteOrder.firstIndex(of: id) {
            favouriteOrder.remove(at: index)
        } else {
            favouriteOrder.append(id)
        }
        save()
    }

    @discardableResult
    func addPin(name: String, lat: Double, lon: Double, favourite: Bool = false) -> Spot {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let pin = Spot(id: "pin-\(UUID().uuidString)", name: trimmed.isEmpty ? "My spot" : trimmed,
                       lat: lat, lon: lon, isUserPin: true)
        pins.append(pin)
        if favourite { favouriteOrder.append(pin.id) }
        save()
        return pin
    }

    /// Only user pins can be deleted.
    func delete(_ spot: Spot) {
        guard spot.isUserPin else { return }
        pins.removeAll { $0.id == spot.id }
        favouriteOrder.removeAll { $0 == spot.id }
        save()
    }

    private func save() {
        do {
            try file.save(Saved(pins: pins, favourites: favouriteOrder))
        } catch {
            log.error("Saving spots failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

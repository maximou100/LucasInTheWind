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
    private(set) var favourites: Set<String>
    @ObservationIgnored private let file: JSONFile<Saved>

    init(directory: URL, seed: [Spot]) {
        file = JSONFile(url: directory.appending(path: "spots.json"))
        let saved = file.load() ?? Saved()
        self.seed = seed
        pins = saved.pins
        favourites = Set(saved.favourites)
    }

    /// Reads the 80 seed spots from `Fixtures.bundle/spots-seed.json` (bundled in every mode).
    static func bundledSeed(root: URL? = FixtureBundle.url()) -> [Spot] {
        guard let root, let data = try? Data(contentsOf: root.appending(path: "spots-seed.json")) else { return [] }
        return (try? SpotSeed.spots(from: data)) ?? []
    }

    var all: [Spot] { seed + pins }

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
        favourites.contains(id)
    }

    func toggleFavourite(_ id: String) {
        if favourites.contains(id) { favourites.remove(id) } else { favourites.insert(id) }
        save()
    }

    @discardableResult
    func addPin(name: String, lat: Double, lon: Double, favourite: Bool = false) -> Spot {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let pin = Spot(id: "pin-\(UUID().uuidString)", name: trimmed.isEmpty ? "My spot" : trimmed,
                       lat: lat, lon: lon, isUserPin: true)
        pins.append(pin)
        if favourite { favourites.insert(pin.id) }
        save()
        return pin
    }

    /// Only user pins can be deleted.
    func delete(_ spot: Spot) {
        guard spot.isUserPin else { return }
        pins.removeAll { $0.id == spot.id }
        favourites.remove(spot.id)
        save()
    }

    private func save() {
        do {
            try file.save(Saved(pins: pins, favourites: favourites.sorted()))
        } catch {
            log.error("Saving spots failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

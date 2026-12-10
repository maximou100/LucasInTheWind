//
//  SpotsScreen.swift
//  LucasInTheWind
//

import SwiftUI

/// Seed spots + user pins: search, sort, favourite, delete pins (01 §3).
struct SpotsScreen: View {
    enum SortOrder: String, CaseIterable, Identifiable {
        case distance = "Distance from map centre"
        case nextWindow = "Best next window"
        case name = "Name"
        var id: String { rawValue }
    }

    let app: AppModel
    let onSelect: (Spot) -> Void

    @State private var query = ""
    @State private var sortOrder = SortOrder.distance
    /// Next kite window per spot inside the loaded region (`nil` value = none in the forecast).
    @State private var nextWindows: [String: KiteWindow?] = [:]
    @Environment(\.dismiss) private var dismiss

    private var centre: (lat: Double, lon: Double) {
        app.map.cameraCentre ?? app.map.region.centre
    }

    private var visibleSpots: [Spot] {
        let filtered = query.isEmpty ? app.spots.all
            : app.spots.all.filter { $0.name.localizedStandardContains(query) }
        switch sortOrder {
        case .name:
            return filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .distance:
            return filtered.sorted { distance($0) < distance($1) }
        case .nextWindow:
            // Spots with a window first (earliest first), then by distance.
            return filtered.sorted { a, b in
                switch (nextWindows[a.id] ?? nil, nextWindows[b.id] ?? nil) {
                case let (wa?, wb?): wa.start < wb.start
                case (_?, nil): true
                case (nil, _?): false
                case (nil, nil): distance(a) < distance(b)
                }
            }
        }
    }

    private func distance(_ spot: Spot) -> Double {
        spot.distanceKm(toLat: centre.lat, lon: centre.lon)
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(visibleSpots) { spot in
                    Button { onSelect(spot) } label: { row(spot) }
                        .tint(.primary)
                        .accessibilityIdentifier("spot.\(spot.id)")
                        .accessibilityValue(app.spots.isFavourite(spot.id) ? "favourite" : "")
                        .swipeActions(edge: .leading) {
                            Button {
                                app.spots.toggleFavourite(spot.id)
                            } label: {
                                Label(app.spots.isFavourite(spot.id) ? "Unfavourite" : "Favourite",
                                      systemImage: app.spots.isFavourite(spot.id) ? "star.slash" : "star")
                            }
                            .tint(.yellow)
                        }
                        .swipeActions(edge: .trailing) {
                            if spot.isUserPin {
                                Button(role: .destructive) { app.spots.delete(spot) } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                }
            }
            .searchable(text: $query, prompt: "Search spots")
            .navigationTitle("Spots")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Sort", selection: $sortOrder) {
                            ForEach(SortOrder.allCases) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        Label("Sort", systemImage: "arrow.up.arrow.down")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await computeNextWindows() }
        }
    }

    private func row(_ spot: Spot) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(spot.name).foregroundStyle(.primary)
                Text(subtitle(spot)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if app.spots.isFavourite(spot.id) {
                Image(systemName: "star.fill").foregroundStyle(.yellow).accessibilityHidden(true)
            }
            if spot.isUserPin {
                Image(systemName: "mappin").foregroundStyle(.secondary).accessibilityLabel("Your pin")
            }
        }
    }

    private func subtitle(_ spot: Spot) -> String {
        let km = Int(distance(spot).rounded())
        guard let window = nextWindows[spot.id] else { return "\(km) km" }
        guard let window else { return "\(km) km · no kite window in the forecast" }
        return "\(km) km · next window \(window.start.formatted(.dateTime.weekday(.abbreviated).hour()))"
    }

    /// Next windows for spots inside the loaded region, from the same path as the map.
    private func computeNextWindows() async {
        let region = app.map.region
        for spot in app.spots.all where region.bounds.contains(lat: spot.lat, lon: spot.lon) {
            guard !Task.isCancelled,
                  let forecast = try? await app.map.pointForecast(lat: spot.lat, lon: spot.lon) else { continue }
            let windows = forecast.allAgreeWindows + forecast.models.flatMap { forecast.windows(for: $0) }
            nextWindows[spot.id] = .some(windows.min { $0.start < $1.start })
        }
    }
}

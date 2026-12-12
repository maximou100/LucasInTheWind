//
//  SpotsScreen.swift
//  LucasInTheWind
//

import CoreLocation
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
    @State private var askText = ""
    @State private var filter: SpotFilter?
    @State private var matches: [RankedSpot] = []
    @State private var isAsking = false
    @State private var askNote: String?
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
                askSection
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

    // MARK: Ask (natural-language filter)

    @ViewBuilder
    private var askSection: some View {
        Section {
            HStack {
                TextField("e.g. NW wind tomorrow near Bow Lake", text: $askText)
                    .submitLabel(.search)
                    .onSubmit { Task { await ask() } }
                    .accessibilityIdentifier("askField")
                if isAsking { ProgressView() }
            }
            if let filter {
                FilterChips(filter: Binding(get: { filter }, set: { newValue in
                    self.filter = newValue
                    Task { await rank() }
                }))
                if let askNote {
                    Text(askNote).font(.caption).foregroundStyle(.secondary)
                }
                ForEach(matches) { match in
                    Button { onSelect(match.spot) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(match.spot.name)
                            Text(match.window.map { "\(GlanceText.windowLine($0, timeZone: .current, units: app.settings.settings.units)) · \($0.source)" }
                                 ?? "No matching window")
                                .font(.caption)
                                .foregroundStyle(match.window == nil ? Color.secondary : Color.orange)
                        }
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("match.\(match.spot.id)")
                }
            }
        } header: {
            Text("Ask")
        } footer: {
            Text("Your words are turned into the filter above; the forecast data does the ranking.")
        }
    }

    private func ask() async {
        let text = askText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isAsking = true
        filter = await NLFilterService(usesModel: app.settings.settings.aiSearchOn).parse(text)
        await rank()
        isAsking = false
    }

    /// Ranks spots near the requested place (or in the region on the map) with the deterministic filter.
    private func rank() async {
        guard let filter else { return }
        askNote = nil
        let now = app.environment.now()
        let day = dayInterval(offset: filter.day?.offset ?? 0, from: now, timeZone: .current)
        var centre: CLLocationCoordinate2D?
        if let place = filter.nearPlace {
            centre = await SpotRanking.resolve(place, spots: app.spots.all, regions: app.regions.records.map(\.region),
                                               allowNetwork: app.environment == .live)
            if centre == nil { askNote = "Couldn't find \"\(place)\"; showing spots in the region on the map." }
        }
        let candidates: [(Spot, Double?)] = if let centre {
            app.spots.all
                .map { ($0, $0.distanceKm(toLat: centre.latitude, lon: centre.longitude)) }
                .filter { ($0.1 ?? .infinity) <= SpotRanking.nearRadiusKm }
                .sorted { ($0.1 ?? 0) < ($1.1 ?? 0) }
        } else {
            app.spots.all.filter { app.map.region.bounds.contains(lat: $0.lat, lon: $0.lon) }.map { ($0, nil) }
        }
        var ranked: [RankedSpot] = []
        for (spot, distance) in candidates.prefix(12) {
            let forecast = try? await app.glanceables.forecast(for: spot)
            let window = forecast.flatMap { SpotRanking.matchingWindow($0.forecast, filter: filter, day: day) }
            ranked.append(RankedSpot(spot: spot, window: window, distanceKm: distance))
        }
        matches = SpotRanking.rank(ranked)
        if matches.isEmpty, askNote == nil { askNote = "No spots to check there yet." }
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

/// The parsed request as editable chips (04 §AI: "Show the parsed query as editable chips").
private struct FilterChips: View {
    @Binding var filter: SpotFilter

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Menu {
                    Picker("Wind from", selection: $filter.direction) {
                        Text("Any").tag(Compass?.none)
                        ForEach(Compass.allCases, id: \.self) { Text($0.abbreviation).tag(Compass?.some($0)) }
                    }
                } label: {
                    chip(filter.direction.map { "Wind from \($0.abbreviation)" } ?? "Any direction", active: filter.direction != nil)
                }
                Menu {
                    Picker("Day", selection: $filter.day) {
                        Text("Today").tag(DayRequest?.none)
                        Text("Tomorrow").tag(DayRequest?.some(.tomorrow))
                        Text("Day after tomorrow").tag(DayRequest?.some(.dayAfterTomorrow))
                    }
                } label: {
                    chip(dayText, active: filter.day != nil)
                }
                Menu {
                    Picker("Minimum window", selection: $filter.minWindowHours) {
                        Text("2 h").tag(Int?.none)
                        ForEach([3, 4, 6], id: \.self) { Text("\($0) h").tag(Int?.some($0)) }
                    }
                } label: {
                    chip("≥ \(filter.minWindowHours ?? 2) h", active: filter.minWindowHours != nil)
                }
                if let place = filter.nearPlace {
                    Button { filter.nearPlace = nil } label: {
                        chip("Near \(place)  ✕", active: true)
                    }
                    .accessibilityLabel("Near \(place). Remove")
                }
            }
        }
        .accessibilityIdentifier("filterChips")
    }

    private var dayText: String {
        switch filter.day {
        case .tomorrow: "Tomorrow"
        case .dayAfterTomorrow: "Day after tomorrow"
        case .today, nil: "Today"
        }
    }

    private func chip(_ text: String, active: Bool) -> some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(active ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12), in: Capsule())
            .foregroundStyle(.primary)
    }
}

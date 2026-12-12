//
//  MapScreen.swift
//  LucasInTheWind
//

import CoreLocation
import SwiftUI
import UIKit

/// The home screen: slope-wind map with model picker, mode toggle, scrubber, legend and data age (01 §1).
struct MapScreen: View {
    let app: AppModel
    @State private var showingSpots = false
    @State private var showingRegions = false
    @State private var showingSettings = false
    @State private var locationDenied = false
    @Environment(\.openURL) private var openURL
    @State private var pendingPin: CLLocationCoordinate2D?
    @State private var pinName = ""
    @State private var topBarHeight: CGFloat = 0

    private var spotMarkers: [SpotMarker] {
        app.spots.all.map { SpotMarker(id: $0.id, lat: $0.lat, lon: $0.lon, isFavourite: app.spots.isFavourite($0.id)) }
    }

    var body: some View {
        @Bindable var viewModel = app.map
        ZStack {
            if let configuration = viewModel.mapConfiguration {
                SlopeWindMapView(configuration: configuration, overlay: viewModel.overlay,
                                 tileRange: viewModel.tileRange, hillshadeOn: viewModel.hillshadeOn,
                                 overlayOpacity: viewModel.overlayOpacity,
                                 selection: viewModel.pointSelection.map {
                                     CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon)
                                 },
                                 onTap: { coordinate, spotID in
                                     viewModel.selectPoint(lat: coordinate.latitude, lon: coordinate.longitude, spotID: spotID)
                                 },
                                 onLongPress: { coordinate in
                                     pinName = ""
                                     pendingPin = coordinate
                                 },
                                 onCameraChange: { viewModel.cameraCentre = ($0.latitude, $0.longitude) },
                                 onUserCameraChange: { centre, zoom in
                                     app.userMovedMap(lat: centre.latitude, lon: centre.longitude, zoom: zoom)
                                 },
                                 topInset: topBarHeight,
                                 spots: spotMarkers,
                                 cameraTarget: viewModel.cameraTarget,
                                 arrowsVersion: viewModel.arrowsVersion,
                                 windAt: { viewModel.arrowsOn ? viewModel.displayedWind(lat: $0, lon: $1) : nil },
                                 locateRequest: viewModel.locateRequest)
                    .ignoresSafeArea()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Slope wind map")
                    .accessibilityIdentifier("map")
                    .accessibilityValue(viewModel.overlayAccessibilityValue)
            } else {
                ContentUnavailableView("Map unavailable", systemImage: "map",
                                       description: Text("The offline map style or fixtures are missing."))
            }
        }
        .safeAreaInset(edge: .top) {
            TopBar(viewModel: viewModel, showingSpots: $showingSpots, showingRegions: $showingRegions,
                   showingSettings: $showingSettings)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topBarHeight = $0 }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                if let problem = viewModel.loadError ?? viewModel.slowLoadNotice
                    ?? viewModel.modelErrors[viewModel.model].map({ "\(viewModel.model.displayName) unavailable: \($0)" }) {
                    HStack(spacing: 8) {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Retry") { Task { await viewModel.retry() } }
                            .font(.caption.bold())
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("retryButton")
                    }
                    .padding(.horizontal, 10)
                    .readableChip(in: .rect(cornerRadius: 14))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("loadError")
                }
                HStack(alignment: .bottom) {
                    LegendChip(mode: viewModel.settings.mode, kiteFilterOn: viewModel.settings.kiteFilterOn,
                               fullScaleText: Format.speed(viewModel.settings.fullScale, app.settings.settings.units))
                    Spacer()
                    VStack(alignment: .trailing, spacing: 8) {
                        Button {
                            let status = CLLocationManager().authorizationStatus
                            if status == .denied || status == .restricted {
                                locationDenied = true
                            } else {
                                viewModel.locateRequest = UUID()
                            }
                        } label: {
                            Image(systemName: "location.fill")
                                .font(.title3)
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                        }
                        .readableChip(in: Circle())
                        .accessibilityLabel("Show my location")
                        .accessibilityIdentifier("locateButton")
                        StatusChips(viewModel: viewModel)
                    }
                }
                ScrubberView(viewModel: viewModel)
            }
            .padding(.horizontal)
            .padding(.bottom, 4)
        }
        .sheet(item: $viewModel.pointSelection) { selection in
            PointSheet(viewModel: viewModel, spots: app.spots, selection: selection,
                       briefingGenerator: app.settings.settings.aiBriefingsOn ? app.briefingGenerator : DisabledBriefingGenerator(), units: app.settings.settings.units)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                // Opaque, so text keeps its contrast over the coloured map.
                .presentationBackground(Color(uiColor: .systemBackground))
        }
        .sheet(isPresented: $showingSpots) {
            SpotsScreen(app: app) { spot in
                showingSpots = false
                app.show(spot)
            }
        }
        .sheet(isPresented: $showingRegions) {
            RegionsScreen(app: app) { showingRegions = false }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsScreen(store: app.settings, environment: app.environment, app: app)
                .presentationBackground(Color(uiColor: .systemBackground))
        }
        .fullScreenCover(isPresented: Binding(get: { !app.settings.settings.onboardingAcknowledged },
                                              set: { if !$0 { app.settings.settings.onboardingAcknowledged = true } })) {
            OnboardingView { app.settings.settings.onboardingAcknowledged = true }
        }
        .onChange(of: app.settings.settings) { app.applySettings() }
        // A stronger tap when the scrubbed hour enters or leaves a kite window at the selected point.
        .sensoryFeedback(.impact(weight: .heavy), trigger: viewModel.isInWindowAtSelectedHour) { old, new in
            old != new && viewModel.pointSelection != nil
        }
        .alert("Location is off", isPresented: $locationDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow location for Lucas in the Wind in Settings to see where you are on the map. Your location never leaves this iPhone.")
        }
        .alert("Add spot here", isPresented: Binding(get: { pendingPin != nil }, set: { if !$0 { pendingPin = nil } })) {
            TextField("Name", text: $pinName)
            Button("Add") {
                if let pin = pendingPin {
                    app.spots.addPin(name: pinName, lat: pin.latitude, lon: pin.longitude)
                }
                pendingPin = nil
            }
            Button("Cancel", role: .cancel) { pendingPin = nil }
        } message: {
            Text("Your spots stay on this iPhone.")
        }
        .task(id: viewModel.region.id) { await viewModel.load() }
        // A new selection cancels the stale render (SwiftUI cancels the previous task).
        .task(id: viewModel.overlayRequest) { await viewModel.refreshOverlay() }
        .task(id: viewModel.isPlaying) {
            // Playback: 1 h per 0.5 s, stopping at the end of the timeline.
            while viewModel.isPlaying, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard viewModel.isPlaying else { break }
                if viewModel.hourIndex >= viewModel.timeline.count - 1 {
                    viewModel.isPlaying = false
                } else {
                    viewModel.step(by: 1)
                }
            }
        }
    }
}

private struct TopBar: View {
    @Bindable var viewModel: MapViewModel
    @Binding var showingSpots: Bool
    @Binding var showingRegions: Bool
    @Binding var showingSettings: Bool

    var body: some View {
        VStack(spacing: 6) {
            Picker("Model", selection: $viewModel.model) {
                ForEach(ModelID.allCases, id: \.self) { model in
                    Text(model.displayName).tag(model)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("modelPicker")

            HStack(spacing: 2) {
                Picker("Mode", selection: $viewModel.settings.mode) {
                    ForEach(OverlayMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("modePicker")

                iconButton("Spots", "mappin.and.ellipse", id: "spotsButton") { showingSpots = true }
                iconButton("Regions", "square.dashed", id: "regionsButton") { showingRegions = true }

                Menu {
                    Toggle("Kite filter", isOn: $viewModel.settings.kiteFilterOn)
                    Toggle("Wind arrows", isOn: $viewModel.arrowsOn)
                    Toggle("Hillshade", isOn: $viewModel.hillshadeOn)
                    Picker("Overlay opacity", selection: $viewModel.overlayOpacity) {
                        Text("40 %").tag(0.4)
                        Text("85 %").tag(0.85)
                        Text("100 %").tag(1.0)
                    }
                } label: {
                    Image(systemName: "square.3.layers.3d")
                        .modifier(TopBarIcon())
                }
                .accessibilityLabel("Layers")

                iconButton("Settings", "gearshape", id: "settingsButton") { showingSettings = true }
            }
        }
        .padding(10)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .padding(.horizontal)
    }

    /// An icon button with a 44 × 44 pt hit target and a spoken label.
    private func iconButton(_ label: String, _ symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .modifier(TopBarIcon())
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// Top-bar icons in the label colour (black in light mode, white in dark), not the accent blue,
/// which was hard to see on dark glass.
private struct TopBarIcon: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.body.weight(.semibold))
            .foregroundStyle(Color(uiColor: .label))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

private struct StatusChips: View {
    let viewModel: MapViewModel

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(viewModel.region.name)
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .readableChip()
                .accessibilityIdentifier("regionName")
            if viewModel.environment == .fixtures {
                let intact = FixtureBundle.isIntact()
                HStack(spacing: 4) {
                    Image(systemName: intact ? "checkmark.circle" : "exclamationmark.triangle")
                        .accessibilityLabel("Fixtures bundle")
                        .accessibilityIdentifier("fixturesStatus")
                        .accessibilityValue(intact ? "ok" : "missing")
                    Text("Fixture data")
                        .accessibilityIdentifier("dataMode")
                        .accessibilityValue(viewModel.environment.rawValue)
                }
                .font(.caption)
                .foregroundStyle(intact ? Color.primary : Color.red)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .readableChip()
            }
            Text(viewModel.dataAgeText)
                .font(.caption)
                .foregroundStyle(viewModel.isDataOld ? Color.red : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .readableChip()
                .accessibilityIdentifier("dataAge")
        }
    }
}

extension View {
    /// Liquid Glass with a light tint so small text keeps enough contrast over any map colour.
    func readableChip<S: Shape>(in shape: S = Capsule()) -> some View {
        glassEffect(.regular.tint(Color(uiColor: .systemBackground).opacity(0.75)), in: shape)
    }
}

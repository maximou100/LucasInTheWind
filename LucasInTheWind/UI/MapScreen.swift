//
//  MapScreen.swift
//  LucasInTheWind
//

import CoreLocation
import SwiftUI

/// The home screen: slope-wind map with model picker, mode toggle, scrubber, legend and data age (01 §1).
struct MapScreen: View {
    @State private var viewModel: MapViewModel

    init(environment: AppEnvironment) {
        _viewModel = State(initialValue: MapViewModel(environment: environment,
                                                      sources: .make(for: environment)))
    }

    var body: some View {
        ZStack {
            if let configuration = viewModel.mapConfiguration {
                SlopeWindMapView(configuration: configuration, overlay: viewModel.overlay,
                                 tileRange: viewModel.tileRange, hillshadeOn: viewModel.hillshadeOn,
                                 overlayOpacity: viewModel.overlayOpacity,
                                 selection: viewModel.pointSelection.map {
                                     CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon)
                                 },
                                 onTap: { viewModel.selectPoint(lat: $0.latitude, lon: $0.longitude) })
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
            TopBar(viewModel: viewModel)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .bottom) {
                    LegendChip(mode: viewModel.settings.mode, kiteFilterOn: viewModel.settings.kiteFilterOn)
                    Spacer()
                    StatusChips(viewModel: viewModel)
                }
                ScrubberView(viewModel: viewModel)
            }
            .padding(.horizontal)
            .padding(.bottom, 4)
        }
        .sheet(item: $viewModel.pointSelection) { selection in
            PointSheet(viewModel: viewModel, selection: selection)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .task { await viewModel.load() }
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

    var body: some View {
        VStack(spacing: 8) {
            Picker("Model", selection: $viewModel.model) {
                ForEach(ModelID.allCases, id: \.self) { model in
                    Text(model.displayName).tag(model)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("modelPicker")

            HStack {
                Picker("Mode", selection: $viewModel.settings.mode) {
                    ForEach(OverlayMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("modePicker")

                Menu {
                    Toggle("Kite filter", isOn: $viewModel.settings.kiteFilterOn)
                    Toggle("Hillshade", isOn: $viewModel.hillshadeOn)
                    Picker("Overlay opacity", selection: $viewModel.overlayOpacity) {
                        Text("40 %").tag(0.4)
                        Text("70 %").tag(0.7)
                        Text("100 %").tag(1.0)
                    }
                } label: {
                    Image(systemName: "square.3.layers.3d")
                        .frame(width: 36, height: 30)
                }
                .accessibilityLabel("Layers")
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal)
    }
}

private struct StatusChips: View {
    let viewModel: MapViewModel

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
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
                .font(.caption2)
                .foregroundStyle(intact ? Color.secondary : Color.red)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.regularMaterial, in: Capsule())
            }
            Text(viewModel.dataAgeText)
                .font(.caption)
                .foregroundStyle(viewModel.isDataOld ? Color.red : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
                .accessibilityIdentifier("dataAge")
        }
    }
}

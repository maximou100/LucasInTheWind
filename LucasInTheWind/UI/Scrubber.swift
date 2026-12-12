//
//  Scrubber.swift
//  LucasInTheWind
//

import SwiftUI

/// Hourly timeline: step buttons, slider, play/pause, and the run label (01 §1 bottom scrubber).
struct ScrubberView: View {
    @Bindable var viewModel: MapViewModel

    private var hourBinding: Binding<Double> {
        Binding(get: { Double(viewModel.hourIndex) },
                set: { viewModel.hourIndex = Int($0.rounded()) })
    }

    var body: some View {
        VStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(viewModel.localTimeLabel)
                        .font(.headline.monospacedDigit())
                        .accessibilityIdentifier("scrubberTime")
                    if viewModel.overlayState == .noData {
                        Text("No data")
                            .font(.caption.bold())
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("noDataLabel")
                    }
                    Spacer()
                }
                // Wraps instead of shrinking, so it stays readable at large text sizes.
                Text(viewModel.scrubberLabel)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("scrubberLabel")
            }

            HStack(spacing: 2) {
                Button {
                    viewModel.isPlaying.toggle()
                } label: {
                    Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(viewModel.isPlaying ? "Pause" : "Play")

                Button { viewModel.step(by: -1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Previous hour")
                .accessibilityIdentifier("previousHour")

                if viewModel.timeline.count > 1 {
                    Slider(value: hourBinding, in: 0...Double(viewModel.timeline.count - 1), step: 1)
                        .accessibilityLabel("Forecast hour")
                        .accessibilityValue(viewModel.localTimeLabel)
                        .accessibilityIdentifier("hourSlider")
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }

                Button { viewModel.step(by: 1) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Next hour")
                .accessibilityIdentifier("nextHour")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .readableChip(in: .rect(cornerRadius: 20))
        // A light tick per hour while scrubbing or playing (M8 haptics).
        .sensoryFeedback(.selection, trigger: viewModel.hourIndex)
    }
}

/// Collapsed legend chip that expands to text labels; colour is never the only cue (03 §9).
struct LegendChip: View {
    let mode: OverlayMode
    let kiteFilterOn: Bool
    /// "10 m/s", "36 km/h" … in the chosen units.
    let fullScaleText: String
    @State private var expanded = false

    private var entries: [(String, Color)] {
        switch mode {
        case .upDown:
            [("Upslope", Color(hex: Palette.upslope)),
             ("Downslope", Color(hex: Palette.downslope)),
             ("Flat (< 3°)", Color(hex: Palette.flat))]
        case .cross:
            [("From the left", Color(hex: Palette.crossFromLeft)),
             ("From the right", Color(hex: Palette.crossFromRight)),
             ("Flat (< 3°)", Color(hex: Palette.flat))]
        }
    }

    var body: some View {
        Button {
            expanded.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                if expanded {
                    ForEach(entries, id: \.0) { entry in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2).fill(entry.1).frame(width: 14, height: 10)
                            Text(entry.0)
                        }
                    }
                    if kiteFilterOn {
                        Text("Faded: outside your kite filter")
                    }
                    Text("Full colour at \(fullScaleText)")
                    Text("Weather data by Open-Meteo.com (CC BY 4.0)")
                } else {
                    HStack(spacing: 4) {
                        ForEach(entries.prefix(2), id: \.0) { entry in
                            RoundedRectangle(cornerRadius: 2).fill(entry.1).frame(width: 10, height: 10)
                        }
                        Text("Legend")
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .readableChip(in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("legend")
        .accessibilityHint(expanded ? "Collapses the legend" : "Expands the legend")
    }
}

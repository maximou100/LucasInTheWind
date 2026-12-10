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
                Text(viewModel.scrubberLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityIdentifier("scrubberLabel")
            }

            HStack(spacing: 10) {
                Button {
                    viewModel.isPlaying.toggle()
                } label: {
                    Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 28, height: 28)
                }
                .accessibilityLabel(viewModel.isPlaying ? "Pause" : "Play")

                Button { viewModel.step(by: -1) } label: {
                    Image(systemName: "chevron.left").frame(width: 24, height: 28)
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
                    Image(systemName: "chevron.right").frame(width: 24, height: 28)
                }
                .accessibilityLabel("Next hour")
                .accessibilityIdentifier("nextHour")
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

/// Collapsed legend chip that expands to text labels; colour is never the only cue (03 §9).
struct LegendChip: View {
    let mode: OverlayMode
    let kiteFilterOn: Bool
    @State private var expanded = false

    private var entries: [(String, Color)] {
        switch mode {
        case .upDown:
            [("Upslope", Color(red: 0xE6 / 255, green: 0x61 / 255, blue: 0x00 / 255)),
             ("Downslope", Color(red: 0x3B / 255, green: 0x6F / 255, blue: 0xB6 / 255)),
             ("Flat (< 3°)", Color(red: 0xE8 / 255, green: 0xD9 / 255, blue: 0xA8 / 255))]
        case .cross:
            [("From the left", Color(red: 0x5E / 255, green: 0x3C / 255, blue: 0x99 / 255)),
             ("From the right", Color(red: 0x1B / 255, green: 0x9E / 255, blue: 0x77 / 255)),
             ("Flat (< 3°)", Color(red: 0xE8 / 255, green: 0xD9 / 255, blue: 0xA8 / 255))]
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
                        Text("Faded: outside your kite filter").foregroundStyle(.secondary)
                    }
                    Text("Full colour at 10 m/s").foregroundStyle(.secondary)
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
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("legend")
        .accessibilityHint(expanded ? "Collapses the legend" : "Expands the legend")
    }
}

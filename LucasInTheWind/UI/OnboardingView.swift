//
//  OnboardingView.swift
//  LucasInTheWind
//

import SwiftUI

enum Onboarding {
    /// 01 §6, verbatim.
    static let disclaimer = "Lucas in the Wind shows modelled wind. It is not an avalanche forecast or a safety assessment. "
        + "Models are often wrong in complex terrain. Check avalanche.ca and conditions on site."
}

/// First launch (01 §6): what the colours mean, with an animated example, and the disclaimer, acknowledged once.
struct OnboardingView: View {
    let onAcknowledge: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Lucas in the Wind")
                    .font(.largeTitle.bold())
                Text("See whether the wind blows up, down or across each slope, hour by hour.")
                    .font(.title3)

                SlopeExample()
                    .frame(height: 170)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Animation: as the wind turns, the slope it blows up turns orange and the slope it blows down turns blue.")

                VStack(alignment: .leading, spacing: 10) {
                    LegendRow(color: Color(hex: Palette.upslope), text: "Orange: the wind blows up the slope")
                    LegendRow(color: Color(hex: Palette.downslope), text: "Blue: the wind blows down the slope")
                    LegendRow(color: Color(hex: Palette.flat), text: "Sand: flat ground, under 3°")
                    Text("Arrows show where the wind goes. Faded slopes are outside your kite filter.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Text(Onboarding.disclaimer)
                    .font(.callout.weight(.semibold))
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("onboardingDisclaimer")

                Button {
                    onAcknowledge()
                } label: {
                    Text("I understand").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .accessibilityIdentifier("acknowledgeButton")
            }
            .padding()
        }
    }
}

private struct LegendRow: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 22, height: 14)
                .accessibilityHidden(true)
            Text(text)
        }
    }
}

/// Two slopes of a ridge; a wind arrow swings from west to east and the colours follow.
private struct SlopeExample: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let t = reduceMotion ? 0.0 : context.date.timeIntervalSinceReferenceDate
            // Wind from the west for half the cycle, from the east for the other half.
            let fromWest = sin(t * 0.8) >= 0
            Canvas { gc, size in
                let w = size.width, h = size.height
                let peak = CGPoint(x: w / 2, y: h * 0.15)
                var west = Path()
                west.move(to: CGPoint(x: w * 0.05, y: h))
                west.addLine(to: peak)
                west.addLine(to: CGPoint(x: w / 2, y: h))
                west.closeSubpath()
                var east = Path()
                east.move(to: CGPoint(x: w / 2, y: h))
                east.addLine(to: peak)
                east.addLine(to: CGPoint(x: w * 0.95, y: h))
                east.closeSubpath()
                // Wind from the west blows up the west-facing slope and down the east-facing one.
                gc.fill(west, with: .color(Color(hex: fromWest ? Palette.upslope : Palette.downslope)))
                gc.fill(east, with: .color(Color(hex: fromWest ? Palette.downslope : Palette.upslope)))

                let y = h * 0.12
                let arrow = fromWest
                    ? (CGPoint(x: w * 0.05, y: y), CGPoint(x: w * 0.3, y: y))
                    : (CGPoint(x: w * 0.95, y: y), CGPoint(x: w * 0.7, y: y))
                var line = Path()
                line.move(to: arrow.0)
                line.addLine(to: arrow.1)
                let dir: CGFloat = fromWest ? 1 : -1
                line.move(to: arrow.1)
                line.addLine(to: CGPoint(x: arrow.1.x - 12 * dir, y: y - 8))
                line.move(to: arrow.1)
                line.addLine(to: CGPoint(x: arrow.1.x - 12 * dir, y: y + 8))
                gc.stroke(line, with: .color(.primary), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
        }
    }
}

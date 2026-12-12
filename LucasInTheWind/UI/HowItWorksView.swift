//
//  HowItWorksView.swift
//  LucasInTheWind
//
//  Settings → About → How the calculations work. The formulas are the ones in Handover/03 and
//  SlopeWindMath (the golden tests check them); this page only explains them.
//

import SwiftUI

struct HowItWorksView: View {
    private static let inspiration = URL(string: "https://wind.skeenahub.ca/how/")!

    var body: some View {
        List {
            Section {
                Text("For every pixel of terrain and every forecast hour, the app asks one question: is the wind blowing up this slope, down it, or across it? Orange means upslope, blue downslope. In Cross mode, purple means the wind comes from your left as you face uphill, green from your right.")
            }

            step("1. Wind from the models",
                 text: "Each model (HRDPS 2.5 km, RDPS 10 km, GDPS 15 km, ECMWF 25 km) gives the 10 m wind speed s and the direction θ it comes from, in degrees clockwise from north. It becomes a vector of where the air moves:",
                 formula: "u = −s · sin θ   (east)\nv = −s · cos θ   (north)")

            step("2. Wind at any point",
                 text: "Model cells are scattered points, so the wind between them is blended from the 4 nearest cells that have data, each weighted by 1 / distance². Speed is taken from the blended vector, never averaged directly. Hours past a model's horizon stay empty: missing data is never treated as calm.",
                 formula: "u(p) = Σ wᵢ·uᵢ / Σ wᵢ,   wᵢ = 1 / dᵢ²\nspeed = √(u² + v²)")

            step("3. Slope from the terrain",
                 text: "Elevation h comes from AWS Terrain Tiles at zoom 12 (pixels of about 24 m in the Rockies). The gradient uses each pixel's four neighbours, m metres apart; it gives the slope angle and the downhill direction d, a unit vector:",
                 formula: "∂h/∂x = (h[E] − h[W]) / 2·m\n∂h/∂y = (h[N] − h[S]) / 2·m\nslope = atan |∇h|\nd = −∇h / |∇h|")

            step("4. Up, down or across",
                 text: "The wind vector is projected onto the slope. Below 3° the ground counts as flat and isn't coloured.",
                 formula: "up    = −(u·dₑ + v·dₙ)    > 0 upslope\ncross = −u·dₙ + v·dₑ      > 0 from the left\noff   = acos(up / speed)   angle off upslope")

            step("5. Colour",
                 text: "The colour gets stronger as |up| (or |cross|) approaches the full-colour speed set in Settings (6 m/s by default):",
                 formula: "t = smoothstep(0.05, 1, |up| / full)")

            step("6. Kite filter and windows",
                 text: "A slope suits a kite when all of these hold (defaults, adjustable in Settings). A kite window is two or more hours in a row that match.",
                 formula: "4 ≤ speed ≤ 10 m/s\n5° ≤ slope ≤ 30°\noff ≤ 60°")

            step("7. Do the models agree?",
                 text: "Each hour compares every model with data (at least two). Low: they disagree on up versus down (ignoring winds under 1 m/s), or their speeds differ by more than 6 m/s. High: speeds within 3 m/s. Medium otherwise.",
                 formula: nil)

            Section {
                Text("The AI only puts these computed facts into sentences. Every number and name it writes is checked against them, and a plain summary is shown if a check fails.")
                Text("Modelled wind is not an avalanche forecast or a safety assessment. Models are often wrong in complex terrain.")
                    .foregroundStyle(.secondary)
            } header: {
                Text("Limits")
            }

            Section {
                Link(destination: Self.inspiration) {
                    Label("Skeena Hub slope wind map", systemImage: "safari")
                }
                .accessibilityIdentifier("inspirationLink")
            } header: {
                Text("Inspiration")
            } footer: {
                Text("The idea of colouring terrain by slope wind comes from the Skeena Hub wind map. This app's maths and code were written independently from the vector geometry above.")
            }
        }
        .navigationTitle("How It Works")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ title: String, text: String, formula: String?) -> some View {
        Section {
            Text(text)
            if let formula {
                Text(formula)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(.vertical, 4)
                    .accessibilityLabel("Formula: \(formula)")
            }
        } header: {
            Text(title)
        }
    }
}

#Preview {
    NavigationStack { HowItWorksView() }
}

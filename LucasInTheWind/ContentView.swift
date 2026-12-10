//
//  ContentView.swift
//  LucasInTheWind
//
//  Created by Maxime LECLERCQ on 12/9/26.
//

import SwiftUI

/// Placeholder root screen until the map lands in M3.
struct ContentView: View {
    let environment: AppEnvironment

    private var fixturesIntact: Bool { FixtureBundle.isIntact() }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "wind")
                .font(.largeTitle)
                .foregroundStyle(.tint)
            Text("Lucas in the Wind")
                .font(.title2.bold())
            Text(environment == .fixtures ? "Fixture data" : "Live data")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("dataMode")
                .accessibilityValue(environment.rawValue)
            if environment == .fixtures {
                Label(
                    fixturesIntact ? "Fixtures.bundle OK" : "Fixtures.bundle missing",
                    systemImage: fixturesIntact ? "checkmark.circle" : "exclamationmark.triangle"
                )
                .font(.footnote)
                .foregroundStyle(fixturesIntact ? Color.secondary : Color.red)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("fixturesStatus")
                .accessibilityValue(fixturesIntact ? "ok" : "missing")
            }
        }
        .padding()
    }
}

#Preview {
    ContentView(environment: .fixtures)
}

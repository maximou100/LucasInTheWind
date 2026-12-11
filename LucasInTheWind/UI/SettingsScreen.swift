//
//  SettingsScreen.swift
//  LucasInTheWind
//

import SwiftUI

extension Color {
    init(hex: UInt32) {
        let c = Palette.rgb(hex)
        self.init(red: c.r, green: c.g, blue: c.b)
    }
}

/// 01 §5: units, kite filter, colour scale, auto-refresh, notifications, data source (debug), attributions, disclaimer.
struct SettingsScreen: View {
    @Bindable var store: SettingsStore
    let environment: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    private var units: SpeedUnit { store.settings.units }

    private func speed(_ ms: Double) -> String {
        Format.speed(ms, units)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Wind speed", selection: $store.settings.units) {
                        ForEach(SpeedUnit.allCases) { Text($0.symbol).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("unitsPicker")
                } header: {
                    SectionHeader("Units")
                }

                Section {
                    Picker("Theme", selection: $store.settings.theme) {
                        ForEach(AppTheme.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("themePicker")
                } header: {
                    SectionHeader("Appearance")
                } footer: {
                    SectionFooter("“iPhone” follows your iPhone's light or dark setting.")
                }

                Section {
                    SettingStepper("Minimum speed: \(speed(store.settings.kiteFilter.minSpeed))",
                                   value: $store.settings.kiteFilter.minSpeed,
                                   in: 1...(store.settings.kiteFilter.maxSpeed - 1))
                    SettingStepper("Maximum speed: \(speed(store.settings.kiteFilter.maxSpeed))",
                                   value: $store.settings.kiteFilter.maxSpeed,
                                   in: (store.settings.kiteFilter.minSpeed + 1)...25)
                    SettingStepper("Minimum slope: \(Int(store.settings.kiteFilter.minSlope))°",
                                   value: $store.settings.kiteFilter.minSlope,
                                   in: 3...(store.settings.kiteFilter.maxSlope - 1))
                    SettingStepper("Maximum slope: \(Int(store.settings.kiteFilter.maxSlope))°",
                                   value: $store.settings.kiteFilter.maxSlope,
                                   in: (store.settings.kiteFilter.minSlope + 1)...45)
                    SettingStepper("Max. angle off upslope: \(Int(store.settings.kiteFilter.maxOffUpslope))°",
                                   value: $store.settings.kiteFilter.maxOffUpslope, in: 15...90, step: 5)
                    Button("Reset to defaults") { store.settings.kiteFilter = KiteFilter() }
                        .fontWeight(.semibold)
                        // System blue on white is ~4:1; this darker blue clears 4.5:1.
                        .foregroundStyle(Color(red: 0, green: 0.36, blue: 0.80))
                } header: {
                    SectionHeader("Kite filter")
                } footer: {
                    SectionFooter("Slopes that don't match are faded on the map, and kite windows use these limits.")
                }

                Section {
                    SettingStepper("Full colour at \(speed(store.settings.fullScale))",
                                   value: $store.settings.fullScale, in: 4...20)
                } header: {
                    SectionHeader("Map colours")
                } footer: {
                    SectionFooter("The upslope or cross-slope component at which the overlay colour is strongest.")
                }

                Section {
                    Picker("Auto-refresh", selection: $store.settings.autoRefresh) {
                        ForEach(AutoRefresh.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Kite window notifications", isOn: $store.settings.notificationsOn)
                    SettingStepper("Notify windows of \(store.settings.minimumWindowHours) h or more",
                                   value: Binding(get: { Double(store.settings.minimumWindowHours) },
                                                  set: { store.settings.minimumWindowHours = Int($0) }),
                                   in: 2...8)
                        .disabled(!store.settings.notificationsOn)
                } header: {
                    SectionHeader("Favourites")
                } footer: {
                    SectionFooter("iOS decides when background refreshes run. Only favourite regions (up to 3) refresh automatically.")
                }

                #if DEBUG
                Section {
                    Picker("Data source", selection: Binding(
                        get: { UserDefaults.standard.bool(forKey: AppEnvironment.launchArgumentKey) ? AppEnvironment.fixtures : .live },
                        set: { UserDefaults.standard.set($0 == .fixtures, forKey: AppEnvironment.launchArgumentKey) })) {
                        Text("Live").tag(AppEnvironment.live)
                        Text("Fixtures").tag(AppEnvironment.fixtures)
                    }
                } header: {
                    SectionHeader("Developer")
                } footer: {
                    SectionFooter("Now running on \(environment == .fixtures ? "fixtures" : "live data"). A change applies after relaunching.")
                }
                #endif

                Section {
                    NavigationLink("About the data") { AttributionsView() }
                        .accessibilityIdentifier("aboutTheData")
                    Button("Show the welcome screen again") { store.settings.onboardingAcknowledged = false }
                }

                Section {
                    Text(Onboarding.disclaimer)
                        .font(.footnote)
                        .accessibilityIdentifier("settingsDisclaimer")
                } header: {
                    SectionHeader("Safety")
                }

                Section {
                    LabeledContent("Version", value: AppInfo.version)
                        .accessibilityIdentifier("aboutVersion")
                    LabeledContent("Build", value: AppInfo.build)
                        .accessibilityIdentifier("aboutBuild")
                    LabeledContent("Developer", value: AppInfo.developer)
                        .accessibilityIdentifier("aboutDeveloper")
                } header: {
                    SectionHeader("About")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // A plain toolbar button: the tinted "confirm" style puts white text on blue glass.
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("settingsDone")
                }
            }
        }
    }
}

/// Section header in full-contrast text.
private struct SectionHeader: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        // An absolute colour: inside a Form, `.primary` resolves to the header's own (grey) level.
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color(uiColor: .label))
    }
}

/// Section footer in full-contrast text that wraps at any size.
private struct SectionFooter: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.footnote).foregroundStyle(Color(uiColor: .label)).fixedSize(horizontal: false, vertical: true)
    }
}

/// A stepper whose label wraps instead of shrinking at large text sizes.
private struct SettingStepper: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    init(_ label: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double = 1) {
        self.label = label
        _value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        Stepper(value: $value, in: range, step: step) {
            Text(label).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Settings → About the data (04 §Attribution).
struct AttributionsView: View {
    var body: some View {
        List {
            Section("Weather") {
                Link("Weather data by Open-Meteo.com (CC BY 4.0)", destination: URL(string: "https://open-meteo.com")!)
                Text("Model data: Environment and Climate Change Canada (HRDPS, RDPS, GDPS)")
                Text("ECMWF IFS open data © ECMWF (CC BY 4.0; data interpolated and post-processed)")
            }
            Section("Terrain") {
                Link("Terrain Tiles: Mapzen / AWS Open Data, sources incl. NRCan CDEM, SRTM",
                     destination: URL(string: "https://github.com/tilezen/joerd/blob/master/docs/attribution.md")!)
            }
            Section("Basemap") {
                Link("Basemap: OpenFreeMap, © OpenMapTiles, © OpenStreetMap contributors",
                     destination: URL(string: "https://www.openstreetmap.org/copyright")!)
            }
            Section("Maths") {
                Text("Slope-wind maths: Lucas in the Wind (independent implementation)")
            }
        }
        .navigationTitle("About the data")
        .accessibilityIdentifier("attributions")
    }
}

/// Version and build from the app bundle; the developer's name.
enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
    }

    static let developer = "Max Leclercq"
}

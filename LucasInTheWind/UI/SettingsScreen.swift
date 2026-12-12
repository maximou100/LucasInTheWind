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
    let app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRestore = false
    @State private var backupMessage: String?

    private var backup: CloudBackup { app.backup }

    private var units: SpeedUnit { store.settings.units }

    private func speed(_ ms: Double) -> String {
        Format.speed(ms, units)
    }

    private var lastBackupText: String {
        guard let info = backup.info else { return "Never" }
        return "\(info.date.formatted(date: .abbreviated, time: .shortened)), \(info.device)"
    }

    private var backupFooter: String {
        if environment == .fixtures { return "Backup is off in Fixture mode; test data never leaves the device." }
        if !backup.isAvailable { return "Sign in to iCloud in the iPhone's Settings to back up." }
        return "Settings, spots, favourites and regions are copied to your iCloud when you leave the app, "
            + "and restored automatically if you reinstall. Forecasts and offline maps download again."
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

                Section {
                    Toggle("Back up to iCloud", isOn: $store.settings.iCloudBackupOn)
                        .disabled(!backup.isAvailable)
                        .accessibilityIdentifier("iCloudBackupToggle")
                    LabeledContent("Last backup", value: lastBackupText)
                        .accessibilityIdentifier("lastBackup")
                    Button("Back Up Now") {
                        do {
                            try backup.backUp()
                            backupMessage = "Backed up."
                        } catch {
                            backupMessage = error.localizedDescription
                        }
                    }
                    .disabled(!backup.isAvailable)
                    .accessibilityIdentifier("backUpNow")
                    Button("Restore from iCloud…") { confirmRestore = true }
                        .disabled(!backup.isAvailable || backup.info == nil)
                        .accessibilityIdentifier("restoreBackup")
                    if let message = backupMessage ?? backup.lastError {
                        Text(message).font(.footnote)
                    }
                } header: {
                    SectionHeader("iCloud Backup")
                } footer: {
                    SectionFooter(backupFooter)
                }
                .confirmationDialog("Restore from iCloud?", isPresented: $confirmRestore, titleVisibility: .visible) {
                    Button("Replace This iPhone's Data", role: .destructive) {
                        do {
                            try app.restoreFromBackup()
                            backupMessage = "Restored from the backup."
                        } catch {
                            backupMessage = error.localizedDescription
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Your settings, spots, favourites and regions on this iPhone are replaced by the backup from \(lastBackupText). Offline downloads aren't included.")
                }

                Section {
                    LabeledContent("On-device model", value: OnDeviceAI.status.description)
                        .accessibilityIdentifier("aiStatus")
                    Toggle("Spot briefings", isOn: $store.settings.aiBriefingsOn)
                        .accessibilityIdentifier("aiBriefingsToggle")
                    Toggle("Plain-language spot search", isOn: $store.settings.aiSearchOn)
                        .accessibilityIdentifier("aiSearchToggle")
                } header: {
                    SectionHeader("On-device AI")
                } footer: {
                    SectionFooter("Apple Intelligence runs on this iPhone; nothing is sent anywhere. It only words facts "
                                  + "taken from the forecast: every number and name it writes is checked against the data, "
                                  + "and if a check fails you see a plain summary instead. Turned off, briefings use the "
                                  + "plain summary and search uses keywords.")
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
                    NavigationLink("How the calculations work") { HowItWorksView() }
                        .accessibilityIdentifier("howItWorks")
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
                    LabeledContent("AI", value: "Apple Foundation Models, on-device")
                        .accessibilityIdentifier("aboutAI")
                    LabeledContent("Map engine", value: "MapLibre Native \(MapLibreInfo.frameworkVersion ?? "")")
                    LabeledContent("Weather", value: "Open-Meteo: HRDPS, RDPS, GDPS, ECMWF")
                } header: {
                    SectionHeader("About")
                } footer: {
                    SectionFooter("No account and no tracking. Your data stays on this iPhone, and in your own iCloud "
                                  + "when backup is on.")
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

/// Settings → About the data: credits and licences, worded as each source requires (audited 2026-12-12).
struct AttributionsView: View {
    var body: some View {
        List {
            Section("Weather") {
                Link("Weather data by Open-Meteo.com", destination: URL(string: "https://open-meteo.com")!)
                Link("Licence: CC BY 4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
                Text("Data Source: Environment and Climate Change Canada (HRDPS, RDPS, GDPS), via Open-Meteo. "
                     + "Licensed under the ECCC Data Servers End-use Licence. Not endorsed by ECCC.")
                Text("© \(AttributionsView.year) European Centre for Medium-Range Weather Forecasts (ECMWF). This service is "
                     + "based on data and products of ECMWF (CC BY 4.0). ECMWF accepts no liability for errors or omissions.")
                Text("Changes: the model data is interpolated to the terrain and post-processed by Lucas in the Wind.")
            }
            Section("Terrain") {
                Link("Terrain Tiles: Mapzen / AWS Open Data, sources incl. NRCan CDEM, SRTM",
                     destination: URL(string: "https://github.com/tilezen/joerd/blob/master/docs/attribution.md")!)
                Text("Contains information licensed under the Open Government Licence – Canada. "
                     + "SRTM data courtesy of the U.S. Geological Survey.")
            }
            Section("Basemap") {
                Link("© OpenFreeMap · © OpenMapTiles", destination: URL(string: "https://openfreemap.org")!)
                Link("Map data © OpenStreetMap contributors, available under the Open Database License (ODbL)",
                     destination: URL(string: "https://www.openstreetmap.org/copyright")!)
            }
            Section("Spots and maths") {
                Text("Seed spots: compiled by the developer (names and positions).")
                Text("Slope-wind maths: Lucas in the Wind (independent implementation).")
            }
            Section("Software licences") {
                DisclosureGroup("MapLibre Native (BSD 2-Clause)") {
                    Text(AttributionsView.mapLibreLicence)
                        .font(.footnote)
                        .textSelection(.enabled)
                }
                .accessibilityIdentifier("mapLibreLicence")
            }
        }
        .navigationTitle("About the data")
        .accessibilityIdentifier("attributions")
    }

    static var year: Int { Calendar(identifier: .gregorian).component(.year, from: Date()) }

    /// Verbatim from MapLibre Native's LICENSE.md (its BSD licence asks binaries to reproduce it).
    static let mapLibreLicence = """
        BSD 2-Clause License

        Copyright (c) 2021 MapLibre contributors
        Copyright (c) 2018-2021 MapTiler.com
        Copyright (c) 2014-2020 Mapbox

        Redistribution and use in source and binary forms, with or without modification, are permitted \
        provided that the following conditions are met:

        * Redistributions of source code must retain the above copyright notice, this list of conditions \
        and the following disclaimer.
        * Redistributions in binary form must reproduce the above copyright notice, this list of conditions \
        and the following disclaimer in the documentation and/or other materials provided with the distribution.

        THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR \
        IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND \
        FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS \
        BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES \
        (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR \
        PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, \
        STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF \
        THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
        """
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

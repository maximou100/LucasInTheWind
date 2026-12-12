//
//  PointSheet.swift
//  LucasInTheWind
//
//  Point forecast sheet (01 §2): header, three charts, model agreement, kite windows.
//

import Charts
import MapKit
import SwiftUI

extension ModelID {
    /// Okabe–Ito colours (colour-blind safe); each series also gets its own symbol.
    var chartColor: Color {
        Color(hex: Palette.models[self] ?? 0x888888)
    }
}

struct PointSheet: View {
    let viewModel: MapViewModel
    let spots: SpotsStore
    let selection: PointSelection
    let briefingGenerator: any BriefingGenerator
    let units: SpeedUnit

    @State private var forecast: PointForecast?
    @State private var placeName: String?
    @State private var errorText: String?
    /// The spot this sheet shows; set when a plain point is saved as a favourite pin.
    @State private var spotID: String?
    @State private var shareImage: Image?
    @State private var briefing: BriefingViewModel?
    @State private var briefingSheet: FactSheet?

    init(viewModel: MapViewModel, spots: SpotsStore, selection: PointSelection, briefingGenerator: any BriefingGenerator,
         units: SpeedUnit = .kmh) {
        self.viewModel = viewModel
        self.spots = spots
        self.selection = selection
        self.briefingGenerator = briefingGenerator
        self.units = units
        _spotID = State(initialValue: selection.spotID)
    }

    private var spot: Spot? { spotID.flatMap(spots.spot(id:)) }
    private var isFavourite: Bool { spotID.map(spots.isFavourite) ?? false }
    private var title: String { spot?.name ?? placeName ?? coordinateText }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let forecast {
                    PointForecastContent(forecast: forecast, filter: viewModel.settings.filter,
                                         selectedIndex: viewModel.selectedIndex(in: forecast), units: units)
                    actions
                    // Right under the Briefing button, and scrolled into view when it starts.
                    if let briefing, let briefingSheet {
                        BriefingCard(briefing: briefing, sheet: briefingSheet)
                            .id("briefing")
                    }
                    // Open-Meteo's terms ask for the credit next to where its data is shown.
                    Link("Weather data by Open-Meteo.com (CC BY 4.0)", destination: URL(string: "https://open-meteo.com")!)
                        .font(.caption)
                        .accessibilityIdentifier("openMeteoCredit")
                } else if let errorText {
                    ContentUnavailableView("No forecast here", systemImage: "wind",
                                           description: Text(errorText))
                } else {
                    ProgressView("Computing forecast…").frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .padding()
        }
        .accessibilityIdentifier("pointSheet")
        .onChange(of: briefingSheet) {
            withAnimation { proxy.scrollTo("briefing", anchor: .bottom) }
        }
        }
        .task(id: selection.id) { await load() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("pointTitle")
            if let terrain = forecast?.terrain {
                let aspect = terrain.aspectDeg.map { "faces \(SlopeWindMath.compass8($0))" } ?? "flat"
                Text("\(Int(terrain.elevation.rounded())) m · slope \(Int(terrain.slopeDeg.rounded()))° · \(aspect)")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let forecast {
                Text(forecast.method == .regionIDW ? "Same model cells as the map"
                                                   : "Point forecast (nearest model cell)")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("pointMethod")
            }
        }
    }

    private var coordinateText: String {
        String(format: "%.3f° N, %.3f° W", selection.lat, -selection.lon)
    }

    private var actions: some View {
        HStack {
            Button {
                if let spotID {
                    spots.toggleFavourite(spotID)
                } else {
                    // A plain map point becomes a favourite pin.
                    spotID = spots.addPin(name: title, lat: selection.lat, lon: selection.lon, favourite: true).id
                }
            } label: {
                Label(isFavourite ? "Favourite" : "Add to favourites", systemImage: isFavourite ? "star.fill" : "star")
            }
            .accessibilityIdentifier("favouriteButton")
            Button {
                Task { await startBriefing() }
            } label: {
                Label("Briefing", systemImage: "text.bubble")
            }
            .disabled(forecast == nil || isBriefingWriting)
            .accessibilityIdentifier("briefingButton")
            Spacer()
            if let shareImage {
                ShareLink(item: shareImage, preview: SharePreview(title, image: shareImage)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
        }
        .buttonStyle(.bordered)
    }

    private var isBriefingWriting: Bool {
        if case .writing = briefing?.state { return true }
        return false
    }

    /// A briefing for the day of the map's selected hour, from this point's fact sheet.
    private func startBriefing() async {
        guard let forecast else { return }
        let now = viewModel.environment.now()
        let day = DateInterval(start: Calendar.current.startOfDay(for: viewModel.selectedTime ?? now), duration: 86_400)
        let sheet = FactSheet.make(spotName: title, forecast: forecast, day: day, now: now,
                                   fetchedAt: viewModel.forecasts.values.map(\.fetchedAt).min(),
                                   runs: viewModel.forecasts.mapValues(\.runInit), timeZone: .current, units: units)
        let model = BriefingViewModel(generator: briefingGenerator, spotNames: spots.all.map(\.name))
        briefingSheet = sheet
        briefing = model
        await model.run(for: sheet)
    }

    private func load() async {
        do {
            let result = try await viewModel.pointForecast(lat: selection.lat, lon: selection.lon)
            forecast = result
            // Hours inside any window here, so the scrubber can tap when it crosses a window edge.
            let windows = result.allAgreeWindows + result.models.flatMap { result.windows(for: $0) }
            viewModel.selectedPointWindowHours = Set(result.times.filter { time in
                windows.contains { $0.start <= time && time <= $0.end }
            })
            shareImage = renderShareImage(result)
        } catch {
            errorText = error.localizedDescription
        }
        placeName = await Self.placeName(lat: selection.lat, lon: selection.lon, environment: viewModel.environment)
    }

    /// The charts card as an image for sharing.
    private func renderShareImage(_ forecast: PointForecast) -> Image? {
        let card = PointForecastContent(forecast: forecast, filter: viewModel.settings.filter,
                                        selectedIndex: viewModel.selectedIndex(in: forecast), units: units)
            .padding()
            .frame(width: 390)
            .background(Color(.systemBackground))
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        return renderer.uiImage.map { Image(uiImage: $0) }
    }

    /// Reverse geocoding needs the network, so Fixture mode keeps the coordinates as the title.
    private static func placeName(lat: Double, lon: Double, environment: AppEnvironment) async -> String? {
        guard environment == .live,
              let request = MKReverseGeocodingRequest(location: CLLocation(latitude: lat, longitude: lon)) else {
            return nil
        }
        return try? await request.mapItems.first?.name
    }
}

/// Charts, agreement and windows: shared by the sheet and the share image.
struct PointForecastContent: View {
    let forecast: PointForecast
    let filter: KiteFilter
    let selectedIndex: Int?
    var units: SpeedUnit = .kmh

    private var selectedTime: Date? { selectedIndex.map { forecast.times[$0] } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            agreementRow
            ChartCard(title: "Wind speed", caption: "Solid: 10 m wind · dotted: gust · band: your kite range") {
                SpeedChart(forecast: forecast, filter: filter, selected: selectedTime, units: units)
            }
            ChartCard(title: "Upslope component", caption: "Above zero: blowing up the slope") {
                UpslopeChart(forecast: forecast, selected: selectedTime, units: units)
            }
            ChartCard(title: "Wind direction", caption: "Arrows point where the wind goes, every 3 h") {
                DirectionChart(forecast: forecast, selected: selectedTime)
            }
            KiteWindowsSection(forecast: forecast)
        }
    }

    private var agreementRow: some View {
        let agreement = selectedIndex.map { forecast.agreement(at: $0) } ?? .notAvailable
        let text = switch agreement {
        case .high: "High"
        case .medium: "Medium"
        case .low: "Low"
        case .notAvailable: "n/a (fewer than 2 models)"
        }
        return LabeledContent("Model agreement") {
            Text(text).bold().foregroundStyle(.primary)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("agreementRow")
    }
}

private struct ChartCard<Content: View>: View {
    let title: String
    let caption: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
            content
            Text(caption).font(.caption).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Chart data

private struct SeriesPoint: Identifiable {
    let model: ModelID
    let time: Date
    let value: Double
    var id: String { "\(model.rawValue)-\(time.timeIntervalSince1970)" }
}

private extension PointForecast {
    func points(_ value: (PointHour) -> Double?) -> [SeriesPoint] {
        models.flatMap { model in
            zip(times, series[model]?.hours ?? []).compactMap { time, hour in
                hour.flatMap(value).map { SeriesPoint(model: model, time: time, value: $0) }
            }
        }
    }

    var timeDomain: ClosedRange<Date> {
        (times.first ?? .now)...(times.last ?? .now)
    }
}

private extension View {
    /// The same time axis on every chart: short labels every 12 h, so the charts line up.
    func pointChartTimeAxis(_ domain: ClosedRange<Date>) -> some View {
        chartXScale(domain: domain)
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 12)) {
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated).hour())
                }
            }
    }
}

// MARK: - Charts

private struct SpeedChart: View {
    let forecast: PointForecast
    let filter: KiteFilter
    let selected: Date?
    let units: SpeedUnit

    var body: some View {
        let f = units.factor
        let speeds = forecast.points { $0.speed * f }
        let gusts = forecast.points { $0.gust.map { $0 * f } }
        let models = forecast.models
        let graph = AudioGraph(title: "Wind speed", unit: units.symbol, forecast: forecast, points: speeds,
                               summary: "10 m wind speed per model; kite range \(Format.speed(filter.minSpeed, units)) to \(Format.speed(filter.maxSpeed, units)).")
        Chart {
            RectangleMark(xStart: .value("Start", forecast.timeDomain.lowerBound),
                          xEnd: .value("End", forecast.timeDomain.upperBound),
                          yStart: .value("Kite minimum", filter.minSpeed * f),
                          yEnd: .value("Kite maximum", filter.maxSpeed * f))
                .foregroundStyle(Color.green.opacity(0.12))
            ForEach(speeds) { point in
                LineMark(x: .value("Time", point.time), y: .value("Speed", point.value),
                         series: .value("Series", point.model.displayName))
                    .foregroundStyle(by: .value("Model", point.model.displayName))
            }
            ForEach(gusts) { point in
                LineMark(x: .value("Time", point.time), y: .value("Gust", point.value),
                         series: .value("Series", point.model.displayName + " gust"))
                    .foregroundStyle(by: .value("Model", point.model.displayName))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            if let selected {
                RuleMark(x: .value("Selected hour", selected)).foregroundStyle(.secondary)
            }
        }
        .chartForegroundStyleScale(domain: models.map(\.displayName), range: models.map(\.chartColor))
        .chartYAxisLabel(units.symbol)
        .pointChartTimeAxis(forecast.timeDomain)
        .frame(height: 170)
        .accessibilityChartDescriptor(graph)
        .accessibilityIdentifier("chart.speed")
        .debugAudioGraphValue(graph)
    }
}

private struct UpslopeChart: View {
    let forecast: PointForecast
    let selected: Date?
    let units: SpeedUnit

    var body: some View {
        let ups = forecast.points { $0.slope.map { $0.up * units.factor } }
        let models = forecast.models
        let top = max(ups.map(\.value).max() ?? 1, 1)
        let isFlat = forecast.terrain.map { $0.slopeDeg < SlopeWindMath.flatSlopeDeg } ?? false
        let graph = AudioGraph(title: "Upslope component", unit: units.symbol, forecast: forecast, points: ups,
                               summary: "Positive values blow up the slope, negative values down it.")
        Chart {
            RectangleMark(xStart: .value("Start", forecast.timeDomain.lowerBound),
                          xEnd: .value("End", forecast.timeDomain.upperBound),
                          yStart: .value("Zero", 0), yEnd: .value("Top", top))
                .foregroundStyle(Color.orange.opacity(isFlat ? 0 : 0.08))
            RuleMark(y: .value("Zero", 0)).foregroundStyle(.secondary)
            ForEach(ups) { point in
                LineMark(x: .value("Time", point.time), y: .value("Upslope", point.value),
                         series: .value("Series", point.model.displayName))
                    .foregroundStyle(by: .value("Model", point.model.displayName))
            }
            if let selected {
                RuleMark(x: .value("Selected hour", selected)).foregroundStyle(.secondary)
            }
        }
        .chartForegroundStyleScale(domain: models.map(\.displayName), range: models.map(\.chartColor))
        .chartYAxisLabel(units.symbol)
        .pointChartTimeAxis(forecast.timeDomain)
        .frame(height: 170)
        .accessibilityChartDescriptor(graph)
        .accessibilityIdentifier("chart.upslope")
        .debugAudioGraphValue(graph)
        // After the chart's accessibility modifiers, so the note stays its own element.
        .overlay {
            if forecast.terrain == nil {
                Text("Terrain unavailable here").font(.caption).foregroundStyle(.secondary)
            } else if isFlat {
                Text("Flat ground here (< 3°): no upslope component")
                    .font(.caption)
                    .padding(6)
                    .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }
}

private struct DirectionChart: View {
    let forecast: PointForecast
    let selected: Date?

    var body: some View {
        // Every third hour keeps the arrows readable.
        let points = forecast.points { $0.fromDeg }.filter {
            Int($0.time.timeIntervalSince1970 / 3600) % 3 == 0
        }
        let models = forecast.models
        let graph = AudioGraph(title: "Wind direction", unit: "degrees", forecast: forecast, points: points,
                               summary: "Direction the wind comes from, every 3 hours, per model.", range: 0...360)
        Chart {
            ForEach(points) { point in
                PointMark(x: .value("Time", point.time), y: .value("Model", point.model.displayName))
                    .symbol {
                        Image(systemName: "arrow.up")
                            .font(.caption2.bold())
                            .rotationEffect(.degrees(point.value + 180))
                            .foregroundStyle(point.model.chartColor)
                    }
            }
            if let selected {
                RuleMark(x: .value("Selected hour", selected)).foregroundStyle(.secondary)
            }
        }
        .chartYScale(domain: models.map(\.displayName))
        // Model names on the leading side (trailing labels spill past the view), no gridlines through them.
        .chartYAxis {
            AxisMarks(position: .leading) { AxisValueLabel() }
        }
        .pointChartTimeAxis(forecast.timeDomain)
        .frame(height: CGFloat(28 * max(models.count, 1) + 30))
        .accessibilityChartDescriptor(graph)
        .accessibilityIdentifier("chart.direction")
        .debugAudioGraphValue(graph)
    }
}

// MARK: - Kite windows

private struct KiteWindowsSection: View {
    let forecast: PointForecast

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Kite windows").font(.headline)
            let agreed = forecast.allAgreeWindows
            if !agreed.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("All models agree").font(.subheadline.bold())
                    ForEach(agreed, id: \.self) { Text(Self.describe($0)) }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
            }
            ForEach(forecast.models, id: \.self) { model in
                let windows = forecast.windows(for: model)
                // Name above the windows: no fixed widths, so nothing clips at large text sizes.
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.displayName).bold()
                    Text(windows.isEmpty ? "No window" : windows.map(Self.describe).joined(separator: "\n"))
                        .foregroundStyle(windows.isEmpty ? .secondary : .primary)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kiteWindows")
    }

    static func describe(_ window: KiteWindow) -> String {
        let start = window.start.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        let end = window.end.formatted(.dateTime.hour().minute())
        return "\(start)–\(end) (\(window.hours) h)"
    }
}

// MARK: - Audio graphs

/// Audio graph for VoiceOver: one series per model over time.
private struct AudioGraph: AXChartDescriptorRepresentable {
    let title: String
    let unit: String
    let summary: String
    let start: Date
    let end: Date
    let range: ClosedRange<Double>
    let series: [(name: String, points: [(x: Double, y: Double)])]

    init(title: String, unit: String, forecast: PointForecast, points: [SeriesPoint], summary: String,
         range: ClosedRange<Double>? = nil) {
        self.title = title
        self.unit = unit
        self.summary = summary
        start = forecast.timeDomain.lowerBound
        end = max(forecast.timeDomain.upperBound, start.addingTimeInterval(3600))
        let values = points.map(\.value)
        self.range = range ?? (min(values.min() ?? 0, 0)...max(values.max() ?? 1, 1))
        series = forecast.models.map { model in
            (model.displayName, points.filter { $0.model == model }.map { ($0.time.timeIntervalSince1970, $0.value) })
        }
    }

    /// What UI tests read (DEBUG only): proves a descriptor with real series is attached.
    var testDescription: String {
        "audiograph:\(series.count) series, \(series.map(\.points.count).reduce(0, +)) points"
    }

    func makeChartDescriptor() -> AXChartDescriptor {
        let xAxis = AXNumericDataAxisDescriptor(title: "Time", range: start.timeIntervalSince1970...end.timeIntervalSince1970,
                                                gridlinePositions: []) { value in
            Date(timeIntervalSince1970: value).formatted(.dateTime.weekday(.wide).hour().minute())
        }
        let unit = self.unit
        let yAxis = AXNumericDataAxisDescriptor(title: title, range: range, gridlinePositions: []) { value in
            String(format: "%.1f %@", value, unit)
        }
        let dataSeries = series.map { entry in
            AXDataSeriesDescriptor(name: entry.name, isContinuous: true,
                                   dataPoints: entry.points.map { AXDataPoint(x: $0.x, y: $0.y) })
        }
        return AXChartDescriptor(title: title, summary: summary, xAxis: xAxis, yAxis: yAxis,
                                 additionalAxes: [], series: dataSeries)
    }
}

private extension View {
    @ViewBuilder
    func debugAudioGraphValue(_ graph: AudioGraph) -> some View {
        #if DEBUG
        accessibilityValue(graph.testDescription)
        #else
        self
        #endif
    }
}

/// The briefing card: validated sentences only, the fixed label, and an always-visible disclaimer.
private struct BriefingCard: View {
    let briefing: BriefingViewModel
    let sheet: FactSheet

    private var sentences: [String] {
        switch briefing.state {
        case .idle: []
        case let .writing(sentences), let .done(sentences, _): sentences
        }
    }

    private var sourceValue: String {
        switch briefing.state {
        case .done(_, .onDevice): "onDevice"
        case .done(_, .template): "template"
        case .writing: "writing"
        case .idle: "idle"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Briefing", systemImage: "text.bubble").font(.headline)
            if sentences.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                Text(sentences.joined(separator: " "))
                    .font(.body)
                    .accessibilityIdentifier("briefingText")
                    .accessibilityValue(sourceValue)
            }
            Text(briefing.label(for: sheet))
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("briefingLabel")
            Text("Modelled wind. Not an avalanche forecast or a safety assessment. Check avalanche.ca and conditions on site.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("briefingDisclaimer")
        }
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

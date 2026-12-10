//
//  WindWidget.swift
//  WindWidget
//
//  Top favourite → next kite window (01 §Glanceables). Reads the timeline the app writes to the
//  App Group and never fetches anything itself.
//

import SwiftUI
import WidgetKit

/// Mirror of the app's `WidgetTimeline` (LucasInTheWind/System/WidgetTimelineWriter.swift):
/// same keys, ISO-8601 dates. The app's tests pin the fixture values used in the previews below.
struct WidgetTimeline: Codable, Equatable {
    static let fileName = "widget-timeline.json"

    var generatedAt: Date
    var spotName: String?
    var headline: String
    var source: String?
    var windowStart: Date?
    var windowEnd: Date?

    /// The app's output for the fixtures (Bow Lake favourite, 2026-12-10T05:00Z): no window.
    static let fixture = WidgetTimeline(
        generatedAt: Date(timeIntervalSince1970: 1_796_878_800),
        spotName: "Bow Lake and Bow Glacier flats", headline: "No window in 48 h", source: nil)

    /// Illustrative: what a window looks like.
    static let exampleWindow = WidgetTimeline(
        generatedAt: Date(timeIntervalSince1970: 1_796_878_800),
        spotName: "Bow Lake and Bow Glacier flats", headline: "Sat 11:00–15:00 · W 22 km/h · upslope",
        source: "All models agree", windowStart: Date(timeIntervalSince1970: 1_797_102_000),
        windowEnd: Date(timeIntervalSince1970: 1_797_116_400))

    static func load() -> WidgetTimeline? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "LITWAppGroup") as? String,
              let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group),
              let data = try? Data(contentsOf: directory.appending(path: fileName)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetTimeline.self, from: data)
    }
}

struct WindEntry: TimelineEntry {
    let date: Date
    /// `nil` until the app has written a timeline.
    let timeline: WidgetTimeline?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> WindEntry {
        WindEntry(date: .now, timeline: .exampleWindow)
    }

    func getSnapshot(in context: Context, completion: @escaping (WindEntry) -> Void) {
        completion(WindEntry(date: .now, timeline: WidgetTimeline.load() ?? .exampleWindow))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WindEntry>) -> Void) {
        let timeline = WidgetTimeline.load()
        // The app reloads widgets after each refresh; also look again once the window has passed.
        let next = max(timeline?.windowEnd ?? .distantPast, Date.now.addingTimeInterval(3600))
        completion(Timeline(entries: [WindEntry(date: .now, timeline: timeline)], policy: .after(next)))
    }
}

struct WindWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WindEntry

    private var spotName: String { entry.timeline?.spotName ?? "Lucas in the Wind" }
    private var headline: String { entry.timeline?.headline ?? "Open the app to load a forecast" }
    private var hasWindow: Bool { entry.timeline?.windowStart != nil }

    var body: some View {
        switch family {
        case .accessoryRectangular:
            LockScreenContent(spotName: spotName, headline: headline)
        default:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "wind")
                    Text(spotName).lineLimit(family == .systemSmall ? 2 : 1)
                }
                .font(.caption.bold())
                .foregroundStyle(.secondary)

                Text(hasWindow ? "Next kite window" : "Kite windows")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(headline)
                    .font(family == .systemSmall ? .subheadline.bold() : .title3.bold())
                    .foregroundStyle(hasWindow ? Color.orange : Color.primary)
                    .minimumScaleFactor(0.7)
                if let source = entry.timeline?.source {
                    Text(source).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text("Modelled wind, not a safety assessment")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The Lock Screen (accessory rectangular) layout.
struct LockScreenContent: View {
    let spotName: String
    let headline: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(spotName, systemImage: "wind")
                .font(.headline)
                .lineLimit(1)
                .widgetAccentable()
            Text(headline)
                .font(.caption)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WindWidget: Widget {
    let kind = "WindWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            WindWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Next kite window")
        .description("Your top favourite spot's next kite window.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

#Preview("Small · fixture", as: .systemSmall) {
    WindWidget()
} timeline: {
    WindEntry(date: .now, timeline: .fixture)
    WindEntry(date: .now, timeline: .exampleWindow)
}

#Preview("Medium · fixture", as: .systemMedium) {
    WindWidget()
} timeline: {
    WindEntry(date: .now, timeline: .fixture)
    WindEntry(date: .now, timeline: .exampleWindow)
}

#Preview("Lock Screen · fixture", as: .accessoryRectangular) {
    WindWidget()
} timeline: {
    WindEntry(date: .now, timeline: .fixture)
    WindEntry(date: .now, timeline: .exampleWindow)
}



//
//  WidgetTimelineWriter.swift
//  LucasInTheWind
//

import Foundation
import WidgetKit

/// The shared App Group (`group.<app bundle id>`), read from the `LITWAppGroup` Info.plist key,
/// which both the app and the widget derive from their bundle identifiers.
enum AppGroup {
    static var identifier: String? {
        Bundle.main.object(forInfoDictionaryKey: "LITWAppGroup") as? String
    }

    static var containerURL: URL? {
        identifier.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
    }
}

/// Everything the widget shows (01 §Glanceables: it reads this file and never fetches).
/// Contract: `WidgetTimeline` in WindWidget/WindWidget.swift decodes the same keys with ISO-8601 dates.
struct WidgetTimeline: Codable, Sendable, Equatable {
    static let fileName = "widget-timeline.json"

    var generatedAt: Date
    /// The top favourite spot, or `nil` when there are no favourites.
    var spotName: String?
    /// "Sat 11:00–15:00 · W 22 km/h · upslope", "No window in 48 h" or a hint.
    var headline: String
    /// "All models agree" or the model name; `nil` without a window.
    var source: String?
    var windowStart: Date?
    /// The end of the window's last hour.
    var windowEnd: Date?

    static func make(spotName: String?, next: WindowSummary?, now: Date, timeZone: TimeZone,
                     units: SpeedUnit = .kmh) -> WidgetTimeline {
        guard let spotName else {
            return WidgetTimeline(generatedAt: now, spotName: nil, headline: "Add a favourite spot", source: nil)
        }
        guard let next else {
            return WidgetTimeline(generatedAt: now, spotName: spotName, headline: "No window in 48 h", source: nil)
        }
        return WidgetTimeline(generatedAt: now, spotName: spotName,
                              headline: GlanceText.windowLine(next, timeZone: timeZone, units: units),
                              source: next.model == nil ? "All models agree" : next.model?.displayName,
                              windowStart: next.window.start, windowEnd: next.window.end.addingTimeInterval(3600))
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

enum WidgetTimelineStore {
    /// Writes the timeline to the App Group and asks WidgetKit to reload.
    static func write(_ timeline: WidgetTimeline, directory: URL? = AppGroup.containerURL) throws {
        guard let directory else { return }
        try WidgetTimeline.encoder.encode(timeline).write(to: directory.appending(path: WidgetTimeline.fileName),
                                                          options: .atomic)
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func read(directory: URL? = AppGroup.containerURL) -> WidgetTimeline? {
        guard let directory, let data = try? Data(contentsOf: directory.appending(path: WidgetTimeline.fileName)) else {
            return nil
        }
        return try? WidgetTimeline.decoder.decode(WidgetTimeline.self, from: data)
    }
}

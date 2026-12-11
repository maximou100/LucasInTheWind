//
//  FactSheet.swift
//  LucasInTheWind
//
//  Deterministic facts for one spot and one day (04 §AI): windows, agreement, data age, runs.
//  Shared by the widget, App Intents, notifications and (M7) the on-device briefing.
//  Every number here is computed; nothing is generated.
//

import Foundation

/// A kite window with what happened in it.
struct WindowSummary: Sendable, Equatable {
    /// `nil` = all models agree.
    let model: ModelID?
    let window: KiteWindow
    /// Mean 10 m speed, m/s.
    let meanSpeed: Double
    /// 8-point compass of the mean "from" direction.
    let direction: String
    /// Mean upslope component, m/s.
    let meanUp: Double

    var source: String { model?.displayName ?? "All models" }
}

struct FactSheet: Sendable, Equatable {
    struct Fact: Sendable, Equatable {
        let id: String
        let text: String
    }

    let spotName: String
    let day: DateInterval
    let windows: [WindowSummary]
    let agreement: Agreement
    /// Speed range over the day across models with data, m/s.
    let speedRange: ClosedRange<Double>?
    let dominantDirection: String?
    /// Run initialisation per model (`nil` value = "latest", meta not trusted).
    let runs: [ModelID: Date?]
    /// Display unit for speeds in the facts (values are computed in m/s).
    var units: SpeedUnit = .kmh
    let facts: [Fact]

    /// "HRDPS Dec 10 00Z, ECMWF Dec 9 18Z, RDPS latest" for the "Written on-device from …" label.
    var runLabel: String {
        ModelID.allCases.compactMap { model in
            runs[model].map { "\(model.displayName) \($0.map(Format.runTime) ?? "latest")" }
        }.joined(separator: ", ")
    }

    /// "F1: …" lines, the form handed to the language model in M7.
    var text: String {
        facts.map { "\($0.id): \($0.text)" }.joined(separator: "\n")
    }

    static func make(spotName: String, forecast: PointForecast, day: DateInterval, now: Date,
                     fetchedAt: Date?, runs: [ModelID: Date?], timeZone: TimeZone,
                     units: SpeedUnit = .kmh) -> FactSheet {
        let hours = forecast.times.indices.filter { day.contains(forecast.times[$0]) && forecast.times[$0] < day.end }

        // Windows overlapping the day: all-agree first, then per model.
        var windows = forecast.allAgreeWindows.compactMap { summarise(forecast, model: nil, window: $0, day: day) }
        for model in forecast.models {
            windows += forecast.windows(for: model).compactMap { summarise(forecast, model: model, window: $0, day: day) }
        }

        // Agreement: the most frequent level over the day's hours (ties → the lower level).
        let counts = Dictionary(grouping: hours.map { forecast.agreement(at: $0) }.filter { $0 != .notAvailable },
                                by: { $0 }).mapValues(\.count)
        let rank: [Agreement: Int] = [.low: 0, .medium: 1, .high: 2]
        let agreement = counts.keys.max { a, b in
            counts[a]! != counts[b]! ? counts[a]! < counts[b]! : rank[a]! > rank[b]!
        } ?? .notAvailable

        let dayHours = hours.flatMap { i in forecast.models.compactMap { forecast.hour($0, at: i) } }
        let speeds = dayHours.map(\.speed)
        let speedRange = speeds.min().flatMap { lo in speeds.max().map { lo...$0 } }
        let direction = dominantDirection(dayHours.map(\.wind))

        var facts: [String] = []
        facts.append("Spot \(spotName), \(Format.day(day.start, timeZone))")
        if windows.isEmpty {
            facts.append("No kite window in any model")
        }
        for summary in windows {
            facts.append("\(summary.source) kite window \(Format.span(summary.window, timeZone)), "
                         + "mean \(Format.speed(summary.meanSpeed, units)) from \(summary.direction), "
                         + "mean upslope \(Format.ms(summary.meanUp))")
        }
        if let speedRange, let direction {
            facts.append("Wind \(Format.speedRange(speedRange, units)), mostly from \(direction)")
        }
        facts.append("Model agreement \(Format.agreement(agreement))")
        if let fetchedAt {
            facts.append("Data age \(Int((now.timeIntervalSince(fetchedAt) / 3600).rounded(.down))) h")
        }
        let runText = ModelID.allCases.compactMap { model -> String? in
            guard let run = runs[model] else { return nil }
            return "\(model.displayName) \(run.map(Format.runTime) ?? "latest")"
        }
        if !runText.isEmpty { facts.append("Runs \(runText.joined(separator: ", "))") }

        return FactSheet(spotName: spotName, day: day, windows: windows, agreement: agreement,
                         speedRange: speedRange, dominantDirection: direction, runs: runs, units: units,
                         facts: facts.enumerated().map { Fact(id: "F\($0.offset + 1)", text: $0.element) })
    }

    /// Mean speed, direction and upslope over a window, clipped to the day; `nil` if it misses the day.
    static func summarise(_ forecast: PointForecast, model: ModelID?, window: KiteWindow, day: DateInterval) -> WindowSummary? {
        let start = max(window.start, day.start)
        let end = min(window.end, day.end.addingTimeInterval(-3600))
        guard start <= end else { return nil }
        let indices = forecast.times.indices.filter { forecast.times[$0] >= start && forecast.times[$0] <= end }
        let models = model.map { [$0] } ?? forecast.models
        let hours = indices.flatMap { i in models.compactMap { forecast.hour($0, at: i) } }
        guard !hours.isEmpty else { return nil }
        let ups = hours.compactMap { $0.slope?.up }
        return WindowSummary(model: model, window: KiteWindow(start: start, end: end),
                             meanSpeed: hours.map(\.speed).reduce(0, +) / Double(hours.count),
                             direction: dominantDirection(hours.map(\.wind)) ?? "variable",
                             meanUp: ups.isEmpty ? 0 : ups.reduce(0, +) / Double(ups.count))
    }

    /// Compass of the vector-mean wind (a circular mean, so N and NNW don't average to S).
    static func dominantDirection(_ winds: [WindVector]) -> String? {
        guard !winds.isEmpty else { return nil }
        let mean = WindVector(u: winds.map(\.u).reduce(0, +) / Double(winds.count),
                              v: winds.map(\.v).reduce(0, +) / Double(winds.count))
        return SlopeWindMath.compass8(SlopeWindMath.fromDegrees(mean))
    }
}

/// The calendar day `offset` days after the one containing `now`, in a time zone.
func dayInterval(offset: Int, from now: Date, timeZone: TimeZone) -> DateInterval {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let start = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
    return DateInterval(start: start, end: calendar.date(byAdding: .day, value: 1, to: start)!)
}

/// Fixed English phrasing for glanceables (numbers come from the data, never from a model).
enum Format {
    /// "22 km/h", "6 m/s", "12 kn" (whole numbers in every unit).
    static func speed(_ metresPerSecond: Double, _ unit: SpeedUnit) -> String {
        "\(Int((metresPerSecond * unit.factor).rounded())) \(unit.symbol)"
    }

    /// "5–14 km/h" (or "5 km/h" when both ends round the same).
    static func speedRange(_ range: ClosedRange<Double>, _ unit: SpeedUnit) -> String {
        let lo = Int((range.lowerBound * unit.factor).rounded()), hi = Int((range.upperBound * unit.factor).rounded())
        return lo == hi ? "\(lo) \(unit.symbol)" : "\(lo)–\(hi) \(unit.symbol)"
    }

    static func kmh(_ metresPerSecond: Double) -> String { speed(metresPerSecond, .kmh) }
    static func kmhRange(_ range: ClosedRange<Double>) -> String { speedRange(range, .kmh) }

    static func ms(_ metresPerSecond: Double) -> String {
        String(format: "%.1f m/s", metresPerSecond)
    }

    static func agreement(_ agreement: Agreement) -> String {
        switch agreement {
        case .high: "high"
        case .medium: "medium"
        case .low: "low"
        case .notAvailable: "n/a"
        }
    }

    private static func formatter(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }

    /// "Thu 10 Dec"
    static func day(_ date: Date, _ timeZone: TimeZone) -> String {
        formatter("EEE d MMM", timeZone).string(from: date)
    }

    /// "11:00–15:00" (a window's last hour is inclusive, so it ends one hour later).
    static func span(_ window: KiteWindow, _ timeZone: TimeZone) -> String {
        let time = formatter("HH:mm", timeZone)
        return "\(time.string(from: window.start))–\(time.string(from: window.end.addingTimeInterval(3600)))"
    }

    /// "Sat 11:00–15:00"
    static func daySpan(_ window: KiteWindow, _ timeZone: TimeZone) -> String {
        "\(formatter("EEE", timeZone).string(from: window.start)) \(span(window, timeZone))"
    }

    /// "Dec 10 00Z"
    static func runTime(_ date: Date) -> String {
        formatter("MMM d HH'Z'", .gmt).string(from: date)
    }
}

/// The texts the widget, intents and notifications show.
enum GlanceText {
    /// "Sat 11:00–15:00 · W 22 km/h · upslope" (01 §Glanceables).
    static func windowLine(_ summary: WindowSummary, timeZone: TimeZone, units: SpeedUnit = .kmh) -> String {
        let slope = summary.meanUp >= 0 ? "upslope" : "downslope"
        return "\(Format.daySpan(summary.window, timeZone)) · \(summary.direction) \(Format.speed(summary.meanSpeed, units)) · \(slope)"
    }

    /// "Wind at <spot> <day>" answer.
    static func windAt(_ sheet: FactSheet, timeZone: TimeZone) -> String {
        var parts = ["\(sheet.spotName), \(Format.day(sheet.day.start, timeZone)):"]
        if sheet.windows.isEmpty {
            parts.append("no kite window.")
        } else {
            let lines = sheet.windows.map { "\($0.source) \(Format.span($0.window, timeZone)) from \($0.direction) at \(Format.speed($0.meanSpeed, sheet.units))" }
            parts.append("kite windows: \(lines.joined(separator: "; ")).")
        }
        if let range = sheet.speedRange, let direction = sheet.dominantDirection {
            parts.append("Wind \(Format.speedRange(range, sheet.units)), mostly from \(direction).")
        } else {
            parts.append("No model data for this day.")
        }
        parts.append("Model agreement: \(Format.agreement(sheet.agreement)).")
        return parts.joined(separator: " ")
    }

    /// "Next kite window" answer over favourites, in favourite order.
    static func nextWindowAnswer(_ results: [(spotName: String, summary: WindowSummary?)], timeZone: TimeZone,
                                 units: SpeedUnit = .kmh) -> String {
        guard !results.isEmpty else { return "You have no favourite spots yet. Add one in Lucas in the Wind." }
        let found = results.compactMap { r in r.summary.map { (r.spotName, $0) } }
            .min { $0.1.window.start < $1.1.window.start }
        guard let (name, summary) = found else { return "No kite window in the next 48 h at your favourite spots." }
        return "Next kite window: \(name), \(windowLine(summary, timeZone: timeZone, units: units)) (\(summary.source))."
    }
}

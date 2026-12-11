//
//  Templates.swift
//  LucasInTheWind
//
//  The deterministic briefing used whenever the on-device model is unavailable, errors,
//  or produces text the validator rejects. Built only from fact-sheet values.
//

import Foundation

enum BriefingTemplate {
    static func sentences(for sheet: FactSheet, timeZone: TimeZone) -> [String] {
        var sentences: [String] = []
        let day = Format.day(sheet.day.start, timeZone)
        if let first = sheet.windows.first {
            sentences.append("\(sheet.spotName), \(day): \(first.source) \(first.model == nil ? "show" : "shows") a kite window "
                             + "\(Format.span(first.window, timeZone)) from \(first.direction) at \(Format.speed(first.meanSpeed, sheet.units)).")
            let others = sheet.windows.dropFirst().map { "\($0.source) \(Format.span($0.window, timeZone))" }
            if !others.isEmpty {
                sentences.append("Other windows: \(others.prefix(3).joined(separator: ", ")).")
            }
        } else {
            sentences.append("\(sheet.spotName), \(day): no kite window in any model.")
        }
        if let range = sheet.speedRange, let direction = sheet.dominantDirection {
            sentences.append("Wind \(Format.speedRange(range, sheet.units)), mostly from \(direction).")
        }
        sentences.append("Model agreement is \(Format.agreement(sheet.agreement)).")
        return Array(sentences.prefix(OutputValidator.maximumSentences))
    }
}

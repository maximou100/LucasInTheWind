//
//  OutputValidator.swift
//  LucasInTheWind
//
//  "Facts in, phrases out" (04 §AI): every numeral, compass word, model name and spot name in the
//  model's prose must appear in a fact it cites, and safety-sounding phrases are rejected.
//

import Foundation

enum ValidationResult: Equatable, Sendable {
    case accepted
    case rejected(String)

    var isAccepted: Bool { self == .accepted }
}

struct OutputValidator: Sendable {
    /// Never let a briefing sound like a safety call.
    static let bannedPhrases = ["safe", "safely", "no avalanche", "low risk", "go for it", "guaranteed", "guarantee"]
    static let modelNames = ModelID.allCases.map(\.displayName)
    static let maximumSentences = 5

    private static let compassAbbreviations: Set<String> = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]

    /// Spot names the prose may mention (only if a cited fact does too).
    let spotNames: [String]

    func validate(sentences: [String], citedFacts: [String], sheet: FactSheet) -> ValidationResult {
        guard !sentences.isEmpty else { return .rejected("no sentences") }
        guard sentences.count <= Self.maximumSentences else { return .rejected("more than \(Self.maximumSentences) sentences") }
        let factsByID = Dictionary(uniqueKeysWithValues: sheet.facts.map { ($0.id, $0.text) })
        let cited = citedFacts.map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
        guard !cited.isEmpty else { return .rejected("no cited facts") }
        if let unknown = cited.first(where: { factsByID[$0] == nil }) {
            return .rejected("cites unknown fact \(unknown)")
        }
        return check(sentences.joined(separator: " "), against: cited.compactMap { factsByID[$0] }.joined(separator: "\n"))
    }

    /// Validates prose against the text of the cited facts.
    func check(_ prose: String, against citedText: String) -> ValidationResult {
        let lowered = prose.lowercased()
        for phrase in Self.bannedPhrases where Self.containsWord(phrase, in: lowered) {
            return .rejected("banned phrase \"\(phrase)\"")
        }

        let allowedNumbers = Set(Self.numbers(in: citedText))
        if let number = Self.numbers(in: prose).first(where: { !allowedNumbers.contains($0) }) {
            return .rejected("number \(number) is not in the cited facts")
        }

        let allowedCompass = Self.compassTokens(in: citedText)
        if let direction = Self.compassTokens(in: prose).first(where: { !allowedCompass.contains($0) }) {
            return .rejected("direction \(direction) is not in the cited facts")
        }

        for model in Self.modelNames where Self.containsWord(model.lowercased(), in: lowered) {
            if !Self.containsWord(model.lowercased(), in: citedText.lowercased()) {
                return .rejected("model \(model) is not in the cited facts")
            }
        }

        for name in spotNames where lowered.contains(name.lowercased()) {
            if !citedText.lowercased().contains(name.lowercased()) {
                return .rejected("spot \(name) is not in the cited facts")
            }
        }
        return .accepted
    }

    /// Numerals as written ("22", "6.0", "11", "00"), normalised so "6,0" equals "6.0".
    static func numbers(in text: String) -> [String] {
        text.matches(of: /\d+(?:[.,]\d+)?/).map { String($0.output).replacingOccurrences(of: ",", with: ".") }
    }

    /// Compass directions as fact-sheet abbreviations, from abbreviations (case-sensitive) and spelled words.
    static func compassTokens(in text: String) -> Set<String> {
        var tokens = Set(CompassWords.spelled(in: text))
        for match in text.matches(of: /\b(NE|NW|SE|SW|N|E|S|W)\b/) where compassAbbreviations.contains(String(match.output.1)) {
            tokens.insert(String(match.output.1))
        }
        return tokens
    }

    private static func containsWord(_ word: String, in text: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: word)
        return text.range(of: "(?<![a-z])\(escaped)(?![a-z])", options: .regularExpression) != nil
    }
}

/// Spelled compass words ("north-westerly", "west", "southeast") as abbreviations, in reading order.
/// Word-bounded, so "least" is not "east".
enum CompassWords {
    static func spelled(in text: String) -> [String] {
        let pattern = /(?i)\b(north|south)?[- ]?(east|west)?(?:erly|ern)?\b/
        var result: [String] = []
        for match in text.matches(of: pattern) {
            let ns = match.output.1.map { String($0.prefix(1)).uppercased() } ?? ""
            let ew = match.output.2.map { String($0.prefix(1)).uppercased() } ?? ""
            let abbreviation = ns + ew
            if !abbreviation.isEmpty { result.append(abbreviation) }
        }
        return result
    }
}

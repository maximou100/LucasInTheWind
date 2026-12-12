//
//  BriefingService.swift
//  LucasInTheWind
//
//  On-device briefing (04 §AI): the FactSheet goes in, 3–5 sentences come out, and only sentences the
//  validator accepts are ever shown. Anything else (unavailable model, error, rejection) → the template.
//

import Foundation
import FoundationModels
import Observation
import os

private let log = Logger(subsystem: "Max-Leclercq.LucasInTheWind", category: "briefing")

/// The model's structured output. Citations come first so they exist before the prose they justify.
@Generable
struct Briefing {
    @Guide(description: "IDs of the facts used, like F1 or F3. Cite every fact a sentence relies on.")
    var citedFacts: [String]

    @Guide(description: "Three to five short plain sentences for a snowkiter, using only the cited facts.",
           .maximumCount(5))
    var sentences: [String]
}

/// A briefing in progress or finished; what the generator streams.
struct BriefingDraft: Sendable, Equatable {
    var citedFacts: [String]
    var sentences: [String]
}

/// Produces briefings; injectable so tests and UI tests can use a fake.
protocol BriefingGenerator: Sendable {
    /// `false` → the template is used without trying.
    var isAvailable: Bool { get async }
    /// Streams snapshots of the draft; the last one is final.
    func generate(facts: String) -> AsyncThrowingStream<BriefingDraft, any Error>
    /// Shown in the briefing label when `isAvailable` is false.
    var unavailableReason: String { get }
}

extension BriefingGenerator {
    var unavailableReason: String { OnDeviceAI.status.shortReason }
}

/// Used when the user turned AI briefings off: always the template.
struct DisabledBriefingGenerator: BriefingGenerator {
    var isAvailable: Bool { get async { false } }
    var unavailableReason: String { "AI briefings are off in Settings" }
    func generate(facts: String) -> AsyncThrowingStream<BriefingDraft, any Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

/// The on-device model's state, in words (Settings and the briefing label).
enum OnDeviceAI: Equatable {
    case ready
    case notEligible
    case notEnabled
    case notReady
    case unavailable

    static var status: OnDeviceAI {
        switch SystemLanguageModel.default.availability {
        case .available: .ready
        case .unavailable(.deviceNotEligible): .notEligible
        case .unavailable(.appleIntelligenceNotEnabled): .notEnabled
        case .unavailable(.modelNotReady): .notReady
        case .unavailable: .unavailable
        }
    }

    var isReady: Bool { self == .ready }

    /// For the Settings status row.
    var description: String {
        switch self {
        case .ready: "Ready"
        case .notEligible: "Not supported on this iPhone"
        case .notEnabled: "Apple Intelligence is off"
        case .notReady: "Model still downloading"
        case .unavailable: "Unavailable"
        }
    }

    /// For the briefing label ("Summary from the forecast data (…)").
    var shortReason: String {
        switch self {
        case .ready: "on-device model unavailable"
        case .notEligible: "this iPhone doesn't support Apple Intelligence"
        case .notEnabled: "Apple Intelligence is off"
        case .notReady: "the on-device model is still downloading"
        case .unavailable: "on-device model unavailable"
        }
    }
}

/// Apple's on-device model via FoundationModels.
struct OnDeviceBriefingGenerator: BriefingGenerator {
    static let instructions = """
        You write a wind briefing of three to five sentences for a snowkiter, using only the numbered facts given.
        Write natural, plain sentences in your own words about the kite windows, the wind speed and direction,
        and how well the models agree. Do not repeat fact labels such as "Spot", "Runs" or "Data age".
        Copy every number, time, direction, model name and place name exactly as it appears in a fact.
        In citedFacts, list the ID of every fact you used: F1 names the spot and the day, so always cite F1,
        and cite any other fact whose numbers, times or names appear in your sentences.
        Never write fact IDs such as (F1) inside the sentences; they belong only in citedFacts.
        Do not add advice, safety judgements, avalanche or snow conditions.
        Never say that anything is safe, low risk or guaranteed.
        """
    /// 04 §AI: keep the FactSheet ≤ 1,200 tokens.
    static let factTokenBudget = 1_200

    var isAvailable: Bool {
        get async { SystemLanguageModel.default.availability == .available }
    }

    func generate(facts: String) -> AsyncThrowingStream<BriefingDraft, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let prompt = try await Self.fitToBudget(facts)
                    let session = LanguageModelSession(instructions: Self.instructions)
                    let stream = session.streamResponse(to: prompt, generating: Briefing.self,
                                                        options: GenerationOptions(toolCallingMode: .disallowed))
                    for try await snapshot in stream {
                        continuation.yield(BriefingDraft(citedFacts: snapshot.content.citedFacts ?? [],
                                                         sentences: snapshot.content.sentences ?? []))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Drops trailing fact lines until the prompt fits the token budget (and a 4,096-token context).
    static func fitToBudget(_ facts: String) async throws -> String {
        let model = SystemLanguageModel.default
        let budget = min(factTokenBudget, model.contextSize / 3)
        var lines = facts.components(separatedBy: "\n")
        while lines.count > 2 {
            let text = "Facts:\n" + lines.joined(separator: "\n")
            if try await model.tokenCount(for: text) <= budget { return text }
            lines.removeLast()
        }
        return "Facts:\n" + lines.joined(separator: "\n")
    }
}

@MainActor
@Observable
final class BriefingViewModel {
    enum Source: Equatable {
        case onDevice
        case template(reason: String)
    }

    enum State: Equatable {
        case idle
        /// Sentences so far, each already validated.
        case writing([String])
        case done([String], Source)
    }

    private(set) var state: State = .idle
    /// Why the last model output was rejected, with the rejected text (diagnostics; never shown as a briefing).
    private(set) var lastRejection: String?
    private let generator: any BriefingGenerator
    private let validator: OutputValidator
    let timeZone: TimeZone

    init(generator: any BriefingGenerator, spotNames: [String], timeZone: TimeZone = .current) {
        self.generator = generator
        validator = OutputValidator(spotNames: spotNames)
        self.timeZone = timeZone
    }

    /// The fixed UI label (04 §AI) for what's shown.
    func label(for sheet: FactSheet) -> String {
        switch state {
        case .done(_, .onDevice), .writing:
            "Written on-device from \(sheet.runLabel) data. Check the chart."
        case let .done(_, .template(reason)):
            "Summary from the forecast data (\(reason)). Check the chart."
        case .idle:
            ""
        }
    }

    func run(for sheet: FactSheet) async {
        let template = BriefingTemplate.sentences(for: sheet, timeZone: timeZone)
        guard await generator.isAvailable else {
            state = .done(template, .template(reason: generator.unavailableReason))
            return
        }
        state = .writing([])
        var last = BriefingDraft(citedFacts: [], sentences: [])
        do {
            for try await draft in generator.generate(facts: sheet.text) {
                last = draft
                // A sentence is complete once the next one has started; show it only if it validates.
                let complete = Self.clean(Array(draft.sentences.dropLast()))
                if complete.count > currentSentences.count,
                   validator.validate(sentences: complete, citedFacts: draft.citedFacts, sheet: sheet).isAccepted {
                    state = .writing(complete)
                }
            }
        } catch {
            log.error("Briefing failed: \(error.localizedDescription, privacy: .public)")
            state = .done(template, .template(reason: "the on-device model failed"))
            return
        }
        let sentences = Self.clean(last.sentences)
        switch validator.validate(sentences: sentences, citedFacts: last.citedFacts, sheet: sheet) {
        case .accepted:
            state = .done(sentences, .onDevice)
        case let .rejected(reason):
            log.info("Briefing rejected: \(reason, privacy: .public)")
            lastRejection = "\(reason) | cited \(last.citedFacts) | \(sentences.joined(separator: " "))"
            state = .done(template, .template(reason: "the written briefing didn't match the data"))
        }
    }

    /// Removes inline citation markers like "(F1)" or "(F4, F6)" and empty sentences. Real numbers are
    /// untouched, so they still have to match a cited fact.
    static func clean(_ sentences: [String]) -> [String] {
        sentences
            .map { $0.replacing(/\s*\((?:F\d+(?:\s*,\s*)?)+\)/, with: "") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var currentSentences: [String] {
        if case let .writing(sentences) = state { return sentences }
        return []
    }
}

/// DEBUG/UI-test generator: `-FakeBriefing valid` cites real facts, `-FakeBriefing invalid` invents a number.
struct FakeBriefingGenerator: BriefingGenerator {
    enum Mode: String, Sendable {
        case valid, invalid
    }

    let mode: Mode

    var isAvailable: Bool { get async { true } }

    func generate(facts: String) -> AsyncThrowingStream<BriefingDraft, any Error> {
        let lines = facts.components(separatedBy: "\n")
        let first = lines.first.map { $0.replacingOccurrences(of: "F1: Spot ", with: "") } ?? ""
        let agreement = lines.first { $0.contains("Model agreement") }
        let agreementID = agreement?.components(separatedBy: ":").first ?? "F1"
        let level = agreement?.components(separatedBy: "Model agreement ").last ?? "n/a"
        let sentences = mode == .valid
            ? ["Briefing for \(first).", "Model agreement is \(level)."]
            : ["Briefing for \(first).", "Expect a steady 99 km/h and it's safe to go."]
        return AsyncThrowingStream { continuation in
            for count in 1...sentences.count {
                continuation.yield(BriefingDraft(citedFacts: ["F1", agreementID], sentences: Array(sentences.prefix(count))))
            }
            continuation.finish()
        }
    }
}

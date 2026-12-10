//
//  TestDoubles.swift
//  LucasInTheWindTests
//

import Foundation
import Synchronization
@testable import LucasInTheWind

/// An HTTP transport that answers from a closure and records every request. `nil` = network failure.
actor StubTransport: HTTPTransport {
    typealias Responder = @Sendable (URL) -> (status: Int, body: Data)?

    private(set) var requests: [URL] = []
    private var responder: Responder

    init(_ responder: @escaping Responder) {
        self.responder = responder
    }

    func respond(with responder: @escaping Responder) {
        self.responder = responder
    }

    func get(_ url: URL) async throws -> (Data, HTTPURLResponse) {
        requests.append(url)
        guard let answer = responder(url) else { throw URLError(.notConnectedToInternet) }
        let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: nil, headerFields: nil)!
        return (answer.body, response)
    }

    /// Serves the captured fixtures for region, point and meta requests.
    static let fixtures: Responder = { url in
        let text = url.absoluteString
        let dir = ProjectPaths.fixtures.appending(path: "openmeteo")
        let name: String
        if let model = ModelID.allCases.first(where: { text.contains("bounding_box") && text.contains("models=\($0.openMeteoName)&") }) {
            name = "region-\(model.openMeteoName).json"
        } else if let model = ModelID.allCases.first(where: { text.contains("/data/\($0.metaName)/") }) {
            name = "meta-\(model.metaName).json"
        } else if text.contains("latitude=") {
            name = "point-bowlake-multimodel.json"
        } else {
            return nil
        }
        guard let body = try? Data(contentsOf: dir.appending(path: name)) else { return nil }
        return (200, body)
    }
}

/// A clock tests can move.
final class TestClock: Sendable {
    private let current: Mutex<Date>

    init(_ start: Date = AppEnvironment.fixtureNow) {
        current = Mutex(start)
    }

    var now: Date { current.withLock { $0 } }

    func advance(by seconds: TimeInterval) {
        current.withLock { $0 = $0.addingTimeInterval(seconds) }
    }

    func set(_ date: Date) {
        current.withLock { $0 = date }
    }
}

/// A fresh, empty temporary directory.
func makeTemporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "LucasInTheWindTests-\(UUID().uuidString)",
                                                                directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func isoDate(_ text: String) -> Date {
    ISO8601DateFormatter().date(from: text)!
}

/// A thread-safe one-way flag (for observation callbacks).
final class Flag: Sendable {
    private let value = Mutex(false)

    var isSet: Bool { value.withLock { $0 } }

    func set() {
        value.withLock { $0 = true }
    }
}

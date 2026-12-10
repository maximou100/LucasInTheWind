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

extension StubTransport {
    /// The fixtures plus terrarium tiles (`…/terrarium/z/x/y.png`); tiles outside the fixture reuse one fixture tile.
    static let fixturesWithTerrain: Responder = { url in
        if url.path().contains("/terrarium/") {
            let parts = url.pathComponents.suffix(3)
            let path = "terrain/" + parts.joined(separator: "/")
            let file = ProjectPaths.fixtures.appending(path: path)
            let fallback = ProjectPaths.fixtures.appending(path: "terrain/12/722/1358.png")
            guard let body = (try? Data(contentsOf: file)) ?? (try? Data(contentsOf: fallback)) else { return nil }
            return (200, body)
        }
        return fixtures(url)
    }
}

/// A URLProtocol that fails every request: "the network link is down".
final class FailingURLProtocol: URLProtocol, @unchecked Sendable {
    static let attempts = Mutex(0)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.attempts.withLock { $0 += 1 }
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FailingURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

/// MapLibre packs stand-in: records downloads, reports a fixed size.
@MainActor
final class FakePackStore: BasemapPackStore {
    static let bytesPerPack: Int64 = 2_000_000
    private(set) var downloads: [(regionID: String, kind: String)] = []
    private(set) var removed: [String] = []

    nonisolated init() {}

    func download(regionID: String, kind: String, styleURL: URL, bounds: BoundingBox,
                  zooms: ClosedRange<Int>) async throws -> Int64 {
        downloads.append((regionID, kind))
        return Self.bytesPerPack
    }

    func remove(regionID: String) async {
        removed.append(regionID)
    }
}

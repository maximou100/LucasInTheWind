//
//  ForecastStore.swift
//  LucasInTheWind
//
//  Live forecasts with a disk cache, the refresh cadence, the daily call budget and backoff.
//  The rules are 02 §A2 (the single source of truth).
//

import Foundation

/// Open-Meteo calls per UTC day, persisted. Each bbox cell counts as one call (02 §A2, conservative).
struct CallLedger: Codable, Equatable, Sendable {
    /// Hard stop, under the terms' 10,000 per day.
    static let hardLimit = 8_000

    private(set) var day: String
    private(set) var used: Int

    init(day: String, used: Int) {
        self.day = day
        self.used = used
    }

    init(now: Date) {
        self.init(day: Self.utcDay(now), used: 0)
    }

    static func utcDay(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Starts a fresh count at each UTC midnight.
    mutating func roll(to now: Date) {
        let today = Self.utcDay(now)
        if today != day {
            day = today
            used = 0
        }
    }

    func fits(_ cost: Int) -> Bool {
        used + cost <= Self.hardLimit
    }

    mutating func charge(_ calls: Int) {
        used += calls
    }
}

/// Backoff after HTTP 429 or `{"error": true}`: 30 s, 2 min, then 10 min (02 §A2).
struct Backoff: Sendable, Equatable {
    static let steps: [TimeInterval] = [30, 120, 600]

    private(set) var failures = 0
    private(set) var until: Date?

    mutating func recordFailure(now: Date) {
        failures += 1
        until = now.addingTimeInterval(Self.steps[min(failures, Self.steps.count) - 1])
    }

    mutating func reset() {
        failures = 0
        until = nil
    }

    func isActive(now: Date) -> Bool {
        until.map { now < $0 } ?? false
    }
}

/// What the UI needs to explain a refused or delayed refresh.
struct BudgetStatus: Sendable, Equatable {
    let used: Int
    let limit: Int
    let backoffUntil: Date?
}

actor ForecastStore: ForecastSource {
    enum Trigger: Sendable {
        /// App open, region change or background refresh: obeys the cadence.
        case automatic
        /// The user asked: ignores the cadence, still obeys the budget and backoff.
        case manual
    }

    enum StoreError: Error, Equatable {
        case budgetExhausted(used: Int, cost: Int)
        case backingOff(until: Date)
    }


    /// At most this many regions (favourites) are refreshed automatically.
    static let autoRefreshRegionLimit = 3
    /// A point forecast covers all four models in one request: counted as 4 calls.
    static let pointCallCost = ModelID.allCases.count
    /// If a model's next run is overdue, wait at least this long before trying again.
    static let minimumRefreshDelay: TimeInterval = 30 * 60
    static let pointCacheLifetime: TimeInterval = 3600
    static let runInfoCacheLifetime: TimeInterval = 30 * 60

    /// Sidecar for each cached response (`<model>.info.json` next to the raw `<model>.json`).
    struct CacheInfo: Codable, Sendable {
        let fetchedAt: Date
        let runInit: Date?
        /// Before this, an automatic refresh can't bring a newer run.
        let refreshAfter: Date
        let cellCount: Int
    }

    private struct CacheKey: Hashable {
        let regionID: String
        let model: ModelID
    }

    private struct CachedRegion {
        let forecast: RegionForecast
        let info: CacheInfo
    }

    private let client: OpenMeteoClient
    private let directory: URL
    private let clock: @Sendable () -> Date
    private var ledger: CallLedger
    private var backoff = Backoff()
    private var memory: [CacheKey: CachedRegion] = [:]
    private var inFlight: [CacheKey: Task<RegionForecast, any Error>] = [:]
    private var points: [String: (fetchedAt: Date, series: [ModelID: PointSeries])] = [:]
    private var runInfos: [ModelID: (fetchedAt: Date, info: RunInfo)] = [:]

    /// `directory` is `Application Support/Cache/forecast`.
    init(client: OpenMeteoClient, directory: URL, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.client = client
        self.directory = directory
        self.clock = clock
        let saved = (try? Data(contentsOf: directory.appending(path: "call-ledger.json")))
            .flatMap { try? JSONDecoder().decode(CallLedger.self, from: $0) }
        self.ledger = saved ?? CallLedger(now: clock())
    }

    // MARK: ForecastSource

    func region(_ region: Region, model: ModelID) async throws -> RegionForecast {
        try await load(region, model: model, trigger: .automatic)
    }

    func point(lat: Double, lon: Double) async throws -> [ModelID: PointSeries] {
        let key = OpenMeteoRequests.coordinate(lat) + "," + OpenMeteoRequests.coordinate(lon)
        let now = clock()
        if let cached = points[key], now.timeIntervalSince(cached.fetchedAt) < Self.pointCacheLifetime {
            return cached.series
        }
        try checkCanCall(cost: Self.pointCallCost, now: now)
        let data = try await call(cost: Self.pointCallCost) { try await client.pointData(lat: lat, lon: lon) }
        let series = try OpenMeteoParser.pointSeries(from: data)
        points[key] = (now, series)
        return series
    }

    func runInfo(_ model: ModelID) async throws -> RunInfo? {
        let now = clock()
        if let cached = runInfos[model], now.timeIntervalSince(cached.fetchedAt) < Self.runInfoCacheLifetime {
            return cached.info
        }
        try checkCanCall(cost: 1, now: now)
        let info = try await call(cost: 1) { try await client.runInfo(model) }
        runInfos[model] = (now, info)
        return info
    }

    // MARK: Region loading

    /// Returns the cached forecast when it's fresh enough for `trigger`, otherwise fetches.
    /// When a fetch is refused (budget, backoff) or fails, falls back to the cache if there is one.
    func load(_ region: Region, model: ModelID, trigger: Trigger) async throws -> RegionForecast {
        let key = CacheKey(regionID: region.id, model: model)
        if let task = inFlight[key] { return try await task.value }

        let cached = memory[key] ?? readCache(region, model: model)
        if let cached { memory[key] = cached }
        let now = clock()
        if trigger == .automatic, let cached, now < cached.info.refreshAfter {
            return cached.forecast
        }

        let cost = (cached?.info.cellCount ?? Self.estimatedCells(region, model: model)) + 1  // + meta.json
        do {
            try checkCanCall(cost: cost, now: now)
        } catch {
            if let cached { return cached.forecast }
            throw error
        }

        let task = Task { try await self.fetch(region, model: model) }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        do {
            return try await task.value
        } catch {
            if let cached { return cached.forecast }
            throw error
        }
    }

    /// Conservative call cost of a region fetch before any response is known (≈ bbox cells).
    static func estimatedCells(_ region: Region, model: ModelID) -> Int {
        let spacing = model.effectiveGridSpacingKm
        return Int((region.paddedBounds(for: model).areaKm2 / (spacing * spacing) * 1.1).rounded(.up))
    }

    func budgetStatus() -> BudgetStatus {
        var current = ledger
        current.roll(to: clock())
        return BudgetStatus(used: current.used, limit: CallLedger.hardLimit,
                            backoffUntil: backoff.isActive(now: clock()) ? backoff.until : nil)
    }

    /// The favourites that may be refreshed automatically (at most three).
    static func regionsForAutoRefresh(_ favourites: [Region]) -> [Region] {
        Array(favourites.prefix(autoRefreshRegionLimit))
    }

    // MARK: Private

    private func fetch(_ region: Region, model: ModelID) async throws -> RegionForecast {
        let data = try await call(cost: nil) { try await client.regionData(region, model: model) }
        let grid = try OpenMeteoParser.regionGrid(from: data)
        charge(grid.cells.count)  // each cell counts as one call

        // A missing meta only costs the run label, never the forecast.
        let meta = try? await runInfo(model)
        let fetchedAt = clock()
        let forecast = RegionForecast(model: model, region: region, grid: grid, meta: meta, fetchedAt: fetchedAt)

        // With a trusted run time, the next run is due one update interval after this one appeared.
        let nextRun = forecast.runInit != nil
            ? meta.map { $0.availability.addingTimeInterval($0.updateInterval) }
            : nil
        let refreshAfter = max(nextRun ?? fetchedAt.addingTimeInterval(model.refreshInterval),
                               fetchedAt.addingTimeInterval(Self.minimumRefreshDelay))
        let info = CacheInfo(fetchedAt: fetchedAt, runInit: forecast.runInit,
                             refreshAfter: refreshAfter, cellCount: grid.cells.count)
        writeCache(data, info: info, region: region, model: model)
        memory[CacheKey(regionID: region.id, model: model)] = CachedRegion(forecast: forecast, info: info)
        return forecast
    }

    /// Refuses a call that's inside a backoff window or that wouldn't fit today's budget.
    private func checkCanCall(cost: Int, now: Date) throws {
        if backoff.isActive(now: now), let until = backoff.until {
            throw StoreError.backingOff(until: until)
        }
        ledger.roll(to: now)
        guard ledger.fits(cost) else {
            throw StoreError.budgetExhausted(used: ledger.used, cost: cost)
        }
    }

    /// Runs one request. A request the server answered with an error counts as one call;
    /// rate-limit and API errors start or extend the backoff; a success resets it.
    /// `cost` is charged on success when known up front (region costs are charged per cell by the caller).
    private func call<T: Sendable>(cost: Int?, _ request: () async throws -> T) async throws -> T {
        do {
            let result = try await request()
            backoff.reset()
            if let cost { charge(cost) }
            return result
        } catch let error as OpenMeteoError {
            charge(1)
            if error.requiresBackoff { backoff.recordFailure(now: clock()) }
            throw error
        }
    }

    private func charge(_ calls: Int) {
        ledger.roll(to: clock())
        ledger.charge(calls)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(ledger).write(to: directory.appending(path: "call-ledger.json"), options: .atomic)
        } catch {
            // The in-memory count still applies for this session.
        }
    }

    private func files(_ region: Region, model: ModelID) -> (raw: URL, info: URL) {
        let folder = directory.appending(path: region.id, directoryHint: .isDirectory)
        return (folder.appending(path: "\(model.rawValue).json"), folder.appending(path: "\(model.rawValue).info.json"))
    }

    private func readCache(_ region: Region, model: ModelID) -> CachedRegion? {
        let (rawURL, infoURL) = files(region, model: model)
        guard let raw = try? Data(contentsOf: rawURL),
              let infoData = try? Data(contentsOf: infoURL),
              let info = try? JSONDecoder().decode(CacheInfo.self, from: infoData),
              let grid = try? OpenMeteoParser.regionGrid(from: raw) else { return nil }
        let forecast = RegionForecast(model: model, region: region, times: grid.times, cells: grid.cells,
                                      runInit: info.runInit, fetchedAt: info.fetchedAt)
        return CachedRegion(forecast: forecast, info: info)
    }

    private func writeCache(_ raw: Data, info: CacheInfo, region: Region, model: ModelID) {
        let (rawURL, infoURL) = files(region, model: model)
        do {
            try FileManager.default.createDirectory(at: rawURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try raw.write(to: rawURL, options: .atomic)
            try JSONEncoder().encode(info).write(to: infoURL, options: .atomic)
        } catch {
            // A failed cache write only costs a future refetch.
        }
    }
}

extension ForecastStore.StoreError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case let .budgetExhausted(used, cost):
            "Today's Open-Meteo budget is used up (\(used) calls; this region needs \(cost)). It resets at midnight UTC."
        case let .backingOff(until):
            "Open-Meteo asked the app to slow down. Next try after \(until.formatted(date: .omitted, time: .shortened))."
        }
    }
}

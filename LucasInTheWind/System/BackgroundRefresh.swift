//
//  BackgroundRefresh.swift
//  LucasInTheWind
//

import BackgroundTasks
import Foundation
import os

private let log = Logger(subsystem: "Max-Leclercq.LucasInTheWind", category: "background")

/// `BGAppRefreshTask` (04 §Refresh policy): favourite regions only, same cadence and budget rules,
/// then the widget timeline and notifications, within 25 s. iOS decides when it actually runs.
enum BackgroundRefresh {
    /// `<bundle id>.refresh`, also listed in BGTaskSchedulerPermittedIdentifiers.
    static var taskIdentifier: String {
        (Bundle.main.bundleIdentifier ?? "LucasInTheWind") + ".refresh"
    }

    static let timeBudget: Duration = .seconds(25)

    static func schedule(after delay: TimeInterval = 3600) async {
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: delay)
        do {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
        } catch {
            log.error("Scheduling the background refresh failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}

extension AppModel {
    /// The background task: refresh, then stop at the time budget whatever happens.
    func backgroundRefresh() async {
        await BackgroundRefresh.schedule()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.refreshFavouriteRegions() }
            group.addTask { try? await Task.sleep(for: BackgroundRefresh.timeBudget) }
            await group.next()
            group.cancelAll()
        }
    }

    /// Favourite regions (at most 3), each model under the store's cadence and budget, then glanceables.
    func refreshFavouriteRegions() async {
        let favouriteRegions = ForecastStore.regionsForAutoRefresh(regions.records.filter(\.isFavourite).map(\.region))
        for region in favouriteRegions {
            for model in ModelID.allCases {
                guard !Task.isCancelled else { return }
                _ = try? await sources.forecast.region(region, model: model)
            }
        }
        await glanceables.refresh(notify: true)
    }
}

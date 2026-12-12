//
//  LucasInTheWindApp.swift
//  LucasInTheWind
//
//  Created by Maxime LECLERCQ on 12/9/26.
//

import AppIntents
import SwiftUI

@main
struct LucasInTheWindApp: App {
    @State private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let model = AppModel(environment: AppEnvironment.current)
        _app = State(initialValue: model)
        // App Intents (Siri, Shortcuts, Spotlight) reach the app's data through this dependency.
        AppDependencyManager.shared.add(dependency: model)
    }

    var body: some Scene {
        WindowGroup {
            ContentView(app: app)
                .task {
                    await Spotlight.index(app.spots.all)
                    await app.glanceables.refresh(notify: false)
                }
                .onChange(of: app.spots.favouriteOrder) {
                    Task { await app.glanceables.refresh(notify: false) }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                app.backUpIfEnabled()
                Task { await BackgroundRefresh.schedule() }
            }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.taskIdentifier)) {
            await app.backgroundRefresh()
        }
    }
}

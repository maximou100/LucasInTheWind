//
//  LucasInTheWindApp.swift
//  LucasInTheWind
//
//  Created by Maxime LECLERCQ on 12/9/26.
//

import SwiftUI

@main
struct LucasInTheWindApp: App {
    @State private var app = AppModel(environment: AppEnvironment.current)

    var body: some Scene {
        WindowGroup {
            ContentView(app: app)
        }
    }
}

//
//  ContentView.swift
//  LucasInTheWind
//
//  Created by Maxime LECLERCQ on 12/9/26.
//

import SwiftUI

struct ContentView: View {
    let app: AppModel

    var body: some View {
        MapScreen(app: app)
            .preferredColorScheme(colorScheme)
    }

    /// `nil` follows the iPhone's appearance.
    private var colorScheme: ColorScheme? {
        switch app.settings.settings.theme {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

#Preview {
    ContentView(app: AppModel(environment: .fixtures))
}

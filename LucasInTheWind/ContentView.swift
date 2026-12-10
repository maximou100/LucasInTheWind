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
    }
}

#Preview {
    ContentView(app: AppModel(environment: .fixtures))
}

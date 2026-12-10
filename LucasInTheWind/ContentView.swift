//
//  ContentView.swift
//  LucasInTheWind
//
//  Created by Maxime LECLERCQ on 12/9/26.
//

import SwiftUI

struct ContentView: View {
    let environment: AppEnvironment

    var body: some View {
        MapScreen(environment: environment)
    }
}

#Preview {
    ContentView(environment: .fixtures)
}

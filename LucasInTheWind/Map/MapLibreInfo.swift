//
//  MapLibreInfo.swift
//  LucasInTheWind
//

import Foundation
import MapLibre

/// Facts about the linked MapLibre Native framework (the spec pins exactly 7.1.0).
enum MapLibreInfo {
    /// The marketing version of the MapLibre framework embedded in the app.
    static var frameworkVersion: String? {
        Bundle(for: MLNMapView.self).infoDictionary?["CFBundleShortVersionString"] as? String
    }
}

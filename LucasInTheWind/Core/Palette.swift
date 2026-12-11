//
//  Palette.swift
//  LucasInTheWind
//
//  The app's colours in one place (03 §9 overlay palette, Okabe–Ito chart colours).
//  SlopeWindKernel.metal uses the same overlay hex values.
//

import Foundation

enum Palette {
    // Overlay (03 §9).
    static let upslope: UInt32 = 0xE66100
    static let downslope: UInt32 = 0x3B6FB6
    static let crossFromLeft: UInt32 = 0x5E3C99
    static let crossFromRight: UInt32 = 0x1B9E77
    static let flat: UInt32 = 0xE8D9A8

    // Model lines in the point sheet (Okabe–Ito).
    static let models: [ModelID: UInt32] = [.hrdps: 0x0072B2, .rdps: 0xE69F00, .gdps: 0x009E73, .ecmwf: 0xCC79A7]

    /// The pairs a rider must tell apart, by colour, in each overlay mode.
    static let overlayPairs: [(String, UInt32, UInt32)] = [
        ("upslope vs downslope", upslope, downslope),
        ("cross left vs right", crossFromLeft, crossFromRight),
        ("upslope vs flat", upslope, flat),
        ("downslope vs flat", downslope, flat),
        ("cross left vs flat", crossFromLeft, flat),
        ("cross right vs flat", crossFromRight, flat),
    ]

    static func rgb(_ hex: UInt32) -> (r: Double, g: Double, b: Double) {
        (Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }
}

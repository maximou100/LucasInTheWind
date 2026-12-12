//
//  PolishTests.swift
//  LucasInTheWindTests
//
//  M8: colour-blind palette check, settings persistence, units.
//

import Foundation
import Testing
@testable import LucasInTheWind

/// Colour-vision deficiency simulation (Machado, Oliveira & Fernandes 2009, severity 1.0) and CIE76 ΔE in Lab.
enum ColourVision: String, CaseIterable, Sendable {
    case normal, protanopia, deuteranopia, tritanopia

    var matrix: [[Double]] {
        switch self {
        case .normal: [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        case .protanopia: [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]]
        case .deuteranopia: [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.011820, 0.042940, 0.968881]]
        case .tritanopia: [[1.255528, -0.076749, -0.178779], [-0.078411, 0.930809, 0.147602], [0.004733, 0.691367, 0.303900]]
        }
    }

    func lab(_ hex: UInt32) -> (Double, Double, Double) {
        let c = Palette.rgb(hex)
        let linear = [c.r, c.g, c.b].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        let s = matrix.map { row in min(max(zip(row, linear).map(*).reduce(0, +), 0), 1) }
        let x = 0.4124 * s[0] + 0.3576 * s[1] + 0.1805 * s[2]
        let y = 0.2126 * s[0] + 0.7152 * s[1] + 0.0722 * s[2]
        let z = 0.0193 * s[0] + 0.1192 * s[1] + 0.9505 * s[2]
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116.0 }
        let fx = f(x / 0.95047), fy = f(y), fz = f(z / 1.08883)
        return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    func deltaE(_ a: UInt32, _ b: UInt32) -> Double {
        let p = lab(a), q = lab(b)
        return ((p.0 - q.0) * (p.0 - q.0) + (p.1 - q.1) * (p.1 - q.1) + (p.2 - q.2) * (p.2 - q.2)).squareRoot()
    }
}

struct ColourBlindPaletteTests {
    /// Every pair a rider must tell apart on the map stays clearly distinct (ΔE ≥ 25) for every colour vision.
    /// Measured minimum: 27 (cross-from-right vs flat, protanopia).
    @Test(arguments: ColourVision.allCases)
    func overlayPairsStayDistinct(vision: ColourVision) {
        for (name, a, b) in Palette.overlayPairs {
            let difference = vision.deltaE(a, b)
            #expect(difference >= 25, "\(vision.rawValue): \(name) ΔE \(Int(difference))")
        }
    }

    /// Model lines in the charts stay distinguishable (ΔE ≥ 15; they're also named in the legend).
    @Test(arguments: ColourVision.allCases)
    func modelColoursStayDistinct(vision: ColourVision) {
        let colours = ModelID.allCases.compactMap { Palette.models[$0] }
        for i in colours.indices {
            for j in colours.indices where j > i {
                #expect(vision.deltaE(colours[i], colours[j]) >= 15, "\(vision.rawValue): models \(i) vs \(j)")
            }
        }
    }

    /// The kernel draws the same hex values the legend and this test use.
    @Test func kernelUsesThePalette() throws {
        let kernel = try String(contentsOf: ProjectPaths.root.appending(path: "LucasInTheWind/Render/SlopeWindKernel.metal"),
                                encoding: .utf8)
        for hex in [Palette.upslope, Palette.downslope, Palette.crossFromLeft, Palette.crossFromRight, Palette.flat] {
            #expect(kernel.contains(String(format: "0x%06X", hex)), "kernel lacks \(String(format: "%06X", hex))")
        }
    }
}

@MainActor
struct SettingsTests {
    @Test func settingsPersistAndApply() throws {
        let directory = try makeTemporaryDirectory()
        let store = SettingsStore(directory: directory)
        #expect(store.settings == AppSettings())
        store.settings.units = .knots
        store.settings.kiteFilter.maxSpeed = 12
        store.settings.fullScale = 14
        store.settings.onboardingAcknowledged = true
        let relaunched = SettingsStore(directory: directory)
        #expect(relaunched.settings.units == .knots)
        #expect(relaunched.settings.kiteFilter.maxSpeed == 12)
        #expect(relaunched.settings.fullScale == 14)
        #expect(relaunched.settings.onboardingAcknowledged)
    }

    /// Settings saved under the old 10 m/s full-colour default move to 6 m/s; a value the user chose stays.
    @Test func oldFullScaleDefaultMigrates() throws {
        let decoder = JSONDecoder()
        let oldDefault = try decoder.decode(AppSettings.self, from: Data(#"{"fullScale":10,"units":"knots"}"#.utf8))
        #expect(oldDefault.fullScale == 6 && oldDefault.units == .knots)
        let chosen = try decoder.decode(AppSettings.self, from: Data(#"{"fullScale":14}"#.utf8))
        #expect(chosen.fullScale == 14)
        let current = try decoder.decode(AppSettings.self, from: Data(#"{"fullScale":10,"displayDefaultsVersion":2}"#.utf8))
        #expect(current.fullScale == 10)
        #expect(OverlaySettings().fullScale == 6 && !OverlaySettings().kiteFilterOn)
    }

    /// Adding a setting in a later version never resets the others.
    @Test func themePersists() throws {
        let directory = try makeTemporaryDirectory()
        SettingsStore(directory: directory).settings.theme = .dark
        #expect(SettingsStore(directory: directory).settings.theme == .dark)
        #expect(AppSettings().theme == .system)
    }

    @Test func missingKeysKeepDefaults() throws {
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"units":"ms","onboardingAcknowledged":true}"#.utf8))
        #expect(decoded.units == .ms)
        #expect(decoded.onboardingAcknowledged)
        #expect(decoded.kiteFilter == KiteFilter())
        #expect(decoded.autoRefresh == .wifiOnly)
    }

    @Test func unitsFormatting() {
        #expect(Format.speed(6.1, .kmh) == "22 km/h")
        #expect(Format.speed(6.1, .ms) == "6 m/s")
        #expect(Format.speed(6.1, .knots) == "12 kn")
        #expect(Format.speedRange(1.4...3.9, .knots) == "3–8 kn")
        #expect(Format.speedRange(5...5.05, .ms) == "5 m/s")
    }
}

/// iCloud backup with an in-memory store in place of iCloud key-value storage.
private final class MemoryBackupStorage: BackupStorage {
    var values: [String: Data] = [:]
    func data(forKey key: String) -> Data? { values[key] }
    func setData(_ data: Data, forKey key: String) { values[key] = data }
    func synchronize() -> Bool { true }
}

@MainActor
struct CloudBackupTests {
    @Test func backUpAndRestoreUserData() throws {
        let storage = MemoryBackupStorage()
        let phone = try makeTemporaryDirectory()
        let settings = SettingsStore(directory: phone)
        settings.settings.units = .knots
        let regions = RegionsStore(directory: phone)
        regions.add(.around(lat: 51.43, lon: -116.18, id: "louise", name: "Louise"))
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let backup = CloudBackup(storage: storage, directory: phone, deviceName: "Max's iPhone", now: { date })
        try backup.backUp()
        #expect(backup.info == CloudBackup.Info(date: date, device: "Max's iPhone"))

        // A new iPhone (empty folder) sees the backup and restores it.
        let newPhone = try makeTemporaryDirectory()
        let restored = CloudBackup(storage: storage, directory: newPhone)
        #expect(restored.hasNoLocalData && restored.info?.device == "Max's iPhone")
        try restored.restore()
        #expect(!restored.hasNoLocalData)
        #expect(SettingsStore(directory: newPhone).settings.units == .knots)
        #expect(RegionsStore(directory: newPhone).record("louise") != nil)
    }

    @Test func nothingToRestoreAndNoICloud() throws {
        let empty = CloudBackup(storage: MemoryBackupStorage(), directory: try makeTemporaryDirectory())
        #expect(throws: CloudBackup.BackupError.nothingToRestore) { try empty.restore() }
        let signedOut = CloudBackup(storage: nil, directory: try makeTemporaryDirectory())
        #expect(!signedOut.isAvailable)
        #expect(throws: CloudBackup.BackupError.unavailable) { try signedOut.backUp() }
    }

    @Test func reloadReadsRestoredFiles() throws {
        let directory = try makeTemporaryDirectory()
        let store = SettingsStore(directory: directory)
        let other = SettingsStore(directory: directory)
        other.settings.aiSearchOn = false
        #expect(store.settings.aiSearchOn)
        store.reload()
        #expect(!store.settings.aiSearchOn)
        #expect(AppSettings().iCloudBackupOn && AppSettings().aiBriefingsOn)
    }
}

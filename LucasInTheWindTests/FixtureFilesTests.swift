//
//  FixtureFilesTests.swift
//  LucasInTheWindTests
//
//  M0 exit test: every fixture file is present, non-empty and parses.
//

import Foundation
import ImageIO
import Testing
@testable import LucasInTheWind

struct FixtureFilesTests {

    /// Every regular file under Handover/Fixtures.bundle, as paths relative to the bundle root.
    private static func allFixtureFiles() throws -> [String] {
        let root = ProjectPaths.fixtures
        let enumerator = try #require(FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ))
        var paths: [String] = []
        for case let url as URL in enumerator
        where (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true {
            paths.append(String(url.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1)))
        }
        return paths.sorted()
    }

    private static func jsonObject(_ relativePath: String) throws -> Any {
        let data = try Data(contentsOf: ProjectPaths.fixtures.appending(path: relativePath))
        return try JSONSerialization.jsonObject(with: data)
    }

    @Test func projectRootIsFoundFromFilePath() {
        let project = ProjectPaths.root.appending(path: "LucasInTheWind.xcodeproj")
        #expect(FileManager.default.fileExists(atPath: project.path(percentEncoded: false)))
    }

    @Test func everyFixtureFileIsNonEmptyAndParses() throws {
        let files = try Self.allFixtureFiles()
        #expect(files.count == 47)  // 9 Open-Meteo + 36 terrain + spots seed + README

        for path in files {
            let data = try Data(contentsOf: ProjectPaths.fixtures.appending(path: path))
            #expect(!data.isEmpty, "\(path) is empty")

            switch (path as NSString).pathExtension {
            case "json":
                #expect(throws: Never.self, "\(path) is not valid JSON") {
                    _ = try JSONSerialization.jsonObject(with: data)
                }
            case "png":
                let source = CGImageSourceCreateWithData(data as CFData, nil)
                let image = source.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
                #expect(image?.width == 256 && image?.height == 256, "\(path) is not a 256×256 PNG")
            case "md":
                #expect(String(data: data, encoding: .utf8) != nil)
            default:
                Issue.record("Unexpected fixture file \(path)")
            }
        }
    }

    @Test(arguments: [
        ("gem_hrdps_continental", 196),
        ("gem_regional", 30),
        ("gem_global", 35),
        ("ecmwf_ifs025", 18),
    ])
    func regionFilesAreArraysOfCells(model: String, expectedCells: Int) throws {
        let cells = try #require(try Self.jsonObject("openmeteo/region-\(model).json") as? [[String: Any]])
        #expect(cells.count == expectedCells)
        for cell in cells {
            let hourly = try #require(cell["hourly"] as? [String: Any])
            let times = try #require(hourly["time"] as? [String])
            #expect(times.count == 48)
            for variable in ["wind_speed_10m", "wind_direction_10m", "wind_gusts_10m",
                             "wind_speed_700hPa", "wind_direction_700hPa"] {
                let series = try #require(hourly[variable] as? [Any], "\(model) cell lacks \(variable)")
                #expect(series.count == times.count)
            }
        }
    }

    @Test func hrdpsHasMoreThan100Cells() throws {
        let cells = try #require(try Self.jsonObject("openmeteo/region-gem_hrdps_continental.json") as? [Any])
        #expect(cells.count > 100)
    }

    @Test func pointAndMetaFilesAreObjects() throws {
        let point = try #require(try Self.jsonObject("openmeteo/point-bowlake-multimodel.json") as? [String: Any])
        #expect(point["hourly"] is [String: Any])
        for meta in ["cmc_gem_hrdps", "cmc_gem_rdps", "cmc_gem_gdps", "ecmwf_ifs025"] {
            let object = try #require(try Self.jsonObject("openmeteo/meta-\(meta).json") as? [String: Any])
            #expect(object["last_run_initialisation_time"] != nil, "meta-\(meta) lacks a run time")
        }
    }

    @Test func spotsSeedHas80Spots() throws {
        let seed = try #require(try Self.jsonObject("spots-seed.json") as? [String: Any])
        let spots = try #require(seed["spots"] as? [Any])
        #expect(spots.count == 80)
    }

    @Test func all36TerrainTilesArePresent() throws {
        let tiles = try Self.allFixtureFiles().filter { $0.hasPrefix("terrain/") && $0.hasSuffix(".png") }
        #expect(tiles.count == 36)
        for x in 720...725 {
            for y in 1356...1361 {
                #expect(tiles.contains("terrain/12/\(x)/\(y).png"), "missing tile 12/\(x)/\(y)")
            }
        }
    }

    /// The test host is the app, so `Bundle.main` is the built app bundle.
    @Test func fixturesBundleKeepsItsFoldersInTheApp() throws {
        let root = try #require(FixtureBundle.url(in: .main), "Fixtures.bundle is not in the app bundle")
        let probe = root.appending(path: "terrain/12/720/1356.png")
        #expect(FileManager.default.fileExists(atPath: probe.path(percentEncoded: false)))
        #expect(FixtureBundle.isIntact(in: .main))
    }

    @Test func mapLibreIsLinkedAtExactly7_1_0() {
        #expect(MapLibreInfo.frameworkVersion == "7.1.0")
    }

    @Test func launchArgumentSelectsTheDataMode() throws {
        let defaults = try #require(UserDefaults(suiteName: "AppEnvironmentTests"))
        defer { defaults.removePersistentDomain(forName: "AppEnvironmentTests") }

        defaults.set(true, forKey: AppEnvironment.launchArgumentKey)
        #expect(AppEnvironment.resolve(defaults: defaults) == .fixtures)
        defaults.set(false, forKey: AppEnvironment.launchArgumentKey)
        #expect(AppEnvironment.resolve(defaults: defaults) == .live)
        #expect(AppEnvironment.fixtures.now() == ISO8601DateFormatter().date(from: "2026-12-10T05:00:00Z"))
    }
}

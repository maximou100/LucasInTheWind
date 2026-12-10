# 04: Architecture

## Targets
| Target | Purpose |
|---|---|
| `LucasInTheWind` (app) | SwiftUI app, iOS 27.0 deployment target, iPhone only (portrait + landscape) |
| `LucasInTheWindTests` | Swift Testing: maths, goldens, parsers, FactSheet, validator |
| `LucasInTheWindUITests` | XCUITest in Fixture mode: launch → map renders → scrub → tap → sheet |
| `WindWidget` (M6) | WidgetKit extension; reads the App Group timeline only |

Capabilities: **App Groups** (`group.<PRODUCT_BUNDLE_IDENTIFIER>`; the project's real bundle id is `Max-Leclercq.LucasInTheWind`, keep it), **Background Modes → Background fetch**, Location When-In-Use. No push, no iCloud.
Info.plist: `NSLocationWhenInUseUsageDescription` = "Shows your position on the map and finds nearby spots. Your location never leaves this iPhone." Register BG task id `<PRODUCT_BUNDLE_IDENTIFIER>.refresh`. Derive every identifier from the bundle id; never hard-code `com.leclercq`.

## Source layout (folders inside the app target; split into local Swift packages if you prefer)
```
Core/        SlopeWindMath.swift   (pure functions, §03; no UIKit/MapLibre imports)
             Geo.swift             (WebMercator, tile math, equirectangular km)
             Models.swift          (ModelID, WindCell, WindSeries, TerrainSample, SlopeWind, KiteFilter, Region, Spot)
             FactSheet.swift       (windows, agreement, facts with IDs; deterministic)
Data/        OpenMeteoClient.swift (region bbox + point + meta; parsing)
             TerrainTileClient.swift (terrarium fetch + raw-byte decode)
             ForecastStore.swift   (actor: memory + disk cache, refresh policy, budget)
             FixtureSource.swift   (reads Fixtures.bundle from the app bundle)
             DataSource.swift      (protocol ForecastSource & TerrainSource; Live vs Fixture)
Render/      RegionTextures.swift  (IDW resample → wind texture; terrain → slope texture)
             SlopeWindKernel.metal (compute kernel, §03 §8–9)
             OverlayRenderer.swift (produces CGImage/MTLTexture per model+hour, LRU cache)
Map/         MapView.swift (UIViewRepresentable over MLNMapView), MapCoordinator.swift, Layers.swift
UI/          MapScreen, Scrubber, ModelPicker, Legend, PointSheet (Swift Charts), SpotsScreen, RegionsScreen, Settings, Onboarding, Attributions
System/      AppIntents.swift, Spotlight.swift, BackgroundRefresh.swift, Notifications.swift, WidgetTimelineWriter.swift
AI/          BriefingService.swift, NLFilterService.swift, OutputValidator.swift, Templates.swift
Resources/   FixtureStyle.json (offline MapLibre style for Fixture mode; see Map composition)
(bundle)     Fixtures.bundle/  ← Handover/Fixtures.bundle, referenced in place by the user in Setup; open with
             Bundle(url: Bundle.main.url(forResource: "Fixtures", withExtension: "bundle")!)
```

## Key types (sketch: refine as needed, keep the names)
```swift
enum ModelID: String, CaseIterable, Codable, Sendable { case hrdps, rdps, gdps, ecmwf
    var openMeteoName: String   // gem_hrdps_continental, gem_regional, gem_global, ecmwf_ifs025
    var bboxPadDegrees: Double  // 0.03, 0.12, 0.2, 0.3
    var forecastHours: Int }    // 48, 84, 120, 120

struct WindCell: Sendable { let lat, lon, elevation: Double
    let speed10, dir10, gust10, speed700, dir700: [Double?] }    // aligned with RegionForecast.times
struct RegionForecast: Sendable { let model: ModelID; let region: Region; let times: [Date]
    let cells: [WindCell]; let runInit: Date?; let fetchedAt: Date }
struct TerrainSample: Sendable { let elevation, slopeDeg: Double; let aspectDeg: Double?; let downE, downN: Double }
struct SlopeWind: Sendable { let u, v, speed, up, cross: Double; let offUpslopeDeg: Double?; let flat, kiteMatch: Bool }
struct KiteFilter: Codable, Sendable { var minSpeed = 4.0, maxSpeed = 10.0, minSlope = 5.0, maxSlope = 30.0, maxOffUpslope = 60.0 }

protocol ForecastSource: Sendable {
    func region(_ r: Region, model: ModelID) async throws -> RegionForecast
    func point(lat: Double, lon: Double) async throws -> [ModelID: PointSeries]
    func runInfo(_ m: ModelID) async throws -> RunInfo? }
protocol TerrainSource: Sendable { func tile(z: Int, x: Int, y: Int) async throws -> ElevationTile }  // 256×256 Float
```
`SlopeWindMath` exposes pure functions mirroring the Python names: `uv(speed:fromDeg:)`, `terrain(at:mosaic:)`, `idw(cells:hourIndex:lat:lon:level:)`, `slopeWind(u:v:terrain:filter:)`.

## Concurrency
- Swift 6 language mode, strict concurrency. `ForecastStore` and `TerrainStore` are `actor`s; the UI uses `@Observable` view models on the main actor.
- Rendering: CPU texture prep in a detached task; Metal compute on a dedicated serial queue; hand a `CGImage` to MapLibre on the main actor.
- Scrubbing: prefetch the overlays for ±2 hours of the current hour (overlay LRU ≤ 200 MB, each overlay ≤ 2048², 03 §8); cancel stale work when the hour or model changes.

## Storage
- `Application Support/Cache/forecast/<regionID>/<model>.json` (raw Open-Meteo response + fetchedAt) and `terrain/12/x/y.png` (immutable).
- Small JSON files for favourites, user spots, regions and settings (`Codable` in Application Support). No database is needed at this size.
- App Group container: `widget-timeline.json` written after each refresh (see below).
- Storage cap (Settings, default 1 GB) with LRU eviction of regions that aren't favourites.

## Refresh policy
- **Budget and cadence rules live in 02 §A2 (the single source of truth):** refresh a (region, model) only when its cadence says a newer run is likely; max 3 auto-refresh regions; hard stop at 8,000 calls per UTC day.
- Foreground: on app open and on region change, apply those rules to the visible region.
- Background: request a `BGAppRefreshTask` (iOS decides when). It refreshes **favourite regions only**, under the same rules, recomputes the FactSheets, writes the widget timeline, schedules local notifications for new windows, and exits within 25 s.
- `ForecastStore` owns the per-UTC-day call counter (persisted to disk) and enforces the hard stop; the UI explains when it's hit.

## Map composition (MapLibre Native 7.1.0)
- SPM: `https://github.com/maplibre/maplibre-gl-native-distribution`, **exact version 7.1.0**, product `MapLibre` (verified: Package.swift points at `ios-v7.1.0` `MapLibre.dynamic.xcframework`).
- **Live style:** `https://tiles.openfreemap.org/styles/liberty`.
- **Fixture style (zero network):** `Resources/FixtureStyle.json`, a minimal MapLibre style with one `background` layer (`#EDEBE6`) and no remote sources, `glyphs`/`sprite` omitted, no symbol layers. At runtime, add a `raster-dem` source whose tile template is the **`file://` URL of `Fixtures.bundle/terrain/{z}/{x}/{y}.png` inside the app bundle**, with `maxzoom` 12 (MapLibre overzooms beyond 12). If MapLibre refuses `file://` tile templates in this version, drop the hillshade in Fixture mode (background only) and note it; never fall back to the network. Insert our layers above the background instead of "below the first symbol layer" (there is none).
- On `didFinishLoading style` (both styles), add:
  1. `MLNRasterDEMSource` "terrain-dem" with the terrarium tile URL (encoding **terrarium**), plus an `MLNHillshadeStyleLayer` below the first symbol layer.
  2. `MLNImageSource` "slopewind" (region corners) + `MLNRasterStyleLayer` above the hillshade, below roads/labels.
  3. Arrows: an `MLNShapeSource` of points with `rotation`, plus an `MLNSymbolStyleLayer` using an SF Symbol rendered to an image.
- Gestures: tap → convert to a coordinate → PointSheet; long-press → "Add spot here".

## AI ("facts in, phrases out"); M7
- Check `SystemLanguageModel.default.availability`; anything other than `.available` → template.
- **FactSheet** (deterministic): for spot + day: per-model kite windows (start–end, mean speed, dominant direction as an 8-point compass, mean `up`), agreement level, data age, run times, each line tagged `F1…Fn`. Pre-aggregated; keep it ≤ 1,200 tokens; check with `tokenCount(for:)` and trim when `contextSize` is 4096.
- **Briefing:** `LanguageModelSession(instructions:)` with `ToolCallingMode.disallowed`; the FactSheet goes in the prompt; output `@Generable struct Briefing { @Guide(.maximumCount(5)) var sentences: [String]; var citedFacts: [String] }`. Stream it into the sheet.
- **NL filter:** `@Generable struct SpotQuery { var direction: Compass?; var day: DayChoice?; var nearPlace: String?; var minWindowHours: Int? }`. The app resolves `nearPlace` with `MKLocalSearch` and ranks with the deterministic filter. Show the parsed query as editable chips.
- **OutputValidator:** every numeral, compass word, model name and spot name in the prose must appear in a cited fact; banned phrases ("safe", "no avalanche", "low risk", "go for it", "guaranteed") are rejected. On rejection or any thrown error, use the template.
- Fixed UI label: "Written on-device from <model> <run> data. Check the chart." The disclaimer is always visible.
- **Simulator note (UNVERIFIED):** the on-device model may be available in the simulator only when the host Mac has Apple Intelligence; otherwise availability is `.unavailable` and the template path runs. Both paths must be tested: inject a `BriefingGenerator` protocol with a fake for tests.

## Attribution (Settings → About the data)
Weather data by Open-Meteo.com (CC BY 4.0) · Model data: Environment and Climate Change Canada (HRDPS, RDPS, GDPS), ECMWF IFS open data © ECMWF (CC BY 4.0; data interpolated and post-processed) · Terrain Tiles: Mapzen / AWS Open Data (sources incl. NRCan CDEM, SRTM) · Basemap: OpenFreeMap, © OpenMapTiles, © OpenStreetMap contributors · Slope-wind maths: Lucas in the Wind (independent implementation).

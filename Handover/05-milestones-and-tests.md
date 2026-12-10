# 05: Milestones and exit tests

Simulator: **iPhone 18 Pro** (iOS 27.2 runtime, installed). Every milestone ends with: full suite green → screenshot looked at (if UI) → `git commit -m "M<n>: <title>"`.

## M0: Project wiring
- Remove the SwiftData template boilerplate (`Item.swift`, `modelContainer`, `@Query`); the app uses no SwiftData.
- Add MapLibre via SPM (exact 7.1.0). Create the folder layout from 04.
- **Fixtures in the app bundle:** done by the user in Setup step 3 (`00-START-HERE.md`): `Handover/Fixtures.bundle` is referenced in place and lands in the app as **`Fixtures.bundle`** with its subfolders intact (exact case everywhere in code: device file systems are case-sensitive). If it's missing or flattened, stop and ask the user; don't edit the project file by hand.
- **Unit tests read fixtures and goldens straight from disk** via `#filePath` (e.g. `URL(filePath: #filePath)` → up to the project root, the folder containing `LucasInTheWind.xcodeproj` → `Handover/golden/golden-v1.json`). The simulator runs on the Mac's file system, so no bundle copy is needed for tests.
- `AppEnvironment`: `.fixtures` when launched with `-UseFixtures YES` (default for UI tests and in DEBUG until M2 is done), else `.live`. **Fixture mode makes zero network requests** (see 04 § Map composition, Fixture style).
- A `.gitignore` for Xcode (xcuserdata, DerivedData, .DS_Store).
**Exit test:** a unit test loads every fixture file (from disk via `#filePath`) and asserts that it is non-empty and parses (`region-*.json` are arrays; HRDPS has > 100 cells; 36 terrain PNGs are present). An app-launch test in Fixture mode asserts that `Fixtures.bundle/terrain/12/720/1356.png` exists in `Bundle.main` (proves the folder structure survived the copy).

## M1: SlopeWindMath + goldens (no UI) 🛑 stop and show
- Implement 03 §1–7 in `Core/` as pure Swift.
- `GoldenTests`: load `golden/golden-v1.json` (add `Handover/golden` to the test bundle) and:
  1. every `synthetic` case reproduces `u, v, up, cross, flat, kite_match` (tolerance 1e-6);
  2. every `samples[].terrain` reproduces `pixel`, `elevation_m` (0.01), `slope_deg`, `aspect_deg`, `down_e`, `down_n` (1e-6), with terrain decoded from the fixture PNGs by **your** decoder;
  3. every `samples[].wind[]` reproduces `result` (or `nil` exactly where golden is `null`) from the fixture region files by **your** parser + IDW.
  4. every `uniform_wind` case (real terrain, uniform wind) reproduces `result`; these are the only cases where `kite_match` is true (the census in `coverage_census` says how many);
  5. every `facts.agreement`, `facts.windows` and `facts.all_agree` case (03 §7).
- Tolerances: use `golden.tolerances[field]`, falling back to `tolerances.default` (see `tolerances_rule`).
- A test that would catch "null became 0": hour index 47 for HRDPS must be `nil` at every sample.
- A test that fails if any model's `wind_direction_10m` is entirely null in its fixture (the `ecmwf_ifs` trap).
**Exit test:** all golden tests are green. Report the count of comparisons per section. The total must be > 2,000, with ≥ 19 kite-true comparisons. A golden suite that runs zero comparisons in any section is a failure.

## M2: Data layer
- `OpenMeteoClient` (02 §A2, A3, A5) with URL builders unit-tested against exact expected strings; `<var>_<model>` parsing for multi-model point responses.
- `TerrainTileClient` + disk cache; `ForecastStore` actor with the refresh policy, the call-budget counter, and backoff on 429/`error:true`.
- The meta-trust rule (02 §A5).
**Exit tests:** parser tests on every fixture; a live smoke test (tagged `.live`, excluded from the default test plan) fetching Bow Summit HRDPS and asserting > 100 cells with non-null speeds in the first hour; the budget counter persists across store instances.

## M3: Map + overlay 🛑 stop and show
- MapScreen with the MapLibre style, hillshade, slope-wind image overlay (03 §8–9), scrubber, model picker, mode toggle, legend, data-age badge.
- Starts on the Bow Summit region in Fixture mode.
**Exit tests:**
1. The GPU acceptance test in 03 §8 (≥ 7/8 sample points agree in sign and kite flag with the goldens).
2. UI test (fixtures, zero network): launch → wait for the overlay → read the map's accessibility value `overlay:<model>:<hourISO>:<hash>` (a hash of the overlay image bytes, exposed in DEBUG builds) → scrub +6 h → **the hash changes** → switch to ECMWF → the hash changes again → hour 47 on HRDPS → the value is `overlay:none` and the "no data" label is visible. Don't compare full screenshots (the scrubber label alone would make them differ).
3. Scrubbing between cached hours stays responsive. Report the measured time per overlay update in the simulator; target < 50 ms once cached. (Real-device frame rate is checked later by the user.)

## M4: Point forecast sheet
- Tap → PointSheet with the 3 charts, agreement row, kite windows, favourite button. Inside a loaded region, values come from the same IDW path as the map.
**Exit tests:** unit: the sheet's view model at Bow Summit area / HRDPS / hour 12 equals the golden `up` and `speed`. UI: tap → sheet → 3 charts exist (accessibility identifiers) → audio-graph descriptors present.

## M5: Spots, favourites, regions, offline
- Seed 80 spots from `spots-seed.json`; user pins (long-press); favourites; Regions list; "Download for offline" (MapLibre offline pack + terrain z10/z12 + forecasts), with the size estimate shown first; storage cap.
**Exit tests:** favourites persist across relaunch; with the network link disabled (`URLProtocol` stub that fails every request), a downloaded region still renders the map + overlay + sheet; the size estimate is within ±30% of the actual download in a live test.

## M6: Widget, App Intents, notifications 🛑 stop and show
- `FactSheet` + window detector (03 §7) shared by widget, intents, notifications and AI.
- WidgetKit small/medium/Lock Screen rectangular from `widget-timeline.json` in the App Group.
- App Intents: `WindAtSpotIntent(spot, day)`, `NextKiteWindowIntent`, `OpenMapAtSpotIntent`; `SpotEntity` + Spotlight indexing; App Shortcuts phrases.
- `BGAppRefreshTask` + local notifications for new windows ≥ N h at favourites (dedupe by spot + window start).
**Exit tests:** FactSheet unit tests (windows from a synthetic series: 1-hour blips are not windows; a gap of 1 hour splits a window); widget preview renders from a fixture timeline; intents return deterministic text for the fixture; the notification dedupe test.

## M7: On-device AI
- BriefingService, NLFilterService, OutputValidator, Templates, per 04 §AI.
**Exit tests:** validator unit tests (a sentence with a number not in the facts → rejected; "it's safe" → rejected; a valid sentence → accepted); with a fake generator, the briefing UI shows the generated text when valid and the template when invalid; if the real model is `.available` in the simulator, run 10 fixture FactSheets and report the validator pass rate (informational, not gating).

## M8: Polish
- Liquid Glass toolbar + scrubber (standard SwiftUI glass), haptics (`.sensoryFeedback` per hour tick and at window boundaries), colour-blind palette check, Dynamic Type, VoiceOver labels, units setting, Onboarding + disclaimer, About the data, app icon placeholder (a red mountain with a wind swoosh; the user may supply a final icon).
**Exit tests:** the UI test suite still green; an accessibility audit (`try app.performAccessibilityAudit()`) passes on the Map, Sheet and Settings screens.

## What the simulator cannot prove (the user checks on a real iPhone)
Real-device Metal performance while scrubbing · background refresh timing (iOS decides) · the widget refreshing on the Home Screen over a day · the on-device model on iPhone 15 Pro or later · GPS on the mountain.

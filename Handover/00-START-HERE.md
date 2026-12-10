# START HERE: prompt for Xcode's coding assistant

> Paste the block below into Xcode's assistant chat (Claude agent) after creating the project as described in "Setup".

## Setup (the user does this once, about 3 minutes)
1. ✅ DONE 2026-12-09: the project lives at `~/Documents/Xcode Projects/LucasInTheWind/LucasInTheWind/` (the **project root**). `CLAUDE.md`, `Handover/` and the git repo were moved there, next to `LucasInTheWind.xcodeproj`. (`~/Claude Code/Project Lucas in the Wind/ios` is a symlink to this folder.)
   - It was created with the **SwiftData** storage template (`Item.swift`). M0 removes that boilerplate; the app needs no SwiftData.
2. Signing & Capabilities → Team: your paid Apple Developer team (automatic signing).
3. **Add the fixtures to the app (30 seconds):** in Finder, drag `Handover/Fixtures.bundle` (in the project root) onto the **LucasInTheWind** group in Xcode's Project navigator. In the dialog choose **"Reference files in place"** (never "Move" or "Copy"), tick **only the LucasInTheWind app target**. It appears as ONE item, `Fixtures.bundle`. Because it is a `.bundle`, Xcode copies it whole with its subfolders, whatever the group/folder option says. (A plain folder gets flattened: 36 terrain tiles share 6 file names and the build fails with "Multiple commands produce".)
   - To remove it later use **Delete → Remove Reference**, never "Move to Trash" (that deletes the files on disk).
4. Open the assistant panel and paste the prompt below.

---

## The prompt

```
Read CLAUDE.md in the project root, then every file in Handover/ in numbered order (00 → 05), before writing code.

Build "Lucas in the Wind": a personal-use, fully standalone iPhone app (iOS 27, SwiftUI,
MapLibre Native 7.1.0) that colours terrain by whether the wind blows up, down or across
each slope, hour by hour, from four weather models (HRDPS, RDPS, GDPS, ECMWF) fetched
directly from Open-Meteo, with terrain from AWS Terrain Tiles. No backend.

Work milestone by milestone exactly as in Handover/05-milestones-and-tests.md (M0 → M8).
For each milestone: implement it, make its exit test pass, run the full test suite in the
iPhone 18 Pro simulator, take and look at a screenshot when there is UI, then git commit
with the message "M<n>: <title>". Stop and tell me after M1, after M3 and after M6, with a
screenshot and a short summary of anything that differed from the spec.

The golden tests (Handover/golden/golden-v1.json) are the oracle for all maths: never edit
them or loosen tolerances. If something in the spec is wrong or impossible, stop and tell
me, quoting the spec line, instead of working around it silently.
```

---

## Mission in one paragraph
Riders need to know, at a given spot and hour, whether the wind blows **upslope** (good for kiting up a slope), **downslope**, or **across** it, and how much the models agree. The app samples model wind on the model's native grid, interpolates it to every terrain pixel, and projects it onto the local slope from a 24 m-per-pixel elevation model. It shows the result as a colour field on a topographic map, scrubbable by hour and switchable by model. A tap gives a multi-model chart for that exact pixel. Favourites, offline regions, a widget, Siri intents, local "wind window" notifications and an on-device AI briefing come next.

## Milestones at a glance (details and exit tests in 05)
| # | Milestone | Stop-and-show? |
|---|---|---|
| M0 | Project wiring: SPM MapLibre 7.1.0, folders, fixtures in bundle, Fixture/Live switch | |
| M1 | `SlopeWindMath` + golden tests (pure Swift, no UI) | ✅ |
| M2 | Data layer: Open-Meteo + terrain clients, disk cache, missing-data handling | |
| M3 | Map: basemap + hillshade + slope-wind overlay + hour scrubber + model picker | ✅ |
| M4 | Point forecast sheet (Swift Charts, multi-model) | |
| M5 | Spots, favourites, regions and offline download | |
| M6 | Widget, App Intents (Siri/Shortcuts), local window notifications | ✅ |
| M7 | On-device AI briefing + natural-language spot filter (Foundation Models) | |
| M8 | Polish: Liquid Glass, haptics, colour-blind palette, settings, attributions, disclaimer | |

## Definition of done (whole app)
- Every exit test in 05 passes; the full suite is green in the simulator.
- In Fixture mode the app is fully usable with networking disabled: it uses a bundled offline style (background + hillshade from the bundled terrain tiles) and makes **zero** network requests.
- In Live mode, opening the Bow Summit region fetches fresh data and draws the overlay in < 5 s on Wi-Fi.
- The attributions screen lists Open-Meteo (CC BY 4.0), ECCC, ECMWF, Mapzen/AWS Terrain Tiles, OpenFreeMap / OpenStreetMap.

# 01: Product spec (personal use, v1)

**Users:** the owner and family/friends, installed from Xcode or TestFlight. Not on the public App Store yet, so there are no store-compliance tasks, but keep the safety disclaimer and the attributions.

## Core question the app answers
"At **this** slope, at **this** hour: is the wind blowing **up** it, **down** it, or **across** it, how strong, and do the models agree?"

## Screens

### 1. Map (home, full-bleed)
- **Basemap:** OpenFreeMap "liberty" vector style + a hillshade layer from terrain tiles. Starts on the Bow Summit region (51.55–51.80 N, 116.65–116.25 W).
- **Slope-wind overlay** over terrain (opacity 0.7, adjustable):
  - **Up/Down mode** (default): warm orange→red = upslope, cool light blue→deep blue = downslope; intensity grows with the component's magnitude and is full at 10 m/s (adjustable 4–20).
  - **Cross mode:** purple = wind from the left when facing uphill, green = from the right.
  - **Flat ground** (slope < 3°): transparent sand tint, no up/down colour.
  - **Kite filter** (toggle, on by default): pixels that don't match the rider's filter are dimmed to 25% alpha. See 03 §6.
- **Wind arrows** (toggle): small arrows on a ~40 px screen grid, pointing where the wind goes, length ∝ speed.
- **Top floating toolbar (Liquid Glass):** model picker (HRDPS · RDPS · GDPS · ECMWF), mode (Up/Down · Cross), layers menu (arrows, kite filter, opacity, hillshade).
- **Bottom floating scrubber (Liquid Glass):** hourly timeline in the device's local time zone, day separators, night shading, a "now" marker, play/pause (1 h per 0.5 s), haptic tick per hour and a stronger one when entering or leaving a kite window at the selected point. The label shows `Model · run <date> <HH>Z · +<lead> h`, plus "no data" when past the model's horizon.
- **Legend chip** (bottom-left above the scrubber): tap to expand.
- **Data-age badge:** "Updated 2 h ago" / "Offline · data from Tue 06:00"; red if older than 12 h.

### 2. Point forecast (sheet, medium/large detents), opened by tapping the map or a spot
- Header: place name (spot name, or reverse-geocoded via `CLGeocoder`), elevation, slope °, aspect (N/NE/…), distance from the user.
- **Chart 1, Wind speed** (Swift Charts): one line per model, gust as a dotted line, the kite speed band shaded.
- **Chart 2, Upslope component:** one line per model, zero line, the positive area tinted warm.
- **Chart 3, Wind direction:** arrow glyphs per 3 h per model.
- A **model agreement** row: High / Medium / Low (03 §7).
- **Kite windows:** list of contiguous hours matching the filter, per model, plus "all models agree" windows highlighted.
- Buttons: ★ Favourite · Briefing (M7) · Share (image of the chart card).

### 3. Spots (tab or sheet)
- 80 seed spots (`Fixtures.bundle/spots-seed.json`: name + coordinates only) + user-added pins (long-press the map → name it). Local only, never shared.
- Search field (plain text; natural-language AI filter in M7).
- Sorted by distance or by "best next window".
- Swipe: favourite / delete (user pins only).

### 4. Regions & offline
- A **region** is a rectangle (default 40 × 40 km around a spot, max 80 × 80 km). The app fetches forecasts per region.
- "Download for offline": basemap (MapLibre offline pack z8–z14), terrain tiles z12 (+ z10 overview), and the latest forecasts for all 4 models. The size estimate is shown before downloading. Storage list with delete; cap 1 GB.

### 5. Settings
Units (km/h · m/s · knots) · kite filter (min/max speed, min/max slope, max off-upslope angle) · full-colour scale · auto-refresh (Wi-Fi only / always / off) · notifications (per favourite: on/off, minimum window length) · data source mode (Live / Fixtures, debug builds only) · attributions · disclaimer.

### 6. First launch
One screen: what the colours mean (an animated example) + safety disclaimer, acknowledged once:
> "Lucas in the Wind shows modelled wind. It is not an avalanche forecast or a safety assessment. Models are often wrong in complex terrain. Check avalanche.ca and conditions on site."

## Glanceables (M6)
- **Widget** (small + medium + Lock Screen rectangular): top favourite → next kite window ("Sat 11:00–15:00 · W 22 km/h · upslope"), else "No window in 48 h". Reads a timeline written by the app; it never fetches by itself.
- **App Intents:** "Wind at <spot> <day>", "Next kite window", "Open map at <spot>". Spots exposed to Spotlight.
- **Local notifications:** after a background refresh, notify when a new window ≥ N hours appears at a favourite (deduplicated per window).

## On-device AI (M7, iPhone 15 Pro and later or a Mac with Apple Intelligence; template fallback everywhere)
- **Briefing:** 3–5 sentences for a spot and day, built from a FactSheet of computed numbers.
- **Natural-language spot filter:** "NW wind tomorrow near Lake Louise" → a visible, editable filter chip set (direction, day, area, min window length). The filter, not the LLM, does the ranking.

## Out of scope for v1
Server push, accounts, sharing pins, Apple Watch, Live Activities, station observations, WindNinja/gap-flow corrections, calibration. These are possible later.

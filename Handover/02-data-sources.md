# 02: Data sources (all verified live on 2026-12-09 unless marked)

No API keys. No backend. Everything below is fetched by the phone over HTTPS. Captured copies of every response shape live in `Fixtures.bundle/` (see `Fixtures.bundle/README.md`).

## A. Forecast wind: Open-Meteo (primary)

**Terms (verbatim, open-meteo.com/en/terms):** free API for non-commercial use with "Less than 10'000 API calls per day, 5'000 per hour and 600 per minute … You accept to the CC-BY 4.0 licence". Personal use qualifies. Attribution: "Weather data by Open-Meteo.com (CC BY 4.0)", plus the original model providers below.

### A1. Models we use
| App name | `models=` value | Grid | Hours available | Notes |
|---|---|---|---|---|
| HRDPS | `gem_hrdps_continental` | 2.5 km, **rotated lat/lon** | ~48 h | Best detail. Every cell has its own lat AND lon, so it's not a regular grid |
| RDPS | `gem_regional` | 10 km (polar stereographic) | ~84 h | |
| GDPS | `gem_global` | 15 km | ~10 days | |
| ECMWF | `ecmwf_ifs025` | 0.25° | ~15 days | 3-hourly native, served hourly (interpolated) |

**TRAP (verified):** `models=ecmwf_ifs` returns `wind_speed_10m` but **`wind_direction_10m` and all 700 hPa fields are entirely null**. Use `ecmwf_ifs025` only. Add a unit test that fails if any model's direction series is all-null.
**Not available:** RRFS (`ncep_rrfs` → error) and HRRR (no Canadian coverage). Don't add them.

### A2. Region request (map overlay): bounding box, native grid cells
```
GET https://api.open-meteo.com/v1/forecast
  ?bounding_box={south},{west},{north},{east}
  &hourly=wind_speed_10m,wind_direction_10m,wind_gusts_10m,wind_speed_700hPa,wind_direction_700hPa
  &models={model}
  &forecast_hours={48 for HRDPS, 84 for RDPS, 120 for GDPS and ECMWF}
  &wind_speed_unit=ms
  &timezone=GMT
  &cell_selection=nearest
```
- Response: a **JSON array**, one object per model grid cell: `latitude`, `longitude`, `elevation`, `hourly.time[]` (ISO, UTC because `timezone=GMT`, no "Z" suffix: parse as UTC), and `hourly.<var>[]` arrays aligned with `time`.
- **Pad the bbox per model** so interpolation at the region edge has neighbours: pad latitude by `0.03°/0.12°/0.2°/0.3°` (HRDPS/RDPS/GDPS/ECMWF) and longitude by 1.6× that.
- **Measured sizes** for the 0.25° × 0.40° Bow Summit fixture region, 48 h: HRDPS 196 cells / 497 KB · RDPS 30 / 76 KB · GDPS 35 / 89 KB · ECMWF 18 / 46 KB. A 40 × 40 km region is ~400 HRDPS cells / ~1 MB JSON. Request with `Accept-Encoding: gzip` (URLSession does this by default).
- **Call budget (UNVERIFIED how bbox cells are counted, so assume conservatively that each cell is one call):** a 40 × 40 km region costs ≈ 500 calls per full refresh (all 4 models). **Single source of truth for the rules (04 repeats them):**
  - Refresh a (region, model) only when a newer run is likely: HRDPS, RDPS and ECMWF every 6 h, GDPS every 12 h (models update at that cadence; see `update_interval_seconds`).
  - Auto-refresh at most **3 regions** (favourites); max region 80 × 80 km.
  - Worst case for auto-refresh: 3 regions × 4 refreshes/day × 500 = **6,000 calls/day**.
  - **Hard stop at 8,000 calls per UTC day** (persisted counter): stop auto-refresh, allow a manual refresh only if it fits, and explain in the UI. That stays under the terms' 10,000.
- On HTTP 429 or `{"error":true}`: back off (30 s, 2 min, 10 min) and show the cached data with its age. Never retry in a tight loop.

### A3. Point request (point forecast sheet): all models in ONE call
```
GET https://api.open-meteo.com/v1/forecast
  ?latitude={lat}&longitude={lon}
  &hourly=wind_speed_10m,wind_direction_10m,wind_gusts_10m,wind_speed_700hPa,wind_direction_700hPa,temperature_2m,cloud_cover,snowfall
  &models=gem_hrdps_continental,gem_regional,gem_global,ecmwf_ifs025
  &forecast_days=7&wind_speed_unit=ms&timezone=GMT
```
- With several models, variable keys get a model suffix: `wind_speed_10m_gem_hrdps_continental`, etc. (see `Fixtures.bundle/openmeteo/point-bowlake-multimodel.json`). Parse generically: `<var>_<model>`.
- Note: the point-sheet "upslope" chart must use the **map's** method (IDW from the region's cells, 03 §4) when the point is inside a loaded region, so the chart and the map always agree. Use the point API only for points outside any loaded region, and label it "point forecast (nearest model cell)".

### A4. `null` means "no data"
Verified: HRDPS returns `null` for the last 4 hours of a 48 h request (past its run's horizon). A null speed or direction for an hour means **that model has no data for that hour**. Show "no data" on the scrubber and render no overlay. **Never coerce to 0.**

### A5. Model run time (for the scrubber label and data age)
```
GET https://api.open-meteo.com/data/{meta}/static/meta.json
  meta = cmc_gem_hrdps | ecmwf_ifs025     (verified current)
→ { last_run_initialisation_time, last_run_availability_time, data_end_time, update_interval_seconds, … }  (Unix seconds)
```
**TRAP (verified):** `cmc_gem_rdps/…/meta.json` and `cmc_gem_gdps/…/meta.json` exist but are **frozen at May 2026** while the forecasts themselves are current. Rule: trust a meta file only if `data_end_time` ≥ the last non-null hour in the forecast you received. Otherwise label the run "latest" and use the fetch time as data age. Fixture copies: `Fixtures.bundle/openmeteo/meta-*.json`.

### A6. Converting to vectors
`u = −s·sin θ`, `v = −s·cos θ` with θ = `wind_direction_*` (degrees, direction the wind comes FROM, clockwise from north) and s in m/s. Interpolate **u and v**, never speed or direction. Open-Meteo already gives earth-relative directions, so no grid rotation is needed.

## B. Terrain: AWS Terrain Tiles (Mapzen "terrarium")
```
https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png     (verified 200, ~33 KB at z12)
```
- 256 × 256 PNG, z0–15, Web Mercator XYZ. **Elevation (m) = R·256 + G + B/256 − 32768.**
- We compute slope at **z12** (≈ 24 m per pixel at 51° N). The app also uses the same URL as a MapLibre `raster-dem` source (`"encoding": "terrarium"`) for the hillshade, so the hillshade and the slope colours come from the same DEM.
- **TRAP (measured):** decode the raw 8-bit samples, not a rendered image. Read `CGImageSourceCreateWithData` → `CGImage.dataProvider?.data`; ImageIO returns these tiles as **32 bpp, 8 bpc, `noneSkipLast`, sRGB**; honour `bytesPerRow`, `bitsPerPixel` and `alphaInfo`. A Swift implementation of exactly this reproduced every golden elevation with 0.0 error. Drawing into an sRGB or deviceRGB `CGContext` happens to be harmless for these profile-less tiles, but drawing into a **Display P3 or linear** context corrupts every pixel (errors up to 7,933 m and 19,247 m measured). Don't draw; the golden test (tolerance 0.01 m) catches it either way.
- Data: Canada is sourced from CDEM; the bucket was last rebuilt ~2017–18 (terrain doesn't change). Attribution: "Terrain Tiles: Mapzen / AWS Open Data, sources incl. NRCan CDEM, SRTM" with a link to https://github.com/tilezen/joerd/blob/master/docs/attribution.md.
- Cache tiles on disk forever (immutable).

## C. Basemap: OpenFreeMap (vector, no key)
```
https://tiles.openfreemap.org/styles/liberty      (verified 200; also /positron, /bright)
```
- Use it as the MapLibre style URL; add our hillshade and overlay layers below the label layers.
- Attribution: "OpenFreeMap © OpenMapTiles, data © OpenStreetMap contributors" (MapLibre's attribution control shows the style's sources; keep it visible).
- Offline: MapLibre `MLNOfflineStorage` packs for a region bbox, z8–z14. Personal use only and keep regions small; don't bulk-download whole provinces.

## D. Place names
`CLGeocoder.reverseGeocodeLocation` for tapped points (on-device API, no key). For the natural-language filter, `MKLocalSearch` resolves place names ("near Lake Louise").

## E. Not used (and why)
- skeenahub data or code: not licensed (clean room).
- ECCC GeoMet WCS: works for the current HRDPS hour (verified `HRDPS.CONTINENTAL_WSPD`/`_WD`, 45 × 39 float32 GeoTIFF for the Bow Valley, ~7 KB), but forecast-hour subsetting and the RDPS/GDPS layer names were not resolved. It's a possible no-rate-limit backup later.
- Raw GRIB2 from ECCC/NOAA/ECMWF: hundreds of MB per run plus a C decoder; not viable on a phone.

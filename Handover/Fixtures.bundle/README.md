# Fixtures: real responses captured 2026-12-10 ~05:00 UTC

Region: **Bow Summit**, south 51.55, west −116.65, north 51.80, east −116.25 (each model's file uses the padded bbox from 02 §A2).

| File | Source request |
|---|---|
| `openmeteo/region-gem_hrdps_continental.json` | Open-Meteo `/v1/forecast` bbox, pad 0.03°, 48 h, 5 wind vars, m/s, GMT. 196 cells. **Last 4 hours null (past the HRDPS horizon).** |
| `openmeteo/region-gem_regional.json` | same, RDPS, pad 0.12°. 30 cells |
| `openmeteo/region-gem_global.json` | same, GDPS, pad 0.2°. 35 cells |
| `openmeteo/region-ecmwf_ifs025.json` | same, ECMWF 0.25°, pad 0.3°. 18 cells |
| `openmeteo/point-bowlake-multimodel.json` | point 51.674, −116.464, 4 models in one call, 7 days, keys suffixed `_<model>` |
| `openmeteo/meta-*.json` | `/data/<meta>/static/meta.json`. **cmc_gem_rdps and cmc_gem_gdps are stale (May 2026): see 02 §A5** |
| `terrain/12/{x}/{y}.png` | AWS Terrain Tiles terrarium z12, x 720–725, y 1356–1361 (36 tiles) |
| `spots-seed.json` | 80 spot names + coordinates (facts only, no descriptions) |

Time axes: the four `region-*.json` files share one axis of **48 hours from 2026-12-10T05:00 UTC** (HRDPS is null for the last 4). The point file `point-bowlake-multimodel.json` has **168 hours from 2026-12-10T00:00 UTC**. Align them by timestamp, never by index. The Fixture data mode should present "now" as **2026-12-10T05:00Z** so the scrubber and data age behave deterministically.
Licences: Open-Meteo CC BY 4.0 (ECCC, ECMWF data), Mapzen Terrain Tiles attribution, OSM-derived names. Personal use.

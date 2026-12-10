# 03: Slope-wind algorithm (the core)

Independently derived from basic vector geometry. The executable oracle is `tools/reference_slopewind.py`, and its output is `golden/golden-v1.json`. **The Swift implementation (`SlopeWindMath`) must reproduce the golden values; where this document and the Python disagree, the Python wins. Report the discrepancy.**

## 1. Conventions
- Wind direction θ: meteorological, the direction the wind comes **from**, degrees clockwise from north.
- Wind vector (motion): `u` = east component, `v` = north component, m/s. `u = −s·sin θ`, `v = −s·cos θ`.
- Terrain gradient `∇h = (∂h/∂east, ∂h/∂north)` (m/m). **Downslope unit vector** `d = −∇h/|∇h|`. Slope angle `= atan(|∇h|)`.
- **Aspect** = the azimuth of `d` (the direction the slope faces), `atan2(dₑ, dₙ)` in degrees clockwise from north, in [0, 360).

## 2. Terrain at a pixel (zoom 12, terrarium)
1. Global pixel coordinates at zoom z (n = 256·2^z):
   `x = (lon + 180)/360 · n`, `y = (1 − ln(tan φ + sec φ)/π)/2 · n`.
2. **Use pixel `(floor x, floor y)`**: no bilinear sampling in the CPU reference path.
3. Metres per pixel at that pixel's centre latitude φc = `atan(sinh(π·(1 − 2·(floor y + 0.5)/n)))`:
   `mpp = cos φc · 2π·6378137 / n`.
4. Central differences with the 4 neighbours (image y grows **south**):
   `∂h/∂east = (h[x+1,y] − h[x−1,y]) / (2·mpp)`, `∂h/∂north = (h[x,y−1] − h[x,y+1]) / (2·mpp)`.
5. Neighbours can sit in an adjacent tile. Fetch the 3×3 tile neighbourhood, or fail loudly; never clamp to the tile edge.
6. Zero gradient → aspect is `nil`, d = (0, 0).

## 3. Projection onto the slope
```
up    = −(u·dₑ + v·dₙ)        > 0 : wind blows UPHILL (upslope)      < 0 : downslope
cross = −u·dₙ + v·dₑ          > 0 : wind comes from your LEFT when standing facing uphill
offUpslope = acos(clamp(up / speed, −1, 1))   in degrees (nil when speed == 0)
```
If slope < **3°** (flat), set `up = cross = 0`, `offUpslope = nil`, `flat = true`.
Sanity cases (in `golden.synthetic`): east-facing slope + wind from E → up = +speed; wind from W → up = −speed; wind from N → cross = −speed; from S → cross = +speed.

## 4. Wind at a point (spatial interpolation)
Model cells are scattered points (HRDPS is a rotated grid), so:
- **IDW, k = 4 nearest valid cells, power 2, on u and v separately.**
- Distance = equirectangular km between the query point (lat₁, lon₁) and the cell (lat₂, lon₂): `mid = (lat₁ + lat₂)/2` (**per pair**, not the region centre: getting this wrong misses the golden u/v by ~1e-3), `dx = (lon₂ − lon₁)·cos(mid)·111.320`, `dy = (lat₂ − lat₁)·110.574`, `dist = hypot(dx, dy)`.
- `speed` = `hypot(u, v)` of the **interpolated** u and v (never an interpolated speed).
- "Valid" = speed and direction both non-null for that hour. If none are valid → result `nil` ("no data").
- Ties: sort by (distance, original cell index). If the nearest distance is < 1e-6 km, return that cell exactly.
- 700 hPa uses the same procedure with the `_700hPa` fields.

## 5. Time interpolation (scrubber between hours, playback)
Linear on u and v between the two bracketing hours. If either bracketing hour is `nil`, the result is `nil`. The scrubber snaps to whole hours by default; interpolation is used only during playback animation.

## 6. Kite filter (defaults; user-adjustable)
A pixel matches when ALL of these hold: not flat · `4 ≤ speed ≤ 10 m/s` · `5° ≤ slope ≤ 30°` · `offUpslope ≤ 60°`.

## 7. Model agreement, kite windows (point sheet, widget, AI). Oracle: `golden.facts`
For an hour at a point, take (`up`, `speed`) from each model **with data**:
- **n/a** if fewer than 2 models have data. Never report agreement from 0 or 1 model.
- Signs = the set of sign(`up`) over models with |up| ≥ 1 m/s (light values don't vote). Spread = max − min speed.
- **Low** if the signs disagree or spread > 6 m/s · **High** if spread ≤ 3 m/s · **Medium** otherwise.
- **Kite window** = a maximal run of ≥ 2 consecutive hours whose result matches the kite filter; an hour with no data (`nil`) breaks the run.
- **All-agree hour** = ≥ 2 models have data and every model with data matches (`nil` when < 2 have data). All-agree windows apply the window rule to these flags.

## 8. GPU rendering (Metal)
The CPU path above is the oracle; the GPU path draws the map. Recommended v1 design (lowest risk):
1. **Region wind texture:** for the selected model and hour, resample IDW onto a regular grid over the region (e.g. 128 × 128, in Web Mercator), as RG32Float (u, v). **A grid point with no data stores NaN in both channels** (never 0). The kernel writes a fully transparent pixel when either bilinear neighbour is NaN (`isnan`). If the whole hour has no data, show no overlay at all. Precompute on the CPU per (model, hour) and cache.
2. **Region terrain texture:** stitch the z12 terrarium tiles covering the region into one elevation texture (R32Float), and precompute the downslope unit vector + slope into an RGBA16Float texture with exactly the §2 maths.
3. **Compute kernel → overlay image:** per output pixel, bilinear-sample the wind texture, read the terrain texture, apply §3 and §6, map to colour (§9), and write into an RGBA8 texture the size of the terrain texture.
4. **Show it in MapLibre** as an `MLNImageSource` whose quad is the **outer boundary of the stitched tile range** (not the requested region box): NW corner = (lat of tile row y₀'s top edge, lon of column x₀'s left edge), SE corner = (lat of row y₁'s bottom edge, lon of column x₁'s right edge), with `lon = X/2^z·360 − 180` and `lat = atan(sinh(π(1 − 2·Y/2^z)))` for tile-edge indices X, Y. Add an `MLNRasterStyleLayer` below the first symbol layer. On scrub, recompute (or fetch the cached image for that hour) and update `image`.
   **Memory cap:** an overlay image is at most **2048 × 2048** px. For larger regions, compute at a reduced resolution (sample the terrain texture with a stride). Prefetch ±2 hours; the overlay LRU cache holds ≤ 200 MB.
5. Optional later optimization: an `MLNCustomStyleLayer` (Metal) drawing directly per frame (MapLibre 7.1.0 exposes `renderEncoder`).
**GPU acceptance (numbers, not colours):** the kernel has a debug mode that writes an RGBA32Float texture of (`up`, `cross`, `slope_deg`, kite flag as 0/1). Test it with **uniform wind fields** over the fixture terrain, matching `golden.uniform_wind`: 7 and 12 m/s from each of 8 directions. At the 8 sample pixels, the sign of `up`, the `flat` state and the kite flag must agree with the golden values in ≥ 120 of the 128 cases. Every mismatch must be a pixel where the CPU's nearest-pixel and the GPU's bilinear sampling straddle a threshold (slope within 1° of 3°/5°/30°, or offUpslope within 2° of 60°); list them. The test must also assert that ≥ 10 kite-true cases were compared, so it cannot pass vacuously. A second test feeds an all-NaN wind texture and asserts every output pixel is transparent.

## 9. Colour mapping (our palette; colour-blind safe)
- Intensity `t = smoothstep(0.05, 1.0, |c| / fullScale)` with c = `up` (Up/Down mode) or `cross` (Cross mode), fullScale default 10 m/s.
- Up/Down: positive → mix(neutral, `#E66100` orange, t); negative → mix(neutral, `#3B6FB6` blue, t). Neutral = `#F2F2F2` at alpha 0.15.
- Cross: positive (from left) → `#5E3C99` purple; negative → `#1B9E77` teal-green.
- Flat: `#E8D9A8` at alpha 0.25. No-data: fully transparent.
- Kite filter on and the pixel doesn't match → multiply alpha by 0.25.
- Never rely on colour alone: the legend has text labels, and the arrows layer gives direction.

## 10. Units
Store and compute in m/s and degrees. Convert only for display (km/h = ×3.6, knots = ×1.943844).
